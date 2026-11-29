#include "ocr_channel.h"

#include <flutter/standard_method_codec.h>

// The WinRT headers are the Windows SDK's own; their warnings are not ours.
#pragma warning(push, 0)
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#pragma warning(pop)

#include <algorithm>
#include <cstdint>
#include <fstream>
#include <iterator>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Globalization::Language;
using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
using winrt::Windows::Graphics::Imaging::BitmapDecoder;
using winrt::Windows::Graphics::Imaging::BitmapInterpolationMode;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Graphics::Imaging::BitmapTransform;
using winrt::Windows::Graphics::Imaging::ColorManagementMode;
using winrt::Windows::Graphics::Imaging::ExifOrientationMode;
using winrt::Windows::Graphics::Imaging::SoftwareBitmap;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Media::Ocr::OcrResult;
using winrt::Windows::Storage::Streams::DataWriter;
using winrt::Windows::Storage::Streams::InMemoryRandomAccessStream;

// A message number no plugin can also be using.
UINT ReplyMessage() {
  const UINT message = ::RegisterWindowMessageW(L"CruDoc.WindowsOcrReply");
  return message != 0 ? message : WM_APP + 0x2C4;
}

bool WritesIn(const OcrEngine& engine, const wchar_t* script) {
  return engine.RecognizerLanguage().Script() == script;
}

// The reader for |tag|, or null when Windows has none installed.
OcrEngine EngineFor(const Language& language) {
  if (!OcrEngine::IsLanguageSupported(language)) {
    return nullptr;
  }
  return OcrEngine::TryCreateFromLanguage(language);
}

// The person's own language when it is written in Latin letters, else US
// English, else any other Latin reader, else whatever their profile gives.
OcrEngine MainEngine() {
  const OcrEngine own = OcrEngine::TryCreateFromUserProfileLanguages();
  if (own && WritesIn(own, L"Latn")) {
    return own;
  }
  const OcrEngine english = EngineFor(Language(L"en-US"));
  if (english) {
    return english;
  }
  for (const Language& language : OcrEngine::AvailableRecognizerLanguages()) {
    if (language.Script() == L"Latn") {
      const OcrEngine engine = OcrEngine::TryCreateFromLanguage(language);
      if (engine) {
        return engine;
      }
    }
  }
  return own;
}

std::vector<uint8_t> ReadBytes(const std::wstring& path) {
  std::ifstream file(path.c_str(), std::ios::binary);
  if (!file) {
    return {};
  }
  return std::vector<uint8_t>(std::istreambuf_iterator<char>(file),
                              std::istreambuf_iterator<char>());
}

// Decodes |bytes| from memory, so the file is never held open, no larger than
// the reader takes.
SoftwareBitmap Decode(const std::vector<uint8_t>& bytes) {
  const InMemoryRandomAccessStream stream;
  const DataWriter writer(stream);
  writer.WriteBytes(bytes);
  writer.StoreAsync().get();
  writer.DetachStream();
  stream.Seek(0);

  const BitmapDecoder decoder = BitmapDecoder::CreateAsync(stream).get();
  const uint32_t limit = OcrEngine::MaxImageDimension();
  const uint32_t width = decoder.PixelWidth();
  const uint32_t height = decoder.PixelHeight();
  const uint32_t longest = std::max(width, height);
  const BitmapTransform transform;
  if (longest > limit) {
    const double scale = static_cast<double>(limit) / longest;
    transform.ScaledWidth(static_cast<uint32_t>(width * scale));
    transform.ScaledHeight(static_cast<uint32_t>(height * scale));
    transform.InterpolationMode(BitmapInterpolationMode::Fant);
  }
  return decoder
      .GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                              BitmapAlphaMode::Premultiplied, transform,
                              ExifOrientationMode::RespectExifOrientation,
                              ColorManagementMode::DoNotColorManage)
      .get();
}

// Each line's text with the rectangle around its words, in pixels.
EncodableList Lines(const OcrResult& result) {
  EncodableList lines;
  for (const auto& line : result.Lines()) {
    bool empty = true;
    float left = 0;
    float top = 0;
    float right = 0;
    float bottom = 0;
    for (const auto& word : line.Words()) {
      const auto box = word.BoundingRect();
      left = empty ? box.X : std::min(left, box.X);
      top = empty ? box.Y : std::min(top, box.Y);
      right = empty ? box.X + box.Width : std::max(right, box.X + box.Width);
      bottom =
          empty ? box.Y + box.Height : std::max(bottom, box.Y + box.Height);
      empty = false;
    }
    if (empty) {
      continue;
    }
    lines.push_back(EncodableValue(EncodableMap{
        {EncodableValue("text"),
         EncodableValue(winrt::to_string(line.Text()))},
        {EncodableValue("left"), EncodableValue(static_cast<double>(left))},
        {EncodableValue("top"), EncodableValue(static_cast<double>(top))},
        {EncodableValue("width"),
         EncodableValue(static_cast<double>(right - left))},
        {EncodableValue("height"),
         EncodableValue(static_cast<double>(bottom - top))},
    }));
  }
  return lines;
}

// The skew of the text, degrees clockwise; null when Windows cannot tell.
EncodableValue Angle(const OcrResult& result) {
  const auto angle = result.TextAngle();
  return angle ? EncodableValue(angle.Value()) : EncodableValue();
}

// Adds a Hindi reading to |reply| where Windows has a Hindi reader that is
// not already the main one. Its failure never loses the main reading.
void AddHindi(const SoftwareBitmap& picture, const OcrEngine& main,
              EncodableMap& reply) {
  try {
    if (WritesIn(main, L"Deva")) {
      return;
    }
    const OcrEngine hindi = EngineFor(Language(L"hi-IN"));
    if (!hindi) {
      return;
    }
    const OcrResult result = hindi.RecognizeAsync(picture).get();
    reply[EncodableValue("hindiAngle")] = Angle(result);
    reply[EncodableValue("hindiLines")] = EncodableValue(Lines(result));
  } catch (const winrt::hresult_error&) {
  }
}

}  // namespace

// Runs on the worker thread.
OcrChannel::Outcome OcrChannel::Recognize(const std::wstring& path) noexcept {
  try {
    const OcrEngine engine = MainEngine();
    if (!engine) {
      return {EncodableValue(), "no_language",
              "Windows has no text recognition language installed."};
    }
    const std::vector<uint8_t> bytes = ReadBytes(path);
    if (bytes.empty()) {
      return {EncodableValue(), "read_failed",
              "The picture could not be opened."};
    }
    const SoftwareBitmap picture = Decode(bytes);
    const OcrResult result = engine.RecognizeAsync(picture).get();
    EncodableMap reply{
        {EncodableValue("width"), EncodableValue(picture.PixelWidth())},
        {EncodableValue("height"), EncodableValue(picture.PixelHeight())},
        {EncodableValue("angle"), Angle(result)},
        {EncodableValue("language"),
         EncodableValue(winrt::to_string(
             engine.RecognizerLanguage().LanguageTag()))},
        {EncodableValue("lines"), EncodableValue(Lines(result))},
    };
    AddHindi(picture, engine, reply);
    picture.Close();
    return {EncodableValue(std::move(reply)), "", ""};
  } catch (const winrt::hresult_error& error) {
    return {EncodableValue(), "read_failed",
            winrt::to_string(error.message())};
  } catch (...) {
    // Out of memory and the like: nothing may escape the worker thread.
    return {EncodableValue(), "read_failed", "The page could not be read."};
  }
}

OcrChannel::OcrChannel(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      reply_message_(ReplyMessage()),
      channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "crudoc/windows_ocr",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    OnMethodCall(call, std::move(result));
  });
}

OcrChannel::~OcrChannel() {
  channel_->SetMethodCallHandler(nullptr);
  std::deque<Job> waiting;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    closing_ = true;
    waiting.swap(jobs_);
  }
  wake_.notify_all();
  // The worker never waits on this thread, so this ends once the page in
  // hand is read.
  if (worker_.joinable()) {
    worker_.join();
  }
  SendReplies();
  for (Job& job : waiting) {
    job.result->Error("closed", "CruDoc is closing.");
  }
}

bool OcrChannel::HandleMessage(UINT message) noexcept {
  if (message != reply_message_) {
    return false;
  }
  SendReplies();
  return true;
}

void OcrChannel::OnMethodCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<Result> result) {
  if (call.method_name() != "recognize") {
    result->NotImplemented();
    return;
  }
  const std::string* path = nullptr;
  if (const auto* arguments = std::get_if<EncodableMap>(call.arguments())) {
    const auto entry = arguments->find(EncodableValue("path"));
    if (entry != arguments->end()) {
      path = std::get_if<std::string>(&entry->second);
    }
  }
  if (path == nullptr || path->empty()) {
    result->Error("bad_arguments", "A picture path is needed.");
    return;
  }
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    jobs_.push_back(
        Job{std::wstring(winrt::to_hstring(*path)), std::move(result)});
  }
  if (!worker_.joinable()) {
    worker_ = std::thread([this] { Work(); });
  }
  wake_.notify_one();
}

void OcrChannel::Work() {
  // An apartment of its own: this thread may block on WinRT work, which the
  // window's thread must never do.
  bool apartment = false;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    apartment = true;
  } catch (const winrt::hresult_error&) {
    // Every read then fails and says so.
  }
  for (;;) {
    Job job;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait(lock, [this] { return closing_ || !jobs_.empty(); });
      if (closing_) {
        break;
      }
      job = std::move(jobs_.front());
      jobs_.pop_front();
    }
    Outcome outcome = Recognize(job.path);
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      done_.push_back(Done{std::move(outcome), std::move(job.result)});
    }
    // If the window is going, the destructor sends the answer instead.
    ::PostMessage(window_, reply_message_, 0, 0);
  }
  if (apartment) {
    winrt::clear_factory_cache();
    winrt::uninit_apartment();
  }
}

void OcrChannel::SendReplies() {
  std::deque<Done> ready;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    ready.swap(done_);
  }
  for (Done& done : ready) {
    if (done.outcome.error_code.empty()) {
      done.result->Success(done.outcome.value);
    } else {
      done.result->Error(done.outcome.error_code, done.outcome.error_message);
    }
  }
}
