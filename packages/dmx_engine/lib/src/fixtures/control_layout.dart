import 'gobo_shake.dart';
import 'profile.dart';
import 'render.dart';

/// Where a control sits on a fixture's manual control page.
enum ControlSection {
  intensity('Intensity'),
  position('Position'),
  color('Colour'),
  gobo('Gobos'),
  prism('Prism'),
  beam('Focus, zoom and frost'),
  shutter('Shutter and strobe'),
  effects('Effects and macros'),
  speed('Speed'),
  special('Special functions'),
  other('Other');

  const ControlSection(this.title);
  final String title;

  static ControlSection? tryParse(String? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return null;
  }
}

/// The kind of widget a control needs.
enum ControlKind {
  /// One value across the whole range: dimmer, focus, zoom, speed.
  fader,

  /// Pan and tilt together on a 2D pad.
  xyPad,

  /// Additive colour emitters (red, green, blue, amber, white, UV): a colour
  /// picker plus one fader per emitter.
  colorMix,

  /// A colour or gobo wheel: one button per slot, plus the other ranges
  /// (rotation, shake, split colours).
  wheel,

  /// A channel split into ranges that each do something different: shutter,
  /// prism, macros, special functions. One choice per range, plus a fader
  /// within the chosen range when the value inside it matters.
  ranges,

  /// A gobo wheel that can shake its gobos: gobo buttons, a "shake"
  /// checkbox, a shake speed slider and one CW / stop / CCW rotate slider.
  /// The DMX values come from [ChannelControl.goboShake]. Channels: the
  /// wheel, then its gobo rotation channel when the mode has one.
  goboShake,
}

/// One choice on a [ControlKind.wheel] or [ControlKind.ranges] control.
class RangeOption {
  const RangeOption({
    required this.capability,
    required this.label,
    this.slotColor,
    this.slotGobo,
    this.isSlot = false,
  });

  final Capability capability;
  final String label;

  /// For colour wheel slots: the colour of the filter.
  final Rgb? slotColor;

  /// For gobo wheel slots: the drawing to show (see [WheelSlot.gobo]).
  final String? slotGobo;

  /// True for whole wheel slots (not rotation, shake or split colours).
  final bool isSlot;

  int get start => capability.start;
  int get end => capability.end;

  /// The DMX value sent when this option is picked: the middle of the
  /// range, so a speed range starts at a medium speed.
  int get value => capability.midpoint;

  bool get isProportional => capability.isProportional;

  bool contains(int v) => v >= start && v <= end;
}

/// One control on a fixture's manual control page.
class ChannelControl {
  ChannelControl({
    required this.kind,
    required this.section,
    required this.label,
    required this.channels,
    required this.offsets,
    this.options = const [],
    this.is16Bit = false,
    this.goboShake,
    this.parts = const [],
  });

  final ControlKind kind;
  final ControlSection section;
  final String label;

  /// The logical channels this control drives: one for most controls; pan
  /// then tilt for [ControlKind.xyPad]; every emitter for
  /// [ControlKind.colorMix].
  final List<ChannelDef> channels;

  /// 0-based offsets from the fixture's start address of each channel's
  /// coarse byte, in the same order as [channels].
  final List<int> offsets;

  /// For wheel and ranges controls.
  final List<RangeOption> options;

  /// True when the mode carries a fine byte for the (first) channel.
  final bool is16Bit;

  /// For [ControlKind.goboShake]: turns gobo, shake and rotate settings
  /// into DMX values.
  final GoboShake? goboShake;

  /// For [ControlKind.goboShake]: the plain wheel (and rotation) controls
  /// it replaces, for every range the simple control leaves out (index
  /// angles, wheel scroll on a rotating wheel).
  final List<ChannelControl> parts;

  ChannelDef get channel => channels.first;

  /// Special-function channels: resets, lamp, dimmer modes. The UI should
  /// guard these.
  bool get isProtected => channels.any((c) => c.isProtected);

  /// The option covering DMX value [v], if any.
  RangeOption? optionAt(int v) {
    for (final o in options) {
      if (o.contains(v)) return o;
    }
    return null;
  }
}

class ControlGroup {
  ControlGroup(this.section, this.controls);
  final ControlSection section;
  final List<ChannelControl> controls;
}

/// A fixture's manual control page, derived from its profile and mode.
///
/// Nothing here is fixture-specific: a new fixture only needs a profile.
/// The rules, in order:
///
/// 1. A `djrizz.controls` hint in the profile wins.
/// 2. Dimmer → fader. Pan + tilt → XY pad. Colour emitters → colour mixer.
/// 3. A channel with wheel slots → wheel buttons.
/// 4. A channel with one capability across 0–255 → fader.
/// 5. Anything else → range choices.
///
/// Sections follow the capability types (gobo and prism → beam, strobe →
/// shutter, and so on). Special-function channels always go last.
class FixtureControlLayout {
  FixtureControlLayout._(this.profile, this.mode, this.groups);

  final FixtureProfile profile;
  final FixtureMode mode;
  final List<ControlGroup> groups;

  Iterable<ChannelControl> get controls => groups.expand((g) => g.controls);

  factory FixtureControlLayout.of(FixtureProfile profile, FixtureMode mode) {
    // Coarse offset and fine presence of each logical channel in this mode.
    final coarse = <String, int>{};
    final fine = <String>{};
    final order = <ChannelDef>[];
    for (var i = 0; i < mode.slots.length; i++) {
      final slot = mode.slots[i];
      if (slot == null) continue;
      if (slot.byte == 0) {
        coarse[slot.channel.key] = i;
        order.add(slot.channel);
      } else {
        fine.add(slot.channel.key);
      }
    }

    final controls = <ChannelControl>[];
    ChannelDef? pan;
    ChannelDef? tilt;
    final emitters = <ChannelDef>[];

    for (final c in order) {
      final hint = profile.controlHints[c.key];
      if (hint?.hidden ?? false) continue;
      final forced = hint?.control;
      if (forced == null) {
        if (c.role == ChannelRole.pan && pan == null) {
          pan = c;
          continue;
        }
        if (c.role == ChannelRole.tilt && tilt == null) {
          tilt = c;
          continue;
        }
        if (c.role == ChannelRole.colorIntensity) {
          emitters.add(c);
          continue;
        }
      }
      controls.add(_channelControl(
          profile, c, hint, coarse[c.key]!, fine.contains(c.key)));
    }

    if (pan != null && tilt != null) {
      controls.add(ChannelControl(
        kind: ControlKind.xyPad,
        section: ControlSection.position,
        label: 'Pan / tilt',
        channels: [pan, tilt],
        offsets: [coarse[pan.key]!, coarse[tilt.key]!],
        is16Bit: fine.contains(pan.key) || fine.contains(tilt.key),
      ));
    } else {
      for (final c in [pan, tilt].whereType<ChannelDef>()) {
        controls.add(_channelControl(profile, c, profile.controlHints[c.key],
            coarse[c.key]!, fine.contains(c.key)));
      }
    }

    if (emitters.isNotEmpty) {
      controls.add(ChannelControl(
        kind: ControlKind.colorMix,
        section: ControlSection.color,
        label: 'Colour mix',
        channels: emitters,
        offsets: [for (final e in emitters) coarse[e.key]!],
      ));
    }

    _mergeGoboShake(controls);

    final groups = <ControlGroup>[
      for (final section in ControlSection.values)
        if (controls.any((c) => c.section == section))
          ControlGroup(section, [
            for (final c in controls)
              if (c.section == section) c,
          ]),
    ];
    // Within a group keep the mode's channel order.
    for (final g in groups) {
      g.controls.sort((a, b) => a.offsets.first.compareTo(b.offsets.first));
    }
    return FixtureControlLayout._(profile, mode, groups);
  }

  /// Replaces each gobo wheel that can shake (and the gobo rotation
  /// channel that goes with it) by one [ControlKind.goboShake] control.
  static void _mergeGoboShake(List<ChannelControl> controls) {
    bool single(ChannelControl c) =>
        c.channels.length == 1 &&
        (c.kind == ControlKind.wheel || c.kind == ControlKind.ranges);
    final wheels = [
      for (final c in controls)
        if (single(c) &&
            c.kind == ControlKind.wheel &&
            c.section == ControlSection.gobo &&
            GoboShake.hasShake(c.channel))
          c,
    ];
    if (wheels.isEmpty) return;
    final rotations = [
      for (final c in controls)
        if (single(c) &&
            c.channel.capabilities.isNotEmpty &&
            c.channel.capabilities.every((x) => x.type == 'WheelSlotRotation'))
          c,
    ];
    final used = <ChannelControl>{};
    for (final w in wheels) {
      final free = [
        for (final r in rotations)
          if (!used.contains(r)) r,
      ];
      final pairedDef = GoboShake.pairRotation(
          w.channel,
          [for (final r in free) r.channel],
          [for (final x in wheels) x.channel]);
      final model = GoboShake.of(w.channel, rotation: pairedDef);
      if (model == null) continue;
      final rot = model.rotation == null
          ? null
          : free.firstWhere((r) => identical(r.channel, model.rotation));
      if (rot != null) used.add(rot);
      final merged = ChannelControl(
        kind: ControlKind.goboShake,
        section: ControlSection.gobo,
        label: w.label,
        channels: [w.channel, if (rot != null) rot.channel],
        offsets: [w.offsets.first, if (rot != null) rot.offsets.first],
        options: w.options,
        goboShake: model,
        parts: [w, if (rot != null) rot],
      );
      controls[controls.indexOf(w)] = merged;
      if (rot != null) controls.remove(rot);
    }
  }

  static ChannelControl _channelControl(FixtureProfile profile, ChannelDef c,
      ControlHint? hint, int offset, bool is16Bit) {
    final types = c.capabilities.map((x) => x.type).toSet();
    final hasSlots = types.contains('WheelSlot');
    final single = c.capabilities.length == 1;

    ControlKind kind;
    switch (hint?.control) {
      case 'fader':
        kind = ControlKind.fader;
      case 'wheel':
        kind = ControlKind.wheel;
      case 'ranges':
        kind = ControlKind.ranges;
      default:
        if (c.role == ChannelRole.intensity && single) {
          kind = ControlKind.fader;
        } else if (hasSlots) {
          kind = ControlKind.wheel;
        } else if (single) {
          kind = ControlKind.fader;
        } else {
          kind = ControlKind.ranges;
        }
    }

    // One button per wheel slot. Repeats (e.g. a half-colour section that
    // shows the same filter again) go in the menu with the other ranges.
    return ChannelControl(
      kind: kind,
      section: ControlSection.tryParse(hint?.section) ?? _sectionFor(c),
      label: hint?.label ?? c.name,
      channels: [c],
      offsets: [offset],
      is16Bit: is16Bit,
      options: kind == ControlKind.fader
          ? const []
          : [
              for (final cap in c.capabilities)
                RangeOption(
                  capability: cap,
                  label: _optionLabel(profile, cap, _firstSlotRange(c, cap)),
                  isSlot: _firstSlotRange(c, cap),
                  slotColor: _slotColor(profile, cap),
                  slotGobo: _slot(profile, cap)?.gobo,
                ),
            ],
    );
  }

  /// Slot buttons show just the slot name; notes go in the menu entries.
  static String _optionLabel(
      FixtureProfile profile, Capability cap, bool slot) {
    final label = cap.describe(profile);
    final note = cap.comment;
    if (slot && note != null && label.endsWith(' ($note)')) {
      return label.substring(0, label.length - note.length - 3);
    }
    return label;
  }

  /// True for the first whole-slot range of [cap]'s slot on [c]: one
  /// button per slot. Repeats (a half-colour section showing the same
  /// filter again) go in the menu with the other ranges.
  static bool _firstSlotRange(ChannelDef c, Capability cap) =>
      cap.type == 'WheelSlot' &&
      cap.slotNumber != null &&
      cap.slotNumber == cap.slotNumber!.roundToDouble() &&
      identical(
          c.capabilities.firstWhere(
              (x) => x.type == 'WheelSlot' && x.slotNumber == cap.slotNumber),
          cap);

  static ControlSection _sectionFor(ChannelDef c) {
    switch (c.role) {
      case ChannelRole.maintenance:
        return ControlSection.special;
      case ChannelRole.intensity:
        return ControlSection.intensity;
      case ChannelRole.pan:
      case ChannelRole.tilt:
        return ControlSection.position;
      case ChannelRole.colorIntensity:
      case ChannelRole.colorWheel:
        return ControlSection.color;
      case ChannelRole.shutter:
        return ControlSection.shutter;
      case ChannelRole.other:
        break;
    }
    // Most common meaningful capability type decides.
    final counts = <ControlSection, int>{};
    for (final cap in c.capabilities) {
      final s = switch (cap.type) {
        'WheelSlot' ||
        'WheelShake' ||
        'WheelRotation' ||
        'WheelSlotRotation' =>
          ControlSection.gobo,
        'Prism' || 'PrismRotation' => ControlSection.prism,
        'Focus' ||
        'Zoom' ||
        'Iris' ||
        'Frost' ||
        'BeamAngle' =>
          ControlSection.beam,
        'ColorPreset' || 'ColorTemperature' => ControlSection.color,
        'Effect' ||
        'EffectSpeed' ||
        'EffectDuration' ||
        'SoundSensitivity' =>
          ControlSection.effects,
        'PanTiltSpeed' => ControlSection.speed,
        'ShutterStrobe' || 'StrobeSpeed' => ControlSection.shutter,
        _ => null,
      };
      if (s != null) counts[s] = (counts[s] ?? 0) + 1;
    }
    if (counts.isEmpty) return ControlSection.other;
    // Prism macros and the like belong with the prism.
    if (c.capabilities
        .any((x) => x.type == 'Prism' || x.type == 'PrismRotation')) {
      return ControlSection.prism;
    }
    return (counts.entries.toList()..sort((a, b) => b.value - a.value))
        .first
        .key;
  }

  /// The wheel slot a whole-slot [cap] selects, or null.
  static WheelSlot? _slot(FixtureProfile profile, Capability cap) {
    if (cap.type != 'WheelSlot') return null;
    final n = cap.slotNumber;
    final wheel = profile.wheels[cap.wheel];
    if (n == null || wheel == null || n != n.floorToDouble()) return null;
    final i = n.floor();
    if (i < 1 || i > wheel.slots.length) return null;
    return wheel.slots[i - 1];
  }

  static Rgb? _slotColor(FixtureProfile profile, Capability cap) {
    if (cap.type != 'WheelSlot') return null;
    final n = cap.slotNumber;
    final wheel = profile.wheels[cap.wheel];
    if (n == null || wheel == null) return null;
    final i = n.floor();
    if (i < 1 || i > wheel.slots.length) return null;
    final slot = wheel.slots[i - 1];
    if (slot.colors.isNotEmpty) return Rgb.hex(slot.colors.first);
    if (slot.type == 'Open') return Rgb.white;
    return null;
  }
}
