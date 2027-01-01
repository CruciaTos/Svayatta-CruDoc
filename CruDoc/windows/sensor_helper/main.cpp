// crudoc_sensor32.exe / crudoc_sensor64.exe: takes pictures from an X-ray
// sensor or scanner through its Windows TWAIN driver, for CruDoc.exe. Speaks
// TWAIN 2 with the newer manager, and TWAIN 1 with the one in Windows.
//
//   crudoc_sensor32 list
//   crudoc_sensor32 capture "<driver name>" "<folder>" show|hide one|all
//
// "one" asks for a single picture (an X-ray), "all" for every page.
//
// It is a program of its own because most dental drivers are 32-bit and can't
// load into CruDoc (64-bit), and so that a driver that crashes or hangs never
// takes CruDoc with it. Built twice from this one file.
//
// It answers with one JSON object per line on standard output. "cancel" on
// standard input, or CruDoc going away, closes the driver.
//
// It never makes up a picture: no picture from the driver means no picture.

#include <windows.h>

#include <atomic>
#include <string>
#include <thread>
#include <vector>

#include "twain.h"

namespace {

std::atomic<bool> g_cancel{false};

// What a TWAIN 2 manager last called back with, and the window to wake.
std::atomic<TW_UINT16> g_called{MSG_NULL};
std::atomic<HWND> g_wake{nullptr};

// May come on a thread of the driver's own, so it only leaves a note.
TW_UINT16 FAR PASCAL Called(TW_IDENTITY*, TW_IDENTITY*, TW_UINT32, TW_UINT16,
                            TW_UINT16 msg, void*) {
  if (msg == MSG_XFERREADY || msg == MSG_CLOSEDSREQ || msg == MSG_CLOSEDSOK) {
    g_called = msg;
    PostMessageW(g_wake, WM_NULL, 0, 0);
  }
  return TWRC_SUCCESS;
}

// ───────────────────────────── Talking to CruDoc ─────────────────────────────

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                                    nullptr, 0, nullptr, nullptr);
  std::string s(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), &s[0], n, nullptr,
                      nullptr);
  return s;
}

// A driver's fixed-length text: in the PC's own code page, and not always
// closed with a zero.
template <size_t N>
std::string DriverText(const char (&text)[N]) {
  size_t len = 0;
  while (len < N && text[len]) len++;
  if (len == 0) return {};
  const int n = MultiByteToWideChar(CP_ACP, 0, text, (int)len, nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_ACP, 0, text, (int)len, &w[0], n);
  return Utf8(w);
}

std::string Json(const std::string& s) {
  std::string out = "\"";
  for (const char c : s) {
    if (c == '"' || c == '\\') {
      out += '\\';
      out += c;
    } else if ((unsigned char)c < 0x20) {
      char hex[8];
      wsprintfA(hex, "\\u%04x", (unsigned char)c);
      out += hex;
    } else {
      out += c;
    }
  }
  return out + "\"";
}

void Say(const std::string& json) {
  const std::string line = json + "\n";
  DWORD written = 0;
  WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), line.data(), (DWORD)line.size(),
            &written, nullptr);
}

void SayState(const char* state) {
  Say(std::string("{\"event\":\"state\",\"state\":\"") + state + "\"}");
}

void SayError(const std::string& message) {
  Say("{\"event\":\"error\",\"message\":" + Json(message) + "}");
}

// A driver showing a message of its own ("Cannot communicate with the
// scanner!") hears nothing until it is closed.
BOOL CALLBACK CloseMessage(HWND window, LPARAM) {
  wchar_t kind[16];
  if (IsWindowVisible(window) && IsWindowEnabled(window) &&
      GetClassNameW(window, kind, 16) && !lstrcmpW(kind, L"#32770")) {
    PostMessageW(window, WM_CLOSE, 0, 0);
  }
  return TRUE;
}

// Waits for "cancel", or for CruDoc to close its end.
void ListenForCancel() {
  const HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
  if (!in || in == INVALID_HANDLE_VALUE) return;
  const DWORD driver = GetCurrentThreadId();
  std::thread([in, driver] {
    char buffer[64];
    DWORD read = 0;
    const bool open = ReadFile(in, buffer, sizeof buffer, &read, nullptr) &&
                      read > 0;
    g_cancel = true;
    for (int i = 0; i < 9; i++) {
      Sleep(500);
      if (i > 0) EnumThreadWindows(driver, CloseMessage, 0);
    }
    // CruDoc is gone: nobody is left to end a driver that hangs.
    if (!open) TerminateProcess(GetCurrentProcess(), 3);
  }).detach();
}

// ───────────────────────────── Pictures ─────────────────────────────

bool WriteAll(const std::wstring& path, const void* a, size_t an, const void* b,
              size_t bn) {
  const HANDLE f = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f == INVALID_HANDLE_VALUE) return false;
  DWORD wa = 0, wb = 0;
  const bool ok = WriteFile(f, a, (DWORD)an, &wa, nullptr) && wa == an &&
                  WriteFile(f, b, (DWORD)bn, &wb, nullptr) && wb == bn &&
                  FlushFileBuffers(f);
  CloseHandle(f);
  if (!ok) DeleteFileW(path.c_str());
  return ok;
}

// Saves the driver's picture (a packed DIB of |size| bytes). Greys deeper
// than 8 bits go to a 16-bit PGM, anything else to a BMP as it came.
// Returns what went wrong, or an empty text.
std::string SaveDib(const BYTE* dib, size_t size, const TW_IMAGEINFO& info,
                    bool min_is_white, const std::wstring& stem,
                    std::wstring* saved) {
  const char* const kBroken = "The sensor sent a damaged picture.";
  if (size < sizeof(BITMAPINFOHEADER)) return kBroken;
  const auto* h = reinterpret_cast<const BITMAPINFOHEADER*>(dib);
  if (h->biSize < sizeof(BITMAPINFOHEADER) || h->biSize > size ||
      h->biWidth <= 0 || h->biHeight == 0 || h->biWidth > 40000 ||
      h->biHeight > 40000 || h->biHeight < -40000) {
    return kBroken;
  }
  size_t colours = h->biClrUsed;
  if (colours > 256) return kBroken;
  if (colours == 0 && h->biBitCount <= 8) colours = size_t{1} << h->biBitCount;
  size_t offset = h->biSize + colours * sizeof(RGBQUAD);
  if (h->biCompression == BI_BITFIELDS &&
      h->biSize == sizeof(BITMAPINFOHEADER)) {
    offset += 3 * sizeof(DWORD);
  }
  const size_t width = h->biWidth;
  const size_t height = h->biHeight < 0 ? -h->biHeight : h->biHeight;
  const size_t stride = (width * h->biBitCount + 31) / 32 * 4;
  const bool plain =
      h->biCompression == BI_RGB || h->biCompression == BI_BITFIELDS;
  const size_t pixels = plain ? stride * height : h->biSizeImage;
  if (pixels == 0 || offset + pixels > size) return kBroken;

  if (h->biBitCount == 16 && h->biCompression == BI_RGB &&
      info.PixelType == TWPT_GRAY) {
    const auto at = [&](size_t x, size_t y) {
      const size_t row = h->biHeight < 0 ? y : height - 1 - y;
      const BYTE* p = dib + offset + row * stride + x * 2;
      return (unsigned)(p[0] | p[1] << 8);
    };
    unsigned highest = 0;
    for (size_t y = 0; y < height; y++) {
      for (size_t x = 0; x < width; x++) {
        const unsigned v = at(x, y);
        if (v > highest) highest = v;
      }
    }
    // A 12 or 14-bit sensor fills only the low bits. Spread over all 16 so
    // the picture isn't nearly black; every step between greys is kept.
    int bits = info.BitsPerSample[0];
    if (bits < 9 || bits > 16 || highest >= (1u << bits)) bits = 16;
    const unsigned top = (1u << bits) - 1;
    std::vector<BYTE> out(width * height * 2);
    size_t i = 0;
    for (size_t y = 0; y < height; y++) {
      for (size_t x = 0; x < width; x++) {
        unsigned v = at(x, y);
        if (min_is_white) v = top - v;
        v <<= 16 - bits;
        out[i++] = (BYTE)(v >> 8);
        out[i++] = (BYTE)v;
      }
    }
    const std::string head = "P5\n" + std::to_string(width) + " " +
                             std::to_string(height) + "\n65535\n";
    *saved = stem + L".pgm";
    return WriteAll(*saved, head.data(), head.size(), out.data(), out.size())
               ? ""
               : "The X-ray couldn't be written to this PC's disk.";
  }

  BITMAPFILEHEADER file = {};
  file.bfType = 0x4D42;
  file.bfOffBits = (DWORD)(sizeof file + offset);
  file.bfSize = (DWORD)(sizeof file + offset + pixels);
  *saved = stem + L".bmp";
  return WriteAll(*saved, &file, sizeof file, dib, offset + pixels)
             ? ""
             : "The X-ray couldn't be written to this PC's disk.";
}

// ───────────────────────────── TWAIN ─────────────────────────────

class Twain {
 public:
  ~Twain() { Close(); }

  // |manager| is a stand-in TWAIN manager for tests, normally empty.
  bool Open(const std::wstring& manager) {
    wchar_t system[MAX_PATH], windows[MAX_PATH];
    GetSystemDirectoryW(system, MAX_PATH);
    GetWindowsDirectoryW(windows, MAX_PATH);
    // The newer manager when a driver's installer brought it, else the one
    // in Windows (32-bit only). Full paths, so nothing else can stand in.
    std::vector<std::wstring> places = {
        std::wstring(system) + L"\\twaindsm.dll",
        std::wstring(windows) + L"\\twaindsm.dll"};
    if constexpr (sizeof(void*) == 4) {
      places.push_back(std::wstring(windows) + L"\\twain_32.dll");
    }
    if (!manager.empty()) places = {manager};
    for (const auto& place : places) {
      dll_ = LoadLibraryExW(place.c_str(), nullptr,
                            LOAD_WITH_ALTERED_SEARCH_PATH);
      if (dll_) break;
    }
    if (!dll_) return false;
    call_ = reinterpret_cast<DSMENTRYPROC>(
        reinterpret_cast<void*>(GetProcAddress(dll_, "DSM_Entry")));
    if (!call_) return false;

    WNDCLASSW wc = {};
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"CruDocSensor";
    RegisterClassW(&wc);
    // An empty window in the middle of the screen: drivers place their own
    // window over it.
    window_ = CreateWindowExW(
        WS_EX_TOOLWINDOW, wc.lpszClassName, L"CruDoc", WS_POPUP,
        GetSystemMetrics(SM_CXSCREEN) / 2, GetSystemMetrics(SM_CYSCREEN) / 2, 0,
        0, nullptr, nullptr, wc.hInstance, nullptr);
    if (!window_) return false;

    app_.Version.MajorNum = 1;
    app_.Version.Language = 13;  // English
    app_.Version.Country = 91;   // India
    app_.ProtocolMajor = 2;
    app_.ProtocolMinor = 4;
    app_.SupportedGroups = DG_CONTROL | DG_IMAGE | DF_APP2;
    lstrcpyA(app_.Version.Info, "1.0");
    lstrcpyA(app_.Manufacturer, "Svayatta");
    lstrcpyA(app_.ProductFamily, "CruDoc");
    lstrcpyA(app_.ProductName, "CruDoc");
    manager_open_ = call_(&app_, nullptr, DG_CONTROL, DAT_PARENT, MSG_OPENDSM,
                          &window_) == TWRC_SUCCESS;
    // A TWAIN 2 manager says so here, and then owns the memory.
    if (manager_open_ && (app_.SupportedGroups & DF_DSM2)) {
      memory_.Size = sizeof memory_;
      if (call_(&app_, nullptr, DG_CONTROL, DAT_ENTRYPOINT, MSG_GET,
                &memory_) != TWRC_SUCCESS ||
          !memory_.DSM_MemAllocate || !memory_.DSM_MemFree ||
          !memory_.DSM_MemLock || !memory_.DSM_MemUnlock) {
        return false;
      }
      two_ = true;
    }
    return manager_open_;
  }

  std::vector<TW_IDENTITY> Sources() {
    std::vector<TW_IDENTITY> out;
    TW_IDENTITY s = {};
    TW_UINT16 rc =
        call_(&app_, nullptr, DG_CONTROL, DAT_IDENTITY, MSG_GETFIRST, &s);
    while (rc == TWRC_SUCCESS && out.size() < 200) {
      out.push_back(s);
      s = {};
      rc = call_(&app_, nullptr, DG_CONTROL, DAT_IDENTITY, MSG_GETNEXT, &s);
    }
    return out;
  }

  // Returns what went wrong, or an empty text. |cancelled| when the dentist
  // stopped it, here or in the driver's own window.
  std::string Capture(TW_IDENTITY source, const std::wstring& folder, bool show,
                      bool all, bool* cancelled) {
    source_ = source;
    if (call_(&app_, nullptr, DG_CONTROL, DAT_IDENTITY, MSG_OPENDS, &source_) !=
        TWRC_SUCCESS) {
      return Why(nullptr, "The sensor's driver couldn't be opened.");
    }
    source_open_ = true;

    if (two_) {
      g_wake = window_;
      TW_CALLBACK back = {reinterpret_cast<void*>(&Called), 0, 0};
      // A refusal is fine: the message then comes the older way, below.
      call_(&app_, &source_, DG_CONTROL, DAT_CALLBACK, MSG_REGISTER_CALLBACK,
            &back);
    }

    // One exposure at a time for X-rays. A driver may refuse; extra pictures
    // are then kept too, never dropped.
    SetOne(CAP_XFERCOUNT, TWTY_INT16, all ? 0xFFFF : 1);
    TW_UINT32 online = 1;
    if (!show && GetOne(CAP_DEVICEONLINE, &online) && !online) {
      return "The sensor isn't connected. Plug it in and try again.";
    }

    ShowWindow(window_, SW_SHOW);
    SetForegroundWindow(window_);
    TW_USERINTERFACE ui = {(TW_BOOL)(show ? 1 : 0), 0, window_};
    const TW_UINT16 rc = call_(&app_, &source_, DG_CONTROL, DAT_USERINTERFACE,
                               MSG_ENABLEDS, &ui);
    if (rc == TWRC_CANCEL) {
      *cancelled = true;
      return "";
    }
    if (rc != TWRC_SUCCESS && rc != TWRC_CHECKSTATUS) {
      return Why(&source_, "The sensor's driver couldn't start.");
    }
    enabled_ = true;
    ui_ = ui;
    SayState("waiting");

    // Wakes the loop, so a cancel is seen while the driver is quiet.
    SetTimer(window_, 1, 100, nullptr);
    std::string error;
    MSG m;
    while (GetMessageW(&m, nullptr, 0, 0) > 0) {
      TW_EVENT e = {&m, MSG_NULL};
      const TW_UINT16 took = call_(&app_, &source_, DG_CONTROL, DAT_EVENT,
                                   MSG_PROCESSEVENT, &e);
      const TW_UINT16 called = g_called.exchange(MSG_NULL);
      const TW_UINT16 said =
          called != MSG_NULL ? called : e.TWMessage;
      if (said == MSG_XFERREADY) {
        SayState("receiving");
        error = Transfer(folder, all, cancelled);
        break;
      }
      if (said == MSG_CLOSEDSREQ || said == MSG_CLOSEDSOK) {
        *cancelled = true;
        break;
      }
      if (took != TWRC_DSEVENT) {
        TranslateMessage(&m);
        DispatchMessageW(&m);
      }
      // After the event above: a picture that is ready wins over a cancel,
      // the patient has already been exposed for it.
      if (g_cancel) {
        *cancelled = true;
        break;
      }
    }
    KillTimer(window_, 1);
    return error;
  }

  void Close() {
    if (enabled_) {
      call_(&app_, &source_, DG_CONTROL, DAT_USERINTERFACE, MSG_DISABLEDS,
            &ui_);
      enabled_ = false;
    }
    if (source_open_) {
      call_(&app_, nullptr, DG_CONTROL, DAT_IDENTITY, MSG_CLOSEDS, &source_);
      source_open_ = false;
    }
    if (manager_open_) {
      call_(&app_, nullptr, DG_CONTROL, DAT_PARENT, MSG_CLOSEDSM, &window_);
      manager_open_ = false;
    }
    if (window_) DestroyWindow(window_);
    window_ = nullptr;
  }

 private:
  // The driver's reason for the last failure, in plain words.
  std::string Why(TW_IDENTITY* source, const char* otherwise) {
    TW_STATUS s = {};
    if (call_(&app_, source, DG_CONTROL, DAT_STATUS, MSG_GET, &s) !=
        TWRC_SUCCESS) {
      return otherwise;
    }
    switch (s.ConditionCode) {
      case TWCC_CHECKDEVICEONLINE:
        return "The sensor isn't connected. Plug it in and try again.";
      case TWCC_MAXCONNECTIONS:
        return "Another program is using the sensor. Close it and try again.";
      case TWCC_LOWMEMORY:
        return "The sensor's driver ran out of memory.";
      case TWCC_PAPERJAM:
        return "The paper is jammed. Clear it and scan the rest.";
      case TWCC_PAPERDOUBLEFEED:
        return "Two pages went in together. Scan them again.";
      case TWCC_INTERLOCK:
        return "The scanner's cover is open. Close it and try again.";
      case TWCC_NOMEDIA:
        return "There is no paper in the scanner.";
      default:
        return std::string(otherwise) + " (TWAIN code " +
               std::to_string(s.ConditionCode) + ")";
    }
  }

  HANDLE Allocate(TW_UINT32 size) {
    return two_ ? memory_.DSM_MemAllocate(size) : GlobalAlloc(GHND, size);
  }
  void Free(HANDLE h) { two_ ? memory_.DSM_MemFree(h) : (void)GlobalFree(h); }
  void* Lock(HANDLE h) {
    return two_ ? memory_.DSM_MemLock(h) : GlobalLock(h);
  }
  void Unlock(HANDLE h) {
    two_ ? memory_.DSM_MemUnlock(h) : (void)GlobalUnlock(h);
  }

  void SetOne(TW_UINT16 cap, TW_UINT16 type, TW_UINT32 value) {
    TW_CAPABILITY c = {cap, TWON_ONEVALUE,
                       Allocate(sizeof(TW_ONEVALUE))};
    if (!c.hContainer) return;
    if (auto* v = static_cast<TW_ONEVALUE*>(Lock(c.hContainer))) {
      v->ItemType = type;
      v->Item = value;
      Unlock(c.hContainer);
      call_(&app_, &source_, DG_CONTROL, DAT_CAPABILITY, MSG_SET, &c);
    }
    Free(c.hContainer);
  }

  // The current value of a 16-bit or yes/no setting.
  bool GetOne(TW_UINT16 cap, TW_UINT32* value) {
    TW_CAPABILITY c = {cap, TWON_ONEVALUE, nullptr};
    if (call_(&app_, &source_, DG_CONTROL, DAT_CAPABILITY, MSG_GETCURRENT,
              &c) != TWRC_SUCCESS ||
        !c.hContainer) {
      return false;
    }
    bool ok = false;
    const SIZE_T size = GlobalSize(c.hContainer);
    if (const void* data = Lock(c.hContainer)) {
      if (c.ConType == TWON_ONEVALUE && size >= sizeof(TW_ONEVALUE)) {
        *value = static_cast<const TW_ONEVALUE*>(data)->Item & 0xFFFF;
        ok = true;
      } else if (c.ConType == TWON_ENUMERATION &&
                 size >= sizeof(TW_ENUMERATION)) {
        const auto* e = static_cast<const TW_ENUMERATION*>(data);
        const size_t at =
            offsetof(TW_ENUMERATION, ItemList) + size_t{e->CurrentIndex} * 2;
        if (e->CurrentIndex < e->NumItems && at + 2 <= size) {
          const BYTE* p = static_cast<const BYTE*>(data) + at;
          *value = p[0] | p[1] << 8;
          ok = true;
        }
      }
      Unlock(c.hContainer);
    }
    Free(c.hContainer);
    return ok;
  }

  std::string Transfer(const std::wstring& folder, bool all, bool* cancelled) {
    std::string error;
    TW_UINT32 flavor = 0;
    GetOne(ICAP_PIXELFLAVOR, &flavor);
    SYSTEMTIME t;
    GetLocalTime(&t);
    wchar_t stamp[64];
    wsprintfW(stamp, L"\\xray_%04d%02d%02d_%02d%02d%02d_%03d", t.wYear,
              t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond,
              t.wMilliseconds);

    for (int n = 1; n <= (all ? 500 : 50); n++) {
      TW_IMAGEINFO info = {};
      if (call_(&app_, &source_, DG_IMAGE, DAT_IMAGEINFO, MSG_GET, &info) !=
          TWRC_SUCCESS) {
        info = {};
        info.PixelType = -1;
      }
      HANDLE dib = nullptr;
      const TW_UINT16 rc = call_(&app_, &source_, DG_IMAGE,
                                 DAT_IMAGENATIVEXFER, MSG_GET, &dib);
      if (rc == TWRC_XFERDONE && dib) {
        std::wstring saved;
        std::string problem = "The sensor sent a damaged picture.";
        if (const void* bytes = Lock(dib)) {
          problem = SaveDib(static_cast<const BYTE*>(bytes), GlobalSize(dib),
                            info, flavor == TWPF_VANILLA,
                            folder + stamp + L"_" + std::to_wstring(n), &saved);
          Unlock(dib);
        }
        if (problem.empty()) {
          Say("{\"event\":\"image\",\"path\":" + Json(Utf8(saved)) + "}");
        } else {
          error = problem;
        }
      } else if (rc == TWRC_CANCEL) {
        *cancelled = true;
      } else if (rc != TWRC_XFERDONE) {
        error = Why(&source_, "The X-ray didn't come through.");
      }
      if (dib) Free(dib);

      TW_PENDINGXFERS left = {};
      const TW_UINT16 ended = call_(&app_, &source_, DG_CONTROL,
                                    DAT_PENDINGXFERS, MSG_ENDXFER, &left);
      if (ended != TWRC_SUCCESS || left.Count == 0) break;
      // 0xFFFF is "maybe more": right for a stack of pages, but for an X-ray
      // asking again would sit waiting for an exposure nobody asked for.
      if ((left.Count == 0xFFFF && !all) || rc != TWRC_XFERDONE || g_cancel) {
        call_(&app_, &source_, DG_CONTROL, DAT_PENDINGXFERS, MSG_RESET, &left);
        break;
      }
    }
    return error;
  }

  HMODULE dll_ = nullptr;
  DSMENTRYPROC call_ = nullptr;
  HWND window_ = nullptr;
  TW_IDENTITY app_ = {};
  TW_IDENTITY source_ = {};
  TW_USERINTERFACE ui_ = {};
  TW_ENTRYPOINT memory_ = {};
  bool two_ = false;  // the manager speaks TWAIN 2
  bool manager_open_ = false;
  bool source_open_ = false;
  bool enabled_ = false;
};

int Run(std::vector<std::wstring> args) {
  std::wstring manager;
  if (args.size() >= 2 && args[0] == L"--manager") {
    manager = args[1];
    args.erase(args.begin(), args.begin() + 2);
  }
  const bool capture = args.size() == 5 && args[0] == L"capture";
  if (!capture && !(args.size() == 1 && args[0] == L"list")) return 2;

  Twain twain;
  if (!twain.Open(manager)) {
    // No manager means no drivers: an empty list, not a fault.
    if (capture) SayError("Windows couldn't start its sensor service (TWAIN).");
    Say("{\"event\":\"end\"}");
    return capture ? 1 : 0;
  }
  const std::vector<TW_IDENTITY> sources = twain.Sources();
  if (!capture) {
    for (const auto& s : sources) {
      Say("{\"event\":\"source\",\"name\":" + Json(DriverText(s.ProductName)) +
          ",\"maker\":" + Json(DriverText(s.Manufacturer)) + "}");
    }
    Say("{\"event\":\"end\"}");
    return 0;
  }

  const std::string wanted = Utf8(args[1]);
  for (const auto& s : sources) {
    if (DriverText(s.ProductName) != wanted) continue;
    ListenForCancel();
    SayState("opening");
    bool cancelled = false;
    const std::string error =
        twain.Capture(s, args[2], args[3] == L"show", args[4] == L"all",
                      &cancelled);
    // Said before closing: some drivers hang or crash while they close.
    if (!error.empty()) {
      SayError(error);
    } else if (cancelled) {
      Say("{\"event\":\"cancelled\"}");
    }
    Say("{\"event\":\"end\"}");
    twain.Close();
    return error.empty() ? 0 : 1;
  }
  SayError("This sensor's driver is no longer on this PC.");
  Say("{\"event\":\"end\"}");
  return 1;
}

}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  // A crashing driver ends this program quietly; CruDoc says what happened.
  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  const int code = Run(std::vector<std::wstring>(__wargv + 1, __wargv + __argc));
  // Skips unloading the drivers' DLLs, where the last of them crash.
  TerminateProcess(GetCurrentProcess(), code);
  return code;
}
