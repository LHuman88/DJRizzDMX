import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../music/music_controller.dart';
import '../music/song_library.dart';
import '../rig_controller.dart';
import '../settings/app_settings.dart';

/// AI Busk: Claude designs a lighting plan for each song, and the app plays
/// it on the live beat.
///
/// Flow: when a song starts, a design comes from the cache (instant) or
/// the built-in fallback, and Claude is asked in the background; its design
/// replaces the fallback when it arrives. Sections then follow the live
/// energy on phrase boundaries. With Spotify connected, the next song in the
/// queue is designed ahead of time: whenever the queue's next song changes
/// (a new song starts, the DJ queues something mid-song, or Spotify catches
/// up with Windows), so its design is cached before it plays.
///
/// With the song library, each design request carries what is known of
/// the song's real form (sung sections from synced lyrics; tempo, beat
/// grid and energy from past listens), designs are saved in the song's
/// file, and a song that becomes learned is designed again from what was
/// heard. Songs not learned are designed live, as before.
class AiBuskController extends ChangeNotifier {
  AiBuskController({
    required this.rig,
    required this.music,
    required this.settings,
    this.cacheFile,
    this.songs,
    BuskDesigner Function(String apiKey, String effort)? designer,
  }) : _makeDesigner =
           designer ??
           ((key, effort) => BuskDesigner(apiKey: key, effort: effort)) {
    _trackSub = music.onTrackChanged.listen(_onTrack);
    _beatSub = music.beats.listen(_onBeat);
    music.addListener(_lookAhead);
    _learnedSub = songs?.onLearned.listen(_onLearned);
  }

  /// The song library; null without one (designs then live in
  /// [cacheFile] only).
  final SongLibrary? songs;
  StreamSubscription<SongRecord>? _learnedSub;

  final RigController rig;
  final MusicController music;
  final AppSettings settings;
  final File? cacheFile;
  final BuskDesigner Function(String apiKey, String effort) _makeDesigner;

  late final StreamSubscription<NowPlaying> _trackSub;
  late final StreamSubscription<BeatEvent> _beatSub;
  final cache = BuskDesignCache();
  bool _cacheLoaded = false;

  bool running = false;
  BuskPlayer? player;
  BuskRig? busRig;
  BuskDesign? design;

  /// The song the current design is for.
  NowPlaying? designTrack;
  bool designing = false;
  String? error;

  /// Short line for the UI: what AI Busk is doing.
  String status = 'Off';

  BuskLive live = const BuskLive();

  /// Groups the operator has taken off AI Busk to run by hand (from the
  /// busk screen, live). Their fixtures get their manual looks and
  /// effects back while the rest of the rig stays AI driven.
  final Set<String> excluded = {};

  /// Fixtures in [excluded] groups.
  Set<String> get excludedFixtures => {
    for (final g in designRig.groups)
      if (excluded.contains(g.id)) ...g.fixtureIds,
  };

  /// Takes group [groupId] off AI Busk (or gives it back) while it runs.
  void setExcluded(String groupId, bool off) {
    final before = excludedFixtures;
    if (off ? !excluded.add(groupId) : !excluded.remove(groupId)) return;
    final now = excludedFixtures;
    if (running) {
      // Newly manual fixtures go back to their own looks at once.
      final released = now.difference(before);
      if (released.isNotEmpty) rig.restoreManual(released);
      _setDriver();
    }
    notifyListeners();
  }

  void _setDriver() {
    final off = excludedFixtures;
    // The Control page names AI Busk on the channels it changes.
    rig.setLiveDriver('AI Busk', {
      for (final g in busRig!.groups)
        for (final id in g.fixtureIds)
          if (!off.contains(id)) id,
    });
  }

  bool noStrobe = false;
  bool noMovement = false;
  double master = 1;

  /// Summaries of recent designs, so Claude varies back-to-back songs.
  final List<String> _recent = [];

  /// Claude requests running now, by cache key. A song that starts while
  /// its look-ahead design is still on the way waits for that request.
  final Map<String, Future<BuskDesign>> _inFlight = {};

  /// Cache key of the last up-next song asked for, so each poll does not
  /// ask again.
  String? _lookedAhead;
  NowPlaying? _lookAheadSeen;
  Timer? _ticker;
  final _clock = Stopwatch()..start();
  double _freeBeats = 0;
  Duration _lastTick = Duration.zero;

  /// When the last live beat arrived. With none for a while (no audio, or
  /// a quiet passage), sections step on the free-running beat clock.
  Duration? _lastBeatAt;
  int? _lastFreeBeat;

  BuskBiases get biases => settings.biases;
  bool get hasKey => settings.effectiveClaudeKey.isNotEmpty;

  Future<void> setBiases(BuskBiases b) async {
    await settings.update((s) => s.biases = b);
    player?.changeRate = b.changeRate;
    _updateLive();
    notifyListeners();
  }

  void setLiveToggles({bool? noStrobe, bool? noMovement, double? master}) {
    if (noStrobe != null) this.noStrobe = noStrobe;
    if (noMovement != null) this.noMovement = noMovement;
    if (master != null) this.master = master.clamp(0.0, 1.0);
    _updateLive();
    notifyListeners();
  }

  void _updateLive() {
    live = BuskLive(
      master: master,
      noStrobe: noStrobe || biases.strobe < 0.05,
      noMovement: noMovement || biases.movement < 0.05,
      movementScale: 0.4 + 1.2 * biases.movement,
    );
  }

  // ---- Running ----

  Future<void> start() async {
    if (running) return;
    await _loadCache();
    busRig = _buildRig();
    _updateLive();
    running = true;
    final song = music.nowPlaying;
    // Cached or fallback now; Claude is asked once the player exists, so a
    // fast reply can't be overwritten by the fallback.
    final cached = song == null ? null : _cached(song.key, busRig!);
    final stale = song == null || cached != null
        ? null
        : _stale(song.key, busRig!);
    final d = cached ?? stale ?? _fallback(song);
    player = BuskPlayer(busRig!, d, changeRate: biases.changeRate)
      ..load(
        d,
        energyLevel: music.state.silent ? 3 : music.state.energyLevel,
        atSeconds: _songSeconds(song),
        bpm: music.isLocked ? music.bpm : 0,
        durationSeconds: _durationOf(song),
        songBpm: _songMap(song)?.bpm ?? 0,
        songStart: _songMap(song)?.firstDownbeat ?? 0,
        cueTimes: _fit(d, song),
      );
    design = d;
    designTrack = song;
    status = song == null ? 'Playing the built-in looks' : 'Playing: $song';
    _lastTick = _clock.elapsed;
    _ticker = Timer.periodic(const Duration(milliseconds: 25), (_) => _tick());
    _setDriver();
    _lookedAhead = null;
    _lookAheadSeen = null;
    if (song != null && (cached == null || !_isFresh(song.key, cached))) {
      // Includes a design saved before the rig or venue changed.
      unawaited(_askClaude(song, apply: true));
    }
    _lookAhead();
    notifyListeners();
  }

  /// The operator's fixture groups, plus one group per model for any
  /// fixture that is in no group, so every fixture gets a look.
  BuskRig _buildRig() {
    final patch = rig.resolvedPatch();
    final groups = <AiBuskGroup>[
      for (final g in rig.groups)
        if (g.fixtureIds.isNotEmpty)
          AiBuskGroup(
            id: g.id,
            label: g.name,
            fixtureIds: List.of(g.fixtureIds),
          ),
    ];
    final grouped = {for (final g in groups) ...g.fixtureIds};
    final rest = Patch([
      for (final f in patch.fixtures)
        if (!grouped.contains(f.id)) f,
    ]);
    final ids = {for (final g in groups) g.id};
    for (final g in BuskRig.byModel(rest).groups) {
      if (!ids.contains(g.id)) groups.add(g);
    }
    return BuskRig(groups, patch.fixtures);
  }

  void stop() {
    if (!running) return;
    running = false;
    _ticker?.cancel();
    _ticker = null;
    rig.restoreManual();
    rig.clearLiveDriver('AI Busk');
    status = 'Off';
    notifyListeners();
  }

  /// Asks Claude again for the current song (ignores the cache).
  Future<void> redesign() async {
    final song = music.nowPlaying;
    if (song == null) {
      _apply(_fallback(null), null);
      return;
    }
    await _askClaude(song, apply: true, force: true);
  }

  void holdSection(int i) {
    player?.hold(i, beat: music.state.beatCount);
    notifyListeners();
  }

  void releaseSection() {
    player?.release();
    notifyListeners();
  }

  void nextSection() {
    player?.next(beat: music.state.beatCount);
    notifyListeners();
  }

  void _tick() {
    final p = player;
    if (!running || p == null) return;
    final now = _clock.elapsed;
    final dt = (now - _lastTick).inMicroseconds / 1e6;
    _lastTick = now;
    double beats;
    if (music.isLocked) {
      beats = music.beatPosition;
      _freeBeats = beats;
    } else {
      // No tempo from audio: free-run at the design's BPM (or 120).
      final bpm = design?.bpm != null && design!.bpm > 0 ? design!.bpm : 120;
      _freeBeats += dt * bpm / 60;
      beats = _freeBeats;
    }
    final last = _lastBeatAt;
    if (last == null || now - last > const Duration(seconds: 2)) {
      final b = beats.floor();
      final from = _lastFreeBeat;
      _lastFreeBeat = b;
      var changed = false;
      if (from != null && b > from && b - from <= 8) {
        for (var i = from + 1; i <= b; i++) {
          changed = p.onFreeBeat(i) || changed;
        }
      }
      if (changed) notifyListeners();
    } else {
      _lastFreeBeat = null;
    }
    // The song's own clock drives the timeline when we know where we are.
    _crossfadeAhead();
    final track = designTrack;
    final early = _early;
    final np = music.nowPlaying;
    final at = track != null && track.sameTrack(np)
        ? music.songSeconds
        // Started early on a crossfade: the next song's clock runs from
        // where it began on this one's.
        : early != null &&
              track != null &&
              track.key == early.key &&
              np?.key == early.fromKey &&
              music.songSeconds != null
        ? music.songSeconds! - early.cutAt
        : null;
    // The latency trim moves changes earlier, like the beat grid, so they
    // land with the sound in the room rather than after it.
    if (p.syncSong(at == null ? null : at + settings.latencyMs / 1000)) {
      notifyListeners();
    }
    final out = p.render(
      beats: beats,
      seconds: now.inMicroseconds / 1e6,
      live: live,
      aim: _aim,
    );
    if (excluded.isNotEmpty) {
      final off = excludedFixtures;
      out.removeWhere((id, _) => off.contains(id));
    }
    rig.sendLive(out);
  }

  void _onBeat(BeatEvent b) {
    final p = player;
    if (!running || p == null) return;
    if (!music.state.silent) _lastBeatAt = _clock.elapsed;
    if (p.onBeat(b, music.state)) notifyListeners();
  }

  // ---- Aiming ----

  /// Points at venue surfaces from the fixture's placement. Fixtures with
  /// no placement keep their manual position (or centre).
  ({double pan, double tilt})? _aim(String id, AimTarget target) {
    final place = rig.placement(id);
    final m = rig.manual(id);
    final manual = m.pan != null && m.tilt != null
        ? (pan: m.pan!, tilt: m.tilt!)
        : null;
    if (place == null) return manual;
    final v = rig.venue;
    final floor = v.surface('floor');
    final ceiling = v.surface('ceiling');
    final front = v.surface('wall-front');
    Vec3? point = switch (target) {
      AimTarget.floor => floor?.pointAt(0.5, 0.5),
      AimTarget.walls => front?.pointAt(0.5, 0.5),
      AimTarget.ceiling => ceiling?.centre,
      AimTarget.corners => front?.pointAt(
        place.position.x < 0 ? 0.08 : 0.92,
        0.9,
      ),
      AimTarget.mirrorBall =>
        ceiling == null ? null : ceiling.centre - const Vec3(0, 0, 0.6),
    };
    if (point == null) return manual;
    return place.aimAt(point, from: manual) ?? manual;
  }

  // ---- Designs ----

  BuskDesign _fallback(NowPlaying? song) => BuskDesign.fallback(
    biases,
    groupIds: busRig?.groups.map((g) => g.id).toList() ?? const [],
    seed: song?.key.hashCode ?? 0,
  );

  String _cacheKey(String trackKey, [BuskRig? r]) => BuskDesignCache.keyFor(
    trackKey,
    biases,
    r ?? busRig!,
    setupHash: _setupHash(),
  );

  /// The setup hash, worked out once per change to the rig (the song prep
  /// list asks for every song's key on each rebuild).
  String _setupHash() {
    if (_hashRevision != rig.revision) {
      _hashRevision = rig.revision;
      _hash = BuskDesignCache.stableHash(rig.designSetup);
    }
    return _hash;
  }

  int _hashRevision = -1;
  String _hash = '';

  /// A design saved for this song, biases and groups before the patch,
  /// venue, limits or groups changed. It still plays (it beats the
  /// built-in looks) while Claude designs the song again.
  BuskDesign? _stale(String trackKey, BuskRig r) {
    final prefix = BuskDesignCache.staleKeyPrefix(trackKey, biases, r);
    final j = songs?.designLike(trackKey, prefix);
    if (j != null) {
      try {
        return BuskDesign.fromJson(j, groupIds: r.groupIds).withSource('cache');
      } on FormatException {
        // Try the old cache.
      }
    }
    return cache.like(prefix, r);
  }

  /// The design's cue start times fitted to the song's measured form, or
  /// null (counted in bars) when nothing is measured.
  List<double>? _fit(BuskDesign d, NowPlaying? song) {
    final m = _songMap(song);
    return m == null ? null : fitTimeline(d, m);
  }

  SongMap? _songMap(NowPlaying? song) =>
      song == null ? null : songs?.mapFor(song.key);

  /// The saved design for a song on this rig: from its song file, else
  /// the older all-songs cache.
  BuskDesign? _cached(String trackKey, BuskRig r) {
    final ck = _cacheKey(trackKey, r);
    final j = songs?.design(trackKey, ck);
    if (j != null) {
      try {
        return BuskDesign.fromJson(j, groupIds: r.groupIds).withSource('cache');
      } on FormatException {
        // Fall through to the old cache, or ask again.
      }
    }
    return cache.get(ck, r);
  }

  /// True when [d] was made from everything now known about the song. A
  /// design made before its lyrics were found, or before it was learned,
  /// still plays (it beats the fallback) while a better one is made. So
  /// does one saved before designs planned the whole song (no timeline).
  bool _isFresh(String trackKey, BuskDesign d) {
    if (d.timeline.isEmpty) return false;
    final m = songs?.mapFor(trackKey);
    return m == null || d.basis == m.basis || m.basis == 'none';
  }

  /// Cached design, or the fallback while Claude works on it.
  Future<BuskDesign> _designFor(NowPlaying song) async {
    final cached = _cached(song.key, busRig!);
    if (cached != null && _isFresh(song.key, cached)) return cached;
    unawaited(_askClaude(song, apply: true));
    return cached ?? _stale(song.key, busRig!) ?? _fallback(song);
  }

  /// A song just became learned: design it again from what was heard, so
  /// it's ready next time it plays.
  void _onLearned(SongRecord r) {
    if (!hasKey) return;
    unawaited(
      prepare(
        NowPlaying(
          title: r.title,
          artist: r.artist,
          album: r.album,
          duration: r.duration,
          spotifyUri: r.spotifyUri,
          source: 'library',
        ),
        force: true,
      ),
    );
  }

  /// Forgets the designs held in memory for a song (its file is reset
  /// by the song library).
  void forgetDesigns(String trackKey) {
    cache.removeTrack(trackKey);
    notifyListeners();
  }

  /// The song's look from a design made for another rig or venue (the
  /// newest one in its file), so a song keeps its colours and shape
  /// wherever it plays. Null when there is none.
  Map<String, dynamic>? _identity(String trackKey, String ck) {
    final r = songs?[trackKey];
    if (r == null) return null;
    final other = [
      for (final e in r.designs.entries)
        if (e.key != ck) e.value,
    ];
    if (other.isEmpty) return null;
    final d = other.last;
    final sections = d['sections'];
    final timeline = d['timeline'];
    return {
      if (d['summary'] is String) 'summary': d['summary'],
      if (d['palette'] is List) 'palette': d['palette'],
      if (sections is List)
        'sections': [
          for (final s in sections)
            if (s is Map) {'name': s['name'], 'energy': s['energy']},
        ],
      if (timeline is List)
        'timeline': [
          for (final p in timeline)
            if (p is Map)
              {
                'label': p['label'],
                'section': p['section'],
                'bars': p['bars'],
                'level': p['level'],
              },
        ],
    };
  }

  /// The rig AI Busk designs for (the running one, else built from the
  /// patch now).
  BuskRig get designRig => running && busRig != null ? busRig! : _buildRig();

  /// Where a song's design stands, for the song prep list.
  ({bool ready, bool fresh, bool designing, String basis, bool outOfDate})
  designState(String trackKey, [BuskRig? rig]) {
    // Cheap: the page asks for every song in the list on each rebuild, so
    // read the saved JSON rather than parsing the design.
    final r = rig ?? designRig;
    final ck = _cacheKey(trackKey, r);
    final j = songs?.design(trackKey, ck);
    final exact = j != null || cache.contains(ck);
    final stale =
        !exact &&
        songs?.designLike(
              trackKey,
              BuskDesignCache.staleKeyPrefix(trackKey, biases, r),
            ) !=
            null;
    final ready = exact;
    final basis = (j?['basis'] as String?) ?? 'none';
    final m = songs?.mapFor(trackKey);
    // Saved before designs planned the whole song: due for a redesign.
    final timeline = j == null || (j['timeline'] as List?)?.isNotEmpty == true;
    return (
      ready: ready,
      fresh:
          ready &&
          timeline &&
          (m == null || m.basis == 'none' || basis == m.basis),
      designing: _inFlight.containsKey(ck),
      basis: basis,
      outOfDate: stale,
    );
  }

  /// Designs a song ahead of time (song prep): looks up its lyrics, then
  /// asks Claude unless an up-to-date design is saved. Throws
  /// [BuskDesignException] if Claude fails.
  Future<void> prepare(NowPlaying song, {bool force = false}) async {
    if (!running) busRig = _buildRig();
    if (!hasKey) {
      throw const BuskDesignException(
        'Add your Claude API key in AI Busk settings to design songs',
      );
    }
    await _loadCache();
    await _askClaude(song, apply: false, force: force, rethrowErrors: true);
  }

  /// The next song, when its design started on time at the crossfade,
  /// before the player said it was playing: its key, the song it follows
  /// and where on that song it began.
  ({String key, String fromKey, double cutAt})? _early;

  /// With a crossfade, the next song starts that many seconds before this
  /// one ends, and the player only says so a poll later. When the next
  /// song in the queue already has a design, start it right on time.
  void _crossfadeAhead() {
    final np = music.nowPlaying;
    final s = music.songSeconds;
    final d = np?.duration;
    final fade = music.crossfade;
    final r = busRig;
    if (np == null || s == null || d == null || r == null) return;
    if (fade < 0.5 || np.upNext.isEmpty || !np.playing) return;
    final track = designTrack;
    if (track == null || !track.sameTrack(np)) return;
    final cut = d.inMilliseconds / 1000 - fade;
    if (s < cut || s > cut + fade) return;
    final next = np.upNext.first;
    if (next.key == np.key) return;
    final cached = _cached(next.key, r) ?? _stale(next.key, r);
    // No design ready: the lights move on when the player says so.
    if (cached == null) return;
    _early = (key: next.key, fromKey: np.key, cutAt: cut);
    _apply(
      cached,
      NowPlaying(
        title: next.title,
        artist: next.artist,
        duration: next.duration,
        playlist: np.playlist,
        source: 'queue',
      ),
    );
  }

  Future<void> _onTrack(NowPlaying song) async {
    if (!running) return;
    final early = _early;
    _early = null;
    if (early != null &&
        early.key == song.key &&
        (designTrack?.sameTrack(song) ?? false)) {
      // Already playing its design since the crossfade began.
      _lookAhead();
      return;
    }
    final d = await _designFor(song);
    _apply(d, song);
    _lookAhead();
  }

  /// Designs the next song in the queue ahead of time. Runs on every
  /// now-playing update, not only on track changes, because the queue
  /// often changes mid-song and Spotify's queue can arrive a poll after
  /// Windows reports the new song.
  void _lookAhead() {
    final song = music.nowPlaying;
    // Music notifies on every audio read; only a new song poll matters.
    if (identical(song, _lookAheadSeen)) return;
    _lookAheadSeen = song;
    final r = busRig;
    if (!running || r == null || song == null || !settings.lookAhead) return;
    if (song.upNext.isEmpty) return;
    final next = song.upNext.first;
    if (next.key == song.key) return; // Spotify not caught up yet.
    final ck = _cacheKey(next.key);
    if (ck == _lookedAhead) return;
    _lookedAhead = ck;
    unawaited(
      _askClaude(
        NowPlaying(
          title: next.title,
          artist: next.artist,
          duration: next.duration,
          // Usually the same playlist; helps Claude place the song.
          playlist: song.playlist,
          source: 'queue',
        ),
        apply: false,
      ),
    );
  }

  /// How far into [song] we are, from the latest now-playing poll, so a
  /// design that loads mid-song starts at the right part of its form.
  double? _songSeconds(NowPlaying? song) {
    final np = music.nowPlaying;
    if (song == null || np == null || !np.sameTrack(song)) return null;
    return music.songSeconds;
  }

  double? _durationOf(NowPlaying? song) {
    final d = song?.duration ?? music.nowPlaying?.duration;
    return d == null ? null : d.inMilliseconds / 1000;
  }

  void _apply(BuskDesign d, NowPlaying? song) {
    design = d;
    designTrack = song;
    player?.load(
      d,
      energyLevel: music.state.silent ? 3 : music.state.energyLevel,
      beat: music.state.beatCount,
      atSeconds: _songSeconds(song),
      bpm: music.isLocked ? music.bpm : 0,
      durationSeconds: _durationOf(song),
      songBpm: _songMap(song)?.bpm ?? 0,
      songStart: _songMap(song)?.firstDownbeat ?? 0,
      cueTimes: _fit(d, song),
    );
    if (d.summary.isNotEmpty && d.source != 'fallback') {
      _recent.add(d.summary);
      if (_recent.length > 3) _recent.removeAt(0);
    }
    status = song == null ? 'Playing the built-in looks' : 'Playing: $song';
    notifyListeners();
  }

  Future<void> _askClaude(
    NowPlaying song, {
    required bool apply,
    bool force = false,
    bool rethrowErrors = false,
  }) async {
    final key = settings.effectiveClaudeKey;
    final r = busRig;
    if (key.isEmpty || r == null) {
      if (apply && key.isEmpty) {
        error =
            'Add your Claude API key in AI Busk settings to design per song';
        notifyListeners();
      }
      return;
    }
    final ck = _cacheKey(song.key);
    // Synced lyrics give Claude the song's real form; a slow lookup
    // never holds the design up for long.
    final lib = songs;
    if (lib != null) {
      try {
        await lib
            .ensureLyrics(
              title: song.title,
              artist: song.artist,
              album: song.album,
              duration: song.duration,
              spotifyUri: song.spotifyUri,
            )
            .timeout(const Duration(seconds: 8));
      } on TimeoutException {
        // Design without them.
      }
    }
    // The biases or rig changed while the lyrics were looked up: this
    // request is for a design nobody will use.
    if (busRig != r || _cacheKey(song.key) != ck) return;
    final have = _cached(song.key, r);
    if (!force && have != null && _isFresh(song.key, have)) return;
    if (apply) {
      designing = true;
      error = null;
      status = 'Claude is designing $song…';
      notifyListeners();
    }
    try {
      // Join a request already on the way for this song (usually its
      // look-ahead), so the song does not sit on the fallback.
      var pending = _inFlight[ck];
      if (pending == null) {
        pending = _request(ck, song, r, key, ahead: !apply);
        _inFlight[ck] = pending;
        unawaited(
          pending
              .then<void>((_) {}, onError: (_) {})
              .whenComplete(() => _inFlight.remove(ck)),
        );
      }
      final d = await pending;
      // Only switch if this song is still the one playing.
      if (apply && running && song.sameTrack(music.nowPlaying ?? song)) {
        _apply(d, song);
      }
    } on BuskDesignException catch (e) {
      if (apply) error = e.message;
      if (rethrowErrors) rethrow;
    } finally {
      if (apply) designing = false;
      notifyListeners();
    }
  }

  Future<BuskDesign> _request(
    String ck,
    NowPlaying song,
    BuskRig r,
    String key, {
    required bool ahead,
  }) async {
    final map = songs?.mapFor(song.key);
    final made = await _makeDesigner(key, settings.claudeEffort).design(
      BuskRequest(
        track: song,
        rig: r,
        biases: biases,
        // The live BPM and energy belong to the song playing now, so a
        // look-ahead design goes without them.
        music: !ahead && music.listening ? music.state : null,
        recent: List.of(_recent),
        venue: rig.venueBrief(),
        songMap: map?.describe(),
        songIdentity: _identity(song.key, ck),
      ),
    );
    final d = made.withBasis(map?.basis ?? 'none');
    cache.put(ck, d);
    final lib = songs;
    if (lib != null) {
      await lib.putDesign(song, ck, d);
    } else {
      unawaited(_saveCache());
    }
    return d;
  }

  Future<void> _loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    final f = cacheFile;
    if (f == null || !await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is Map) cache.loadJson(j);
    } catch (_) {
      // Start with an empty cache.
    }
  }

  Future<void> _saveCache() async {
    final f = cacheFile;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(cache.toJson()));
      await tmp.rename(f.path);
    } catch (_) {
      // The cache is an optimisation.
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    music.removeListener(_lookAhead);
    _trackSub.cancel();
    _beatSub.cancel();
    _learnedSub?.cancel();
    super.dispose();
  }
}
