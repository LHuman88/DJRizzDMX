import '../fixtures/render.dart';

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
    this.clearChannels = const {},
  });

  final double? intensity;
  final Rgb? color;
  final double? pan;
  final double? tilt;
  final Map<String, int> channels;
  final Set<String> clearChannels;

  void applyTo(FixtureState s) {
    if (intensity != null) s.intensity = intensity;
    if (color != null) s.color = color;
    if (pan != null) s.pan = pan;
    if (tilt != null) s.tilt = tilt;
    s.channels.addAll(channels);
    clearChannels.forEach(s.channels.remove);
  }
}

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
