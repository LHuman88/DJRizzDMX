import 'builtin_fixtures.g.dart';
import 'profile.dart';

/// The fixtures the app knows about. Starts with the built-in profiles;
/// more can be added from JSON at runtime.
class FixtureLibrary {
  FixtureLibrary._(this._profiles);

  factory FixtureLibrary.builtin() => FixtureLibrary._({
        for (final e in builtinFixtureJson.entries)
          e.key: FixtureProfile.parse(e.key, e.value),
      });

  final Map<String, FixtureProfile> _profiles;

  Iterable<FixtureProfile> get profiles => _profiles.values;

  FixtureProfile operator [](String key) =>
      _profiles[key] ?? (throw ArgumentError('Unknown fixture "$key"'));

  FixtureProfile? tryGet(String key) => _profiles[key];

  void add(FixtureProfile profile) => _profiles[profile.key] = profile;
}

/// Keys of the four target fixtures.
abstract final class Fixtures {
  static const focusHybrid = 'adj/focus-hybrid';
  static const hydroBeamX12 = 'adj/hydro-beam-x12';
  static const hydroSpot1 = 'adj/hydro-spot-1';
  static const freedomParHex4 = 'chauvet-dj/freedom-par-hex-4';
}
