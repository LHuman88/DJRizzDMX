import 'limits.dart';
import 'profile.dart';

/// One physical fixture in the rig: which profile and mode it is set to, and
/// where it sits in which universe.
class PatchedFixture {
  PatchedFixture({
    required this.id,
    required this.label,
    required this.profile,
    required this.mode,
    required this.universe,
    required this.address,
    this.invertPan = false,
    this.invertTilt = false,
    this.limits = PanTiltLimits.none,
  }) {
    if (universe < 1) throw RangeError.value(universe, 'universe');
    if (address < 1 || address + mode.channelCount - 1 > 512) {
      throw RangeError('${profile.displayName} ${mode.shortName} at '
          '$address does not fit in 512 channels');
    }
  }

  final String id;
  final String label;
  final FixtureProfile profile;
  final FixtureMode mode;

  /// App universe, 1-based (1 or 2 in v1).
  final int universe;

  /// DMX start address, 1-based.
  final int address;
  final bool invertPan;
  final bool invertTilt;

  /// Where the head may point; see [PanTiltLimits].
  final PanTiltLimits limits;

  int get lastAddress => address + mode.channelCount - 1;

  bool overlaps(PatchedFixture other) =>
      universe == other.universe &&
      address <= other.lastAddress &&
      other.address <= lastAddress;
}

/// The rig: every patched fixture, with overlap checks.
class Patch {
  Patch([Iterable<PatchedFixture> fixtures = const []]) {
    fixtures.forEach(add);
  }

  final List<PatchedFixture> _fixtures = [];

  List<PatchedFixture> get fixtures => List.unmodifiable(_fixtures);

  PatchedFixture? byId(String id) {
    for (final f in _fixtures) {
      if (f.id == id) return f;
    }
    return null;
  }

  /// Fixtures that [fixture] would overlap with.
  List<PatchedFixture> conflictsWith(PatchedFixture fixture) => [
        for (final f in _fixtures)
          if (f.id != fixture.id && f.overlaps(fixture)) f,
      ];

  /// Adds [fixture]. Throws if its id is taken or its addresses overlap
  /// another fixture.
  void add(PatchedFixture fixture) {
    if (byId(fixture.id) != null) {
      throw ArgumentError('Fixture id "${fixture.id}" is already patched');
    }
    final conflicts = conflictsWith(fixture);
    if (conflicts.isNotEmpty) {
      throw PatchConflict(fixture, conflicts);
    }
    _fixtures.add(fixture);
  }

  void remove(String id) => _fixtures.removeWhere((f) => f.id == id);

  /// The next free start address in [universe] that fits [channelCount].
  int? nextFreeAddress(int universe, int channelCount) {
    final used = _fixtures.where((f) => f.universe == universe).toList()
      ..sort((a, b) => a.address.compareTo(b.address));
    var candidate = 1;
    for (final f in used) {
      if (candidate + channelCount - 1 < f.address) break;
      if (f.lastAddress + 1 > candidate) candidate = f.lastAddress + 1;
    }
    return candidate + channelCount - 1 <= 512 ? candidate : null;
  }
}

class PatchConflict implements Exception {
  PatchConflict(this.fixture, this.conflicts);

  final PatchedFixture fixture;
  final List<PatchedFixture> conflicts;

  @override
  String toString() => '${fixture.label} (U${fixture.universe} '
      '${fixture.address}-${fixture.lastAddress}) overlaps '
      '${conflicts.map((c) => '${c.label} (${c.address}-${c.lastAddress})').join(', ')}';
}
