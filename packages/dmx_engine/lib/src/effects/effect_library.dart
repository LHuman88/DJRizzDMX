import '../fixtures/render.dart';
import 'effect.dart';

/// A named effect, ready to run on a group: a busk pad, a saved preset, or
/// one of [EffectLibrary.builtins].
class EffectPreset {
  const EffectPreset({
    required this.id,
    required this.name,
    required this.spec,
    this.groupId,
  });

  final String id;
  final String name;
  final EffectSpec spec;

  /// The group it was saved for, if any. Built-ins have none and run on
  /// whatever group is picked.
  final String? groupId;

  EffectPreset copyWith({String? name, EffectSpec? spec}) => EffectPreset(
        id: id,
        name: name ?? this.name,
        spec: spec ?? this.spec,
        groupId: groupId,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (groupId != null) 'group': groupId,
        'spec': spec.toJson(),
      };

  factory EffectPreset.fromJson(Map json) => EffectPreset(
        id: json['id'] as String,
        name: json['name'] as String,
        groupId: json['group'] as String?,
        spec: EffectSpec.fromJson(json['spec'] as Map),
      );
}

/// Ready-made effects that work on any group. Names are stable, so other
/// screens (busk pads, AI Busk) can refer to them.
abstract final class EffectLibrary {
  static const pulse = EffectPreset(
    id: 'pulse',
    name: 'Pulse',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      waveform: Waveform.rampDown,
      cycleBeats: 1,
      low: 0.1,
    ),
  );

  static const breathe = EffectPreset(
    id: 'breathe',
    name: 'Breathe',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      cycleBeats: 8,
      low: 0.6,
    ),
  );

  static const dimmerChase = EffectPreset(
    id: 'dimmer-chase',
    name: 'Dimmer chase',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      waveform: Waveform.square,
      cycleBeats: 2,
      spreadEven: true,
    ),
  );

  static const bounceChase = EffectPreset(
    id: 'centre-out-chase',
    name: 'Centre-out chase',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      waveform: Waveform.square,
      cycleBeats: 2,
      spreadEven: true,
      order: EffectOrder.centerOut,
    ),
  );

  static const alternate = EffectPreset(
    id: 'alternate',
    name: 'Odd/even flip',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      waveform: Waveform.square,
      cycleBeats: 2,
      spreadDeg: 180,
      width: 0.5,
    ),
  );

  static const sparkle = EffectPreset(
    id: 'sparkle',
    name: 'Sparkle',
    spec: EffectSpec(
      attribute: EffectAttribute.intensity,
      waveform: Waveform.random,
      cycleBeats: 0.5,
      low: 0.05,
      spreadDeg: 37,
    ),
  );

  static const rainbow = EffectPreset(
    id: 'rainbow',
    name: 'Rainbow wave',
    spec: EffectSpec(
      attribute: EffectAttribute.color,
      cycleBeats: 16,
      spreadEven: true,
    ),
  );

  static const colorChase = EffectPreset(
    id: 'colour-chase',
    name: 'Red/blue chase',
    spec: EffectSpec(
      attribute: EffectAttribute.color,
      cycleBeats: 2,
      palette: [Rgb(1, 0, 0), Rgb(0, 0, 1)],
      blend: ColorBlend.step,
      spreadDeg: 180,
    ),
  );

  static const circle = EffectPreset(
    id: 'circle',
    name: 'Circle',
    spec: EffectSpec(
      attribute: EffectAttribute.position,
      shape: MotionShape.circle,
      cycleBeats: 8,
      panSizeDeg: 40,
      tiltSizeDeg: 25,
      spreadEven: true,
    ),
  );

  static const figure8 = EffectPreset(
    id: 'figure-8',
    name: 'Figure-8',
    spec: EffectSpec(
      attribute: EffectAttribute.position,
      shape: MotionShape.figure8,
      cycleBeats: 8,
      panSizeDeg: 60,
      tiltSizeDeg: 20,
    ),
  );

  static const panSweep = EffectPreset(
    id: 'pan-sweep',
    name: 'Pan sweep',
    spec: EffectSpec(
      attribute: EffectAttribute.position,
      shape: MotionShape.panSweep,
      cycleBeats: 8,
      panSizeDeg: 90,
      spreadDeg: 180,
    ),
  );

  static const tiltSweep = EffectPreset(
    id: 'tilt-sweep',
    name: 'Ballyhoo',
    spec: EffectSpec(
      attribute: EffectAttribute.position,
      shape: MotionShape.tiltSweep,
      waveform: Waveform.triangle,
      cycleBeats: 4,
      tiltSizeDeg: 50,
      spreadEven: true,
      wings: 2,
    ),
  );

  static const builtins = [
    pulse,
    breathe,
    dimmerChase,
    bounceChase,
    alternate,
    sparkle,
    rainbow,
    colorChase,
    circle,
    figure8,
    panSweep,
    tiltSweep,
  ];

  static EffectPreset? byId(String id) {
    for (final p in builtins) {
      if (p.id == id) return p;
    }
    return null;
  }
}
