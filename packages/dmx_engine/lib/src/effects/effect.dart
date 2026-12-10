import 'dart:math' as math;

import '../fixtures/render.dart';

/// What an effect drives on each fixture.
enum EffectAttribute {
  /// Dimmer level between [EffectSpec.low] and [EffectSpec.high].
  intensity,

  /// Colour, moving through [EffectSpec.palette].
  color,

  /// Pan and tilt, tracing [EffectSpec.shape] around the fixture's current
  /// position.
  position,
}

/// The shape of one cycle, as a level from 0 to 1 over phase 0 to 1.
enum Waveform {
  /// Smooth up and down, starting at 0.
  sine,

  /// Straight up then straight down.
  triangle,

  /// 0 to 1, then snaps back (sawtooth).
  rampUp,

  /// 1 to 0, then snaps back.
  rampDown,

  /// On for [EffectSpec.width] of the cycle, then off. The classic chase.
  square,

  /// A new random level each cycle (sparkle).
  random,
}

/// Movement shapes for position effects. [path] follows
/// [EffectSpec.path], a custom shape made of points.
enum MotionShape { circle, figure8, panSweep, tiltSweep, path }

/// One point of a custom movement path: pan and tilt offsets from the
/// centre, each −0.5 to 0.5 of the effect's full swing.
class PathPoint {
  const PathPoint(this.pan, this.tilt);
  final double pan;
  final double tilt;

  List<double> toJson() => [pan, tilt];

  @override
  bool operator ==(Object other) =>
      other is PathPoint && other.pan == pan && other.tilt == tilt;

  @override
  int get hashCode => Object.hash(pan, tilt);
}

/// How the members of a group are ordered before phase is spread over them.
enum EffectOrder {
  /// Group order.
  forward,

  /// Group order backwards.
  reverse,

  /// From the middle of the group outwards (both halves together).
  centerOut,

  /// From both ends inwards.
  outsideIn,

  /// Shuffled, the same way every time for a given [EffectSpec.seed].
  random,
}

/// How [EffectAttribute.color] moves between palette colours.
enum ColorBlend {
  /// Hard cut from one colour to the next.
  step,

  /// Smooth crossfade through the palette.
  fade,
}

/// A description of a group effect: what it drives, the shape and speed of
/// the movement, and how it is spread across the fixtures.
///
/// Plain immutable data, JSON-friendly, so it can be saved in an event,
/// sent to the engine isolate, offered as a busk pad, or written by Claude
/// (see [EffectSpec.fromJson], which ignores unknown keys and fills
/// defaults).
///
/// Timing is in beats of the engine's tempo, so effects lock to the music
/// when the tempo comes from tap or beat detection.
class EffectSpec {
  const EffectSpec({
    required this.attribute,
    this.waveform = Waveform.sine,
    this.shape = MotionShape.circle,
    this.cycleBeats = 4,
    this.low = 0,
    this.high = 1,
    this.panSizeDeg = 30,
    this.tiltSizeDeg = 20,
    this.palette = const [],
    this.blend = ColorBlend.fade,
    this.spreadDeg = 0,
    this.spreadEven = false,
    this.offsetDeg = 0,
    this.wings = 1,
    this.blocks = 1,
    this.width,
    this.order = EffectOrder.forward,
    this.seed = 0,
    this.path = const [],
  });

  final EffectAttribute attribute;

  /// Points of a custom movement for [MotionShape.path], visited in order
  /// over one cycle and back to the first, straight lines between them.
  final List<PathPoint> path;

  /// Level shape for [EffectAttribute.intensity]. Sweeps use it for their
  /// travel too (sine is smooth, triangle is constant speed).
  final Waveform waveform;

  /// Movement for [EffectAttribute.position].
  final MotionShape shape;

  /// Length of one cycle in beats. 4 is one bar in 4/4.
  final double cycleBeats;

  /// Intensity range, 0–1.
  final double low;
  final double high;

  /// Position effect size: the full swing, edge to edge, in degrees of real
  /// pan and tilt (so mixed fixtures move the same amount).
  final double panSizeDeg;
  final double tiltSizeDeg;

  /// Colours for [EffectAttribute.color], in order. Empty means a rainbow.
  final List<Rgb> palette;
  final ColorBlend blend;

  /// Phase spread: how much later each fixture (or block) starts than the
  /// one before it, in degrees of the cycle. 0 is unison; 360 ÷ N spreads
  /// one cycle evenly across N fixtures (a wave, or a chase where each
  /// takes its turn); 180 alternates. Same convention as MagicQ and Titan.
  final double spreadDeg;

  /// When true, [spreadDeg] is ignored and the spread is 360 ÷ (number of
  /// steps) for whatever group the effect runs on, so one cycle always
  /// fits the group exactly. Handy for presets that don't know the group
  /// size.
  final bool spreadEven;

  /// Starting phase of the whole effect, in degrees. Use it to interlock
  /// two effects, e.g. colour peaking 180° after the dimmer.
  final double offsetDeg;

  /// Splits the group into this many mirrored parts, so a chase runs out
  /// from (or in to) the middle. 1 means no mirroring.
  final int wings;

  /// Neighbouring fixtures that move as one, e.g. 2 makes pairs.
  final int blocks;

  /// For [Waveform.square], the fraction of the cycle that is on. Null
  /// means one step's worth, so exactly one fixture (or block) is lit at a
  /// time in a full-spread chase.
  final double? width;

  final EffectOrder order;
  final int seed;

  /// The spread that puts one full cycle evenly across [steps] fixtures or
  /// blocks: 360 ÷ steps.
  static double evenSpread(int steps) => steps <= 0 ? 0 : 360 / steps;

  /// A rainbow, used when [palette] is empty.
  static const rainbow = [
    Rgb(1, 0, 0),
    Rgb(1, 1, 0),
    Rgb(0, 1, 0),
    Rgb(0, 1, 1),
    Rgb(0, 0, 1),
    Rgb(1, 0, 1),
  ];

  List<Rgb> get colors => palette.isEmpty ? rainbow : palette;

  EffectSpec copyWith({
    EffectAttribute? attribute,
    Waveform? waveform,
    MotionShape? shape,
    double? cycleBeats,
    double? low,
    double? high,
    double? panSizeDeg,
    double? tiltSizeDeg,
    List<Rgb>? palette,
    ColorBlend? blend,
    double? spreadDeg,
    bool? spreadEven,
    double? offsetDeg,
    int? wings,
    int? blocks,
    double? Function()? width,
    EffectOrder? order,
    int? seed,
    List<PathPoint>? path,
  }) =>
      EffectSpec(
        attribute: attribute ?? this.attribute,
        waveform: waveform ?? this.waveform,
        shape: shape ?? this.shape,
        cycleBeats: cycleBeats ?? this.cycleBeats,
        low: low ?? this.low,
        high: high ?? this.high,
        panSizeDeg: panSizeDeg ?? this.panSizeDeg,
        tiltSizeDeg: tiltSizeDeg ?? this.tiltSizeDeg,
        palette: palette ?? this.palette,
        blend: blend ?? this.blend,
        spreadDeg: spreadDeg ?? this.spreadDeg,
        spreadEven: spreadEven ?? this.spreadEven,
        offsetDeg: offsetDeg ?? this.offsetDeg,
        wings: wings ?? this.wings,
        blocks: blocks ?? this.blocks,
        width: width == null ? this.width : width(),
        order: order ?? this.order,
        seed: seed ?? this.seed,
        path: path ?? this.path,
      );

  Map<String, dynamic> toJson() => {
        'attribute': attribute.name,
        if (attribute == EffectAttribute.intensity) ...{
          'waveform': waveform.name,
          'low': low,
          'high': high,
          if (width != null) 'width': width,
        },
        if (attribute == EffectAttribute.position) ...{
          'shape': shape.name,
          'waveform': waveform.name,
          'panSizeDeg': panSizeDeg,
          'tiltSizeDeg': tiltSizeDeg,
          if (shape == MotionShape.path && path.isNotEmpty)
            'path': [for (final p in path) p.toJson()],
        },
        if (attribute == EffectAttribute.color) ...{
          if (palette.isNotEmpty)
            'palette': [
              for (final c in palette) [c.r, c.g, c.b],
            ],
          'blend': blend.name,
        },
        'cycleBeats': cycleBeats,
        if (spreadEven) 'spreadEven': true else 'spreadDeg': spreadDeg,
        if (offsetDeg != 0) 'offsetDeg': offsetDeg,
        if (wings != 1) 'wings': wings,
        if (blocks != 1) 'blocks': blocks,
        if (order != EffectOrder.forward) 'order': order.name,
        if (seed != 0) 'seed': seed,
      };

  /// Reads a spec, tolerating missing and unknown keys. Throws
  /// [FormatException] only when `attribute` is missing or unknown, or a
  /// value has the wrong type.
  factory EffectSpec.fromJson(Map json) {
    T pick<T extends Enum>(List<T> values, String key, T fallback) {
      final v = json[key];
      if (v == null) return fallback;
      for (final e in values) {
        if (e.name == v) return e;
      }
      throw FormatException('Unknown $key "$v"');
    }

    double num_(String key, double fallback, double min, double max) {
      final v = json[key];
      if (v == null) return fallback;
      if (v is! num || !v.isFinite) {
        throw FormatException('$key must be a number, got $v');
      }
      return v.toDouble().clamp(min, max);
    }

    int int_(String key, int fallback, int min, int max) =>
        num_(key, fallback.toDouble(), min.toDouble(), max.toDouble()).round();

    if (json['attribute'] == null) {
      throw const FormatException('Effect needs an attribute');
    }
    final palette = <Rgb>[];
    for (final c in (json['palette'] as List? ?? const [])) {
      if (c is String) {
        palette.add(Rgb.hex(c));
      } else {
        final l = c as List;
        palette.add(Rgb(
          (l[0] as num).toDouble().clamp(0, 1),
          (l[1] as num).toDouble().clamp(0, 1),
          (l[2] as num).toDouble().clamp(0, 1),
        ));
      }
    }
    return EffectSpec(
      attribute:
          pick(EffectAttribute.values, 'attribute', EffectAttribute.intensity),
      waveform: pick(Waveform.values, 'waveform', Waveform.sine),
      shape: pick(MotionShape.values, 'shape', MotionShape.circle),
      cycleBeats: num_('cycleBeats', 4, 0.125, 256),
      low: num_('low', 0, 0, 1),
      high: num_('high', 1, 0, 1),
      panSizeDeg: num_('panSizeDeg', 30, 0, 540),
      tiltSizeDeg: num_('tiltSizeDeg', 20, 0, 270),
      palette: palette,
      blend: pick(ColorBlend.values, 'blend', ColorBlend.fade),
      spreadDeg: num_('spreadDeg', 0, -360, 360),
      spreadEven: json['spreadEven'] == true,
      offsetDeg: num_('offsetDeg', 0, -360, 360),
      wings: int_('wings', 1, 1, 16),
      blocks: int_('blocks', 1, 1, 64),
      width: json['width'] == null ? null : num_('width', 0.5, 0.01, 1),
      order: pick(EffectOrder.values, 'order', EffectOrder.forward),
      seed: int_('seed', 0, 0, 1 << 30),
      path: [
        for (final p in (json['path'] as List? ?? const []).take(64))
          if (p is List && p.length >= 2 && p[0] is num && p[1] is num)
            PathPoint(
              (p[0] as num).toDouble().clamp(-0.5, 0.5),
              (p[1] as num).toDouble().clamp(-0.5, 0.5),
            ),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EffectSpec && _jsonEq(other.toJson(), toJson());

  @override
  int get hashCode => toJson().toString().hashCode;
}

bool _jsonEq(Map a, Map b) => a.toString() == b.toString();

/// Pure maths for effects: phase offsets across a group, waveforms and
/// fans. Shared by the engine's effect layer and anything that wants to
/// preview an effect (a busk pad, a 2D stage view).
abstract final class EffectMath {
  /// Phase offset (0–1 of a cycle) for each of [count] fixtures in group
  /// order, from [spec]'s order, wings, blocks, spread and offset. Also
  /// returns the number of distinct steps, which sizes a default chase
  /// width.
  static ({List<double> offsets, int steps}) offsets(
      int count, EffectSpec spec) {
    if (count == 0) return (offsets: const [], steps: 1);
    // Rank of each fixture in the chosen order (0 = first to fire).
    final rank = List<double>.filled(count, 0);
    final positions = List<int>.generate(count, (i) => i);
    switch (spec.order) {
      case EffectOrder.forward:
        break;
      case EffectOrder.reverse:
        positions.setAll(0, [for (var i = 0; i < count; i++) count - 1 - i]);
      case EffectOrder.random:
        positions.shuffle(math.Random(spec.seed));
      case EffectOrder.centerOut || EffectOrder.outsideIn:
        break;
    }
    final wings = spec.wings.clamp(1, count);
    final centered = spec.order == EffectOrder.centerOut ||
        spec.order == EffectOrder.outsideIn;
    var steps = 1;
    if (centered) {
      // Distance from the middle, halves mirrored.
      final mid = (count - 1) / 2;
      final maxD = mid.floor();
      for (var i = 0; i < count; i++) {
        final d = (i - mid).abs().floor();
        final block = d ~/ spec.blocks;
        rank[i] = (spec.order == EffectOrder.centerOut
                ? block
                : (maxD ~/ spec.blocks) - block)
            .toDouble();
      }
      steps = (maxD ~/ spec.blocks) + 1;
    } else {
      final wingSize = (count / wings).ceil();
      for (var slot = 0; slot < count; slot++) {
        final fixture = positions[slot];
        final wing = slot ~/ wingSize;
        var k = slot % wingSize;
        if (wing.isOdd) k = wingSize - 1 - k;
        rank[fixture] = (k ~/ spec.blocks).toDouble();
      }
      steps = ((wingSize - 1) ~/ spec.blocks) + 1;
    }
    final perStep =
        (spec.spreadEven ? EffectSpec.evenSpread(steps) : spec.spreadDeg) / 360;
    final base = spec.offsetDeg / 360;
    return (
      offsets: [for (final r in rank) _wrap(base - r * perStep)],
      steps: steps,
    );
  }

  /// [waveform]'s level at [phase] (0–1). [cycle] is the whole number of
  /// cycles so far, which seeds [Waveform.random].
  static double wave(Waveform waveform, double phase,
      {double width = 0.5, int cycle = 0, int salt = 0}) {
    final p = _wrap(phase);
    return switch (waveform) {
      Waveform.sine => 0.5 - 0.5 * math.cos(2 * math.pi * p),
      Waveform.triangle => p < 0.5 ? p * 2 : 2 - p * 2,
      Waveform.rampUp => p,
      Waveform.rampDown => 1 - p,
      Waveform.square => p < width ? 1.0 : 0.0,
      Waveform.random => _hash01(cycle * 7919 + salt * 104729),
    };
  }

  /// Pan and tilt offsets (each −0.5 to 0.5 of the full swing) of [shape]
  /// at [phase].
  static ({double pan, double tilt}) shape(
      MotionShape shape, Waveform waveform, double phase,
      [List<PathPoint> path = const []]) {
    final a = 2 * math.pi * _wrap(phase);
    double sweep() =>
        wave(waveform == Waveform.random ? Waveform.sine : waveform, phase) -
        0.5;
    return switch (shape) {
      MotionShape.circle => (pan: 0.5 * math.sin(a), tilt: 0.5 * math.cos(a)),
      MotionShape.figure8 => (
          pan: 0.5 * math.sin(a),
          tilt: 0.5 * math.sin(2 * a),
        ),
      MotionShape.panSweep => (pan: sweep(), tilt: 0.0),
      MotionShape.tiltSweep => (pan: 0.0, tilt: sweep()),
      MotionShape.path => _path(path, phase),
    };
  }

  /// Position along a closed path of [points] at [phase], at constant
  /// speed per segment.
  static ({double pan, double tilt}) _path(
      List<PathPoint> points, double phase) {
    if (points.isEmpty) return (pan: 0.0, tilt: 0.0);
    if (points.length == 1) {
      return (pan: points.first.pan, tilt: points.first.tilt);
    }
    final x = _wrap(phase) * points.length;
    final i = x.floor() % points.length;
    final a = points[i], b = points[(i + 1) % points.length];
    final t = x - x.floor();
    return (
      pan: a.pan + (b.pan - a.pan) * t,
      tilt: a.tilt + (b.tilt - a.tilt) * t
    );
  }

  /// Colour at [phase] through [colors].
  static Rgb color(List<Rgb> colors, ColorBlend blend, double phase) {
    if (colors.isEmpty) return Rgb.white;
    final x = _wrap(phase) * colors.length;
    final i = x.floor() % colors.length;
    if (blend == ColorBlend.step) return colors[i];
    final next = colors[(i + 1) % colors.length];
    final t = x - x.floor();
    final a = colors[i];
    return Rgb(a.r + (next.r - a.r) * t, a.g + (next.g - a.g) * t,
        a.b + (next.b - a.b) * t);
  }

  /// Static fan offsets for [count] fixtures: [width] spread evenly from
  /// −width/2 (first) to +width/2 (last). [mirror] makes a V instead, with
  /// the ends at +width/2 and the middle at −width/2.
  static List<double> fan(int count, double width, {bool mirror = false}) {
    if (count <= 1) return List.filled(count, 0);
    return [
      for (var i = 0; i < count; i++)
        mirror
            ? width * ((2 * i / (count - 1) - 1).abs() - 0.5)
            : width * (i / (count - 1) - 0.5),
    ];
  }

  static double _wrap(double x) => x - x.floorToDouble();

  static double _hash01(int n) {
    var h = n & 0x7fffffff;
    h = ((h >> 16) ^ h) * 0x45d9f3b & 0x7fffffff;
    h = ((h >> 16) ^ h) * 0x45d9f3b & 0x7fffffff;
    h = (h >> 16) ^ h;
    return (h & 0xffff) / 0xffff;
  }
}
