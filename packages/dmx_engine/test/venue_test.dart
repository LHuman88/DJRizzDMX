import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

Matcher closeVec(Vec3 v, [double tol = 1e-6]) =>
    predicate<Vec3>((a) => a.distanceTo(v) < tol, 'within $tol of $v');

void main() {
  group('FixtureOrientation', () {
    test('yaw turns the front clockwise seen from above', () {
      const front = Vec3(0, 1, 0);
      expect(const FixtureOrientation.upright(0).toVenue(front),
          closeVec(const Vec3(0, 1, 0)));
      expect(const FixtureOrientation.upright(90).toVenue(front),
          closeVec(const Vec3(1, 0, 0)));
      expect(const FixtureOrientation.upright(180).toVenue(front),
          closeVec(const Vec3(0, -1, 0)));
    });

    test('hung fixtures point their base axis down', () {
      expect(const FixtureOrientation.hung().toVenue(const Vec3(0, 0, 1)),
          closeVec(const Vec3(0, 0, -1)));
      // Front still faces the yaw heading.
      expect(const FixtureOrientation.hung(90).toVenue(const Vec3(0, 1, 0)),
          closeVec(const Vec3(1, 0, 0)));
    });

    test('pitch -90 puts the base against the back wall, head into the room',
        () {
      expect(const FixtureOrientation(pitch: 90).toVenue(const Vec3(0, 0, 1)),
          closeVec(const Vec3(0, -1, 0)));
      expect(const FixtureOrientation(pitch: -90).toVenue(const Vec3(0, 0, 1)),
          closeVec(const Vec3(0, 1, 0)));
    });

    test('toFixture undoes toVenue', () {
      const o = FixtureOrientation(yaw: 33, pitch: -12, roll: 170);
      const v = Vec3(0.3, -0.7, 0.2);
      expect(o.toFixture(o.toVenue(v)), closeVec(v));
    });
  });

  group('FixturePlacement', () {
    const upright = FixturePlacement(position: Vec3(0, 0, 1));

    test('tilt zero points along the base axis', () {
      expect(upright.beamDirection(0.5, 0.5), closeVec(const Vec3(0, 0, 1)));
    });

    test('tilting 90° forward at pan zero follows the zero heading', () {
      final tilt = 0.5 + 90 / 270;
      expect(upright.beamDirection(0.5, tilt), closeVec(const Vec3(0, 1, 0)));
      const turned = FixturePlacement(
          position: Vec3.zero, orientation: FixtureOrientation.upright(90));
      expect(turned.beamDirection(0.5, tilt), closeVec(const Vec3(1, 0, 0)));
    });

    test('panning 90° turns the beam clockwise', () {
      final tilt = 0.5 + 90 / 270;
      final pan = 0.5 + 90 / 540;
      expect(upright.beamDirection(pan, tilt), closeVec(const Vec3(1, 0, 0)));
      final reversed = upright.copyWith(panReversed: true);
      expect(reversed.beamDirection(pan, tilt), closeVec(const Vec3(-1, 0, 0)));
    });

    test('aimAt round-trips through beamDirection', () {
      const p = FixturePlacement(
        position: Vec3(-2, 0.5, 2.5),
        orientation: FixtureOrientation.hung(20),
        panZero: 0.48,
        tiltZero: 0.52,
        panRangeDeg: 630,
      );
      for (final target in const [
        Vec3(3, 8, 0),
        Vec3(-4, 6, 1.5),
        Vec3(0, -0.5, 0),
        Vec3(5, 2, 2.4),
      ]) {
        final aim = p.aimAt(target)!;
        final dir = p.beamDirection(aim.pan, aim.tilt);
        expect(dir, closeVec((target - p.position).normalized),
            reason: 'aiming at $target');
      }
    });

    test('aimAt prefers the solution nearest where the head already is', () {
      final target = const Vec3(0, 5, 1);
      final a = upright.aimAt(target)!;
      // Same target the other way round: pan +180°, tilt mirrored.
      final b = upright
          .aimAt(target, from: (pan: a.pan + 180 / 540, tilt: 1 - a.tilt))!;
      expect(b.pan, closeTo(a.pan + 180 / 540, 1e-9));
      expect(b.tilt, closeTo(1 - a.tilt, 1e-9));
      expect(upright.beamDirection(b.pan, b.tilt),
          closeVec(upright.beamDirection(a.pan, a.tilt)));
    });

    test('aimAt is null when the tilt range cannot reach', () {
      const narrow = FixturePlacement(position: Vec3.zero, tiltRangeDeg: 90);
      // Straight down from an upright fixture is 180° from its base axis.
      expect(narrow.aimAt(const Vec3(0, 0, -3)), isNull);
    });

    test('json round trip', () {
      const p = FixturePlacement(
        position: Vec3(1, 2, 3),
        orientation: FixtureOrientation(yaw: 45, pitch: 10, roll: 180),
        panZero: 0.4,
        tiltZero: 0.6,
        panRangeDeg: 630,
        tiltRangeDeg: 265,
        tiltReversed: true,
      );
      final back = FixturePlacement.fromJson(p.toJson());
      expect(back.position, p.position);
      expect(back.orientation, p.orientation);
      expect(back.panZero, p.panZero);
      expect(back.tiltRangeDeg, p.tiltRangeDeg);
      expect(back.tiltReversed, isTrue);
      expect(back.panReversed, isFalse);
    });
  });

  group('Venue', () {
    final venue = Venue.room(width: 10, depth: 12, height: 4, behindDj: 1);

    test('room surfaces face inwards', () {
      for (final s in venue.surfaces) {
        final towardsCentre = const Vec3(0, 5, 2) - s.centre;
        expect(s.normal.dot(towardsCentre), greaterThan(0), reason: s.name);
      }
      expect(venue.roomSize,
          (width: 10.0, depth: 12.0, height: 4.0, behindDj: 1.0));
    });

    test('raycast finds the first surface and the throw distance', () {
      final hit = venue.raycast(const Vec3(0, 0, 2), const Vec3(0, 1, 0))!;
      expect(hit.surface.id, 'wall-front');
      expect(hit.distance, closeTo(11, 1e-9));
      final down = venue.raycast(const Vec3(1, 1, 3), const Vec3(0, 0, -1))!;
      expect(down.surface.id, 'floor');
      expect(down.point, closeVec(const Vec3(1, 1, 0)));
    });

    test('aim test points: surface centres and upper corners', () {
      final points = {for (final a in venue.aimTestPoints) a.id: a.point};
      expect(points.keys, [
        'floor',
        'ceiling',
        'wall-front',
        'wall-back',
        'wall-left',
        'wall-right',
        'corner-fl',
        'corner-fr',
        'corner-bl',
        'corner-br',
        'point:dance-floor',
        'point:stage',
        'point:presenter',
        'point:mirror-ball',
      ]);
      expect(points['point:dance-floor'], closeVec(const Vec3(0, 5, 0)));
      expect(points['point:mirror-ball'], closeVec(const Vec3(0, 5, 3.4)));
      expect(points['ceiling'], closeVec(const Vec3(0, 5, 4)));
      expect(points['wall-front'], closeVec(const Vec3(0, 11, 2)));
      expect(points['wall-back'], closeVec(const Vec3(0, -1, 2)));
      expect(points['wall-left'], closeVec(const Vec3(-5, 5, 2)));
      expect(points['wall-right'], closeVec(const Vec3(5, 5, 2)));
      expect(points['corner-fl'], closeVec(const Vec3(-5, 11, 4)));
      expect(points['corner-fr'], closeVec(const Vec3(5, 11, 4)));
      expect(points['corner-bl'], closeVec(const Vec3(-5, -1, 4)));
      expect(points['corner-br'], closeVec(const Vec3(5, -1, 4)));
    });

    test('a stand-mounted mover can hit every aim test point', () {
      const mover = FixturePlacement(position: Vec3(0, 2, 1.5));
      for (final a in venue.aimTestPoints) {
        final aim = mover.aimAt(a.point);
        expect(aim, isNotNull, reason: a.label);
        final dir = mover.beamDirection(aim!.pan, aim.tilt);
        final hit = mover.hit(venue, aim.pan, aim.tilt)!;
        final object = venue.point(a.id.replaceFirst('point:', ''));
        if (object != null && object.radius > 0) {
          // Objects in the air stop the beam before the wall behind.
          final t = venue.throwTo(mover.position, dir)!;
          expect(t.id, a.id);
          expect(t.distance, closeTo(mover.position.distanceTo(a.point), 1e-6));
        } else {
          expect(hit.point, closeVec(a.point, 1e-6), reason: a.label);
        }
      }
    });

    test('room points survive JSON, and old files get the defaults', () {
      final moved = venue.copyWith(points: [
        venue.point('stage')!.copyWith(point: const Vec3(-2, 3, 0.4)),
      ]);
      final back = Venue.fromJson(moved.toJson());
      expect(back.points.single.point, closeVec(const Vec3(-2, 3, 0.4)));
      final old = venue.toJson()..remove('points');
      expect(Venue.fromJson(old).points.map((p) => p.id),
          ['dance-floor', 'stage', 'presenter', 'mirror-ball']);
    });

    test('venues without a box shape skip the corners', () {
      final open = Venue(surfaces: [venue.surface('floor')!]);
      expect([for (final a in open.aimTestPoints) a.id], ['floor']);
    });

    test('a beam aimed at the front wall lands where it was aimed', () {
      const mover = FixturePlacement(
          position: Vec3(-1, 0, 2.2), orientation: FixtureOrientation.hung());
      final target = venue.surface('wall-front')!.pointAt(0.3, 0.6);
      final aim = mover.aimAt(target)!;
      final hit = mover.hit(venue, aim.pan, aim.tilt)!;
      expect(hit.surface.id, 'wall-front');
      expect(hit.point, closeVec(target));
    });

    test('zones', () {
      const z = VenueZone(
          id: 'dance',
          name: 'Dance floor',
          kind: ZoneKind.audience,
          min: Vec3(-3, 2, 0),
          max: Vec3(3, 8, 2));
      expect(z.contains(const Vec3(0, 5, 1.7)), isTrue);
      expect(z.contains(const Vec3(0, 5, 2.5)), isFalse);
      final back = VenueZone.fromJson(z.toJson());
      expect(back.kind, ZoneKind.audience);
      expect(back.max, z.max);
    });

    test('json round trip', () {
      final back = Venue.fromJson(venue.toJson());
      expect(back.surfaces.map((s) => s.id), venue.surfaces.map((s) => s.id));
      expect(back.surface('ceiling')!.origin, venue.surface('ceiling')!.origin);
      expect(() => Venue.fromJson({'units': 'ft'}), throwsFormatException);
    });
  });

  test('BeamMath keeps a gobo the same size as throw changes', () {
    final near = BeamMath.beamAngleFor(1, 4);
    final far = BeamMath.beamAngleFor(1, 12);
    expect(near, greaterThan(far));
    expect(BeamMath.spotDiameter(near, 4), closeTo(1, 1e-9));
    expect(BeamMath.spotDiameter(far, 12), closeTo(1, 1e-9));
  });
}
