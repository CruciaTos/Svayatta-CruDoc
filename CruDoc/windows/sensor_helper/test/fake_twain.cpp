// A stand-in TWAIN manager with one pretend sensor, to test main.cpp without
// hardware. FAKE_SENSOR picks how it behaves:
//   gray16 (12-bit in 16), white16 (the same, low is white), gray8, two,
//   more ("maybe more" pictures), offline, closed (its window was closed),
//   wait (never exposed), broken, crash, hang,
//   pages (three, "maybe more" after each), jam (the second page sticks),
//   line (black and white), colour,
//   two2, wait2, closed2: a TWAIN 2 manager, which calls back from its own
//   thread and lends its own memory.
// It checks the order of the calls, as real drivers do, and refuses any
// that come out of turn.
#include <windows.h>

#include <cstring>
#include <string>

#include "../twain.h"

#ifndef _WIN64
// Under its plain name, as the real managers export it.
#pragma comment(linker, "/EXPORT:DSM_Entry=_DSM_Entry@24")
#endif

static int g_state = 2;  // the TWAIN session states, 2 to 7
static int g_sent = 0;
static DWORD g_enabled = 0;
static TW_UINT16 g_why = 0;
static TW_UINT16 g_count = 0;  // CAP_XFERCOUNT as the program set it
static DSMENTRYPROC g_back = nullptr;
static volatile LONG g_lent = 0;  // pieces of memory not yet given back

static bool Is(const char* mode) {
  char value[32] = "";
  GetEnvironmentVariableA("FAKE_SENSOR", value, sizeof value);
  return !std::strcmp(value, mode);
}

static TW_UINT16 Fail(TW_UINT16 why) {
  g_why = why;
  return TWRC_FAILURE;
}

static bool Two() { return Is("two2") || Is("wait2") || Is("closed2"); }

// Counts what is lent and handed back, so memory freed any other way shows.
static HANDLE PASCAL Lend(TW_UINT32 size) {
  InterlockedIncrement(&g_lent);
  return GlobalAlloc(GHND, size);
}
static void PASCAL GiveBack(HANDLE h) {
  InterlockedDecrement(&g_lent);
  GlobalFree(h);
}
static void* PASCAL LockIt(HANDLE h) { return GlobalLock(h); }
static void PASCAL UnlockIt(HANDLE h) { GlobalUnlock(h); }
static HANDLE New(SIZE_T size) {
  return Two() ? Lend((TW_UINT32)size) : GlobalAlloc(GHND, size);
}

static DWORD WINAPI CallBack(void*) {
  Sleep(300);
  if (Is("two2")) g_state = 6;
  if (!Is("wait2")) {
    g_back(nullptr, nullptr, DG_CONTROL, 0,
           Is("two2") ? MSG_XFERREADY : MSG_CLOSEDSREQ, nullptr);
  }
  return 0;
}

// Page 1 of a form: 9 across in black and white, or 3 in colour.
static HANDLE Page() {
  const bool line = Is("line");
  const int w = line ? 9 : 3, h = 2, bits = line ? 1 : 24;
  const int stride = (w * bits + 31) / 32 * 4, colours = line ? 2 : 0;
  HANDLE mem = New(sizeof(BITMAPINFOHEADER) + colours * 4 + stride * h);
  BYTE* p = static_cast<BYTE*>(GlobalLock(mem));
  auto* head = reinterpret_cast<BITMAPINFOHEADER*>(p);
  head->biSize = sizeof *head;
  head->biWidth = w;
  head->biHeight = h;
  head->biPlanes = 1;
  head->biBitCount = (WORD)bits;
  BYTE* at = p + sizeof *head;
  if (line) {
    at[4] = at[5] = at[6] = 255;  // 0 black, 1 white
    at += 8;
    at[stride] = 0x80;  // top left white
    at[1] = 0x80;       // bottom right white
  } else {
    at[stride + 2] = 200;  // top left: red
    at[stride + 2 * 3] = 90;  // top right: blue
  }
  GlobalUnlock(mem);
  return mem;
}

static HANDLE Picture() {
  if (Is("line") || Is("colour")) return Page();
  const bool deep = Is("gray16") || Is("white16");
  const int w = 5, h = 3, bits = deep ? 16 : 8;  // 5 wide: rows are padded
  const int stride = (w * bits + 31) / 32 * 4;
  const int colours = deep ? 0 : 256;
  const SIZE_T size = sizeof(BITMAPINFOHEADER) + colours * 4 + stride * h;
  HANDLE mem = New(Is("broken") ? size - stride * 2 : size);
  BYTE* p = static_cast<BYTE*>(GlobalLock(mem));
  auto* head = reinterpret_cast<BITMAPINFOHEADER*>(p);
  head->biSize = sizeof *head;
  head->biWidth = w;
  head->biHeight = h;
  head->biPlanes = 1;
  head->biBitCount = (WORD)bits;
  if (!Is("broken")) {
    BYTE* at = p + sizeof *head;
    for (int i = 0; i < colours; i++, at += 4) at[0] = at[1] = at[2] = (BYTE)i;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        // Row y from the top, stored bottom first.
        BYTE* px = at + (h - 1 - y) * stride + x * bits / 8;
        if (deep) {
          const WORD v = (WORD)(y * 1000 + x * 100);
          px[0] = (BYTE)v;
          px[1] = (BYTE)(v >> 8);
        } else {
          px[0] = (BYTE)(y * 50 + x * 10 + g_sent);
        }
      }
    }
  }
  GlobalUnlock(mem);
  return mem;
}

extern "C" __declspec(dllexport) TW_UINT16 FAR PASCAL
DSM_Entry(TW_IDENTITY* app, TW_IDENTITY* source, TW_UINT32 dg, TW_UINT16 dat,
          TW_UINT16 msg, void* data) {
  if (!app) return Fail(1);
  if (dat == DAT_STATUS) {
    static_cast<TW_STATUS*>(data)->ConditionCode = g_why;
    return TWRC_SUCCESS;
  }
  if (dat == DAT_PARENT) {
    if (msg == MSG_OPENDSM && g_state == 2) {
      // A program must say it speaks TWAIN 2 before the manager does.
      if (Two()) {
        if (!(app->SupportedGroups & DF_APP2)) return Fail(9);
        app->SupportedGroups |= DF_DSM2;
      }
      return g_state = 3, TWRC_SUCCESS;
    }
    if (msg == MSG_CLOSEDSM && g_state == 3) {
      if (g_lent) MessageBeep(0), ExitProcess(77);
      return g_state = 2, TWRC_SUCCESS;
    }
    return Fail(11);
  }
  if (dat == DAT_ENTRYPOINT) {
    auto* e = static_cast<TW_ENTRYPOINT*>(data);
    if (!Two() || g_state != 3 || e->Size != sizeof *e) return Fail(9);
    *e = {sizeof *e, DSM_Entry, Lend, GiveBack, LockIt, UnlockIt};
    return TWRC_SUCCESS;
  }
  if (dat == DAT_IDENTITY) {
    auto* id = static_cast<TW_IDENTITY*>(data);
    if (msg == MSG_GETFIRST || msg == MSG_GETNEXT) {
      if (g_state < 3) return Fail(11);
      if (msg == MSG_GETNEXT && id->Id == 0 && g_sent == -1) {
        g_sent = 0;
        return TWRC_ENDOFLIST;
      }
      id->Id = 7;
      std::strcpy(id->Manufacturer, "Test \"maker\"");
      // Not closed with a zero, as some drivers do.
      std::memset(id->ProductName, 'x', sizeof id->ProductName);
      std::memcpy(id->ProductName, "Pr\xFC" "f Sensor ", 12);
      g_sent = -1;
      return TWRC_SUCCESS;
    }
    if (msg == MSG_OPENDS && g_state == 3) {
      if (Is("offline")) return Fail(TWCC_CHECKDEVICEONLINE);
      g_sent = 0;
      return g_state = 4, TWRC_SUCCESS;
    }
    if (msg == MSG_CLOSEDS && g_state == 4) return g_state = 3, TWRC_SUCCESS;
    return Fail(11);
  }
  if (!source || source->Id != 7) return Fail(1);
  if (dat == DAT_CAPABILITY) {
    auto* c = static_cast<TW_CAPABILITY*>(data);
    if (c->Cap == CAP_XFERCOUNT && msg == MSG_SET) {
      g_count = (TW_UINT16) static_cast<TW_ONEVALUE*>(GlobalLock(c->hContainer))
                    ->Item;
      GlobalUnlock(c->hContainer);
      return TWRC_SUCCESS;
    }
    if (c->Cap == ICAP_PIXELFLAVOR && msg == MSG_GETCURRENT) {
      c->ConType = TWON_ONEVALUE;
      c->hContainer = New(sizeof(TW_ONEVALUE));
      auto* v = static_cast<TW_ONEVALUE*>(GlobalLock(c->hContainer));
      v->ItemType = TWTY_UINT16;
      v->Item = Is("white16") ? 1 : 0;
      GlobalUnlock(c->hContainer);
      return TWRC_SUCCESS;
    }
    return Fail(6);
  }
  if (dat == DAT_CALLBACK && msg == MSG_REGISTER_CALLBACK && Two() &&
      g_state == 4) {
    g_back = reinterpret_cast<DSMENTRYPROC>(
        static_cast<TW_CALLBACK*>(data)->CallBackProc);
    return TWRC_SUCCESS;
  }
  if (dat == DAT_USERINTERFACE) {
    if (msg == MSG_ENABLEDS && g_state == 4) {
      g_enabled = GetTickCount();
      if (g_back) CloseHandle(CreateThread(nullptr, 0, CallBack, nullptr, 0, nullptr));
      return g_state = 5, TWRC_SUCCESS;
    }
    if (msg == MSG_DISABLEDS && g_state == 5) return g_state = 4, TWRC_SUCCESS;
    return Fail(11);
  }
  if (dat == DAT_EVENT && (g_state == 5 || (Two() && g_state == 6))) {
    auto* e = static_cast<TW_EVENT*>(data);
    e->TWMessage = MSG_NULL;
    if (Two()) return TWRC_NOTDSEVENT;
    if (GetTickCount() - g_enabled < 300 || Is("wait")) return TWRC_NOTDSEVENT;
    if (Is("crash")) *static_cast<volatile int*>(nullptr) = 1;
    if (Is("hang")) Sleep(INFINITE);
    if (Is("closed")) return e->TWMessage = MSG_CLOSEDSREQ, TWRC_DSEVENT;
    g_state = 6;
    return e->TWMessage = MSG_XFERREADY, TWRC_DSEVENT;
  }
  if (dg == DG_IMAGE && dat == DAT_IMAGEINFO && g_state == 6) {
    auto* i = static_cast<TW_IMAGEINFO*>(data);
    i->PixelType = TWPT_GRAY;
    i->BitsPerSample[0] = Is("gray16") || Is("white16") ? 12 : 8;
    return TWRC_SUCCESS;
  }
  if (dg == DG_IMAGE && dat == DAT_IMAGENATIVEXFER && g_state == 6) {
    if (Is("jam") && g_sent == 1) return Fail(TWCC_PAPERJAM);
    *static_cast<HANDLE*>(data) = Picture();
    g_sent++;
    return g_state = 7, TWRC_XFERDONE;
  }
  if (dat == DAT_PENDINGXFERS && (g_state == 6 || g_state == 7)) {
    auto* p = static_cast<TW_PENDINGXFERS*>(data);
    p->Count = msg == MSG_RESET ? 0
               : Is("more")     ? 0xFFFF
               : (Is("pages") || Is("jam")) && g_count == 0xFFFF && g_sent < 3
                   ? 0xFFFF
               : (Is("two") || Is("two2")) && g_sent < 2 ? 1
                                                         : 0;
    g_state = p->Count ? 6 : 5;
    return TWRC_SUCCESS;
  }
  return Fail(11);
}
