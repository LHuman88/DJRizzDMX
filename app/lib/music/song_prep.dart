import 'dart:async';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_busk_controller.dart';
import 'music_controller.dart';
import 'song_library.dart';

/// Song prep: gets a list of songs (a Spotify playlist, the queue, or
/// the saved songs) ready before the show. For each song it looks up the
/// synced lyrics and has Claude design it from everything known, so it
/// plays its saved design the moment it starts. Learning by listening
/// happens as songs play (see [SongLibrary]); the list shows where each
/// song stands.
class SongPrep extends ChangeNotifier {
  SongPrep({required this.songs, required this.busk, required this.music});

  final SongLibrary songs;
  final AiBuskController busk;
  final MusicController music;

  /// What the list shows: a playlist's name, "Up next" or "Saved songs".
  String source = 'Saved songs';
  List<TrackRef> _tracks = const [];
  bool _useSaved = true;

  List<({String id, String name, int tracks, bool own})>? playlists;
  bool loading = false;
  String? error;

  bool running = false;
  bool _stop = false;
  int done = 0;
  int total = 0;

  /// The song being prepped now.
  String? currentKey;

  /// Songs whose design failed this run, with why.
  final Map<String, String> failed = {};

  /// The songs in the list.
  List<TrackRef> get tracks => _useSaved
      ? [
          for (final r in songs.songs)
            TrackRef(
              r.title,
              r.artist,
              duration: r.duration,
              uri: r.spotifyUri,
            ),
        ]
      : _tracks;

  bool get spotifyReady => music.spotify?.signedIn ?? false;

  Future<void> loadPlaylists() async {
    final sp = music.spotify;
    if (sp == null || !sp.signedIn) {
      error = 'Connect Spotify to list your playlists';
      notifyListeners();
      return;
    }
    loading = true;
    error = null;
    notifyListeners();
    try {
      playlists = await sp.myPlaylists();
    } catch (e) {
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> showPlaylist(String id, String name) async {
    final sp = music.spotify;
    if (sp == null || running) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final t = await sp.playlistTracks(id);
      if (t.isEmpty) {
        error =
            'Spotify gave no songs for "$name". It only lists songs of '
            'playlists you own or collaborate on.';
      }
      _tracks = t;
      _useSaved = false;
      source = name;
      failed.clear();
    } catch (e) {
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// The song playing and the queue after it.
  void showUpNext() {
    if (running) return;
    final np = music.nowPlaying;
    _tracks = [
      if (np != null)
        TrackRef(
          np.title,
          np.artist,
          duration: np.duration,
          uri: np.spotifyUri,
        ),
      ...?np?.upNext,
    ];
    _useSaved = false;
    source = 'Playing and up next';
    failed.clear();
    error = _tracks.isEmpty ? 'Nothing is playing' : null;
    notifyListeners();
  }

  void showSaved() {
    if (running) return;
    _useSaved = true;
    source = 'Saved songs';
    failed.clear();
    error = null;
    notifyListeners();
  }

  /// Looks up lyrics and designs every song in the list that doesn't
  /// have an up-to-date design, one at a time. [redesign] asks Claude
  /// again even for songs that have one.
  Future<void> prepareAll({bool redesign = false}) async {
    if (running) return;
    final list = List.of(tracks);
    running = true;
    _stop = false;
    done = 0;
    total = list.length;
    failed.clear();
    error = busk.hasKey
        ? null
        : 'No Claude API key: looking up lyrics only. Add the key in AI '
              'Busk settings to design the songs too.';
    notifyListeners();
    for (final t in list) {
      if (_stop) break;
      currentKey = t.key;
      notifyListeners();
      final song = NowPlaying(
        title: t.title,
        artist: t.artist,
        duration: t.duration,
        spotifyUri: t.uri,
        playlist: _useSaved ? null : source,
        source: 'prep',
      );
      try {
        await songs.ensureLyrics(
          title: t.title,
          artist: t.artist,
          duration: t.duration,
          spotifyUri: t.uri,
        );
        if (busk.hasKey && !_stop) {
          await busk.prepare(song, force: redesign);
        }
      } on BuskDesignException catch (e) {
        failed[t.key] = e.message;
        // A bad key or rate limit fails every song the same way.
        if (e.status == 401) {
          error = e.message;
          break;
        }
        if (e.status == 429) {
          await Future<void>.delayed(const Duration(seconds: 20));
        }
      } catch (e) {
        failed[t.key] = '$e';
      }
      done++;
      notifyListeners();
    }
    running = false;
    currentKey = null;
    notifyListeners();
  }

  void stop() {
    _stop = true;
    notifyListeners();
  }

  Future<void> reset(String key) async {
    failed.remove(key);
    await songs.reset(key);
    busk.forgetDesigns(key);
    notifyListeners();
  }
}
