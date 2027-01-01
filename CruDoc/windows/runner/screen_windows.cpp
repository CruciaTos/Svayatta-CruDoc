#include "screen_windows.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <vector>

#include "resource.h"
#include "utils.h"
#include "win32_window.h"

namespace {

// The engine can already draw one app into several windows, but its public
// header doesn't list these two yet. They are the same in Flutter 3.41.4 and
// 3.47.8 (flutter_windows_internal.h). Looked up by name, so a Flutter
// without them gives a CruDoc without extra windows, not one that won't start.
struct ViewSize {
  int width;
  int height;
};
using EngineForId = FlutterDesktopEngineRef (*)(int64_t);
using CreateView = FlutterDesktopViewControllerRef (*)(FlutterDesktopEngineRef,
                                                       const ViewSize*);

template <typename F>
F Find(const char* name) {
  return reinterpret_cast<F>(reinterpret_cast<void*>(
      GetProcAddress(GetModuleHandleW(L"flutter_windows.dll"), name)));
}

const EngineForId engine_for_id = Find<EngineForId>("FlutterDesktopEngineForId");
const CreateView create_view =
    Find<CreateView>("FlutterDesktopEngineCreateViewController");

// To a window: go now, outside whatever the engine was doing when asked.
constexpr UINT kDrop = WM_APP + 1;

std::wstring Wide(const std::string& s) {
  const int n =
      MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
  return w;
}

std::vector<HMONITOR> Monitors() {
  std::vector<HMONITOR> all;
  EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR m, HDC, LPRECT, LPARAM out) -> BOOL {
        reinterpret_cast<std::vector<HMONITOR>*>(out)->push_back(m);
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&all));
  return all;
}

}  // namespace

class ScreenWindow : public Win32Window {
 public:
  ScreenWindow(ScreenWindows* owner, FlutterDesktopEngineRef engine)
      : owner_(owner), engine_(engine) {}
  ~ScreenWindow() override { Destroy(); }

  int64_t view() const { return view_; }

 protected:
  bool OnCreate() override {
    if (!Win32Window::OnCreate()) return false;
    const RECT frame = GetClientArea();
    const ViewSize size = {(int)(frame.right - frame.left),
                           (int)(frame.bottom - frame.top)};
    controller_ = create_view(engine_, &size);
    if (!controller_) return false;
    view_ = FlutterDesktopViewControllerGetViewId(controller_);
    SetChildContent(FlutterDesktopViewGetHWND(
        FlutterDesktopViewControllerGetView(controller_)));
    return true;
  }

  void OnDestroy() override {
    if (controller_) {
      // Let go of the drawing first: going down with this window, it would
      // be gone while the engine may still be painting it.
      const HWND drawing = FlutterDesktopViewGetHWND(
          FlutterDesktopViewControllerGetView(controller_));
      ShowWindow(drawing, SW_HIDE);
      SetParent(drawing, nullptr);
      const auto controller = controller_;
      controller_ = nullptr;
      FlutterDesktopViewControllerDestroy(controller);
    }
    Win32Window::OnDestroy();
  }

  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override {
    if (message == WM_CLOSE) {
      owner_->Closing(view_);
      return 0;
    }
    if (message == kDrop) {
      owner_->windows_.erase(view_);  // Deletes this.
      return 0;
    }
    LRESULT result = 0;
    if (controller_ && FlutterDesktopViewControllerHandleTopLevelWindowProc(
                           controller_, window, message, wparam, lparam,
                           &result)) {
      return result;
    }
    return Win32Window::MessageHandler(window, message, wparam, lparam);
  }

 private:
  ScreenWindows* owner_;
  FlutterDesktopEngineRef engine_;
  FlutterDesktopViewControllerRef controller_ = nullptr;
  int64_t view_ = -1;
};

ScreenWindows::ScreenWindows(flutter::BinaryMessenger* messenger, HWND main)
    : main_(main) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "crudoc/screens",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}

ScreenWindows::~ScreenWindows() { CloseAll(); }

void ScreenWindows::CloseAll() { windows_.clear(); }

void ScreenWindows::Closing(int64_t view) {
  channel_->InvokeMethod("closing",
                         std::make_unique<flutter::EncodableValue>(view));
}

void ScreenWindows::Handle(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  const auto get = [&](const char* name) -> const flutter::EncodableValue* {
    if (!args) return nullptr;
    const auto it = args->find(flutter::EncodableValue(name));
    return it == args->end() ? nullptr : &it->second;
  };
  const auto number = [&](const char* name) -> int64_t {
    const auto* v = get(name);
    return v && !v->IsNull() ? v->LongValue() : -1;
  };

  if (call.method_name() == "supported") {
    result->Success(
        flutter::EncodableValue(engine_for_id != nullptr && create_view != nullptr));
    return;
  }

  const auto* title_value = get("title");
  const auto* title =
      title_value ? std::get_if<std::string>(title_value) : nullptr;

  if (call.method_name() == "open") {
    FlutterDesktopEngineRef engine =
        engine_for_id && create_view ? engine_for_id(number("engine")) : nullptr;
    if (!engine || !title) {
      result->Error("unsupported");
      return;
    }
    // Where this kind of page was last time; else the first monitor CruDoc
    // isn't on yet, filled; else an ordinary window a little down and right
    // of the last one.
    std::vector<HMONITOR> taken = {
        MonitorFromWindow(main_, MONITOR_DEFAULTTONEAREST)};
    for (const auto& w : windows_) {
      taken.push_back(
          MonitorFromWindow(w.second->GetHandle(), MONITOR_DEFAULTTONEAREST));
    }
    HMONITOR target = nullptr;
    for (const HMONITOR m : Monitors()) {
      bool used = false;
      for (const HMONITOR t : taken) used = used || t == m;
      if (!used) {
        target = m;
        break;
      }
    }
    WINDOWPLACEMENT place = {sizeof place};
    bool remembered = false;
    const auto* last_value = get("place");
    const auto* last =
        last_value ? std::get_if<std::vector<int32_t>>(last_value) : nullptr;
    if (last && last->size() == 5) {
      place.rcNormalPosition = {(*last)[0], (*last)[1], (*last)[2], (*last)[3]};
      place.showCmd = (*last)[4] ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
      const HMONITOR there =
          MonitorFromRect(&place.rcNormalPosition, MONITOR_DEFAULTTONULL);
      bool used = false;
      for (const HMONITOR t : taken) used = used || t == there;
      // Sharing a monitor is fine when none is free, exactly covering
      // another window is not.
      remembered = there && (!used || !target);
      for (const auto& w : windows_) {
        WINDOWPLACEMENT other = {sizeof other};
        GetWindowPlacement(w.second->GetHandle(), &other);
        if (EqualRect(&other.rcNormalPosition, &place.rcNormalPosition)) {
          remembered = false;
        }
      }
    }
    const bool fill = target != nullptr;
    if (!target) target = taken.front();
    MONITORINFO info = {sizeof info};
    GetMonitorInfoW(target, &info);

    auto window = std::make_unique<ScreenWindow>(this, engine);
    if (!window->Create(Wide(*title), {10, 10}, {1100, 780})) {
      result->Error("failed");
      return;
    }
    const HWND handle = window->GetHandle();
    const RECT& work = info.rcWork;
    const int width = work.right - work.left, height = work.bottom - work.top;
    const int step = 40 * (int)(windows_.size() + 1);
    if (remembered) {
      SetWindowPlacement(handle, &place);
    } else {
      SetWindowPos(handle, nullptr, work.left + width / 10 + step,
                   work.top + height / 12 + step, width * 7 / 10,
                   height * 7 / 10, SWP_NOZORDER | SWP_NOACTIVATE);
      ShowWindow(handle, fill ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
    }
    const int64_t view = window->view();
    windows_[view] = std::move(window);
    result->Success(flutter::EncodableValue(view));
    return;
  }

  if (call.method_name() == "main") {
    // Only when asked from one of ours: never over another program.
    const HWND front = GetForegroundWindow();
    for (const auto& w : windows_) {
      if (w.second->GetHandle() != front) continue;
      if (IsIconic(main_)) ShowWindow(main_, SW_RESTORE);
      SetForegroundWindow(main_);
      break;
    }
    result->Success();
    return;
  }

  const auto it = windows_.find(number("view"));
  if (it == windows_.end()) {
    result->Success();
    return;
  }
  const HWND handle = it->second->GetHandle();
  if (call.method_name() == "close") {
    WINDOWPLACEMENT place = {sizeof place};
    GetWindowPlacement(handle, &place);
    const RECT& r = place.rcNormalPosition;
    const int filled = place.showCmd == SW_SHOWMAXIMIZED;
    PostMessageW(handle, kDrop, 0, 0);
    result->Success(flutter::EncodableValue(
        std::vector<int32_t>{r.left, r.top, r.right, r.bottom, filled}));
    return;
  } else if (call.method_name() == "front") {
    if (IsIconic(handle)) ShowWindow(handle, SW_RESTORE);
    SetForegroundWindow(handle);
  } else if (call.method_name() == "title" && title) {
    SetWindowTextW(handle, Wide(*title).c_str());
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}
