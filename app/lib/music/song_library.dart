import 'dart:async';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'music_controller.dart';

/// Where a song stands, for the operator.
enum SongState {
  /// Nothing known beyond the title: AI Busk designs it live from Claude's
  /// knowledge and the live beat.
  notLearned,

  /// Lyrics looked up but none found (or instrumental), not heard yet.
  checked,

  /// The sung form is known from synced lyrics.
  lyrics,

  /// Part of the song has been heard (not enough yet).
  partial,

  /// Heard enough of it to know its tempo, beat grid and energy.
  learned,
}

/// The song library: one `.djsong` file per song with its measured form
/// ([SongMap]) and its AI Busk designs.
///
/// Fills itself two ways: [ensureLyrics] looks up synced lyrics for the
/// sung form, and while a song plays with audio input on, a [SongLearner]
/// hears its tempo, beat grid and energy, saved when the song ends (or
/// moves on). Songs not learned still work: AI Busk designs them live.
class SongLibrary extends ChangeNotifier {
  SongLibrary({this.store, LyricsClient? lyrics, this.learnSongs})
    : lyricsClient = lyrics ?? LyricsClient();

  /// Null keeps songs in memory only (tests).
  final SongStore? store;
  final LyricsClient lyricsClient;

  /// Whether learning is on (from the app settings); on when null.
  final bool Function()? learnSongs;

  final Map<String, SongRecord> _songs = {};
  bool loaded = false;

  /// The last problem (lyrics lookup or saving), for the UI.
  String? error;

  /// Fires when a song becomes learned (enough heard), so its design can
  /// be made again from what was heard.
  Stream<SongRecord> get onLearned => _learned.stream;
  final _learned = StreamController<SongRecord>.broadcast();

  final Map<String, Future<SongMap?>> _lyricsInFlight = {};

  /// Songs that cannot be read from the folder, with why.
  Map<String, String> get unreadable => store?.errors ?? const {};

  /// Every song, most recently changed first.
  List<SongRecord> get songs =>
      _songs.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  SongRecord? operator [](String key) => _songs[key];
  SongMap? mapFor(String key) => _songs[key]?.map;

  Future<void> load() async {
    final s = store;
    if (s != null) {
      try {
        _songs.addAll(await s.load());
      } catch (e) {
        error = 'Could not read the songs folder: $e';
      }
    }
    loaded = true;
    notifyListeners();
  }

  /// The record for a song, created (unsaved) if new.
  SongRecord recordFor({
    required String title,
    required String artist,
    String album = '',
    Duration? duration,
    String? spotifyUri,
  }) {
    final key = NowPlaying.trackKey(artist, title);
    return _songs[key] ??= SongRecord(
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      spotifyUri: spotifyUri,
      map: SongMap(
        durationSeconds: duration == null
            ? null
            : duration.inMilliseconds / 1000,
      ),
    );
  }

  SongState stateOf(String key) {
    final m = _songs[key]?.map;
    if (m == null) return SongState.notLearned;
    if (m.learned) return SongState.learned;
    if (m.coverage > 0) return SongState.partial;
    if (m.hasLyricForm) return SongState.lyrics;
    if (m.lyrics != LyricsStatus.unknown) return SongState.checked;
    return SongState.notLearned;
  }

  Future<void> _save(SongRecord r) async {
    final s = store;
    if (s == null) return;
    try {
      await s.save(r);
    } catch (e) {
      error = 'Could not save $r: $e';
      notifyListeners();
    }
  }

  // ---- Lyrics ----

  /// Looks up synced lyrics for a song once (again after two weeks if
  /// none were found), and returns its map. Never throws: a failed lookup
  /// is left to try again next time.
  Future<SongMap?> ensureLyrics({
    required String title,
    required String artist,
    String album = '',
    Duration? duration,
    String? spotifyUri,
  }) {
    final r = recordFor(
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      spotifyUri: spotifyUri,
    );
    final m = r.map;
    final checked = m.lyricsCheckedAt;
    final fresh =
        m.lyrics == LyricsStatus.found ||
        m.lyrics == LyricsStatus.instrumental ||
        (m.lyrics == LyricsStatus.notFound &&
            checked != null &&
            DateTime.now().difference(checked) < const Duration(days: 14));
    if (fresh) return Future.value(m);
    return _lyricsInFlight[r.key] ??= _lookUp(r).whenComplete(() {
      // A block, not `=>`: returning the removed future would make this
      // future wait for itself.
      _lyricsInFlight.remove(r.key);
    });
  }

  Future<SongMap?> _lookUp(SongRecord r) async {
    try {
      final res = await lyricsClient.find(
        title: r.title,
        artist: r.artist,
        album: r.album,
        duration: r.duration,
      );
      final dur = r.map.durationSeconds ?? res.duration;
      final parts = res.status == LyricsStatus.found
          ? lyricSections(res.lines, durationSeconds: dur)
          : const <SongPart>[];
      r.map = r.map.copyWith(
        durationSeconds: dur,
        // Lines that don't make a form count as none found.
        lyrics: res.status == LyricsStatus.found && parts.isEmpty
            ? LyricsStatus.notFound
            : res.status,
        lyricsCheckedAt: DateTime.now(),
        lyricParts: parts,
      );
      await _save(r);
      notifyListeners();
      return r.map;
    } on LyricsException catch (e) {
      error = e.message;
      notifyListeners();
      return r.map;
    }
  }

  // ---- Designs ----

  /// A saved design for [cacheKey] (see [BuskDesignCache.keyFor]).
  Map<String, dynamic>? design(String trackKey, String cacheKey) =>
      _songs[trackKey]?.designs[cacheKey];

  /// The newest saved design for [trackKey] whose key starts with
  /// [prefix]: one made for the same biases and groups before the patch,
  /// venue or groups changed.
  Map<String, dynamic>? designLike(String trackKey, String prefix) {
    final d = _songs[trackKey]?.designs;
    if (d == null) return null;
    for (final e in d.entries.toList().reversed) {
      if (e.key.startsWith(prefix)) return e.value;
    }
    return null;
  }

  Future<void> putDesign(
    NowPlaying track,
    String cacheKey,
    BuskDesign d,
  ) async {
    final r = recordFor(
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.duration,
      spotifyUri: track.spotifyUri,
    );
    r.designs[cacheKey] = d.toJson();
    // One design per rig and set of biases; keep the latest few.
    while (r.designs.length > 6) {
      r.designs.remove(r.designs.keys.first);
    }
    await _save(r);
    notifyListeners();
  }

  // ---- Reset ----

  /// Forgets what was learned about a song (heard and lyrics) and its
  /// designs. The file stays where it is, so a reset song keeps its place
  /// in the operator's folders; lyrics are looked up again next time.
  Future<void> reset(String key) async {
    final r = _songs[key];
    if (r == null) return;
    if (_learner != null && _learnerKey == key) {
      _learner = SongLearner(durationSeconds: r.map.durationSeconds);
    }
    r.map = SongMap(durationSeconds: r.map.durationSeconds);
    r.designs.clear();
    await _save(r);
    notifyListeners();
  }

  // ---- Learning while it plays ----

  MusicController? _music;
  StreamSubscription<BeatEvent>? _beatSub;
  SongLearner? _learner;
  String? _learnerKey;
  NowPlaying? _learnerTrack;
  DateTime _lastNotify = DateTime(2000);
  double _lastShown = -1;

  /// The song being learned now, or null.
  NowPlaying? get learningTrack => _learner == null ? null : _learnerTrack;

  /// How much of the song being learned is known, this play included.
  double get learningCoverage {
    final l = _learner;
    final r = _learnerKey == null ? null : _songs[_learnerKey];
    if (l == null || r == null) return 0;
    return l.mergeInto(r.map).coverage;
  }

  /// Why the song playing isn't being learned, or null when it is.
  String? whyNotLearning() {
    final m = _music;
    if (learnSongs?.call() == false) return 'Learning is off';
    if (m == null) return 'Not connected to the music';
    if (m.nowPlaying == null) return 'No song playing';
    if (!m.listening) {
      return 'Turn on Beat input (PC audio on Windows) to learn songs';
    }
    if (m.nowPlaying!.duration == null) {
      return 'The player isn\'t giving the song\'s length';
    }
    if (m.songSeconds == null) {
      return 'The player isn\'t giving the song position';
    }
    return null;
  }

  /// Starts learning from [music]: every audio read is placed on the
  /// song's clock.
  void attach(MusicController music) {
    _music = music;
    music.addListener(_onMusic);
    _beatSub = music.beats.listen(_onBeat);
  }

  void _onMusic() {
    final m = _music!;
    final np = m.nowPlaying;
    if (np == null || !np.sameTrack(_learnerTrack)) {
      unawaited(_finish());
      if (np != null && learnSongs?.call() != false && np.duration != null) {
        final r = recordFor(
          title: np.title,
          artist: np.artist,
          album: np.album,
          duration: np.duration,
          spotifyUri: np.spotifyUri,
        );
        _learnerTrack = np;
        _learnerKey = r.key;
        _learner =
            SongLearner(
                durationSeconds:
                    r.map.durationSeconds ?? np.duration!.inMilliseconds / 1000,
              )
              // With a crossfade, the song's start plays over the last one.
              ..ignoreBefore = m.crossfade > 0 ? m.crossfade + 0.5 : 0;
      }
    }
    final l = _learner;
    if (l == null) return;
    if (learnSongs?.call() == false) {
      _learner = null;
      _learnerTrack = null;
      notifyListeners();
      return;
    }
    final at = m.songSeconds;
    if (!m.listening || at == null || !(np?.playing ?? false)) return;
    l.addAudio(at, m.state);
    // How the tracker's audio clock maps onto the song, so each beat is
    // placed where it fell in the music, not when the app heard of it.
    _audioToSong = at - m.state.time;
    // The UI's progress moves once a second at most.
    final now = DateTime.now();
    if (now.difference(_lastNotify) > const Duration(seconds: 1) &&
        l.secondsHeard != _lastShown) {
      _lastNotify = now;
      _lastShown = l.secondsHeard.toDouble();
      notifyListeners();
    }
  }

  double? _audioToSong;

  void _onBeat(BeatEvent b) {
    final m = _music;
    final l = _learner;
    final offset = _audioToSong;
    if (m == null || l == null || offset == null || m.songSeconds == null) {
      return;
    }
    l.addBeat(b.time + offset, b, locked: m.isLocked, bpm: m.bpm);
  }

  /// Saves what was heard of the song that just stopped being current.
  Future<void> _finish() async {
    final l = _learner;
    final key = _learnerKey;
    _learner = null;
    _learnerKey = null;
    _learnerTrack = null;
    if (l == null || key == null) return;
    // The next song began here (its crossfade, or a poll before the
    // change was seen): what followed wasn't this song alone.
    final change = _music?.lastChange;
    if (change != null && change.fromKey == key) {
      l.trimFrom(change.cutAt - 0.25);
    }
    final r = _songs[key];
    // A few seconds (skipping through) isn't worth a file.
    if (r == null || l.secondsHeard < 10) return;
    final was = r.map;
    r.map = l.mergeInto(r.map);
    await _save(r);
    // Newly learned, or its beat grid moved: design it again.
    final grid = r.map.tempo;
    final old = was.tempo;
    final moved =
        grid != null &&
        (old == null ||
            old.method != grid.method ||
            (old.bpm - grid.bpm).abs() > 0.05 ||
            (old.firstDownbeat - grid.firstDownbeat).abs() > 0.05);
    if (r.map.learned && (!was.learned || moved)) _learned.add(r);
    notifyListeners();
  }

  /// Saves the song being learned now (the app is closing).
  Future<void> flush() => _finish();

  bool _disposed = false;

  /// A save can finish after the app closed the library.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _music?.removeListener(_onMusic);
    _beatSub?.cancel();
    _learned.close();
    super.dispose();
  }
}
