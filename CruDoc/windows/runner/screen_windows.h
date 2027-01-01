#ifndef RUNNER_SCREEN_WINDOWS_H_
#define RUNNER_SCREEN_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <map>
#include <memory>
#include <string>

class ScreenWindow;

// Extra CruDoc windows for the doctor's other monitors. They belong to the
// same running app as the main window (one engine, one sign-in, one
// database): each is only another view the Dart side draws into
// (lib/core/screens/). Dart asks for one with "open" and gets its view id.
class ScreenWindows {
 public:
  ScreenWindows(flutter::BinaryMessenger* messenger, HWND main);
  ~ScreenWindows();

  // Must run before the engine goes: the windows draw with it.
  void CloseAll();

 private:
  friend class ScreenWindow;

  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);
  // The person pressed X: Dart lets the page save first, then asks for
  // "close".
  void Closing(int64_t view);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND main_;
  std::map<int64_t, std::unique_ptr<ScreenWindow>> windows_;
};

#endif  // RUNNER_SCREEN_WINDOWS_H_
