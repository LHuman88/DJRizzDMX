import 'dart:convert';

/// A fixture definition, loaded from Open Fixture Library (OFL) style JSON.
///
/// DJRizzDMX reads the subset of the OFL schema it needs: `availableChannels`
/// with `capability`/`capabilities`, `fineChannelAliases`, `defaultValue`,
/// `wheels` and `modes`. Profiles can carry an extra `"djrizz"` object for
/// app-specific notes; OFL tools ignore it.
class FixtureProfile {
  FixtureProfile({
    required this.key,
    required this.manufacturer,
    required this.name,
    required this.categories,
    required this.channels,
    required this.modes,
    required this.wheels,
    this.notes = const [],
    this.controlHints = const {},
  });

  /// Stable id, e.g. `adj/focus-hybrid`.
  final String key;
  final String manufacturer;
  final String name;
  final List<String> categories;
  final Map<String, ChannelDef> channels;
  final List<FixtureMode> modes;
  final Map<String, Wheel> wheels;
  final List<String> notes;

  /// Optional per-channel UI hints from `djrizz.controls`, keyed by channel
  /// key. See [ControlHint]. Most profiles need none: controls are derived
  /// from the capabilities.
  final Map<String, ControlHint> controlHints;

  String get displayName => '$manufacturer $name';

  FixtureMode mode(String nameOrShortName) => modes.firstWhere(
        (m) => m.name == nameOrShortName || m.shortName == nameOrShortName,
        orElse: () =>
            throw ArgumentError('No mode "$nameOrShortName" in $displayName '
                '(has ${modes.map((m) => m.shortName).join(', ')})'),
      );

  factory FixtureProfile.fromJson(String key, Map<String, dynamic> json) {
    final channels = <String, ChannelDef>{};
    final fineToCoarse = <String, (String, int)>{};
    final raw = (json['availableChannels'] as Map).cast<String, dynamic>();
    for (final entry in raw.entries) {
      final def = ChannelDef.fromJson(entry.key, entry.value as Map);
      channels[def.key] = def;
      for (var i = 0; i < def.fineChannelAliases.length; i++) {
        fineToCoarse[def.fineChannelAliases[i]] = (def.key, i + 1);
      }
    }
    final wheels = <String, Wheel>{};
    final rawWheels = (json['wheels'] as Map?)?.cast<String, dynamic>() ?? {};
    for (final e in rawWheels.entries) {
      wheels[e.key] = Wheel.fromJson(e.key, e.value as Map);
    }
    final modes = <FixtureMode>[];
    for (final m in (json['modes'] as List).cast<Map>()) {
      final slots = <ModeSlot?>[];
      for (final c in (m['channels'] as List)) {
        if (c == null) {
          slots.add(null);
          continue;
        }
        final ref = c as String;
        if (channels.containsKey(ref)) {
          slots.add(ModeSlot(channels[ref]!, 0));
        } else if (fineToCoarse.containsKey(ref)) {
          final (coarse, byte) = fineToCoarse[ref]!;
          slots.add(ModeSlot(channels[coarse]!, byte));
        } else {
          throw FormatException('$key mode "${m['name']}": '
              'unknown channel "$ref"');
        }
      }
      modes.add(FixtureMode(
        name: m['name'] as String,
        shortName: (m['shortName'] as String?) ?? m['name'] as String,
        slots: slots,
      ));
    }
    final djrizz = (json['djrizz'] as Map?) ?? const {};
    return FixtureProfile(
      key: key,
      manufacturer: (json['manufacturer'] as String?) ?? key.split('/').first,
      name: json['name'] as String,
      categories: ((json['categories'] as List?) ?? const []).cast<String>(),
      channels: channels,
      modes: modes,
      wheels: wheels,
      notes: ((djrizz['notes'] as List?) ?? const []).cast<String>(),
      controlHints: {
        for (final e in ((djrizz['controls'] as Map?) ?? const {}).entries)
          e.key as String: ControlHint.fromJson(e.value as Map),
      },
    );
  }

  factory FixtureProfile.parse(String key, String source) =>
      FixtureProfile.fromJson(key, jsonDecode(source) as Map<String, dynamic>);
}

/// One logical channel (e.g. "Pan"), possibly spanning a coarse and fine byte.
class ChannelDef {
  ChannelDef({
    required this.key,
    required this.name,
    required this.capabilities,
    this.fineChannelAliases = const [],
    this.defaultValue = 0,
  });

  final String key;
  final String name;
  final List<Capability> capabilities;
  final List<String> fineChannelAliases;

  /// Coarse-byte value sent when nothing else drives this channel.
  final int defaultValue;

  /// What the channel does, from its capabilities. Drives rendering.
  late final ChannelRole role = _deriveRole();

  /// True for special-function channels (resets, lamp, fans, wireless,
  /// dimmer modes). Effects and the programmer never write these; only an
  /// explicit raw channel command does.
  bool get isProtected => role == ChannelRole.maintenance;

  ChannelRole _deriveRole() {
    final types = capabilities.map((c) => c.type).toSet();
    if (types.contains('Maintenance')) return ChannelRole.maintenance;
    if (types.contains('Pan')) return ChannelRole.pan;
    if (types.contains('Tilt')) return ChannelRole.tilt;
    if (types.contains('Intensity')) return ChannelRole.intensity;
    if (types.contains('ColorIntensity')) {
      return ChannelRole.colorIntensity;
    }
    if (types.contains('WheelSlot') &&
        capabilities
            .any((c) => c.wheel?.toLowerCase().contains('color') ?? false)) {
      return ChannelRole.colorWheel;
    }
    if (types.contains('ShutterStrobe')) return ChannelRole.shutter;
    return ChannelRole.other;
  }

  /// For colour-intensity channels: `Red`, `Green`, `Blue`, `Amber`, `White`,
  /// `UV`.
  String? get color => capabilities
      .firstWhere((c) => c.type == 'ColorIntensity',
          orElse: () => const Capability(start: 0, end: 0, type: ''))
      .props['color'] as String?;

  factory ChannelDef.fromJson(String key, Map json) {
    final caps = <Capability>[];
    if (json['capability'] != null) {
      caps.add(Capability.fromJson(json['capability'] as Map, single: true));
    }
    for (final c in (json['capabilities'] as List? ?? const [])) {
      caps.add(Capability.fromJson(c as Map));
    }
    if (caps.isEmpty) {
      throw FormatException('Channel "$key" has no capabilities');
    }
    return ChannelDef(
      key: key,
      name: (json['name'] as String?) ?? key,
      capabilities: caps,
      fineChannelAliases:
          ((json['fineChannelAliases'] as List?) ?? const []).cast<String>(),
      defaultValue: (json['defaultValue'] as int?) ?? 0,
    );
  }

  /// The capability that covers [value], if any.
  Capability? capabilityAt(int value) {
    for (final c in capabilities) {
      if (value >= c.start && value <= c.end) return c;
    }
    return null;
  }
}

enum ChannelRole {
  intensity,
  pan,
  tilt,
  colorIntensity,
  colorWheel,
  shutter,
  maintenance,
  other,
}

/// A DMX value range and what it does.
class Capability {
  const Capability({
    required this.start,
    required this.end,
    required this.type,
    this.props = const {},
  });

  final int start;
  final int end;

  /// OFL capability type, e.g. `Intensity`, `Pan`, `WheelSlot`,
  /// `ShutterStrobe`, `Maintenance`.
  final String type;
  final Map<String, dynamic> props;

  String? get wheel => props['wheel'] as String?;

  /// 1-based. A value like 1.5 means a split between slots 1 and 2.
  num? get slotNumber => props['slotNumber'] as num?;
  String? get comment => props['comment'] as String?;

  int get midpoint => (start + end) ~/ 2;

  /// True when the value inside the range matters (a speed, angle or
  /// amount that sweeps from start to end), rather than every value in the
  /// range doing the same thing.
  bool get isProportional =>
      end > start &&
      (props.keys.any((k) => k.endsWith('Start')) ||
          const {
            'Intensity',
            'ColorIntensity',
            'Pan',
            'Tilt',
            'Focus',
            'Zoom',
            'Iris',
            'Frost',
            'PanTiltSpeed',
            'EffectSpeed',
          }.contains(type));

  /// A short human label, e.g. `Red`, `Strobe slow→fast`, `Rotate fast CW→slow CW`.
  /// Wheel slot names come from [profile].
  String describe([FixtureProfile? profile]) {
    String sweep(String key) {
      final a = props['${key}Start'];
      final b = props['${key}End'];
      String tidy(Object? v) =>
          '$v'.replaceAllMapped(RegExp(r'(\d)deg\b'), (m) => '${m[1]}°');
      if (a != null && b != null) {
        return a == b ? tidy(a) : '${tidy(a)}–${tidy(b)}';
      }
      return props[key] == null ? '' : tidy(props[key]);
    }

    String join(List<String?> parts) =>
        parts.where((p) => p != null && p.isNotEmpty).join(' ');

    String? slotName(num? n) {
      final w = profile?.wheels[wheel];
      if (w == null || n == null) return null;
      String nameOf(int i) {
        if (i < 1 || i > w.slots.length) return '?';
        final s = w.slots[i - 1];
        return s.name ?? s.type;
      }

      if (n == n.roundToDouble()) return nameOf(n.toInt());
      return '${nameOf(n.floor())} / ${nameOf(n.ceil())}';
    }

    final label = switch (type) {
      'WheelSlot' => join([slotName(slotNumber) ?? 'Slot $slotNumber']),
      'WheelShake' =>
        join(['Shake', slotName(slotNumber), sweep('shakeSpeed')]),
      'WheelRotation' ||
      'WheelSlotRotation' ||
      'PrismRotation' =>
        props.containsKey('angleStart')
            ? join(['Index', sweep('angle')])
            : sweep('speed') == 'stop'
                ? 'Stop rotation'
                : join(['Rotate', sweep('speed')]),
      'ShutterStrobe' =>
        join([_words(props['shutterEffect'] as String?), sweep('speed')]),
      'Effect' => join([props['effectName'] as String?, sweep('speed')]),
      'ColorIntensity' => props['color'] as String? ?? 'Colour',
      'PanTiltSpeed' || 'EffectSpeed' => join(['Speed', sweep('speed')]),
      'Focus' => join(['Focus', sweep('distance')]),
      'Zoom' => join(['Zoom', sweep('angle')]),
      'Frost' => join(['Frost', sweep('frostIntensity')]),
      'Pan' || 'Tilt' => join([type, sweep('angle')]),
      'NoFunction' => 'No function',
      _ => type,
    };
    final c = comment;
    if (c == null || c.isEmpty) return label;
    // Generic/NoFunction/Prism ranges are best described by their comment.
    if (const {'Generic', 'NoFunction', 'Prism', 'Maintenance', 'ColorPreset'}
        .contains(type)) {
      return type == 'Prism' && c != 'Open' && !c.startsWith('Prism')
          ? 'Prism: $c'
          : c;
    }
    return '$label ($c)';
  }

  factory Capability.fromJson(Map json, {bool single = false}) {
    final range = json['dmxRange'] as List?;
    final props = Map<String, dynamic>.from(json)
      ..remove('dmxRange')
      ..remove('type');
    return Capability(
      start: single ? 0 : (range![0] as int),
      end: single ? 255 : (range![1] as int),
      type: json['type'] as String,
      props: props,
    );
  }

  @override
  String toString() =>
      '$start–$end $type${comment != null ? ' ($comment)' : ''}';
}

class Wheel {
  Wheel(this.name, this.slots);

  final String name;
  final List<WheelSlot> slots;

  factory Wheel.fromJson(String name, Map json) => Wheel(
        name,
        [
          for (final s in (json['slots'] as List).cast<Map>())
            WheelSlot(
              type: s['type'] as String,
              name: s['name'] as String?,
              colors: ((s['colors'] as List?) ?? const []).cast<String>(),
              gobo: s['djrizzGobo'] as String?,
            ),
        ],
      );
}

class WheelSlot {
  WheelSlot({required this.type, this.name, this.colors = const [], this.gobo});

  /// `Open`, `Color`, `Gobo`, `Closed`, ...
  final String type;
  final String? name;

  /// Hex colours, e.g. `#ff0000`. Empty for non-colour slots.
  final List<String> colors;

  /// Which drawing the control page shows for this slot, from the
  /// profile's `djrizzGobo` key (e.g. `spiral`, `aperture-s`, `open`).
  /// Traced from the gobo wheel drawings in the manufacturer's manual.
  final String? gobo;
}

/// A DMX mode: which channel sits at each offset from the start address.
class FixtureMode {
  FixtureMode(
      {required this.name, required this.shortName, required this.slots});

  final String name;
  final String shortName;

  /// One entry per DMX channel. Null for reserved/unused channels.
  final List<ModeSlot?> slots;

  int get channelCount => slots.length;
}

/// A channel slot in a mode: which logical channel, and which byte of it
/// (0 = coarse, 1 = fine, 2 = ultra).
class ModeSlot {
  const ModeSlot(this.channel, this.byte);

  final ChannelDef channel;
  final int byte;
}

/// `RandomStrobe` → `Random strobe`.
String? _words(String? camel) {
  if (camel == null) return null;
  final spaced = camel.replaceAllMapped(
      RegExp(r'(?<=[a-z])([A-Z])'), (m) => ' ${m[1]!.toLowerCase()}');
  return spaced;
}

/// Profile-supplied UI hints for one channel, from
/// `"djrizz": {"controls": {"<channel key>": {...}}}`.
///
/// * `control`: force a control type: `fader`, `ranges` or `wheel`.
/// * `section`: put the control in a section: `intensity`, `position`,
///   `color`, `gobo`, `prism`, `beam`, `shutter`, `effects`, `speed`, `special`.
/// * `label`: replace the channel name on the control page.
/// * `hidden`: leave the channel off the control page.
class ControlHint {
  const ControlHint(
      {this.control, this.section, this.label, this.hidden = false});

  final String? control;
  final String? section;
  final String? label;
  final bool hidden;

  factory ControlHint.fromJson(Map json) => ControlHint(
        control: json['control'] as String?,
        section: json['section'] as String?,
        label: json['label'] as String?,
        hidden: (json['hidden'] as bool?) ?? false,
      );
}
