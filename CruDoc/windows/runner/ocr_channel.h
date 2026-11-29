#ifndef RUNNER_OCR_CHANNEL_H_
#define RUNNER_OCR_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

// The "crudoc/windows_ocr" method channel: reads a page picture with the
// reader built into Windows (Windows.Media.Ocr). Nothing leaves the computer.
//
// Create, use and destroy it on the platform (window) thread. Pages are read
// one at a time on a worker thread; each answer comes back to the platform
// thread as a window message, which the window passes to HandleMessage.
// Destroy it before the Flutter engine: the destructor waits for a page being
// read and answers everything still open.
class OcrChannel {
 public:
  OcrChannel(flutter::BinaryMessenger* messenger, HWND window);
  ~OcrChannel();

  OcrChannel(const OcrChannel&) = delete;
  OcrChannel& operator=(const OcrChannel&) = delete;

  // Sends waiting answers when |message| is the worker's; true if it was.
  bool HandleMessage(UINT message) noexcept;

 private:
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  // A page waiting to be read.
  struct Job {
    std::wstring path;
    std::unique_ptr<Result> result;
  };

  // What reading a page gave: |value|, or an error when |error_code| is set.
  struct Outcome {
    flutter::EncodableValue value;
    std::string error_code;
    std::string error_message;
  };

  // A read page waiting to be answered.
  struct Done {
    Outcome outcome;
    std::unique_ptr<Result> result;
  };

  static Outcome Recognize(const std::wstring& path) noexcept;

  void OnMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<Result> result);
  void Work();
  void SendReplies();

  const HWND window_;
  const UINT reply_message_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // Guards jobs_, done_ and closing_.
  std::mutex mutex_;
  std::condition_variable wake_;
  std::deque<Job> jobs_;
  std::deque<Done> done_;
  bool closing_ = false;

  // Started by the first page.
  std::thread worker_;
};

#endif  // RUNNER_OCR_CHANNEL_H_
