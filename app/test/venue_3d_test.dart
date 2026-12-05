
import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/venue3d/orbit_camera.dart';
import 'package:djrizzdmx/venue3d/venue_view_3d.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'event_test.dart' show rigOf;
import 'widget_test.dart' show pumpApp;

void main() {
  group('orbit camera', () {
    const size = Size(800, 600);

    test('the target lands in the middle of the screen', () {
      for (final (yaw, pitch) in [(0.0, 0.0), (-30.0, 32.0), (180.0, 89.9)]) {
        final c = OrbitCamera(
          target: const Vec3(1, 4, 1.5),
          yaw: yaw,
          pitch: pitch,
          distance: 10,
        );
        final p = c.project(c.target, size)!;
        expect(p.at.dx, closeTo(400, 1e-6));
        expect(p.at.dy, closeTo(300, 1e-6));
        expect(p.depth, closeTo(10, 1e-6));
      }
    });

    test('yaw 0 looks from behind the DJ: +X is right, +Z is up', () {
      final c = OrbitCamera(yaw: 0, pitch: 0, distance: 10);
      final right = c.project(const Vec3(1, 0, 0), size)!.at;
      final up = c.project(const Vec3(0, 0, 1), size)!.at;
      expect(right.dx, greaterThan(400));
      expect(up.dy, lessThan(300));
      expect(c.project(const Vec3(0, -20, 0), size), isNull);
    });

    test('a screen ray goes back through the point it came from', () {
      final c = OrbitCamera(target: const Vec3(0, 5, 1), yaw: -40, pitch: 25);
      const p = Vec3(2, 7, 0.5);
      final s = c.project(p, size)!.at;
      final r = c.ray(s, size);
      final toP = (p - r.from).normalized;
      expect(r.dir.distanceTo(toP), lessThan(1e-9));
      final onFloor = c.onPlane(
        c.project(const Vec3(-1, 3, 0), size)!.at,
        size,
        0,
      )!;
      expect(onFloor.distanceTo(const Vec3(-1, 3, 0)), lessThan(1e-9));
    });

    test('lines and polygons are clipped behind the camera', () {
      final c = OrbitCamera(yaw: 0, pitch: 0, distance: 5);
      // From in front of the camera to well behind it.
      expect(
        c.projectLine(const Vec3(0, 5, 0), const Vec3(0, -50, 0), size),
        isNotNull,
      );
      expect(
        c.projectLine(const Vec3(0, -20, 0), const Vec3(0, -30, 0), size),
        isNull,
      );
      final floor = c.projectPolygon(const [
        Vec3(-5, -20, -1),
        Vec3(5, -20, -1),
        Vec3(5, 20, -1),
        Vec3(-5, 20, -1),
      ], size)!;
      expect(floor.length, greaterThanOrEqualTo(3));
      for (final o in floor) {
        expect(o.dx.isFinite && o.dy.isFinite, isTrue);
      }
    });

    test('frame fits a room', () {
      final c = OrbitCamera();
      c.frame(const Vec3(-5, -1, 0), const Vec3(5, 11, 4), size);
      for (final corner in const [
        Vec3(-5, -1, 0),
        Vec3(5, 11, 4),
        Vec3(5, -1, 4),
        Vec3(-5, 11, 0),
      ]) {
        final p = c.project(corner, size)!.at;
        expect(p.dx, inInclusiveRange(0, size.width));
        expect(p.dy, inInclusiveRange(0, size.height));
      }
    });
  });

  for (final width in [1400.0, 820.0]) {
    testWidgets('3D venue: select, aim, calibrate and jog at $width wide', (
      tester,
    ) async {
      await pumpApp(tester, size: Size(width, 1000));
      final rig = rigOf(tester);
      rig.setPlacement(
        'spot-1',
        const FixturePlacement(
          position: Vec3(1, 2, 2.5),
          orientation: FixtureOrientation.hung(),
        ),
      );
      await tester.tap(find.byKey(const Key('nav:Venue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('venue-3d')), findsOneWidget);
      // Every aim test point has a target in the room.
      for (final a in rig.venue.aimTestPoints) {
        expect(find.byKey(Key('v3d-aim:${a.id}')), findsOneWidget);
      }

      // Nothing selected: an aim target aims every placed mover.
      await tester.tap(find.byKey(const Key('v3d-aim:floor')));
      await tester.pump();
      var m = rig.manual('spot-1');
      expect(
        rig.placement('spot-1')!.hit(rig.venue, m.pan!, m.tilt!)!.surface.id,
        'floor',
      );

      // Select the fixture in 3D: the head pad and calibration markers
      // appear, and its card is highlighted.
      await tester.tap(find.byKey(const Key('v3d-fixture:spot-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3d-head:light')), findsOneWidget);
      for (final g in ['1', '2', '3', '✓']) {
        expect(find.byKey(Key('v3d-calibrate:$g')), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('v3d-head:light')));
      await tester.pump();
      expect(rig.manual('spot-1').intensity, 1);

      final before = rig.headPosition('spot-1');
      await tester.tap(find.byKey(const Key('v3d-head:tilt+')));
      await tester.pump();
      final travel = rig.travelDeg(rig.entry('spot-1')!);
      expect(
        rig.headPosition('spot-1').tilt,
        closeTo(before.tilt + 1 / travel.tilt, 1e-9),
      );

      // Marker 1 saves the head's tilt as tilt zero.
      rig.setPanTilt('spot-1', 0.5, 0.42);
      await tester.pump();
      await tester.tap(find.byKey(const Key('v3d-calibrate:1')));
      await tester.pump();
      expect(rig.placement('spot-1')!.tiltZero, closeTo(0.42, 1e-9));
      rig.setPlacement(
        'spot-1',
        rig.placement('spot-1')!.copyWith(tiltZero: 0.5),
      );
      await tester.pumpAndSettle();

      // Aim target with a selection aims just that fixture.
      await tester.tap(find.byKey(const Key('v3d-aim:wall-front')));
      await tester.pump();
      m = rig.manual('spot-1');
      expect(
        rig.placement('spot-1')!.hit(rig.venue, m.pan!, m.tilt!)!.surface.id,
        'wall-front',
      );

      // Tapping a surface aims there, and leaves a target to aim again.
      final view = tester.getRect(find.byKey(const Key('venue-3d')));
      final cam = tester
          .state<Venue3DViewState>(find.byType(Venue3DView))
          .camera;
      final room = rig.venue.roomSize!;
      // A floor point that no target or fixture button covers.
      final covers = [
        for (final e
            in find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key as ValueKey<String>).value.startsWith('v3d-'),
                )
                .evaluate())
          tester.getRect(find.byKey(e.widget.key!)).inflate(4),
      ];
      late Vec3 spot;
      late Offset at;
      search:
      for (final fx in [0.2, 0.8, 0.5, 0.35, 0.65]) {
        for (final fy in [0.85, 0.7, 0.3, 0.55]) {
          final p = Vec3(
            -room.width / 2 + room.width * fx,
            -room.behindDj + room.depth * fy,
            0,
          );
          final pr = cam.project(p, view.size);
          if (pr == null) continue;
          final g = view.topLeft + pr.at;
          if (view.deflate(60).contains(g) &&
              !covers.any((r) => r.contains(g))) {
            spot = p;
            at = pr.at;
            break search;
          }
        }
      }
      await tester.tapAt(view.topLeft + at);
      await tester.pump();
      m = rig.manual('spot-1');
      expect(
        rig
            .placement('spot-1')!
            .hit(rig.venue, m.pan!, m.tilt!)!
            .point
            .distanceTo(spot),
        lessThan(0.05),
      );
      await tester.pump();
      expect(find.byKey(const Key('v3d-aim:tap')), findsOneWidget);

      // Toolbar presets and layers work without errors.
      for (final t in ['Top', 'DJ', 'Front', '3D']) {
        await tester.tap(find.text(t));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('v3d-layer:aim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('v3d-aim:floor')), findsNothing);

      // Drag to orbit.
      await tester.drag(find.byKey(const Key('venue-3d')), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('move mode drags the selected fixture across the room', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1400, 1000));
    final rig = rigOf(tester);
    rig.setPlacement(
      'spot-1',
      const FixturePlacement(position: Vec3(0, 3, 2.5)),
    );
    await tester.tap(find.byKey(const Key('nav:Venue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3d-fixture:spot-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3d-move')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('v3d-fixture:spot-1')),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();
    final p = rig.placement('spot-1')!.position;
    expect(p.x, isNot(closeTo(0, 0.01)));
    expect(p.z, 2.5);
  });
}
