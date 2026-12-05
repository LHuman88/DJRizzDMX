import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../music/music_controller.dart';
import '../rig_controller.dart';
import '../settings/app_settings.dart';

/// AI Busk: Claude designs a lighting plan for each song, and the app plays
/// it on the live beat.
///
/// Flow: when a song starts, a design comes from the cache (instant) or
/// the built-in fallback, and Claude is asked in the background; its design
/// replaces the fallback when it arrives. Sections then follow the live
/// energy on phrase boundaries. With Spotify connected, the next song in the
/// queue is designed ahead of time.
class AiBuskController extends ChangeNotifier {
  AiBuskController({
    required this.rig,
    required this.music,
    required this.settings,
    this.cacheFile,
    BuskDesigner Function(String apiKey, String effort)? designer,
  }) : _makeDesigner =
           designer ??
           ((key, effort) => BuskDesigner(apiKey: key, effort: effort)) {
    _trackSub = music.onTrackChanged.listen(_onTrack);
    _beatSub = music.beats.listen(_onBeat);
  }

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
  bool noStrobe = false;
  bool noMovement = false;
  double master = 1;

  /// Summaries of recent designs, so Claude varies back-to-back songs.
  final List<String> _recent = [];
  final Set<String> _inFlight = {};
  Timer? _ticker;
  final _clock = Stopwatch()..start();
  double _freeBeats = 0;
  Duration _lastTick = Duration.zero;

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
    final d = song == null ? _fallback(null) : await _designFor(song);
    player = BuskPlayer(busRig!, d, changeRate: biases.changeRate)
      ..load(d, energyLevel: music.state.silent ? 3 : music.state.energyLevel);
    design = d;
    designTrack = song;
    status = song == null ? 'Playing the built-in looks' : 'Playing: $song';
    _lastTick = _clock.elapsed;
    _ticker = Timer.periodic(const Duration(milliseconds: 25), (_) => _tick());
    // The Control page names AI Busk on the channels it changes.
    rig.setLiveDriver('AI Busk', {
      for (final g in busRig!.groups) ...g.fixtureIds,
    });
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
    rig.sendLive(
      p.render(
        beats: beats,
        seconds: now.inMicroseconds / 1e6,
        live: live,
        aim: _aim,
      ),
    );
  }

  void _onBeat(BeatEvent b) {
    final p = player;
    if (!running || p == null) return;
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

  String _cacheKey(String trackKey) =>
      BuskDesignCache.keyFor(trackKey, biases, busRig!);

  /// Cached design, or the fallback while Claude works on it.
  Future<BuskDesign> _designFor(NowPlaying song) async {
    final cached = cache.get(_cacheKey(song.key), busRig!);
    if (cached != null) return cached;
    unawaited(_askClaude(song, apply: true));
    return _fallback(song);
  }

  Future<void> _onTrack(NowPlaying song) async {
    if (!running) return;
    final d = await _designFor(song);
    _apply(d, song);
    if (settings.lookAhead && song.upNext.isNotEmpty) {
      final next = song.upNext.first;
      unawaited(
        _askClaude(
          NowPlaying(title: next.title, artist: next.artist, source: 'queue'),
          apply: false,
        ),
      );
    }
  }

  void _apply(BuskDesign d, NowPlaying? song) {
    design = d;
    designTrack = song;
    player?.load(
      d,
      energyLevel: music.state.silent ? 3 : music.state.energyLevel,
      beat: music.state.beatCount,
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
    if (!force && cache.get(ck, r) != null) return;
    if (_inFlight.contains(ck)) return;
    _inFlight.add(ck);
    if (apply) {
      designing = true;
      error = null;
      status = 'Claude is designing $song…';
      notifyListeners();
    }
    try {
      final d = await _makeDesigner(key, settings.claudeEffort).design(
        BuskRequest(
          track: song,
          rig: r,
          biases: biases,
          music: music.listening ? music.state : null,
          recent: List.of(_recent),
          venue: rig.venueBrief(),
        ),
      );
      cache.put(ck, d);
      unawaited(_saveCache());
      // Only switch if this song is still the one playing.
      if (apply && running && song.sameTrack(music.nowPlaying ?? song)) {
        _apply(d, song);
      }
    } on BuskDesignException catch (e) {
      if (apply) error = e.message;
    } finally {
      _inFlight.remove(ck);
      if (apply) designing = false;
      notifyListeners();
    }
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
    _trackSub.cancel();
    _beatSub.cancel();
    super.dispose();
  }
}
