import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final validator = PatchValidator(FixtureLibrary.builtin());

  FixturePatchEntry entry(String id, String key, String mode, int address,
          {int universe = 1}) =>
      FixturePatchEntry(
          id: id,
          label: id,
          profileKey: key,
          mode: mode,
          universe: universe,
          address: address);

  test('the demo rig is valid', () {
    expect(validator.validate(demoRig.fixtures), isEmpty);
  });

  test('finds overlaps on both fixtures, only within a universe', () {
    final issues = validator.validate([
      entry('a', Fixtures.focusHybrid, '25ch', 1), // 1-25
      entry('b', Fixtures.hydroBeamX12, '18ch', 25), // 25-42
      entry('c', Fixtures.freedomParHex4, '8ch', 1, universe: 2),
    ]);
    expect(issues.map((i) => (i.fixtureId, i.kind)), [
      ('a', PatchIssueKind.overlap),
      ('b', PatchIssueKind.overlap),
    ]);
    expect(issues.first.otherIds, ['b']);
    expect(issues.first.message, contains('1–25'));
  });

  test('switching to a bigger mode can create an overlap', () {
    final rig = [
      entry('a', Fixtures.focusHybrid, '19ch', 1), // 1-19
      entry('b', Fixtures.hydroSpot1, '17ch', 20),
    ];
    expect(validator.validate(rig), isEmpty);
    rig[0] = rig[0].copyWith(mode: '25ch');
    expect(validator.validate(rig).map((i) => i.kind),
        everyElement(PatchIssueKind.overlap));
  });

  test('enforces the 512-channel limit', () {
    expect(validator.validate([entry('a', Fixtures.focusHybrid, '25ch', 488)]),
        isEmpty);
    final issues =
        validator.validate([entry('a', Fixtures.focusHybrid, '25ch', 489)]);
    expect(issues.single.kind, PatchIssueKind.pastEndOfUniverse);
    expect(issues.single.message, contains('513'));
    expect(issues.single.message, contains('488'));
    expect(
        validator
            .validate([entry('a', Fixtures.focusHybrid, '25ch', 0)])
            .single
            .kind,
        PatchIssueKind.addressOutOfRange);
  });

  test('rejects unknown modes, fixtures and universes', () {
    final issues = validator.validate([
      entry('a', Fixtures.focusHybrid, '99ch', 1),
      entry('b', 'acme/nothing', '1ch', 1),
      entry('c', Fixtures.freedomParHex4, '8ch', 1, universe: 3),
      entry('c', Fixtures.freedomParHex4, '8ch', 100),
    ]);
    expect(issues.map((i) => i.kind), [
      PatchIssueKind.unknownMode,
      PatchIssueKind.unknownFixture,
      PatchIssueKind.badUniverse,
      PatchIssueKind.duplicateId,
    ]);
  });

  test('finds the next free address', () {
    final rig = demoRig.fixtures; // U1: 1-25, 26-47, 48-65; U2: 1-8
    expect(validator.nextFreeAddress(rig, 1, 10), 66);
    expect(validator.nextFreeAddress(rig, 2, 8), 9);
    // Moving the Hydro Spot: its own channels count as free.
    expect(validator.nextFreeAddress(rig, 1, 22, excludeId: 'spot-1'), 26);
    expect(validator.nextFreeAddress(rig, 1, 500), isNull);
  });

  test('patch entries round-trip through JSON', () {
    final e = demoRig.fixtures.first.copyWith(invertPan: true);
    final back = FixturePatchEntry.fromJson(e.toJson());
    expect(back.toJson(), e.toJson());
  });
}
