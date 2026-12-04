import 'dart:async';
import 'dart:math' as math;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import 'busk_groups.dart';

/// Where busk changes go. The default sends them to the engine's busk
/// layer; when engine-side group effects land, an adapter onto those calls
/// can replace it without touching the screen.
abstract class BuskBackend {
  void apply(BuskState state);

  /// A beat now; [downbeat] restarts every effect's cycle.
  void beat({bool downbeat = false});
}

class EngineBuskBackend implements BuskBackend {
  EngineBuskBackend(this.engine);
  final EngineConnection engine;

  @override
  void apply(BuskState state) => engine.send(SetBusk(state));

  @override
  void beat({bool downbeat = false}) =>
      engine.send(BuskBeat(downbeat: downbeat));
}

/// When a tapped look or effect fires.
enum Quantize {
  off('Now', 0),
  beat('Beat', 1),
  bar('Bar', 4);

  const Quantize(this.label, this.beats);
  final String label;
  final int beats;
}

/// A colour on the busk palette.
typedef BuskColor = ({String name, Rgb rgb});

/// State and actions behind the busker screen: which groups are selected,
/// group masters, effects, tempo, flash and strobe. Pages read it and call
/// its methods; it turns them into [BuskState] for the engine and into
/// programmer changes on the [RigController].
class BuskController extends ChangeNotifier {
  BuskController(
    this.rig, {
    BuskBackend? backend,
    List<BuskGroup> Function(RigController rig)? groupsOf,
  }) : backend = backend ?? EngineBuskBackend(rig.engine),
       _groupsOf = groupsOf ?? autoGroups {
    _clock.start();
    rig.addListener(_rigChanged);
  }

  final RigController rig;
  final BuskBackend backend;
  final List<BuskGroup> Function(RigController rig) _groupsOf;
  final Stopwatch _clock = Stopwatch();
  final TapTempo _tap = TapTempo();

  static const palette = <BuskColor>[
    (name: 'Red', rgb: Rgb(1, 0, 0)),
    (name: 'Orange', rgb: Rgb(1, 0.45, 0)),
    (name: 'Amber', rgb: Rgb(1, 0.7, 0.1)),
    (name: 'Yellow', rgb: Rgb(1, 1, 0)),
    (name: 'Green', rgb: Rgb(0, 1, 0)),
    (name: 'Cyan', rgb: Rgb(0, 1, 1)),
    (name: 'Blue', rgb: Rgb(0, 0, 1)),
    (name: 'Lavender', rgb: Rgb(0.6, 0.4, 1)),
    (name: 'Purple', rgb: Rgb(0.6, 0, 1)),
    (name: 'Magenta', rgb: Rgb(1, 0, 1)),
    (name: 'Pink', rgb: Rgb(1, 0.4, 0.7)),
    (name: 'White', rgb: Rgb(1, 1, 1)),
  ];

  // ---- Groups and selection ----

  List<BuskGroup> _groups = const [];
  List<BuskGroup> get groups => _groups;
  int _groupsRevision = -1;

  final Set<String> _selected = {'all'};
  Set<String> get selected => Set.unmodifiable(_selected);

  final Map<String, double> _groupLevels = {};
  double groupLevel(String groupId) => _groupLevels[groupId] ?? 1;

  /// Locks every pad and fader except Blackout and the punt look, so a
  /// bump at the booth does nothing.
  bool locked = false;

  void _rigChanged() => _refreshGroups();

  void _refreshGroups({bool force = false}) {
    if (!force && _groupsRevision == rig.revision && _groups.isNotEmpty) {
      return;
    }
    _groupsRevision = rig.revision;
    _groups = _groupsOf(rig);
    final ids = {for (final g in _groups) g.id};
    _selected.removeWhere((id) => !ids.contains(id));
    if (_selected.isEmpty && _groups.isNotEmpty) {
      _selected.add(_groups.first.id);
    }
    _groupLevels.removeWhere((id, _) => !ids.contains(id));
    // Effects keep running on fixtures that are still patched.
    final patched = {for (final e in rig.patch) e.id};
    _effects = [
      for (final e in _effects)
        if (e.fixtureIds.any(patched.contains))
          e.copyWith(fixtureIds: e.fixtureIds.where(patched.contains).toList()),
    ];
  }

  /// Rebuilds groups from the rig. The page calls this on build.
  void syncGroups() => _refreshGroups();

  BuskGroup? group(String id) => _groups.where((g) => g.id == id).firstOrNull;

  /// Fixture ids in the selected groups, in group order, without repeats.
  List<String> get selectedFixtures => _fixturesOf(_selected);

  List<String> _fixturesOf(Iterable<String> groupIds) {
    final out = <String>[];
    for (final g in _groups) {
      if (!groupIds.contains(g.id)) continue;
      for (final id in g.fixtureIds) {
        if (!out.contains(id)) out.add(id);
      }
    }
    return out;
  }

  /// Tapping a group selects only it; [add] (long-press) adds or removes it
  /// from the selection.
  void selectGroup(String id, {bool add = false}) {
    if (locked) return;
    if (add) {
      if (_selected.contains(id) && _selected.length > 1) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    } else {
      _selected
        ..clear()
        ..add(id);
    }
    notifyListeners();
  }

  void setGroupLevel(String id, double v) {
    if (locked) return;
    _groupLevels[id] = v.clamp(0.0, 1.0);
    _push();
  }

  void setGrandMaster(double v) {
    if (locked) return;
    rig.setMaster(v);
    notifyListeners();
  }

  void setLocked(bool v) {
    locked = v;
    notifyListeners();
  }

  // ---- Masters ----

  /// Effect speed multiplier: 0.5, 1 or 2 (half time, normal, double).
  double speed = 1;

  /// Effect size master, 0–1.
  double size = 1;

  /// One-fader "energy": 0 is calm (small, slow, dimmer effects), 1 is peak
  /// (full size, double speed). Scales on top of [size] and [speed].
  double energy = 0.6;

  void setSpeed(double v) {
    if (locked) return;
    speed = v;
    _push();
  }

  void setSize(double v) {
    if (locked) return;
    size = v.clamp(0.0, 1.0);
    _push();
  }

  void setEnergy(double v) {
    if (locked) return;
    energy = v.clamp(0.0, 1.0);
    _push();
  }

  double get _energySize => 0.35 + 0.65 * energy;
  double get _energySpeed => energy < 0.25
      ? 0.5
      : energy > 0.85
      ? 2
      : 1;

  // ---- Tempo ----

  double bpm = 120;
  double _beatBase = 0;
  Duration _beatAt = Duration.zero;

  /// Beats since the last resync, by the UI's clock (the engine keeps its
  /// own; they agree to within a frame).
  double get beatsNow =>
      _beatBase + (_clock.elapsed - _beatAt).inMicroseconds / 1e6 * bpm / 60;

  void _rebase() {
    _beatBase = beatsNow;
    _beatAt = _clock.elapsed;
  }

  void setBpm(double v) {
    if (locked) return;
    _rebase();
    bpm = v.clamp(30.0, 300.0);
    _push();
  }

  /// Tap tempo. The first tap of a new sequence is the "1"; later taps set
  /// the BPM and pull the beat onto the tap.
  void tap() {
    if (locked) return;
    final at = _clock.elapsed;
    final newBpm = _tap.tap(at);
    if (_tap.count == 1) {
      resync();
      return;
    }
    if (newBpm != null) {
      _rebase();
      bpm = newBpm;
      _push();
    }
    beat();
  }

  /// A beat now (beat detection calls this): snaps to the nearest beat.
  void beat() {
    final b = beatsNow;
    _beatBase = b.roundToDouble();
    _beatAt = _clock.elapsed;
    backend.beat();
    notifyListeners();
  }

  /// "This is the 1": beat 1 of the bar is now; effects restart their
  /// cycles.
  void resync() {
    _beatBase = 0;
    _beatAt = _clock.elapsed;
    backend.beat(downbeat: true);
    notifyListeners();
  }

  /// Delays tapped looks and effects to the next beat or bar.
  Quantize quantize = Quantize.off;

  void setQuantize(Quantize q) {
    quantize = q;
    notifyListeners();
  }

  final List<Timer> _pending = [];

  /// Runs [action] now, or on the next beat/bar when quantised.
  void _fire(void Function() action) {
    final div = quantize.beats;
    if (div == 0) {
      action();
      return;
    }
    final b = beatsNow;
    final next = (b / div).floorToDouble() * div + div;
    var wait = (next - b) * 60 / bpm;
    // Within a 20th of a beat of the line: fire now.
    if (wait * bpm / 60 > div - 0.05) wait = 0;
    late final Timer t;
    t = Timer(Duration(microseconds: (wait * 1e6).round()), () {
      _pending.remove(t);
      action();
    });
    _pending.add(t);
  }

  // ---- Effects ----

  List<BuskEffect> _effects = [];
  List<BuskEffect> get effects => List.unmodifiable(_effects);
  int _nextId = 0;

  /// Phase spread for new effects: 1 spreads fixtures evenly through the
  /// cycle, 0 runs them together.
  double spread = 1;

  void setSpread(double v) {
    spread = v;
    notifyListeners();
  }

  /// Colours for a colour chase: the last few palette colours tapped.
  final List<Rgb> _recentColors = [const Rgb(1, 0, 0), const Rgb(0, 0, 1)];

  static double defaultRate(BuskEffectKind kind, int fixtures, int colors) =>
      switch (kind) {
        BuskEffectKind.pulse => 2,
        BuskEffectKind.chase => math.max(fixtures, 2).toDouble(),
        BuskEffectKind.hit => 1,
        BuskEffectKind.sparkle => 1,
        BuskEffectKind.rainbow => 16,
        BuskEffectKind.colorChase => math.max(colors, 2).toDouble(),
        BuskEffectKind.circle => 8,
        BuskEffectKind.figure8 => 8,
        BuskEffectKind.panSweep => 8,
        BuskEffectKind.tiltSweep => 4,
      };

  bool _canDo(String fixtureId, BuskEffectFamily family) {
    if (family != BuskEffectFamily.position) return true;
    final e = rig.entry(fixtureId);
    if (e == null) return false;
    return rig
        .modeOf(e)
        .slots
        .any((s) => s != null && s.channel.role == ChannelRole.pan);
  }

  /// The running effect of [kind] on the selection, if there is one.
  BuskEffect? activeOnSelection(BuskEffectKind kind) {
    final sel = selectedFixtures.toSet();
    return _effects
        .where((e) => e.kind == kind && e.fixtureIds.any(sel.contains))
        .firstOrNull;
  }

  /// Whether [kind] is running on anything at all.
  bool isRunning(BuskEffectKind kind) => _effects.any((e) => e.kind == kind);

  /// Starts [kind] on [groupIds] (the selection by default), taking those
  /// fixtures off any other effect of the same family. Returns the effect
  /// id, or null if no fixture in the groups can do it.
  String? startEffect(
    BuskEffectKind kind, {
    Iterable<String>? groupIds,
    double? size,
    double? rateBeats,
    double? spread,
    List<Rgb>? colors,
  }) {
    final ids = [
      for (final id in _fixturesOf(groupIds ?? _selected))
        if (_canDo(id, kind.family)) id,
    ];
    if (ids.isEmpty) return null;
    final c = colors ?? List.of(_recentColors);
    final effect = BuskEffect(
      id: 'fx${_nextId++}',
      kind: kind,
      fixtureIds: ids,
      rateBeats: rateBeats ?? defaultRate(kind, ids.length, c.length),
      size: size ?? 1,
      spread: spread ?? this.spread,
      colors: c,
    );
    _effects = [for (final e in _withoutFixtures(ids, kind.family)) e, effect];
    _push();
    return effect.id;
  }

  /// Effect pad: starts [kind] on the selection, or stops it if it's
  /// already running there.
  void toggleEffect(BuskEffectKind kind) {
    if (locked) return;
    final running = activeOnSelection(kind);
    if (running != null) {
      stopEffect(running.id);
      return;
    }
    _fire(() => startEffect(kind));
  }

  void stopEffect(String id) {
    _effects = [
      for (final e in _effects)
        if (e.id != id) e,
    ];
    _push();
  }

  /// Stops effects of [family] (or all families) on the selection, or on
  /// everything when [everywhere].
  void stopEffects({BuskEffectFamily? family, bool everywhere = false}) {
    if (everywhere && family == null) {
      _effects = [];
    } else {
      final ids = everywhere ? null : selectedFixtures;
      _effects = _withoutFixtures(ids, family);
    }
    _push();
  }

  /// Effects with [ids] (all fixtures when null) taken out of [family]
  /// (every family when null). Effects left with no fixtures are dropped.
  List<BuskEffect> _withoutFixtures(
    List<String>? ids,
    BuskEffectFamily? family,
  ) {
    final out = <BuskEffect>[];
    for (final e in _effects) {
      if (family != null && e.kind.family != family) {
        out.add(e);
        continue;
      }
      if (ids == null) continue;
      final rest = e.fixtureIds.where((f) => !ids.contains(f)).toList();
      if (rest.isNotEmpty) out.add(e.copyWith(fixtureIds: rest));
    }
    return out;
  }

  // ---- Content: colour, intensity, position, looks ----

  /// Colour pad: sets the selection's colour and stops colour effects on
  /// it. Fixtures that are dark come up to full so the colour shows.
  void setColor(Rgb color) {
    if (locked) return;
    _recentColors.add(color);
    if (_recentColors.length > 4) _recentColors.removeAt(0);
    _fire(() {
      final ids = selectedFixtures;
      for (final id in ids) {
        final e = rig.entry(id);
        if (e == null) continue;
        final keys = [
          for (final s in rig.modeOf(e).slots)
            if (s != null &&
                (s.channel.role == ChannelRole.colorIntensity ||
                    s.channel.role == ChannelRole.colorWheel))
              s.channel.key,
        ];
        rig.setColor(id, color, emitters: keys.toSet());
        if ((rig.manual(id).intensity ?? 0) == 0) rig.setIntensity(id, 1);
      }
      _effects = _withoutFixtures(ids, BuskEffectFamily.color);
      _push();
    });
  }

  void setIntensity(double v) {
    if (locked) return;
    for (final id in selectedFixtures) {
      rig.setIntensity(id, v);
    }
    notifyListeners();
  }

  /// Position pads for movers in the selection: centre, fan (spread pan
  /// evenly) and cross (alternate sides).
  void setPosition(String preset) {
    if (locked) return;
    final ids = [
      for (final id in selectedFixtures)
        if (_canDo(id, BuskEffectFamily.position)) id,
    ];
    final n = ids.length;
    for (var i = 0; i < n; i++) {
      final t = n <= 1 ? 0.0 : i / (n - 1) * 2 - 1; // -1..1
      final (pan, tilt) = switch (preset) {
        'fan' => (0.5 + t * 0.12, 0.5),
        'cross' => (0.5 + (i.isEven ? 0.1 : -0.1), 0.5),
        _ => (0.5, 0.5),
      };
      rig.setPanTilt(ids[i], pan, tilt);
    }
    notifyListeners();
  }

  void recallLook(String sceneId) {
    if (locked) return;
    _fire(() => rig.recallScene(sceneId));
  }

  /// The punt look: a safe, neutral state for when things go wrong. Every
  /// fixture warm white at 70%, centred, effects, flash and strobe off,
  /// masters back up. Works even when locked.
  void punt() {
    for (final t in _pending) {
      t.cancel();
    }
    _pending.clear();
    _effects = [];
    _flash.clear();
    _strobeHeld = false;
    strobeLatched = false;
    _groupLevels.clear();
    for (final e in rig.patch) {
      rig.resetFixture(e.id);
      rig.setColor(e.id, const Rgb(1, 0.85, 0.6));
      rig.setIntensity(e.id, 0.7);
    }
    if (rig.master < 0.5) rig.setMaster(1);
    if (rig.blackout) rig.setBlackout(false);
    _push();
  }

  // ---- Flash and strobe ----

  /// Group ids with a flash button held.
  final Set<String> _flash = {};
  bool isFlashing(String groupId) => _flash.contains(groupId);

  void flash(String groupId, bool down) {
    if (locked && down) return;
    down ? _flash.add(groupId) : _flash.remove(groupId);
    _push();
  }

  bool _strobeHeld = false;

  /// Strobe stays on without holding.
  bool strobeLatched = false;
  Set<String> _strobeTargets = {};

  bool get strobing => _strobeHeld || strobeLatched;

  double strobeHz = 3;

  /// Allows strobe faster than 3 Hz. Off by default for photosensitive
  /// safety.
  bool strobeUnlocked = false;

  void strobe(bool down) {
    if (locked && down) return;
    if (down) _strobeTargets = selectedFixtures.toSet();
    _strobeHeld = down;
    _push();
  }

  void setStrobeLatched(bool v) {
    if (locked) return;
    if (v) _strobeTargets = selectedFixtures.toSet();
    strobeLatched = v;
    _push();
  }

  void setStrobeRate(double hz) {
    if (locked) return;
    strobeHz = hz;
    _push();
  }

  void setStrobeUnlocked(bool v) {
    strobeUnlocked = v;
    if (!v && strobeHz > BuskState.strobeSafeHz) {
      strobeHz = BuskState.strobeSafeHz;
    }
    _push();
  }

  /// Stops effects, flash, strobe and group masters; the programmer keeps
  /// its looks.
  void releaseAll() {
    for (final t in _pending) {
      t.cancel();
    }
    _pending.clear();
    _effects = [];
    _flash.clear();
    _strobeHeld = false;
    strobeLatched = false;
    _groupLevels.clear();
    _push();
  }

  // ---- Output ----

  /// What goes to the engine.
  BuskState get state {
    final levels = <String, double>{};
    for (final g in _groups) {
      final l = _groupLevels[g.id];
      if (l == null || l >= 1) continue;
      for (final id in g.fixtureIds) {
        levels[id] = (levels[id] ?? 1) * l;
      }
    }
    return BuskState(
      bpm: bpm,
      speed: speed * _energySpeed,
      size: size * _energySize,
      levels: levels,
      flash: _fixturesOf(_flash).toSet(),
      strobe: strobing ? _strobeTargets : const {},
      strobeHz: strobeHz,
      strobeUnlocked: strobeUnlocked,
      effects: _effects,
    );
  }

  void _push() {
    backend.apply(state);
    notifyListeners();
  }

  /// Sends the current state; call once after construction.
  void start() {
    _refreshGroups(force: true);
    _push();
  }

  @override
  void dispose() {
    for (final t in _pending) {
      t.cancel();
    }
    rig.removeListener(_rigChanged);
    super.dispose();
  }
}
