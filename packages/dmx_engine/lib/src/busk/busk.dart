import 'dart:math';

import '../fixtures/patch.dart';
import '../fixtures/profile.dart';
import '../fixtures/render.dart';

/// The live busking layer: effects, flash, strobe and per-fixture masters
/// that sit on top of the programmer. The app sends a whole [BuskState]
/// whenever something changes; the engine keeps the clock, so effects stay
/// smooth however busy the UI is.

/// What an effect moves.
enum BuskEffectFamily { intensity, color, position }

/// The built-in effects. Each one is generic across the rig: intensity and
/// colour effects work on every fixture, position effects on fixtures with
/// pan and tilt.
enum BuskEffectKind {
  /// Smooth sine wave on intensity.
  pulse(BuskEffectFamily.intensity, 'Pulse'),

  /// One fixture at a time, in group order.
  chase(BuskEffectFamily.intensity, 'Chase'),

  /// Snap on then fade out, once per cycle. Good on the beat.
  hit(BuskEffectFamily.intensity, 'Hit'),

  /// Random fixtures on each step.
  sparkle(BuskEffectFamily.intensity, 'Sparkle'),

  /// Hue cycles round the colour wheel.
  rainbow(BuskEffectFamily.color, 'Rainbow'),

  /// Steps through the effect's colours.
  colorChase(BuskEffectFamily.color, 'Colour chase'),

  circle(BuskEffectFamily.position, 'Circle'),
  figure8(BuskEffectFamily.position, 'Figure 8'),

  /// Pan side to side.
  panSweep(BuskEffectFamily.position, 'Pan sweep'),

  /// Tilt up and down (ballyhoo-style when phase is spread).
  tiltSweep(BuskEffectFamily.position, 'Tilt sweep');

  const BuskEffectKind(this.family, this.label);
  final BuskEffectFamily family;
  final String label;
}

/// One running effect. Immutable, so it can be sent to the engine isolate.
class BuskEffect {
  const BuskEffect({
    required this.id,
    required this.kind,
    required this.fixtureIds,
    this.rateBeats = 4,
    this.size = 1,
    this.spread = 1,
    this.colors = const [],
  });

  final String id;
  final BuskEffectKind kind;

  /// In order: chases and phase spread follow this order.
  final List<String> fixtureIds;

  /// Beats per cycle at speed master 1. 4 = one cycle per bar.
  final double rateBeats;

  /// 0–1: depth of an intensity effect, or how far a position effect moves.
  final double size;

  /// 0–1: how far apart in phase the fixtures are. 0 = all together, 1 =
  /// evenly spread over one cycle.
  final double spread;

  /// For [BuskEffectKind.colorChase]. Rainbow ignores it.
  final List<Rgb> colors;

  BuskEffect copyWith({
    List<String>? fixtureIds,
    double? rateBeats,
    double? size,
    double? spread,
    List<Rgb>? colors,
  }) =>
      BuskEffect(
        id: id,
        kind: kind,
        fixtureIds: fixtureIds ?? this.fixtureIds,
        rateBeats: rateBeats ?? this.rateBeats,
        size: size ?? this.size,
        spread: spread ?? this.spread,
        colors: colors ?? this.colors,
      );
}

/// Everything the busk layer needs. Immutable; the app sends a new one on
/// every change.
class BuskState {
  const BuskState({
    this.bpm = 120,
    this.speed = 1,
    this.size = 1,
    this.levels = const {},
    this.flash = const {},
    this.strobe = const {},
    this.strobeHz = 3,
    this.strobeUnlocked = false,
    this.effects = const [],
  });

  /// Tempo. Effects run in beats, so they follow the BPM.
  final double bpm;

  /// Speed master: multiplies every effect's rate. 1 = as programmed.
  final double speed;

  /// Size master: scales every effect's size.
  final double size;

  /// Per-fixture level (group masters, already combined by the app). A
  /// fixture not listed is at full.
  final Map<String, double> levels;

  /// Fixtures held at full while a flash button is down.
  final Set<String> flash;

  /// Fixtures strobing.
  final Set<String> strobe;

  /// Strobe rate. Capped at [strobeSafeHz] unless [strobeUnlocked].
  final double strobeHz;

  /// Lifts the photosensitive-safety cap to [strobeMaxHz].
  final bool strobeUnlocked;

  final List<BuskEffect> effects;

  /// Flashes per second allowed without an explicit unlock (common
  /// photosensitive epilepsy guidance is 3 or fewer).
  static const strobeSafeHz = 3.0;

  /// The fastest strobe a 40 Hz frame rate can render cleanly.
  static const strobeMaxHz = 12.0;

  double get effectiveStrobeHz =>
      strobeHz.clamp(0.5, strobeUnlocked ? strobeMaxHz : strobeSafeHz);

  bool get isIdle =>
      effects.isEmpty && flash.isEmpty && strobe.isEmpty && levels.isEmpty;

  BuskState copyWith({
    double? bpm,
    double? speed,
    double? size,
    Map<String, double>? levels,
    Set<String>? flash,
    Set<String>? strobe,
    double? strobeHz,
    bool? strobeUnlocked,
    List<BuskEffect>? effects,
  }) =>
      BuskState(
        bpm: bpm ?? this.bpm,
        speed: speed ?? this.speed,
        size: size ?? this.size,
        levels: levels ?? this.levels,
        flash: flash ?? this.flash,
        strobe: strobe ?? this.strobe,
        strobeHz: strobeHz ?? this.strobeHz,
        strobeUnlocked: strobeUnlocked ?? this.strobeUnlocked,
        effects: effects ?? this.effects,
      );
}

/// Runs the busk layer inside the engine: keeps beat time and each
/// effect's phase, and turns a fixture's programmer state into what goes
/// out this frame.
class BuskRunner {
  BuskState state = const BuskState();

  /// Beats since start, at the current BPM (not scaled by speed).
  double beats = 0;

  /// Seconds since start, for the strobe.
  double seconds = 0;

  /// Each effect's position in its cycle, 0–1, by effect id. Phase is
  /// integrated (not computed from absolute time), so changing BPM or
  /// speed never makes an effect jump.
  final Map<String, double> _phase = {};

  double _strobePhase = 0;

  void setState(BuskState s) {
    state = s;
    final ids = {for (final e in s.effects) e.id};
    _phase.removeWhere((id, _) => !ids.contains(id));
  }

  /// Snaps the beat to "now": the next frame is beat 0 of a bar, and every
  /// effect restarts its cycle. Tap tempo and beat detection call this.
  void resync() {
    beats = 0;
    _phase.clear();
  }

  /// Nudges phase so a beat lands now, without restarting cycles: rounds
  /// beat time to the nearest whole beat and moves effects by the same
  /// amount.
  void beat() {
    final nearest = beats.roundToDouble();
    final shift = nearest - beats;
    beats = nearest;
    final rate = state.speed;
    for (final e in state.effects) {
      final p = _phase[e.id];
      if (p == null) continue;
      _phase[e.id] = (p + shift * rate / e.rateBeats) % 1;
    }
  }

  /// Moves time on by [dt] seconds.
  void advance(double dt) {
    if (dt <= 0) return;
    seconds += dt;
    final beatDt = dt * state.bpm / 60;
    beats += beatDt;
    for (final e in state.effects) {
      final rate = e.rateBeats <= 0 ? 1.0 : e.rateBeats;
      _phase[e.id] = ((_phase[e.id] ?? 0) + beatDt * state.speed / rate) % 1;
    }
    _strobePhase = (_strobePhase + dt * state.effectiveStrobeHz) % 1;
  }

  /// The phase of effect [id], for the UI and tests.
  double phaseOf(String id) => _phase[id] ?? 0;

  /// Whether a strobing fixture is lit this frame.
  bool get strobeOn => _strobePhase < 0.3;

  /// [base] with the busk layer applied, for fixture [f]. Returns [base]
  /// itself when nothing touches the fixture.
  FixtureState apply(PatchedFixture f, FixtureState base) {
    final id = f.id;
    final level = state.levels[id];
    final flash = state.flash.contains(id);
    final strobe = state.strobe.contains(id);
    final effects = [
      for (final e in state.effects)
        if (e.fixtureIds.contains(id)) e,
    ];
    if (level == null && !flash && !strobe && effects.isEmpty) return base;

    final s = base.copy();
    for (final e in effects) {
      final i = e.fixtureIds.indexOf(id);
      final n = e.fixtureIds.length;
      final offset = n <= 1 ? 0.0 : e.spread.clamp(0.0, 1.0) * i / n;
      final phase = (phaseOf(e.id) - offset) % 1;
      final size = (e.size * state.size).clamp(0.0, 1.0);
      switch (e.kind.family) {
        case BuskEffectFamily.intensity:
          final hi = (s.intensity ?? 0) > 0 ? s.intensity! : 1.0;
          final w = _intensityWave(e, i, n, phase);
          s.intensity = hi * (1 - size + size * w);
        case BuskEffectFamily.color:
          s.color = _color(e, phase, i, n);
          if ((s.intensity ?? 0) == 0) s.intensity = 1;
        case BuskEffectFamily.position:
          if (!_hasPanTilt(f)) break;
          final (dp, dt) = _shape(e.kind, phase);
          final cp = s.pan ?? 0.5;
          final ct = s.tilt ?? 0.5;
          s.pan = (cp + dp * size * _panAmp).clamp(0.0, 1.0);
          s.tilt = (ct + dt * size * _tiltAmp).clamp(0.0, 1.0);
      }
    }
    if (level != null) s.intensity = (s.intensity ?? 0) * level.clamp(0, 1);
    if (flash) s.intensity = 1;
    if (strobe) {
      final on = strobeOn;
      if (on && (s.intensity ?? 0) == 0) s.intensity = 1;
      if (!on) s.intensity = 0;
    }
    return s;
  }

  /// Pan amplitude at size 1, as a fraction of the fixture's full pan
  /// (about 80 degrees either way on a 540-degree mover).
  static const _panAmp = 0.15;

  /// Tilt amplitude at size 1 (about 40 degrees either way on 270).
  static const _tiltAmp = 0.15;

  static bool _hasPanTilt(PatchedFixture f) =>
      f.mode.slots.any((s) => s != null && s.channel.role == ChannelRole.pan);

  double _intensityWave(BuskEffect e, int i, int n, double phase) {
    switch (e.kind) {
      case BuskEffectKind.pulse:
        return 0.5 - 0.5 * cos(2 * pi * phase);
      case BuskEffectKind.hit:
        // On at the start of the cycle, then a quick exponential fade.
        return exp(-phase * 6);
      case BuskEffectKind.chase:
        // The cycle is split into n steps; the fixture whose step it is
        // is on. With spread at 0 everyone flashes together.
        if (n <= 1 || e.spread == 0) return phase < 0.5 ? 1 : 0;
        return phase < 1 / n ? 1 : 0;
      case BuskEffectKind.sparkle:
        final step =
            (phaseOf(e.id) * 8).floor() + (beats / e.rateBeats).floor() * 8;
        return _hash(step * 131 + i * 7919) < 0.35 ? 1 : 0;
      default:
        return 1;
    }
  }

  Rgb _color(BuskEffect e, double phase, int i, int n) {
    if (e.kind == BuskEffectKind.colorChase && e.colors.isNotEmpty) {
      final k = (phase * e.colors.length).floor() % e.colors.length;
      return e.colors[k];
    }
    return hsv(phase * 360, 1, 1);
  }

  static (double, double) _shape(BuskEffectKind kind, double phase) {
    final a = 2 * pi * phase;
    return switch (kind) {
      BuskEffectKind.circle => (sin(a), cos(a)),
      BuskEffectKind.figure8 => (sin(a), sin(2 * a)),
      BuskEffectKind.panSweep => (sin(a), 0.0),
      BuskEffectKind.tiltSweep => (0.0, sin(a)),
      _ => (0.0, 0.0),
    };
  }

  static double _hash(int x) {
    var h = x * 0x9E3779B1;
    h = (h ^ (h >> 15)) * 0x85EBCA77;
    h = h ^ (h >> 13);
    return (h & 0xffff) / 0xffff;
  }
}

/// HSV (hue in degrees, s and v 0–1) to RGB.
Rgb hsv(double h, double s, double v) {
  final hh = (h % 360) / 60;
  final c = v * s;
  final x = c * (1 - ((hh % 2) - 1).abs());
  final m = v - c;
  final (r, g, b) = switch (hh.floor()) {
    0 => (c, x, 0.0),
    1 => (x, c, 0.0),
    2 => (0.0, c, x),
    3 => (0.0, x, c),
    4 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  return Rgb(r + m, g + m, b + m);
}

/// Tap tempo: averages the gaps between recent taps. Pure, so it's tested
/// without a clock.
class TapTempo {
  TapTempo({this.maxTaps = 6, this.timeout = const Duration(seconds: 2)});

  final int maxTaps;

  /// A gap longer than this starts a new tap sequence.
  final Duration timeout;

  final List<Duration> _taps = [];

  /// Records a tap at [at] (time since any fixed origin). Returns the new
  /// BPM once there are at least two taps in the sequence, else null.
  double? tap(Duration at) {
    if (_taps.isNotEmpty && at - _taps.last > timeout) _taps.clear();
    if (_taps.isNotEmpty && at <= _taps.last) return null;
    _taps.add(at);
    if (_taps.length > maxTaps) _taps.removeAt(0);
    if (_taps.length < 2) return null;
    final span = (_taps.last - _taps.first).inMicroseconds / 1e6;
    final bpm = 60 * (_taps.length - 1) / span;
    return bpm.clamp(30.0, 300.0);
  }

  int get count => _taps.length;
}
