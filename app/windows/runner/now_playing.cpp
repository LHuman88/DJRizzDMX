// Built as its own library with C++ exceptions on, because C++/WinRT
// reports errors by throwing (the runner itself builds with
// _HAS_EXCEPTIONS=0).
#include "now_playing.h"

#include <chrono>
#include <thread>

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>

using winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSession;
using winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSessionManager;
using winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSessionPlaybackStatus;

namespace {

int64_t Ms(winrt::Windows::Foundation::TimeSpan t) {
  return std::chrono::duration_cast<std::chrono::milliseconds>(t).count();
}

NowPlayingInfo Query() {
  NowPlayingInfo info;
  auto manager = GlobalSystemMediaTransportControlsSessionManager::
                     RequestAsync()
                         .get();
  GlobalSystemMediaTransportControlsSession session{nullptr};
  for (const auto& s : manager.GetSessions()) {
    std::wstring app(s.SourceAppUserModelId());
    for (auto& ch : app) ch = static_cast<wchar_t>(towlower(ch));
    if (app.find(L"spotify") != std::wstring::npos) {
      session = s;
      break;
    }
  }
  if (!session) session = manager.GetCurrentSession();
  if (!session) return info;
  auto props = session.TryGetMediaPropertiesAsync().get();
  info.title = winrt::to_string(props.Title());
  info.artist = winrt::to_string(props.Artist());
  info.album = winrt::to_string(props.AlbumTitle());
  info.app = winrt::to_string(session.SourceAppUserModelId());
  info.playing =
      session.GetPlaybackInfo().PlaybackStatus() ==
      GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing;
  auto timeline = session.GetTimelineProperties();
  // Players update the timeline only now and then (Spotify on play, pause
  // and seek), so Position() alone can be seconds or minutes old. Carry it
  // forward from when it was set, as Windows' own media flyout does.
  auto position = timeline.Position();
  const auto end = timeline.EndTime();
  if (info.playing) {
    const auto updated = timeline.LastUpdatedTime();
    if (updated.time_since_epoch().count() > 0) {
      const auto age = winrt::clock::now() - updated;
      if (age > winrt::Windows::Foundation::TimeSpan::zero() &&
          (end.count() <= 0 || age < end)) {
        position += age;
      }
    }
  }
  if (end.count() > 0 && position > end) position = end;
  info.position_ms = Ms(position);
  info.duration_ms = Ms(end);
  info.found = !info.title.empty();
  return info;
}

}  // namespace

NowPlayingInfo QueryNowPlaying() {
  NowPlayingInfo result;
  // WinRT async .get() must not run on the UI (STA) thread.
  std::thread worker([&result]() {
    try {
      winrt::init_apartment(winrt::apartment_type::multi_threaded);
      result = Query();
    } catch (...) {
      result = NowPlayingInfo{};
    }
    winrt::uninit_apartment();
  });
  worker.join();
  return result;
}
