import '../fixtures/patch.dart';
import '../fixtures/profile.dart';

/// A set of fixtures that AI Busk drives together. Until the fixture
/// groups feature lands, [BuskRig.byModel] makes one group per fixture
/// model; the app can pass real groups instead.
class AiBuskGroup {
  const AiBuskGroup({
    required this.id,
    required this.label,
    required this.fixtureIds,
  });

  /// Short id Claude uses to refer to the group, e.g. `hydro-beam-x12`.
  final String id;
  final String label;
  final List<String> fixtureIds;
}

/// What one patched fixture can do, read from its profile and mode, plus
/// the DMX values AI Busk uses for gobo, prism, zoom and frost.
class FixtureCaps {
  FixtureCaps._({
    required this.fixture,
    required this.panTilt,
    required this.panDegrees,
    required this.tiltDegrees,
    required this.rgb,
    required this.colourWheel,
    required this.wheelColours,
    required this.hasDimmer,
    this.goboChannel,
    this.goboOpen,
    this.goboPatterns = const [],
    this.goboShakes = const [],
    this.prismChannel,
    this.prismOn,
    this.zoomChannel,
    this.zoomRange,
    this.frostChannel,
    this.frostOn,
  });

  final PatchedFixture fixture;
  final bool panTilt;
  final double panDegrees;
  final double tiltDegrees;

  /// Additive colour (RGB/RGBAW+UV emitters).
  final bool rgb;
  final bool colourWheel;
  final List<String> wheelColours;
  final bool hasDimmer;

  final String? goboChannel;
  final int? goboOpen;
  final List<int> goboPatterns;
  final List<int> goboShakes;
  final String? prismChannel;
  final int? prismOn;
  final String? zoomChannel;

  /// DMX values for narrow and wide.
  final (int, int)? zoomRange;
  final String? frostChannel;
  final int? frostOn;

  bool get hasGobos => goboChannel != null && goboPatterns.isNotEmpty;

  static double _degrees(Object? v, double fallback) {
    final m = RegExp(r'(\d+(\.\d+)?)deg').firstMatch('$v');
    return m == null ? fallback : double.parse(m[1]!);
  }

  factory FixtureCaps.of(PatchedFixture f) {
    final used = <String, ChannelDef>{};
    for (final s in f.mode.slots) {
      if (s != null) used[s.channel.key] = s.channel;
    }
    var pan = 0.0, tilt = 0.0;
    var rgb = false, wheel = false, dimmer = false;
    final wheelColours = <String>[];
    String? gobo, prism, zoom, frost;
    int? goboOpen, prismOn, frostOn;
    var patterns = <int>[], shakes = <int>[];
    (int, int)? zoomRange;

    for (final c in used.values) {
      if (c.isProtected) continue;
      final lower = c.name.toLowerCase();
      switch (c.role) {
        case ChannelRole.pan:
          pan = _degrees(c.capabilities.first.props['angleEnd'], 540);
        case ChannelRole.tilt:
          tilt = _degrees(c.capabilities.first.props['angleEnd'], 270);
        case ChannelRole.colorIntensity:
          rgb = true;
        case ChannelRole.intensity:
          dimmer = true;
        case ChannelRole.colorWheel:
          wheel = true;
          final w = f.profile.wheels[c.capabilities
              .firstWhere((x) => x.wheel != null,
                  orElse: () => c.capabilities.first)
              .wheel];
          for (final s in w?.slots ?? const <WheelSlot>[]) {
            if (s.type == 'Color' && s.name != null) wheelColours.add(s.name!);
          }
        default:
          break;
      }
      final types = c.capabilities.map((x) => x.type).toSet();
      final isGobo = c.capabilities.any((x) =>
          (x.wheel ?? '').toLowerCase().contains('gobo') &&
          x.type == 'WheelSlot');
      // Prefer the rotating gobo wheel when there are two.
      if (isGobo && (gobo == null || lower.contains('rotating'))) {
        final w = f.profile
            .wheels[c.capabilities.firstWhere((x) => x.wheel != null).wheel];
        final p = <int>[], sh = <int>[];
        int? open;
        for (final cap in c.capabilities) {
          final n = cap.slotNumber;
          if (n == null || n != n.roundToDouble()) continue;
          final slot = (w != null && n >= 1 && n <= w.slots.length)
              ? w.slots[n.toInt() - 1]
              : null;
          if (cap.type == 'WheelSlot') {
            if (slot?.type == 'Open') {
              open ??= cap.midpoint;
            } else if (slot == null || slot.type == 'Gobo') {
              p.add(cap.midpoint);
            }
          } else if (cap.type == 'WheelShake' && slot?.type != 'Open') {
            sh.add(cap.midpoint);
          }
        }
        gobo = c.key;
        goboOpen = open ?? c.defaultValue;
        patterns = p;
        shakes = sh;
      }
      if (types.contains('Prism') &&
          !lower.contains('macro') &&
          !lower.contains('rotat') &&
          prism == null) {
        final on = c.capabilities
            .where((x) =>
                x.type == 'Prism' &&
                !(x.comment ?? '').toLowerCase().contains('no prism'))
            .toList();
        if (on.isNotEmpty) {
          prism = c.key;
          prismOn = on.first.start + ((on.first.end - on.first.start) ~/ 4);
        }
      }
      if (types.contains('Zoom') && zoom == null) {
        final z = c.capabilities.firstWhere((x) => x.type == 'Zoom');
        zoom = c.key;
        final narrowFirst =
            !'${z.props['angleStart']}'.toLowerCase().contains('wide');
        zoomRange = narrowFirst ? (z.start, z.end) : (z.end, z.start);
      }
      if (types.contains('Frost') &&
          frost == null &&
          !lower.contains('heavy')) {
        final fr = c.capabilities.firstWhere((x) => x.type == 'Frost');
        frost = c.key;
        frostOn = fr.start + ((fr.end - fr.start) * 0.6).round();
      }
    }
    return FixtureCaps._(
      fixture: f,
      panTilt: pan > 0 && tilt > 0,
      panDegrees: pan,
      tiltDegrees: tilt,
      rgb: rgb,
      colourWheel: wheel,
      wheelColours: wheelColours,
      hasDimmer: dimmer,
      goboChannel: gobo,
      goboOpen: goboOpen,
      goboPatterns: patterns,
      goboShakes: shakes,
      prismChannel: prism,
      prismOn: prismOn,
      zoomChannel: zoom,
      zoomRange: zoomRange,
      frostChannel: frost,
      frostOn: frostOn,
    );
  }
}

/// The rig as AI Busk sees it: groups of fixtures and what they can do.
class BuskRig {
  BuskRig(this.groups, Iterable<PatchedFixture> fixtures)
      : caps = {for (final f in fixtures) f.id: FixtureCaps.of(f)};

  /// One group per fixture model, in patch order.
  factory BuskRig.byModel(Patch patch) {
    final byKey = <String, List<PatchedFixture>>{};
    for (final f in patch.fixtures) {
      byKey.putIfAbsent(f.profile.key, () => []).add(f);
    }
    return BuskRig([
      for (final e in byKey.entries)
        AiBuskGroup(
          id: e.key.split('/').last,
          label: e.value.first.profile.displayName,
          fixtureIds: [for (final f in e.value) f.id],
        ),
    ], patch.fixtures);
  }

  final List<AiBuskGroup> groups;
  final Map<String, FixtureCaps> caps;

  Set<String> get groupIds => {for (final g in groups) g.id};

  /// Short notes on how each model is best used, from the design manual.
  static const _roles = {
    'hydro-beam-x12':
        'the power beam: 2° discharge-lamp beam, best for big aerial beams, '
            'fans and ceiling hits at high energy; mechanical dimmer; keep '
            'off audience eye level',
    'focus-hybrid':
        'the chameleon: beam, spot or wash; zoom 2–24°, rotating and static '
            'gobos, two prisms, frost',
    'hydro-spot-1':
        'the texture light: gobo projections on floor and walls, zoom, '
            'prisms, frost; slower, deliberate moves',
    'freedom-par-hex-4':
        'the colour light: RGBAW+UV wash par, smooth fades and chases, '
            'no movement',
  };

  /// The rig description sent to Claude.
  Map<String, dynamic> describe() => {
        'groups': [
          for (final g in groups)
            if (g.fixtureIds.isNotEmpty) _describeGroup(g),
        ],
      };

  Map<String, dynamic> _describeGroup(AiBuskGroup g) {
    final members = [
      for (final id in g.fixtureIds)
        if (caps[id] != null) caps[id]!,
    ];
    final models = {for (final c in members) c.fixture.profile.displayName};
    final roles = {
      for (final c in members)
        if (_roles[c.fixture.profile.key.split('/').last] case final r?) r,
    };
    bool any(bool Function(FixtureCaps) f) => members.any(f);
    return {
      'id': g.id,
      'label': g.label,
      'count': members.length,
      'models': models.toList(),
      if (roles.isNotEmpty) 'notes': roles.toList(),
      'canMove': any((c) => c.panTilt),
      'colour': any((c) => c.rgb)
          ? 'RGB mixing (any colour, smooth fades)'
          : any((c) => c.colourWheel)
              ? 'colour wheel (snaps to nearest of: ${{
                  for (final c in members) ...c.wheelColours
                }.join(', ')}; change on bars, not every beat)'
              : 'none',
      'gobos': any((c) => c.hasGobos),
      'prism': any((c) => c.prismChannel != null),
      'zoom': any((c) => c.zoomChannel != null),
      'frost': any((c) => c.frostChannel != null),
    };
  }
}
