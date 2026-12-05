import '../fixtures/patch.dart';
import '../fixtures/profile.dart';
import '../fixtures/render.dart';

/// Something in the beam path that moves the sharp focus point: a gobo
/// wheel (each wheel sits at its own place in the optics), a prism, a
/// prism/gobo macro, or frost.
enum OpticalElementKind { gobo, prism, macro, frost }

/// One element a fixture can put in its beam, and how to put it there.
class OpticalElement {
  const OpticalElement({
    required this.id,
    required this.kind,
    required this.channel,
    required this.label,
    required this.value,
  });

  /// Stable id used in saved calibration points, e.g. `gobo:Static Gobo
  /// Wheel` or `prism:Prism 1:1`.
  final String id;
  final OpticalElementKind kind;

  /// The channel that puts it in the beam.
  final String channel;

  /// What the calibration steps call it, e.g. `Static gobo wheel`.
  final String label;

  /// A DMX value on [channel] that puts it in (a gobo for gobo wheels).
  final int value;
}

/// The parts of a fixture's state that move the sharp focus point: zoom
/// (0–1 of the zoom channel) and which [OpticalElement]s are in the beam,
/// each with an amount from 0 to 1 (frost can be part way; the rest are 0
/// or 1).
class OpticalState {
  const OpticalState({this.zoom = 0, this.elements = const {}});

  final double zoom;
  final Map<String, double> elements;

  Map<String, dynamic> toJson() => {
        'zoom': zoom,
        if (elements.isNotEmpty) 'elements': elements,
      };

  factory OpticalState.fromJson(Map json) => OpticalState(
        zoom: (json['zoom'] as num? ?? 0).toDouble(),
        elements: {
          for (final e in ((json['elements'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
      );

  /// Same zoom (within [zoomTolerance]) and the same elements in.
  bool sameSetup(OpticalState o, {double zoomTolerance = 0.03}) {
    if ((zoom - o.zoom).abs() > zoomTolerance) return false;
    final a = {
      for (final e in elements.entries)
        if (e.value > 0.05) e.key
    };
    final b = {
      for (final e in o.elements.entries)
        if (e.value > 0.05) e.key
    };
    return a.length == b.length && a.containsAll(b);
  }
}

/// What a fixture's focus depends on, read from its profile: the focus
/// channel it drives, the zoom channel and the optical elements.
///
/// Only fixtures with a Focus channel have one (see [FocusOptics.of]).
class FocusOptics {
  FocusOptics._({
    required this.fixture,
    required this.focusChannel,
    required this.zoomChannel,
    required this.elements,
    required Map<String, ChannelDef> used,
    required Set<String> fine,
  })  : _used = used,
        _fine = fine;

  final PatchedFixture fixture;

  /// The Focus channel's key.
  final String focusChannel;

  /// The Zoom channel's key, if the fixture zooms.
  final String? zoomChannel;

  /// Every element that can be put in the beam, gobo wheels first.
  final List<OpticalElement> elements;

  final Map<String, ChannelDef> _used;
  final Set<String> _fine;

  /// True when the mode sends a fine byte for focus.
  bool get focusHasFine => _fine.contains(focusChannel);

  /// The optics of [fixture], or null if its mode has no focus channel.
  static FocusOptics? of(PatchedFixture fixture) {
    final used = <String, ChannelDef>{};
    final fine = <String>{};
    for (final s in fixture.mode.slots) {
      if (s == null) continue;
      used[s.channel.key] = s.channel;
      if (s.byte > 0) fine.add(s.channel.key);
    }
    String? focus, zoom;
    final elements = <OpticalElement>[];
    for (final c in used.values) {
      if (c.isProtected) continue;
      final types = c.capabilities.map((x) => x.type).toSet();
      final lower = c.name.toLowerCase();
      if (types.contains('Focus')) focus ??= c.key;
      if (types.contains('Zoom')) zoom ??= c.key;
      final wheel = c.capabilities
          .where((x) => x.type == 'WheelSlot' && x.wheel != null)
          .firstOrNull
          ?.wheel;
      if (wheel != null &&
          wheel.toLowerCase().contains('gobo') &&
          c.role != ChannelRole.colorWheel) {
        final gobo = _firstGobo(fixture.profile, c);
        if (gobo != null) {
          elements.add(OpticalElement(
            id: 'gobo:${c.key}',
            kind: OpticalElementKind.gobo,
            channel: c.key,
            label: _sentence(wheel),
            value: gobo,
          ));
        }
      }
      if (types.contains('Prism') && !lower.contains('rotat')) {
        final prisms = <Capability>[];
        for (final cap in c.capabilities) {
          if (cap.type == 'Prism' && !_isOff(cap)) prisms.add(cap);
        }
        for (final (i, cap) in prisms.indexed) {
          final desc = cap.describe(fixture.profile);
          elements.add(OpticalElement(
            id: 'prism:${c.key}:${i + 1}',
            kind: OpticalElementKind.prism,
            channel: c.key,
            label: prisms.length == 1
                ? c.name
                : desc.startsWith(c.name)
                    ? desc
                    : '${c.name}: ${desc.replaceFirst('Prism: ', '')}',
            value: cap.start + (cap.end - cap.start) ~/ 4,
          ));
        }
        final macros = c.capabilities.where((x) => x.type == 'Effect');
        if (macros.isNotEmpty) {
          elements.add(OpticalElement(
            id: 'macro:${c.key}',
            kind: OpticalElementKind.macro,
            channel: c.key,
            label: '${c.name} (prism/gobo macros)',
            value: macros.first.midpoint,
          ));
        }
      }
      if (types.contains('Frost')) {
        final cap = c.capabilities.firstWhere((x) => x.type == 'Frost');
        elements.add(OpticalElement(
          id: 'frost:${c.key}',
          kind: OpticalElementKind.frost,
          channel: c.key,
          label: c.name,
          value: cap.end,
        ));
      }
    }
    if (focus == null) return null;
    const order = OpticalElementKind.values;
    elements.sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind));
    return FocusOptics._(
      fixture: fixture,
      focusChannel: focus,
      zoomChannel: zoom,
      elements: elements,
      used: used,
      fine: fine,
    );
  }

  OpticalElement? element(String id) =>
      elements.where((e) => e.id == id).firstOrNull;

  /// [s]'s zoom and elements, as the renderer would send them (channels
  /// left unset read as their defaults).
  OpticalState read(FixtureState s) {
    final zoomKey = zoomChannel;
    final out = <String, double>{};
    for (final e in elements) {
      final c = _used[e.channel]!;
      final v = (s.channels[e.channel] ?? c.defaultValue).clamp(0, 255);
      final cap = c.capabilityAt(v);
      if (cap == null) continue;
      switch (e.kind) {
        case OpticalElementKind.gobo:
          if (_goboIn(fixture.profile, cap)) out[e.id] = 1;
        case OpticalElementKind.prism:
          if (cap.type == 'Prism' && !_isOff(cap)) {
            final prisms =
                c.capabilities.where((x) => x.type == 'Prism' && !_isOff(x));
            final i = prisms.toList().indexOf(cap) + 1;
            if (e.id == 'prism:${c.key}:$i') out[e.id] = 1;
          }
        case OpticalElementKind.macro:
          if (cap.type == 'Effect') out[e.id] = 1;
        case OpticalElementKind.frost:
          if (cap.type != 'Frost') continue;
          final pct = '${cap.props['frostIntensityStart'] ?? ''}';
          // A frost range without an intensity sweep is just "in".
          final amount = pct.isNotEmpty && cap.end > cap.start
              ? (v - cap.start) / (cap.end - cap.start)
              : 1.0;
          final a = pct.startsWith('100') ? 1 - amount : amount;
          if (a > 0.02) out[e.id] = a;
      }
    }
    return OpticalState(
      zoom: zoomKey == null ? 0 : _fraction(s, zoomKey),
      elements: out,
    );
  }

  /// A value on [channel] that takes every element it carries out of the
  /// beam (open gobo slot, prism out, no frost).
  int outValue(String channel) {
    final c = _used[channel];
    if (c == null) return 0;
    final mine = {
      for (final e in elements)
        if (e.channel == channel) e.id
    };
    for (final cap in c.capabilities) {
      final st = read(FixtureState(channels: {channel: cap.start}));
      if (!st.elements.keys.any(mine.contains)) return cap.start;
    }
    return c.defaultValue;
  }

  /// Which end of the zoom channel is narrow: 0 or 1.
  double get narrowZoom {
    final c = zoomChannel == null ? null : _used[zoomChannel];
    final cap = c?.capabilities.where((x) => x.type == 'Zoom').firstOrNull;
    final start = '${cap?.props['angleStart'] ?? ''}'.toLowerCase();
    return start.contains('wide') ? 1 : 0;
  }

  /// Raw channel values that set zoom to [zoom] (0–1 of the channel) and
  /// put exactly [inBeam] elements in the beam, every other element out.
  ({Map<String, int> channels, Map<String, int> fine}) setup(
    double zoom,
    Iterable<String> inBeam,
  ) {
    final channels = <String, int>{};
    final fine = <String, int>{};
    for (final e in elements) {
      channels.putIfAbsent(e.channel, () => outValue(e.channel));
    }
    for (final id in inBeam) {
      final e = element(id);
      if (e != null) channels[e.channel] = e.value;
    }
    final z = zoomChannel;
    if (z != null) {
      if (_fine.contains(z)) {
        final v16 = (zoom.clamp(0.0, 1.0) * 65535).round();
        channels[z] = v16 >> 8;
        fine[z] = v16 & 0xff;
      } else {
        channels[z] = (zoom.clamp(0.0, 1.0) * 255).round();
      }
    }
    return (channels: channels, fine: fine);
  }

  /// [s]'s focus channel, 0–1 (fine byte included).
  double focusOf(FixtureState s) => _fraction(s, focusChannel);

  double _fraction(FixtureState s, String key) {
    final c = _used[key]!;
    final coarse = (s.channels[key] ?? c.defaultValue).clamp(0, 255);
    if (!_fine.contains(key)) return coarse / 255;
    final fine = s.channels.containsKey(key)
        ? (s.fine[key] ?? 0).clamp(0, 255)
        : (coarse == 255 ? 255 : 0);
    return ((coarse << 8) | fine) / 65535;
  }

  /// [value] (0–1) as the coarse and fine bytes of the focus channel.
  ({int coarse, int fine}) focusBytes(double value) {
    if (!focusHasFine) {
      return (coarse: (value.clamp(0.0, 1.0) * 255).round(), fine: 0);
    }
    final v16 = (value.clamp(0.0, 1.0) * 65535).round();
    return (coarse: v16 >> 8, fine: v16 & 0xff);
  }
}

bool _isOff(Capability cap) {
  final c = (cap.comment ?? '').toLowerCase();
  return c.contains('no prism') || c == 'open' || c.contains('prism out');
}

/// The first non-open slot on a gobo wheel channel.
int? _firstGobo(FixtureProfile profile, ChannelDef c) {
  for (final cap in c.capabilities) {
    if (cap.type != 'WheelSlot') continue;
    final n = cap.slotNumber;
    if (n == null || n != n.roundToDouble()) continue;
    if (_goboIn(profile, cap)) return cap.midpoint;
  }
  return null;
}

bool _goboIn(FixtureProfile profile, Capability cap) {
  if (cap.type != 'WheelSlot' && cap.type != 'WheelShake') return false;
  final n = cap.slotNumber;
  final w = profile.wheels[cap.wheel];
  if (n == null || w == null) return cap.type == 'WheelShake';
  bool open(int i) =>
      i < 1 || i > w.slots.length || w.slots[i - 1].type == 'Open';
  // A split between two slots counts as in unless both halves are open.
  return !(open(n.floor()) && open(n.ceil()));
}

String _sentence(String s) =>
    s.isEmpty ? s : s[0] + s.substring(1).toLowerCase();
