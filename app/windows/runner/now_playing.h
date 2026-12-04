#ifndef RUNNER_NOW_PLAYING_H_
#define RUNNER_NOW_PLAYING_H_

#include <cstdint>
#include <string>

// What a media player on this PC says is playing, from the Windows media
// session (the same source as the volume flyout). Spotify's desktop app
// publishes title, artist and album here; it does not publish the playlist.
struct NowPlayingInfo {
  bool found = false;
  std::string title;
  std::string artist;
  std::string album;
  // App user model id of the player, e.g. "Spotify.exe".
  std::string app;
  bool playing = false;
  int64_t position_ms = 0;
  int64_t duration_ms = 0;
};

// Blocks briefly while it asks Windows. Prefers a Spotify session, then the
// current session. Never throws.
NowPlayingInfo QueryNowPlaying();

#endif  // RUNNER_NOW_PLAYING_H_
