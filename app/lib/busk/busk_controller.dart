import 'dart:async';
import 'dart:math';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import 'busk_groups.dart';

/// What a busk effect pad moves.
enum BuskEffectFamily { intensity, color, position }

/// What busk controls need from a fixture. A control is greyed out when no
/// fixture in the selection can do it (movement with only pars selected).
enum BuskAbility {
  intensity,
  color,
  movement,
  gobo,
  goboShake,
  prism,
  frost;

  bool of(FixtureCaps c) => switch (this) {
    intensity => c.hasDimmer || c.rgb,
    color => c.rgb || c.colourWheel,
    movement => c.panTilt,
    gobo => c.hasGobos,
    goboShake => c.goboChannel != null && c.goboShakes.isNotEmpty,
    prism => c.prismChannel != null && c.prismOn != null,
    frost => c.frostChannel != null && c.frostOn != null,
  };

  static BuskAbility forFamily(BuskEffectFamily f) => switch (f) {
    BuskEffectFamily.intensity => intensity,
    BuskEffectFamily.color => color,
    BuskEffectFamily.position => movement,
  };
}

/// The busk effect pads. Each maps onto one of the engine's built-in group
/// effects ([EffectLibrary]); intensity and colour effects work on every
/// fixture, movement effects on fixtures with pan and tilt.
enum BuskEffectKind {
  pulse(BuskEffectFamily.intensity, 'Pulse', null),
  chase(BuskEffectFamily.intensity, 'Chase', 'dimmer-chase'),
  hit(BuskEffectFamily.intensity, 'Hit', 'pulse'),
  sparkle(BuskEffectFamily.intensity, 'Sparkle', 'sparkle'),
  rainbow(BuskEffectFamily.color, 'Rainbow', 'rainbow'),
  colorChase(BuskEffectFamily.color, 'Colour chase', 'colour-chase'),
  circle(BuskEffectFamily.position, 'Circle', 'circle'),
  figure8(BuskEffectFamily.position, 'Figure 8', 'figure-8'),
  panSweep(BuskEffectFamily.position, 'Pan sweep', 'pan-sweep'),
  tiltSweep(BuskEffectFamily.position, 'Tilt sweep', 'tilt-sweep');

  const BuskEffectKind(this.family, this.label, this.presetId);
  final BuskEffectFamily family;
  final String label;

  /// The [EffectLibrary] preset it starts from; null for Pulse, a smooth
  /// sine that the library doesn't have.
  final String? presetId;

  EffectSpec get baseSpec {
    if (presetId case final id?) {
      return EffectLibrary.builtins.firstWhere((p) => p.id == id).spec;
    }
    return const EffectSpec(
      attribute: EffectAttribute.intensity,
      cycleBeats: 2,
      spreadEven: true,
    );
  }
}

/// A busk effect pad's running effect.
class BuskEffect {
  const BuskEffect({
    required this.id,
    required this.kind,
    required this.fixtureIds,
    required this.together,
    this.colors = const [],
  });

  /// Engine effect id.
  final String id;
  final BuskEffectKind kind;

  /// In order: phase spread follows it.
  final List<String> fixtureIds;

  /// All fixtures in step, rather than spread through the cycle.
  final bool together;

  /// For Colour chase.
  final List<Rgb> colors;

  BuskEffect withFixtures(List<String> ids) => BuskEffect(
    id: id,
    kind: kind,
    fixtureIds: ids,
    together: together,
    colors: colors,
  );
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
    List<BuskGroup> Function(RigController rig)? groupsOf,
  }) : _groupsOf = groupsOf ?? buskGroups {
    _clock.start();
    rig.addListener(_rigChanged);
  }

  final RigController rig;
  final List<BuskGroup> Function(RigController rig) _groupsOf;
  final Stopwatch _clock = Stopwatch();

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

  /// Masters for groups built from the patch. Saved groups use the rig's
  /// own group masters, so the Groups page and this screen agree.
  final Map<String, double> _autoLevels = {};

  double groupLevel(String groupId) {
    final g = group(groupId);
    if (g != null && g.saved) return rig.groupMaster(groupId);
    return _autoLevels[groupId] ?? 1;
  }

  /// Locks every pad and fader except Blackout and the punt look, so a
  /// bump at the booth does nothing.
  bool locked = false;

  EngineSnapshot? _snap;
  Duration _snapAt = Duration.zero;

  void _rigChanged() {
    if (!identical(rig.snapshot, _snap)) {
      _snap = rig.snapshot;
      _snapAt = _clock.elapsed;
    }
    _refreshGroups();
  }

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
    for (final id in [..._autoLevels.keys]) {
      if (!ids.contains(id)) _setAutoLevel(id, const [], null);
    }
    // Effects keep running on fixtures that are still patched.
    final patched = {for (final e in rig.patch) e.id};
    final next = <BuskEffect>[];
    for (final e in _effects) {
      final keep = e.fixtureIds.where(patched.contains).toList();
      if (keep.length == e.fixtureIds.length) {
        next.add(e);
      } else if (keep.isEmpty) {
        rig.engine.send(StopEffect(e.id));
      } else {
        next.add(e.withFixtures(keep));
        _send(next.last);
      }
    }
    _effects = next;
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
    final g = group(id);
    if (g == null) return;
    v = v.clamp(0.0, 1.0);
    if (g.saved) {
      rig.setGroupMaster(id, v);
    } else {
      _setAutoLevel(id, g.fixtureIds, v >= 1 ? null : v);
    }
    notifyListeners();
  }

  void _setAutoLevel(String id, List<String> fixtureIds, double? v) {
    if (v == null) {
      _autoLevels.remove(id);
    } else {
      _autoLevels[id] = v;
    }
    rig.engine.send(SetGroupMaster('busk:$id', fixtureIds, v));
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
    _resendEffects();
  }

  void setSize(double v) {
    if (locked) return;
    size = v.clamp(0.0, 1.0);
    _resendLevels();
  }

  void setEnergy(double v) {
    if (locked) return;
    final oldSpeed = _energySpeed;
    energy = v.clamp(0.0, 1.0);
    if (_energySpeed != oldSpeed) {
      _resendEffects();
    } else {
      _resendLevels();
    }
  }

  double get _energySize => 0.35 + 0.65 * energy;
  double get _energySpeed => energy < 0.25
      ? 0.5
      : energy > 0.85
      ? 2
      : 1;

  // ---- Tempo ----
  //
  // The engine owns the beat clock (shared with group effects and beat
  // detection); this screen reads it from snapshots.

  double get bpm => rig.bpm;

  /// Beats on the engine's clock, extrapolated from the last snapshot.
  double get beatsNow {
    final s = _snap;
    if (s == null) return _clock.elapsedMicroseconds / 1e6 * rig.bpm / 60;
    return s.beat +
        (_clock.elapsed - _snapAt).inMicroseconds / 1e6 * s.bpm / 60;
  }

  void setBpm(double v) {
    if (locked) return;
    rig.setTempo(v.clamp(30.0, 300.0));
    notifyListeners();
  }

  /// Tap tempo: the taps set the BPM and each tap lands on a beat.
  void tap() {
    if (locked) return;
    rig.tapTempo();
    notifyListeners();
  }

  /// True while live beat detection is driving the tempo; the tempo bar
  /// shows "audio" instead of "tap".
  bool audioTempo = false;

  void setAudioTempo(bool on) {
    if (on == audioTempo) return;
    audioTempo = on;
    notifyListeners();
  }

  /// A beat now (beat detection can call this): snaps to the nearest beat.
  void beat() => rig.resyncBeat();

  /// "This is the 1": the nearest bar line is now.
  void resync() {
    if (locked) return;
    rig.resyncBeat(bar: true);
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

  /// Phase spread for new effects: 1 spreads fixtures through the cycle, 0
  /// runs them together.
  double spread = 1;

  void setSpread(double v) {
    spread = v;
    notifyListeners();
  }

  /// Colours for a colour chase, in order, picked by the operator.
  List<Rgb> chaseColors = const [Rgb(1, 0, 0), Rgb(0, 0, 1)];

  /// Sets the colour chase colours (at least two) and restarts any colour
  /// chase running on the selection with them.
  void setChaseColors(List<Rgb> colors) {
    if (locked || colors.length < 2) return;
    chaseColors = List.unmodifiable(colors);
    final running = activeOnSelection(BuskEffectKind.colorChase);
    if (running != null) {
      final next = BuskEffect(
        id: running.id,
        kind: running.kind,
        fixtureIds: running.fixtureIds,
        together: running.together,
        colors: chaseColors,
      );
      _effects = [for (final e in _effects) e.id == running.id ? next : e];
      _send(next);
    }
    notifyListeners();
  }

  /// Speed of the intensity effects (Pulse, Chase, Hit, Sparkle) on top of
  /// the FX speed master: ¼, ½, ×1, ×2 or ×4.
  double intensitySpeed = 1;

  void setIntensitySpeed(double v) {
    if (locked) return;
    intensitySpeed = v.clamp(0.25, 4.0);
    _resendEffects();
  }

  bool _canDo(String fixtureId, BuskEffectFamily family) {
    if (family != BuskEffectFamily.position) return true;
    final e = rig.entry(fixtureId);
    if (e == null) return false;
    return rig
        .modeOf(e)
        .slots
        .any((s) => s != null && s.channel.role == ChannelRole.pan);
  }

  /// The engine spec for [e] at the current speed masters.
  EffectSpec specFor(BuskEffect e) {
    var spec = e.kind.baseSpec;
    final family = e.kind.family == BuskEffectFamily.intensity
        ? intensitySpeed
        : 1.0;
    final rate = (speed * _energySpeed * family).clamp(0.125, 8.0);
    spec = spec.copyWith(cycleBeats: spec.cycleBeats / rate);
    if (e.kind == BuskEffectKind.colorChase && e.colors.length >= 2) {
      spec = spec.copyWith(palette: e.colors);
    }
    if (e.together) {
      spec = spec.copyWith(spreadEven: false, spreadDeg: 0);
    } else if (!spec.spreadEven && spec.spreadDeg == 0) {
      spec = spec.copyWith(spreadEven: true);
    }
    return spec;
  }

  /// How much of [e] is applied: size and energy scale intensity depth and
  /// movement size; colour effects always run in full.
  double levelFor(BuskEffect e) => e.kind.family == BuskEffectFamily.color
      ? 1
      : (size * _energySize).clamp(0.0, 1.0);

  void _send(BuskEffect e) {
    rig.engine.send(
      StartEffect(
        e.id,
        e.fixtureIds,
        specFor(e),
        travelDeg: {
          for (final id in e.fixtureIds)
            if (rig.entry(id) case final p?) id: rig.travelDeg(p),
        },
        level: levelFor(e),
      ),
    );
  }

  void _resendEffects() {
    for (final e in _effects) {
      _send(e);
    }
    notifyListeners();
  }

  void _resendLevels() {
    for (final e in _effects) {
      rig.engine.send(SetEffectLevel(e.id, levelFor(e)));
    }
    notifyListeners();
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
  /// fixtures off any other busk effect of the same family. Returns the
  /// effect id, or null if no fixture in the groups can do it.
  String? startEffect(
    BuskEffectKind kind, {
    Iterable<String>? groupIds,
    bool? together,
    List<Rgb>? colors,
  }) {
    final ids = [
      for (final id in _fixturesOf(groupIds ?? _selected))
        if (_canDo(id, kind.family)) id,
    ];
    if (ids.isEmpty) return null;
    _removeFixtures(ids, kind.family);
    final effect = BuskEffect(
      id: 'busk:fx${_nextId++}',
      kind: kind,
      fixtureIds: ids,
      together: together ?? spread == 0,
      colors:
          colors ??
          (kind == BuskEffectKind.colorChase ? chaseColors : const []),
    );
    _effects = [..._effects, effect];
    _send(effect);
    notifyListeners();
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
    rig.engine.send(StopEffect(id));
    notifyListeners();
  }

  /// Stops busk effects of [family] (or every family) on the selection, or
  /// on everything when [everywhere].
  void stopEffects({BuskEffectFamily? family, bool everywhere = false}) {
    _removeFixtures(
      everywhere ? [for (final e in rig.patch) e.id] : selectedFixtures,
      family,
    );
    notifyListeners();
  }

  /// Takes [ids] out of busk effects of [family] (every family when null),
  /// stopping effects left with no fixtures and restarting the rest.
  void _removeFixtures(List<String> ids, BuskEffectFamily? family) {
    final next = <BuskEffect>[];
    for (final e in _effects) {
      if (family != null && e.kind.family != family) {
        next.add(e);
        continue;
      }
      final rest = e.fixtureIds.where((f) => !ids.contains(f)).toList();
      if (rest.length == e.fixtureIds.length) {
        next.add(e);
      } else if (rest.isEmpty) {
        rig.engine.send(StopEffect(e.id));
      } else {
        next.add(e.withFixtures(rest));
        _send(next.last);
      }
    }
    _effects = next;
  }

  // ---- Content: colour, intensity, position, looks ----

  /// Colour pad: sets the selection's colour and stops colour effects on
  /// it. Fixtures that are dark come up to full so the colour shows.
  void setColor(Rgb color) {
    if (locked) return;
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
      _removeFixtures(ids, BuskEffectFamily.color);
      notifyListeners();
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

  /// Aims the movers in the selection at [point] in the venue (a room
  /// point the operator set up on the Venue page). Fixtures without a
  /// placement, or that can't reach it, stay where they are. Returns how
  /// many moved.
  int aimAt(Vec3 point) {
    if (locked) return 0;
    var n = 0;
    for (final id in selectedFixtures) {
      if (_canDo(id, BuskEffectFamily.position) && rig.aimAt(id, point)) n++;
    }
    notifyListeners();
    return n;
  }

  // ---- What the selection can do ----

  int _capsRevision = -1;
  final Map<String, FixtureCaps> _caps = {};

  /// What fixture [id] can do, from its profile and mode.
  FixtureCaps? capsOf(String id) {
    if (_capsRevision != rig.revision) {
      _capsRevision = rig.revision;
      _caps.clear();
    }
    final hit = _caps[id];
    if (hit != null) return hit;
    final e = rig.entry(id);
    if (e == null) return null;
    return _caps[id] = FixtureCaps.of(rig.resolved(e));
  }

  /// What at least one fixture in the selection can do.
  Set<BuskAbility> get selectionAbilities => {
    for (final id in selectedFixtures)
      if (capsOf(id) case final c?)
        for (final a in BuskAbility.values)
          if (a.of(c)) a,
  };

  List<(String, FixtureCaps)> _selectedWith(BuskAbility a) => [
    for (final id in selectedFixtures)
      if (capsOf(id) case final c? when a.of(c)) (id, c),
  ];

  // ---- Beam: gobo, prism, frost ----

  int _goboStep = -1;

  /// Gobo pads for the selection's fixtures with a gobo wheel: open, the
  /// next pattern (each press steps on through the wheel), or a shake.
  void setGobo(GoboChoice choice) {
    if (locked) return;
    if (choice != GoboChoice.open) _goboStep++;
    final step = max(_goboStep, 0);
    for (final (id, c) in _selectedWith(BuskAbility.gobo)) {
      final v = switch (choice) {
        GoboChoice.open => c.goboOpen,
        GoboChoice.pattern => c.goboPatterns[step % c.goboPatterns.length],
        GoboChoice.shake =>
          c.goboShakes.isEmpty
              ? c.goboPatterns[step % c.goboPatterns.length]
              : c.goboShakes[step % c.goboShakes.length],
      };
      if (v == null) {
        rig.releaseChannels(id, [c.goboChannel!]);
      } else {
        rig.setRaw(id, c.goboChannel!, v);
      }
    }
    notifyListeners();
  }

  /// What the gobo wheels of the selection show, when they all agree.
  GoboChoice? goboOnSelection() {
    GoboChoice? out;
    for (final (id, c) in _selectedWith(BuskAbility.gobo)) {
      final v = rig.manual(id).raw[c.goboChannel!];
      final now = v == null || v == c.goboOpen
          ? GoboChoice.open
          : c.goboShakes.contains(v)
          ? GoboChoice.shake
          : c.goboPatterns.contains(v)
          ? GoboChoice.pattern
          : null;
      if (now == null || (out != null && out != now)) return null;
      out = now;
    }
    return out;
  }

  bool _onSelection(
    BuskAbility a,
    String? Function(FixtureCaps) ch,
    int? Function(FixtureCaps) on,
  ) {
    final fixtures = _selectedWith(a);
    return fixtures.isNotEmpty &&
        fixtures.every((f) => rig.manual(f.$1).raw[ch(f.$2)!] == on(f.$2));
  }

  void _toggle(
    BuskAbility a,
    String? Function(FixtureCaps) ch,
    int? Function(FixtureCaps) on,
  ) {
    if (locked) return;
    final put = !_onSelection(a, ch, on);
    for (final (id, c) in _selectedWith(a)) {
      if (put) {
        rig.setRaw(id, ch(c)!, on(c)!);
      } else {
        rig.releaseChannels(id, [ch(c)!]);
      }
    }
    notifyListeners();
  }

  /// True when every prism in the selection is in.
  bool get prismOnSelection =>
      _onSelection(BuskAbility.prism, (c) => c.prismChannel, (c) => c.prismOn);

  /// Puts the selection's prisms in, or takes them out if all are in.
  void togglePrism() =>
      _toggle(BuskAbility.prism, (c) => c.prismChannel, (c) => c.prismOn);

  /// True when every frost in the selection is in.
  bool get frostOnSelection =>
      _onSelection(BuskAbility.frost, (c) => c.frostChannel, (c) => c.frostOn);

  /// Puts the selection's frost in, or takes it out if all are in.
  void toggleFrost() =>
      _toggle(BuskAbility.frost, (c) => c.frostChannel, (c) => c.frostOn);

  // ---- Special effects ----

  /// Special effects running now: effect id to the engine effect ids of
  /// its layers and the fixtures it runs on.
  final Map<String, ({List<String> runIds, List<String> fixtureIds})> _special =
      {};

  /// True when special effect [id] runs on any of the selection.
  bool specialOnSelection(String id) {
    final r = _special[id];
    if (r == null) return false;
    final sel = selectedFixtures.toSet();
    return r.fixtureIds.any(sel.contains);
  }

  bool specialRunning(String id) => _special.containsKey(id);

  /// Starts [fx] on the selection (or stops it if it runs there).
  void toggleSpecial(SpecialEffect fx) {
    if (locked) return;
    if (specialOnSelection(fx.id)) {
      stopSpecial(fx.id);
      return;
    }
    _fire(() => startSpecial(fx));
  }

  /// Runs every layer of [fx] on the selected fixtures (movement layers on
  /// the movers only), replacing a run of the same effect. Returns false
  /// when nothing in the selection can run it.
  bool startSpecial(SpecialEffect fx, {Iterable<String>? fixtureIds}) {
    stopSpecial(fx.id, notify: false);
    final ids = List.of(fixtureIds ?? selectedFixtures);
    if (ids.isEmpty) return false;
    final runIds = <String>[];
    for (final (i, layer) in fx.layers.indexed) {
      final on = layer.attribute == EffectAttribute.position
          ? [
              for (final id in ids)
                if (_canDo(id, BuskEffectFamily.position)) id,
            ]
          : ids;
      if (on.isEmpty) continue;
      final runId = 'busk:sfx:${fx.id}:$i';
      rig.engine.send(
        StartEffect(
          runId,
          on,
          layer,
          travelDeg: {
            for (final id in on)
              if (rig.entry(id) case final p?) id: rig.travelDeg(p),
          },
        ),
      );
      runIds.add(runId);
    }
    if (runIds.isEmpty) return false;
    _special[fx.id] = (runIds: runIds, fixtureIds: ids);
    notifyListeners();
    return true;
  }

  void stopSpecial(String id, {bool notify = true}) {
    final r = _special.remove(id);
    if (r == null) return;
    for (final runId in r.runIds) {
      rig.engine.send(StopEffect(runId));
    }
    if (notify) notifyListeners();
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
    _clearLive();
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

  /// Stops effects (busk and group), flash, strobe and group masters; the
  /// programmer keeps its looks.
  void releaseAll() {
    for (final t in _pending) {
      t.cancel();
    }
    _pending.clear();
    _clearLive();
    _push();
  }

  /// Every effect (busk and group), flash, strobe and group master off.
  void _clearLive() {
    _effects = [];
    _special.clear();
    rig.stopAllEffects();
    _flash.clear();
    _strobeHeld = false;
    strobeLatched = false;
    for (final id in [..._autoLevels.keys]) {
      _setAutoLevel(id, const [], null);
    }
    for (final g in _groups) {
      if (g.saved && rig.groupMaster(g.id) < 1) rig.setGroupMaster(g.id, 1);
    }
  }

  // ---- Output ----

  /// What goes to the engine's flash and strobe layer.
  BuskState get state => BuskState(
    flash: _fixturesOf(_flash).toSet(),
    strobe: strobing ? _strobeTargets : const {},
    strobeHz: strobeHz,
    strobeUnlocked: strobeUnlocked,
  );

  void _push() {
    rig.engine.send(SetBusk(state));
    notifyListeners();
  }

  /// Sends the current state; call once after construction.
  void start() {
    _refreshGroups(force: true);
    _push();
  }

  /// Whether a group's flash is down, for any group in [groupIds].
  bool anyFlashing(Iterable<String> groupIds) => groupIds.any(isFlashing);

  @override
  void dispose() {
    for (final t in _pending) {
      t.cancel();
    }
    rig.removeListener(_rigChanged);
    super.dispose();
  }
}
