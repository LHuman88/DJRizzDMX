import '../busk/busk.dart';
import '../effects/effect.dart';
import '../effects/effect_layer.dart';
import '../fixtures/limits.dart';
import '../fixtures/render.dart';
import '../focus/auto_focus.dart';
import '../venue/venue.dart';

/// Messages that change engine state. Plain immutable objects, so they can
/// be sent to the engine isolate.
sealed class EngineCommand {
  const EngineCommand();
}

/// Replaces the whole patch.
class SetPatch extends EngineCommand {
  const SetPatch(this.fixtures);
  final List<FixturePatchEntry> fixtures;
}

class FixturePatchEntry {
  const FixturePatchEntry({
    required this.id,
    required this.label,
    required this.profileKey,
    required this.mode,
    required this.universe,
    required this.address,
    this.invertPan = false,
    this.invertTilt = false,
    this.limits = PanTiltLimits.none,
  });

  final String id;
  final String label;
  final String profileKey;

  /// Mode name or short name, e.g. `25ch`.
  final String mode;
  final int universe;
  final int address;
  final bool invertPan;
  final bool invertTilt;

  /// Pan/tilt soft limits for a moving head. [PanTiltLimits.none] for
  /// fixtures that don't move or aren't limited.
  final PanTiltLimits limits;

  FixturePatchEntry copyWith({
    String? label,
    String? profileKey,
    String? mode,
    int? universe,
    int? address,
    bool? invertPan,
    bool? invertTilt,
    PanTiltLimits? limits,
  }) =>
      FixturePatchEntry(
        id: id,
        label: label ?? this.label,
        profileKey: profileKey ?? this.profileKey,
        mode: mode ?? this.mode,
        universe: universe ?? this.universe,
        address: address ?? this.address,
        invertPan: invertPan ?? this.invertPan,
        invertTilt: invertTilt ?? this.invertTilt,
        limits: limits ?? this.limits,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'profile': profileKey,
        'mode': mode,
        'universe': universe,
        'address': address,
        if (invertPan) 'invertPan': true,
        if (invertTilt) 'invertTilt': true,
        if (!limits.isNone) 'limits': limits.toJson(),
      };

  factory FixturePatchEntry.fromJson(Map json) => FixturePatchEntry(
        id: json['id'] as String,
        label: json['label'] as String,
        profileKey: json['profile'] as String,
        mode: json['mode'] as String,
        universe: json['universe'] as int,
        address: json['address'] as int,
        invertPan: (json['invertPan'] as bool?) ?? false,
        invertTilt: (json['invertTilt'] as bool?) ?? false,
        limits: json['limits'] == null
            ? PanTiltLimits.none
            : PanTiltLimits.fromJson(json['limits'] as Map),
      );
}

class SetFixtureState extends EngineCommand {
  const SetFixtureState(this.fixtureId, this.update);
  final String fixtureId;
  final FixtureUpdate update;
}

/// A partial change to a fixture's programmer state. Fields left null are
/// untouched; `clear*` flags reset a field to its default.
class FixtureUpdate {
  const FixtureUpdate({
    this.intensity,
    this.color,
    this.pan,
    this.tilt,
    this.channels = const {},
    this.fine = const {},
    this.clearChannels = const {},
    this.clear = const {},
  });

  final double? intensity;
  final Rgb? color;
  final double? pan;
  final double? tilt;

  /// Raw coarse values by channel key.
  final Map<String, int> channels;

  /// Raw fine-byte values by channel key, for 16-bit channels driven raw.
  final Map<String, int> fine;
  final Set<String> clearChannels;

  /// Attributes to reset to "not set". Applied before the values above, so
  /// one update can clear and set.
  final Set<FixtureAttribute> clear;

  void applyTo(FixtureState s) {
    for (final a in clear) {
      switch (a) {
        case FixtureAttribute.intensity:
          s.intensity = null;
        case FixtureAttribute.color:
          s.color = null;
        case FixtureAttribute.pan:
          s.pan = null;
        case FixtureAttribute.tilt:
          s.tilt = null;
        case FixtureAttribute.channels:
          s.channels.clear();
          s.fine.clear();
      }
    }
    if (intensity != null) s.intensity = intensity;
    if (color != null) s.color = color;
    if (pan != null) s.pan = pan;
    if (tilt != null) s.tilt = tilt;
    s.channels.addAll(channels);
    s.fine.addAll(fine);
    for (final key in clearChannels) {
      s.channels.remove(key);
      s.fine.remove(key);
    }
  }
}

enum FixtureAttribute { intensity, color, pan, tilt, channels }

class SetGrandMaster extends EngineCommand {
  const SetGrandMaster(this.level);
  final double level;
}

class SetBlackout extends EngineCommand {
  const SetBlackout(this.on);
  final bool on;
}

/// Sets (or with a null value clears) a raw channel for testing.
class SetUniverseChannel extends EngineCommand {
  const SetUniverseChannel(this.universe, this.address, this.value);
  final int universe;
  final int address;
  final int? value;
}

class ClearProgrammer extends EngineCommand {
  const ClearProgrammer();
}

/// Starts (or restarts) effect [id] on [fixtureIds], in that order. Running
/// it again with the same id replaces it.
class StartEffect extends EngineCommand {
  const StartEffect(
    this.id,
    this.fixtureIds,
    this.spec, {
    this.travelDeg = const {},
    this.level = 1,
  });
  final String id;
  final List<String> fixtureIds;
  final EffectSpec spec;

  /// Real pan/tilt travel per fixture, so a size in degrees comes out the
  /// same on every model. Missing fixtures use [defaultTravelDeg].
  final Map<String, TravelDeg> travelDeg;
  final double level;
}

class StopEffect extends EngineCommand {
  const StopEffect(this.id);
  final String id;
}

class StopAllEffects extends EngineCommand {
  const StopAllEffects();
}

/// How much of a running effect is applied, 0–1.
class SetEffectLevel extends EngineCommand {
  const SetEffectLevel(this.id, this.level);
  final String id;
  final double level;
}

/// Tempo for every effect, in beats per minute (clamped to 20–300).
class SetTempo extends EngineCommand {
  const SetTempo(this.bpm);
  final double bpm;
}

/// Makes now a beat (or with [bar], the start of a bar).
class ResyncBeat extends EngineCommand {
  const ResyncBeat({this.bar = false});
  final bool bar;
}

/// Sets group [groupId]'s master, which scales the intensity of
/// [fixtureIds]. A null [level] removes it.
class SetGroupMaster extends EngineCommand {
  const SetGroupMaster(this.groupId, this.fixtureIds, this.level);
  final String groupId;
  final List<String> fixtureIds;
  final double? level;
}

/// Replaces the busker screen's flash and strobe layer.
class SetBusk extends EngineCommand {
  const SetBusk(this.busk);
  final BuskState busk;
}

/// Replaces the auto focus setup: the venue and, per fixture id, its
/// placement and focus model. Fixtures left out keep their own focus.
class SetAutoFocus extends EngineCommand {
  const SetAutoFocus(this.venue, this.fixtures);
  final Venue venue;
  final Map<String, AutoFocusFixture> fixtures;
}
