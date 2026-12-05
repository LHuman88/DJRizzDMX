import 'dart:math';
import 'dart:typed_data';

import '../busk/busk.dart';
import '../effects/effect_layer.dart';
import '../focus/auto_focus.dart';
import 'patch.dart';
import 'profile.dart';

/// An RGB colour with components 0–1.
class Rgb {
  const Rgb(this.r, this.g, this.b);

  factory Rgb.hex(String hex) {
    final v = int.parse(hex.replaceFirst('#', ''), radix: 16);
    return Rgb(
        ((v >> 16) & 0xff) / 255, ((v >> 8) & 0xff) / 255, (v & 0xff) / 255);
  }

  static const white = Rgb(1, 1, 1);
  static const red = Rgb(1, 0, 0);
  static const green = Rgb(0, 1, 0);
  static const blue = Rgb(0, 0, 1);

  final double r;
  final double g;
  final double b;

  double distanceTo(Rgb o) =>
      sqrt(pow(r - o.r, 2) + pow(g - o.g, 2) + pow(b - o.b, 2));

  @override
  bool operator ==(Object other) =>
      other is Rgb && other.r == r && other.g == g && other.b == b;

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() => 'Rgb($r, $g, $b)';
}

/// What the programmer wants a fixture to do. Null means "leave at default".
class FixtureState {
  FixtureState({
    this.intensity,
    this.color,
    this.pan,
    this.tilt,
    Map<String, int>? channels,
    Map<String, int>? fine,
  })  : channels = channels ?? {},
        fine = fine ?? {};

  /// 0–1. Defaults to 0, so an untouched fixture is dark.
  double? intensity;

  /// Drives RGBAW+UV emitters on pars and snaps to the nearest slot on
  /// colour wheels.
  Rgb? color;

  /// 0–1 across the fixture's full pan/tilt range. 0.5 is centre.
  double? pan;
  double? tilt;

  /// Raw coarse values by channel key, e.g. `{'Gobo Wheel': 12}`. The only
  /// way to drive protected (special-function) channels.
  final Map<String, int> channels;

  /// Fine-byte values to go with [channels], for 16-bit channels (zoom,
  /// focus) driven raw. Ignored where the mode has no fine byte.
  final Map<String, int> fine;

  FixtureState copy() => FixtureState(
        intensity: intensity,
        color: color,
        pan: pan,
        tilt: tilt,
        channels: Map.of(channels),
        fine: Map.of(fine),
      );
}

/// Everything the renderer needs to produce DMX frames.
class ShowState {
  ShowState({Patch? patch}) : patch = patch ?? Patch();

  Patch patch;
  final Map<String, FixtureState> fixtures = {};

  /// Scales every intensity. 0–1.
  double grandMaster = 1;

  /// Forces every intensity to zero. Pan, tilt and everything else hold, so
  /// movers don't swing when blackout is pressed.
  bool blackout = false;

  /// Raw channel values by universe and 1-based address, applied last. For
  /// the channel test page; not affected by master or blackout.
  final Map<int, Map<int, int>> universeOverrides = {};

  /// Running effects, the beat clock and group masters, laid over the
  /// programmer state at render time.
  final EffectLayer effects = EffectLayer();

  /// Per-fixture focus models, applied last so focus follows wherever
  /// effects and AI Busk move the beam.
  final AutoFocusRig autoFocus = AutoFocusRig();

  FixtureState stateOf(String fixtureId) =>
      fixtures.putIfAbsent(fixtureId, FixtureState.new);
}

/// Turns [ShowState] into DMX bytes.
class Renderer {
  Renderer._();

  /// Renders [state] into [frames] (app universe → 512 bytes). Universes
  /// with nothing patched are zeroed.
  ///
  /// [busk], when given, applies the busker screen's flash and strobe on
  /// top of the programmer and effects.
  static void render(ShowState state, Map<int, Uint8List> frames,
      {BuskRunner? busk}) {
    for (final f in frames.values) {
      f.fillRange(0, f.length, 0);
    }
    final master = state.blackout ? 0.0 : state.grandMaster.clamp(0.0, 1.0);
    for (final fixture in state.patch.fixtures) {
      final frame = frames[fixture.universe];
      if (frame == null) continue;
      final base = state.fixtures[fixture.id] ?? FixtureState();
      var s = state.effects.resolve(fixture, base);
      if (busk != null) s = busk.apply(fixture, s);
      if (!state.autoFocus.isIdle) s = state.autoFocus.apply(fixture, s);
      renderFixture(fixture, s, master, frame);
    }
    state.universeOverrides.forEach((u, values) {
      final frame = frames[u];
      if (frame == null) return;
      values.forEach((address, v) {
        if (address >= 1 && address <= 512) frame[address - 1] = v & 0xff;
      });
    });
  }

  /// Writes one fixture's channels into [frame].
  static void renderFixture(
    PatchedFixture fixture,
    FixtureState s,
    double master,
    Uint8List frame,
  ) {
    final mode = fixture.mode;
    final used = <String, ChannelDef>{};
    final hasFine = <String>{};
    for (final slot in mode.slots) {
      if (slot == null) continue;
      used[slot.channel.key] = slot.channel;
      if (slot.byte > 0) hasFine.add(slot.channel.key);
    }

    // Normalised 0–1 values; raw coarse values win over these.
    final norm = <String, double>{};
    final raw = <String, int>{};
    final hasDimmer = used.values.any((c) => c.role == ChannelRole.intensity);
    final level = (s.intensity ?? 0).clamp(0.0, 1.0) * master;

    // Additive colour.
    final emitters = {
      for (final c in used.values)
        if (c.role == ChannelRole.colorIntensity && c.color != null)
          c.color!: c.key,
    };
    if (emitters.isNotEmpty) {
      final mix = mixColor(s.color ?? Rgb.white, emitters.keys.toSet());
      mix.forEach((color, v) {
        norm[emitters[color]!] = hasDimmer ? v : v * level;
      });
    }

    // Colour wheels: put the best-matching slot on one wheel.
    if (s.color != null) {
      final wheels =
          used.values.where((c) => c.role == ChannelRole.colorWheel).toList();
      ChannelDef? bestChannel;
      Capability? bestCap;
      var bestDistance = double.infinity;
      for (final ch in wheels) {
        for (final cap in ch.capabilities) {
          final slot = _wheelSlotColor(fixture.profile, cap);
          if (slot == null) continue;
          final d = slot.distanceTo(s.color!);
          if (d < bestDistance) {
            bestDistance = d;
            bestChannel = ch;
            bestCap = cap;
          }
        }
      }
      if (bestChannel != null) raw[bestChannel.key] = bestCap!.midpoint;
    }

    for (final c in used.values) {
      if (c.role == ChannelRole.intensity) norm[c.key] = level;
    }

    // Pan and tilt in programmer units (before invert), clamped to the
    // fixture's soft limits. Unset axes sit at the channel default, and
    // still get clamped, so a limited head never rests outside its limits.
    final panCh =
        used.values.where((c) => c.role == ChannelRole.pan).firstOrNull;
    final tiltCh =
        used.values.where((c) => c.role == ChannelRole.tilt).firstOrNull;
    final limits = fixture.limits;
    final limited = !limits.isNone && (panCh != null || tiltCh != null);
    final positionKeys = <String>{};
    if (limited) {
      final p = headPosition(fixture, s)!;
      if (panCh != null) {
        norm[panCh.key] = fixture.invertPan ? 1 - p.pan : p.pan;
        positionKeys.add(panCh.key);
      }
      if (tiltCh != null) {
        norm[tiltCh.key] = fixture.invertTilt ? 1 - p.tilt : p.tilt;
        positionKeys.add(tiltCh.key);
      }
    } else {
      if (panCh != null) {
        if (s.pan != null) {
          final v = s.pan!.clamp(0.0, 1.0);
          norm[panCh.key] = fixture.invertPan ? 1 - v : v;
        } else if (fixture.invertPan) {
          norm[panCh.key] = 1 - panCh.defaultValue / 255;
        }
      }
      if (tiltCh != null) {
        if (s.tilt != null) {
          final v = s.tilt!.clamp(0.0, 1.0);
          norm[tiltCh.key] = fixture.invertTilt ? 1 - v : v;
        } else if (fixture.invertTilt) {
          norm[tiltCh.key] = 1 - tiltCh.defaultValue / 255;
        }
      }
    }

    // Explicit raw channel values.
    s.channels.forEach((key, v) {
      final c = used[key];
      if (c == null || positionKeys.contains(key)) return;
      if (c.role == ChannelRole.intensity) {
        norm[key] = (v.clamp(0, 255) / 255) * master;
        raw.remove(key);
      } else {
        raw[key] = v.clamp(0, 255);
      }
    });

    // Write bytes.
    for (var i = 0; i < mode.slots.length; i++) {
      final slot = mode.slots[i];
      final index = fixture.address - 1 + i;
      if (slot == null) {
        frame[index] = 0;
        continue;
      }
      final key = slot.channel.key;
      int coarse;
      int fine;
      if (raw.containsKey(key)) {
        coarse = raw[key]!;
        fine =
            s.channels.containsKey(key) ? (s.fine[key] ?? 0).clamp(0, 255) : 0;
      } else if (norm.containsKey(key)) {
        if (hasFine.contains(key)) {
          final v16 = (norm[key]!.clamp(0.0, 1.0) * 65535).round();
          coarse = v16 >> 8;
          fine = v16 & 0xff;
        } else {
          coarse = (norm[key]!.clamp(0.0, 1.0) * 255).round();
          fine = 0;
        }
      } else {
        coarse = slot.channel.defaultValue;
        // A default of full (255) means all the way, fine byte included.
        fine = coarse == 255 ? 255 : 0;
      }
      frame[index] = slot.byte == 0 ? coarse : fine;
    }
  }

  /// Where [s] puts [fixture]'s head, in programmer units (0–1, before
  /// invert) and inside its soft limits: a raw pan/tilt channel value wins,
  /// then the programmer's pan/tilt, then the channel default. Null for a
  /// fixture without pan and tilt.
  static ({double pan, double tilt})? headPosition(
    PatchedFixture fixture,
    FixtureState s,
  ) {
    ChannelDef? panCh, tiltCh;
    final hasFine = <String>{};
    for (final slot in fixture.mode.slots) {
      if (slot == null) continue;
      if (slot.byte > 0) hasFine.add(slot.channel.key);
      if (slot.channel.role == ChannelRole.pan) panCh ??= slot.channel;
      if (slot.channel.role == ChannelRole.tilt) tiltCh ??= slot.channel;
    }
    if (panCh == null && tiltCh == null) return null;
    double position(ChannelDef? c, double? set, bool invert) {
      if (c != null && s.channels.containsKey(c.key)) {
        // A raw value on the pan or tilt channel is a position too.
        final coarse = s.channels[c.key]!.clamp(0, 255);
        final out = hasFine.contains(c.key)
            ? ((coarse << 8) | (s.fine[c.key] ?? 0).clamp(0, 255)) / 65535
            : coarse / 255;
        return invert ? 1 - out : out;
      }
      if (set != null) return set.clamp(0.0, 1.0);
      if (c == null) return 0.5;
      // The default byte with a zero fine byte, as an unlimited head sends.
      return hasFine.contains(c.key)
          ? (c.defaultValue << 8) / 65535
          : c.defaultValue / 255;
    }

    final pan = position(panCh, s.pan, fixture.invertPan);
    final tilt = position(tiltCh, s.tilt, fixture.invertTilt);
    final limits = fixture.limits;
    if (limits.isNone) return (pan: pan, tilt: tilt);
    final p = limits.clamp(pan, tilt);
    return (pan: p.pan, tilt: p.tilt);
  }

  static Rgb? _wheelSlotColor(FixtureProfile profile, Capability cap) {
    if (cap.type != 'WheelSlot') return null;
    final n = cap.slotNumber;
    if (n == null || n != n.roundToDouble()) return null; // Split colours.
    final wheel = profile.wheels[cap.wheel];
    if (wheel == null || n < 1 || n > wheel.slots.length) return null;
    final slot = wheel.slots[n.toInt() - 1];
    if (slot.colors.isEmpty) return null;
    return Rgb.hex(slot.colors.first);
  }

  /// Splits an RGB colour across the emitters a fixture has.
  ///
  /// White takes the common part of R, G and B; amber takes the remaining
  /// red-plus-half-green part. UV is never lit from RGB. Simple and
  /// predictable; a calibrated mix can replace it later.
  static Map<String, double> mixColor(Rgb c, Set<String> emitters) {
    var r = c.r.clamp(0.0, 1.0);
    var g = c.g.clamp(0.0, 1.0);
    var b = c.b.clamp(0.0, 1.0);
    final out = <String, double>{};
    if (emitters.contains('White')) {
      final w = min(r, min(g, b));
      out['White'] = w;
      r -= w;
      g -= w;
      b -= w;
    }
    if (emitters.contains('Amber')) {
      final a = min(r, g * 2);
      out['Amber'] = a;
      r -= a;
      g -= a / 2;
    }
    if (emitters.contains('Red')) out['Red'] = r;
    if (emitters.contains('Green')) out['Green'] = g;
    if (emitters.contains('Blue')) out['Blue'] = b;
    if (emitters.contains('UV')) out['UV'] = 0;
    return out;
  }
}
