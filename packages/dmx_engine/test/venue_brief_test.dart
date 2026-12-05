import 'dart:convert';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final venue = Venue.room(width: 10, depth: 12, height: 4, behindDj: 1);

  test('describes the room, surfaces and aim points in metres', () {
    final b = VenueBrief.describe(venue, const []);
    expect(b['units'], 'metres');
    expect(b['room'], {
      'width': 10.0,
      'depth': 12.0,
      'height': 4.0,
      'backWallBehindDj': 1.0,
    });
    final surfaces = b['surfaces'] as List;
    expect(surfaces.map((s) => s['id']), contains('wall-front'));
    final front = surfaces.firstWhere((s) => s['id'] == 'wall-front');
    expect(front['centre'], [0.0, 11.0, 2.0]);
    expect(front['size'], [10.0, 4.0]);
    expect((b['aimPoints'] as List).length, 14);
    expect([for (final p in b['points'] as List) p['id']],
        ['dance-floor', 'stage', 'presenter', 'mirror-ball']);
    // Plain JSON, ready for a prompt.
    expect(() => jsonEncode(b), returnsNormally);
  });

  test('describes each fixture: mount, heading, reach and throw', () {
    final hung = VenueBriefFixture(
      id: 'beam-1',
      label: 'Beam L',
      model: 'ADJ Hydro Beam X12',
      canMove: true,
      placement: const FixturePlacement(
        position: Vec3(-3, 2, 3.5),
        orientation: FixtureOrientation.hung(90),
      ),
    );
    const par = VenueBriefFixture(
      id: 'par-1',
      label: 'Par',
      model: 'CHAUVET DJ Freedom Par Hex-4',
      canMove: false,
    );
    final b = VenueBrief.describe(venue, [hung, par]);
    final fixtures = b['fixtures'] as List;
    final f = fixtures.first as Map;
    expect(f['placed'], isTrue);
    expect(f['position'], [-3.0, 2.0, 3.5]);
    expect(f['mount'], 'hung');
    expect(f['heading'], 90.0);
    expect(f['reaches'], containsAll(['floor', 'wall-front', 'wall-left']));
    final throws = f['throwTo'] as Map;
    expect(
        throws['ceiling'],
        closeTo(
            (venue.surface('ceiling')!.centre - const Vec3(-3, 2, 3.5)).length,
            0.01));
    expect(fixtures.last, {
      'id': 'par-1',
      'label': 'Par',
      'model': 'CHAUVET DJ Freedom Par Hex-4',
      'canMove': false,
      'placed': false,
    });
  });

  test('limits take aim points out of reach', () {
    final f = VenueBriefFixture(
      id: 's',
      label: 'Spot',
      model: 'Spot',
      canMove: true,
      placement: const FixturePlacement(position: Vec3(0, 5, 2)),
      // Tilt stays within 20° of straight up.
      limits:
          const PanTiltLimits(tiltMin: 0.5 - 20 / 270, tiltMax: 0.5 + 20 / 270),
    );
    final reaches = (VenueBrief.describe(venue, [f])['fixtures'] as List)
        .first['reaches'] as List;
    expect(reaches, contains('ceiling'));
    expect(reaches, isNot(contains('floor')));
  });

  test('the AI Busk prompt carries the venue', () {
    final patch = Patch();
    final prompt = BuskDesigner.prompt(BuskRequest(
      track: const NowPlaying(title: 'Song', artist: 'Artist'),
      rig: BuskRig.byModel(patch),
      biases: const BuskBiases(),
      venue: VenueBrief.describe(venue, const []),
    ));
    expect(prompt, contains('"venue"'));
    expect(prompt, contains('"backWallBehindDj": 1.0'));
  });
}
