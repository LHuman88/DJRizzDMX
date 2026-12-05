#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "now_playing.h"
#include "utils.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

std::wstring Utf16FromUtf8(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                              nullptr, 0);
  std::wstring out(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n);
  return out;
}

const EncodableValue* Arg(const EncodableValue* args, const char* key) {
  const auto* map = std::get_if<EncodableMap>(args);
  if (map == nullptr) return nullptr;
  auto it = map->find(EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterMusicChannels();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterMusicChannels() {
  auto* messenger = flutter_controller_->engine()->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();

  audio_channel_ =
      std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "djrizz/audio", &codec);
  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const std::string& method = call.method_name();
        if (method == "devices") {
          EncodableList list;
          for (const auto& d : AudioCapture::ListDevices()) {
            list.push_back(EncodableValue(EncodableMap{
                {EncodableValue("id"),
                 EncodableValue(Utf8FromUtf16(d.id.c_str()))},
                {EncodableValue("name"),
                 EncodableValue(Utf8FromUtf16(d.name.c_str()))},
                {EncodableValue("kind"),
                 EncodableValue(d.loopback ? "loopback" : "input")},
                {EncodableValue("isDefault"), EncodableValue(d.is_default)},
            }));
          }
          result->Success(EncodableValue(list));
        } else if (method == "start") {
          std::string id;
          bool loopback = false;
          if (const auto* v = Arg(call.arguments(), "id")) {
            if (const auto* s = std::get_if<std::string>(v)) id = *s;
          }
          if (const auto* v = Arg(call.arguments(), "kind")) {
            if (const auto* s = std::get_if<std::string>(v)) {
              loopback = *s == "loopback";
            }
          }
          std::string error;
          if (audio_.Start(Utf16FromUtf8(id), loopback, &error)) {
            result->Success(EncodableValue(EncodableMap{
                {EncodableValue("sampleRate"),
                 EncodableValue(audio_.sample_rate())},
            }));
          } else {
            result->Error("audio", error);
          }
        } else if (method == "read") {
          // An empty float list is left out: Flutter's Dart decoder aligns
          // to 4 bytes even for an empty list, which runs past the end of
          // the message when the list comes last ("Value not in range").
          std::vector<float> samples = audio_.Read();
          EncodableMap out{
              {EncodableValue("sampleRate"),
               EncodableValue(audio_.sample_rate())},
              {EncodableValue("running"), EncodableValue(audio_.running())},
          };
          if (!samples.empty()) {
            out[EncodableValue("samples")] = EncodableValue(std::move(samples));
          }
          std::string error = audio_.TakeError();
          if (!error.empty()) {
            out[EncodableValue("error")] = EncodableValue(error);
          }
          result->Success(EncodableValue(out));
        } else if (method == "stop") {
          audio_.Stop();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  now_playing_channel_ =
      std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "djrizz/now_playing", &codec);
  now_playing_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() != "get") {
          result->NotImplemented();
          return;
        }
        NowPlayingInfo info = QueryNowPlaying();
        if (!info.found) {
          result->Success();
          return;
        }
        result->Success(EncodableValue(EncodableMap{
            {EncodableValue("title"), EncodableValue(info.title)},
            {EncodableValue("artist"), EncodableValue(info.artist)},
            {EncodableValue("album"), EncodableValue(info.album)},
            {EncodableValue("app"), EncodableValue(info.app)},
            {EncodableValue("playing"), EncodableValue(info.playing)},
            {EncodableValue("positionMs"), EncodableValue(info.position_ms)},
            {EncodableValue("durationMs"), EncodableValue(info.duration_ms)},
        }));
      });
}

void FlutterWindow::OnDestroy() {
  audio_channel_ = nullptr;
  now_playing_channel_ = nullptr;
  audio_.Stop();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
