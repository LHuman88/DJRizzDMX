import 'dart:math' as math;

import '../fixtures/limits.dart';
import '../fixtures/patch.dart';
import '../fixtures/render.dart';
import 'effect.dart';

/// Full pan and tilt travel in degrees, used to turn an effect's size in
/// degrees into the 0–1 programmer units.
typedef TravelDeg = ({double pan, double tilt});

/// Travel assumed when none is given: the three target movers' factory
/// figures.
const TravelDeg defaultTravelDeg = (pan: 540.0, tilt: 270.0);

/// One effect running on an ordered list of fixtures.
class RunningEffect {
  RunningEffect({
    required this.id,
    required this.fixtureIds,
    required this.spec,
    required this.startBeat,
    this.travelDeg = const {},
    this.level = 1,
  }) {
    final o = EffectMath.offsets(fixtureIds.length, spec);
    _steps = o.steps;
    _index = {
      for (var i = 0; i < fixtureIds.length; i++) fixtureIds[i]: i,
    };
    _offsets = o.offsets;
  }

  final String id;
  final List<String> fixtureIds;
  final EffectSpec spec;

  /// Beat on the engine's beat clock when the effect started; phase is
  /// counted from here so a new effect always starts at the top of its
  /// cycle.
  final double startBeat;
  final Map<String, TravelDeg> travelDeg;

  /// How much of the effect is applied, 0–1. Intensity and colour crossfade
  /// from the programmer's value; position scales the size.
  double level;

  late final int _steps;
  late final Map<String, int> _index;
  late final List<double> _offsets;

  bool touches(String fixtureId) => _index.containsKey(fixtureId);

  /// Phase (in cycles, not wrapped) of [fixtureId] at [beat].
  double phaseOf(String fixtureId, double beat) {
    final i = _index[fixtureId]!;
    final cycles = (beat - startBeat) / spec.cycleBeats;
    // Offsets are negative fractions so later fixtures lag the first.
    return cycles + _offsets[i];
  }

  double get width => spec.width ?? 1 / _steps;
}

/// A group master: scales the intensity of its fixtures.
class GroupMaster {
  const GroupMaster(this.fixtureIds, this.level);
  final Set<String> fixtureIds;
  final double level;
}

/// The engine's effect and group-master layer, between the programmer and
/// the renderer.
///
/// Each frame the renderer asks [resolve] for a fixture's final state: the
/// programmer state with any running effects laid on top (latest started
/// wins per attribute), then group masters. Time runs on a beat clock
/// ([beat], advanced by [advance] at [bpm]) so changing tempo never makes
/// effects jump.
class EffectLayer {
  /// Beats elapsed on the beat clock.
  double beat = 0;

  /// Tempo, beats per minute.
  double bpm = 120;

  /// Running effects in start order.
  final Map<String, RunningEffect> running = {};

  /// Group masters by group id.
  final Map<String, GroupMaster> masters = {};

  bool get isIdle => running.isEmpty && masters.isEmpty;

  /// Moves the beat clock on by [seconds] of real time.
  void advance(double seconds) {
    if (seconds > 0) beat += seconds * bpm / 60;
  }

  /// Makes "now" a downbeat: the clock snaps to the nearest whole beat, or
  /// with [bar] to the nearest multiple of [beatsPerBar]. Effects keep
  /// their own start, so everything stays in step.
  void resync({bool bar = false, int beatsPerBar = 4}) {
    final unit = bar ? beatsPerBar.toDouble() : 1.0;
    beat = (beat / unit).roundToDouble() * unit;
  }

  void start(
    String id,
    List<String> fixtureIds,
    EffectSpec spec, {
    Map<String, TravelDeg> travelDeg = const {},
    double level = 1,
  }) {
    running.remove(id); // Re-adding moves it to the top.
    // Start on the beat in progress, so effects started together line up.
    running[id] = RunningEffect(
      id: id,
      fixtureIds: List.of(fixtureIds),
      spec: spec,
      startBeat: beat.floorToDouble(),
      travelDeg: travelDeg,
      level: level.clamp(0.0, 1.0),
    );
  }

  void stop(String id) => running.remove(id);

  void stopAll() => running.clear();

  void setLevel(String id, double level) =>
      running[id]?.level = level.clamp(0.0, 1.0);

  /// Sets group [groupId]'s master. A null level removes it.
  void setMaster(String groupId, Iterable<String> fixtureIds, double? level) {
    if (level == null) {
      masters.remove(groupId);
    } else {
      masters[groupId] = GroupMaster(fixtureIds.toSet(), level.clamp(0.0, 1.0));
    }
  }

  /// [fixture]'s state with effects and masters applied. Returns [base]
  /// itself (not a copy) when nothing touches the fixture.
  FixtureState resolve(PatchedFixture fixture, FixtureState base) {
    if (isIdle) return base;
    final id = fixture.id;
    FixtureState? out;
    FixtureState edit() => out ??= base.copy();

    for (final e in running.values) {
      if (!e.touches(id) || e.level <= 0) continue;
      final phase = e.phaseOf(id, beat);
      final spec = e.spec;
      switch (spec.attribute) {
        case EffectAttribute.intensity:
          final w = EffectMath.wave(spec.waveform, phase,
              width: e.width,
              cycle: phase.floor(),
              salt: e._index[id]! + spec.seed);
          final v = spec.low + (spec.high - spec.low) * w;
          final from = base.intensity ?? 0;
          edit().intensity = from + (v - from) * e.level;
        case EffectAttribute.color:
          final c = EffectMath.color(spec.colors, spec.blend, phase);
          final from = base.color ?? Rgb.white;
          final k = e.level;
          edit().color = k >= 1
              ? c
              : Rgb(from.r + (c.r - from.r) * k, from.g + (c.g - from.g) * k,
                  from.b + (c.b - from.b) * k);
        case EffectAttribute.position:
          final travel = e.travelDeg[id] ?? defaultTravelDeg;
          final s = edit();
          final p = positionAt(
            spec,
            phase,
            centre: (pan: s.pan ?? 0.5, tilt: s.tilt ?? 0.5),
            travel: travel,
            limits: fixture.limits,
            level: e.level,
          );
          s
            ..pan = p.pan
            ..tilt = p.tilt;
      }
    }

    var scale = 1.0;
    for (final m in masters.values) {
      if (m.fixtureIds.contains(id)) scale *= m.level;
    }
    if (scale < 1) {
      final s = edit();
      if (s.intensity != null) s.intensity = s.intensity! * scale;
      // Raw dimmer values on the intensity channel are scaled by the
      // renderer through the master, which only covers the grand master;
      // group masters scale the programmer intensity, which is what the
      // controls and effects set.
    }
    return out ?? base;
  }

  /// Where a position effect puts a head at [phase]: [spec]'s shape around
  /// [centre], sized in degrees via [travel], and kept inside [limits] by
  /// shrinking the shape and moving its centre in, rather than flattening
  /// it against the edge.
  static ({double pan, double tilt}) positionAt(
    EffectSpec spec,
    double phase, {
    required ({double pan, double tilt}) centre,
    TravelDeg travel = defaultTravelDeg,
    PanTiltLimits limits = PanTiltLimits.none,
    double level = 1,
  }) {
    final o = EffectMath.shape(spec.shape, spec.waveform, phase, spec.path);
    double half(double sizeDeg, double travelDeg) =>
        travelDeg <= 0 ? 0 : sizeDeg / travelDeg / 2 * level;
    (double, double) fit(double c, double h, double min, double max) {
      if (max - min <= 2 * h) return ((min + max) / 2, (max - min) / 2);
      return (c.clamp(min + h, max - h).toDouble(), h);
    }

    final pr = limits.panRange;
    final (pc, ph) = fit(centre.pan, half(spec.panSizeDeg, travel.pan),
        math.max(0, pr.min), math.min(1, pr.max));
    final pan = pc + 2 * ph * o.pan;
    final tr = limits.tiltRangeAt(pan);
    final (tc, th) = fit(centre.tilt, half(spec.tiltSizeDeg, travel.tilt),
        math.max(0, tr.min), math.min(1, tr.max));
    return limits.clamp(pan, tc + 2 * th * o.tilt);
  }
}
