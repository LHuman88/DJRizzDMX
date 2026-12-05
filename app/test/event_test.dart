import 'dart:io';
import 'dart:math' as math;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/event_session.dart';
import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_test.dart' show FakeConnection, pumpApp, refresh;

dynamic homeOf(WidgetTester tester) =>
    tester.state<State<HomePage>>(find.byType(HomePage));

RigController rigOf(WidgetTester tester) =>
    (homeOf(tester) as dynamic).rig as RigController;

void main() {
  testWidgets('scenes: capture on the Event page, recall restores DMX', (
    tester,
  ) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);

    rig.setIntensity('focus-1', 1);
    rig.setPanTilt('focus-1', 0.25, 0.75);
    rig.setColor('par-1', Rgb.red);
    await tester.tap(find.byKey(const Key('nav:Event')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('scene-name')), 'Red pop');
    await tester.tap(find.byKey(const Key('scene-capture')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('scene:Red pop')), findsOneWidget);
    expect(find.text('2 fixtures'), findsOneWidget);
    expect(rig.dirty, isTrue);

    await refresh(tester, fake);
    final before = List.of(fake.engine.frames[1]!);
    final parBefore = List.of(fake.engine.frames[2]!);

    rig.resetFixture('focus-1');
    rig.resetFixture('par-1');
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![9], 0);

    await tester.tap(find.byKey(const Key('scene-recall:Red pop')));
    await refresh(tester, fake);
    expect(fake.engine.frames[1], before);
    expect(fake.engine.frames[2], parBefore);
  });

  testWidgets('save, change, and open an event from disk', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('djevent'),
    ))!;
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.runAsync(() async {
      await pumpApp(tester, openStore: () async => EventStore(dir));
      // Let the session's start-up file reads finish.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    final rig = rigOf(tester);
    final session = homeOf(tester).session as EventSession;

    rig.setEventDetails(name: 'Oak Barn');
    rig.setPlacement(
      'beam-1',
      const FixturePlacement(
        position: Vec3(2, 0, 2.5),
        orientation: FixtureOrientation.hung(15),
      ),
    );
    rig.setIntensity('par-1', 0.5);
    rig.captureScene('Half par');
    rig.setOutput(
      const OutputSettings(protocol: OutputProtocol.sacn, host: '10.0.0.9'),
    );

    await tester.tap(find.byKey(const Key('nav:Event')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => session.save());
    await tester.pump();
    expect(rig.dirty, isFalse);
    expect(find.byKey(const Key('saved:Oak Barn')), findsOneWidget);
    expect(find.textContaining('Saved as oak-barn-'), findsOneWidget);
    final file = dir.listSync().whereType<File>().singleWhere(
      (f) => f.path.endsWith('.djevent'),
    );

    // Change everything, then open the saved file again.
    session.newEvent();
    rig.setOutput(const OutputSettings());
    expect(rig.scenes, isEmpty);
    expect(rig.placement('beam-1'), isNull);
    await tester.runAsync(() => session.open(file));
    await tester.pumpAndSettle();
    expect(rig.eventName, 'Oak Barn');
    expect(rig.scenes.single.name, 'Half par');
    expect(rig.placement('beam-1')!.orientation.roll, 180);
    expect(rig.output.protocol, OutputProtocol.sacn);
    expect(rig.output.host, '10.0.0.9');
    expect(rig.dirty, isFalse);
    expect(find.byKey(const Key('event-name')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('event-name')))
          .controller!
          .text,
      'Oak Barn',
    );
  });

  test('a scene aimed at a venue point re-aims when the fixture moves', () {
    final fake = FakeConnection();
    final rig = RigController(fake);
    const target = Vec3(0, 8, 0);
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(position: Vec3(-2, 0, 2.5)),
    );
    rig.setIntensity('focus-1', 1);
    final s = rig.captureScene('Floor spot');
    // Swap in an aim target, as a future AI designer would.
    final look = s.looks['focus-1']!;
    rig.loadEvent(
      rig.toEvent().copyWith(
        scenes: [
          s.copyWith(
            looks: {
              'focus-1': FixtureLook(
                intensity: look.intensity,
                aimTarget: target,
              ),
            },
          ),
        ],
      ),
    );
    rig.recallScene(s.id);
    final first = (
      pan: rig.manual('focus-1').pan!,
      tilt: rig.manual('focus-1').tilt!,
    );
    expect(
      rig
          .placement('focus-1')!
          .beamDirection(first.pan, first.tilt)
          .dot((target - const Vec3(-2, 0, 2.5)).normalized),
      closeTo(1, 1e-9),
    );

    // Move the fixture across the room: same scene, new pan/tilt, same spot.
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(position: Vec3(3, 1, 3)),
    );
    rig.recallScene(s.id);
    final m = rig.manual('focus-1');
    expect(m.pan, isNot(first.pan));
    final hit = rig
        .placement('focus-1')!
        .hit(Venue.room(width: 20, depth: 20, height: 5), m.pan!, m.tilt!)!;
    expect(hit.point.distanceTo(target), lessThan(1e-6));
    rig.dispose();
  });

  for (final truth in const [
    FixturePlacement(
      position: Vec3(-2, 0.5, 2.8),
      orientation: FixtureOrientation.hung(30),
      panZero: 0.37,
      tiltZero: 0.55,
      panRangeDeg: 540,
      panReversed: true,
    ),
    FixturePlacement(
      position: Vec3(1.5, -0.5, 1.2),
      orientation: FixtureOrientation.upright(-20),
      panZero: 0.62,
      tiltZero: 0.47,
      panRangeDeg: 540,
      tiltReversed: true,
    ),
  ]) {
    test(
      'three-pose calibration recovers a ${truth.orientation.roll == 180 ? 'hung' : 'upright'} fixture',
      () {
        final rig = RigController(FakeConnection());
        const id = 'focus-1';
        // Start from the defaults, as a user would.
        rig.setPlacement(
          id,
          FixturePlacement(
            position: truth.position,
            orientation: truth.orientation,
          ),
        );
        Vec3 level(double yawDeg) {
          final r = yawDeg * 3.141592653589793 / 180;
          return truth.position + Vec3(math.sin(r), math.cos(r), 0) * 5;
        }

        // 1. Beam straight out of the base.
        rig.setPanTilt(id, 0.5, truth.tiltZero);
        rig.calibrateBaseAxis(id);
        // 2. Level, out the front (however the user gets the head there).
        final front = truth.aimAt(level(truth.orientation.yaw))!;
        rig.setPanTilt(id, front.pan, front.tilt);
        rig.calibrateFront(id);
        // 3. Level, a quarter turn clockwise.
        final cw = truth.aimAt(level(truth.orientation.yaw + 90), from: front)!;
        rig.setPanTilt(id, cw.pan, cw.tilt);
        rig.calibrateClockwise(id);

        final cal = rig.placement(id)!;
        for (final target in const [
          Vec3(0, 8, 0),
          Vec3(-4, 6, 2),
          Vec3(4, 3, 0.5),
          Vec3(0, -1, 3),
        ]) {
          final aim = cal.aimAt(target)!;
          expect(
            truth
                .beamDirection(aim.pan, aim.tilt)
                .dot((target - truth.position).normalized),
            closeTo(1, 1e-6),
            reason: 'aiming at $target',
          );
        }
        rig.dispose();
      },
    );
  }

  for (final width in [1400.0, 820.0]) {
    testWidgets('venue page: place a fixture and aim it at $width wide', (
      tester,
    ) async {
      await pumpApp(tester, size: Size(width, 1000));
      final rig = rigOf(tester);
      await tester.tap(find.byKey(const Key('nav:Venue')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final toggle = find.byKey(const Key('place:spot-1'));
      final list = find
          .descendant(
            of: find.byKey(const Key('venue-fixtures')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(toggle, 200, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(rig.placement('spot-1'), isNotNull);

      final z = find.byKey(const Key('place:spot-1:z'));
      await tester.scrollUntilVisible(z, 100, scrollable: list);
      // Lengths are typed in feet and stored in metres.
      await tester.enterText(z, '11.5');
      await tester.pump();
      expect(rig.placement('spot-1')!.position.z, closeTo(11.5 * 0.3048, 1e-9));

      // The head jog moves the head right here, 1° per arrow.
      final up = find.byKey(const Key('jog:spot-1:Pan:+'));
      await tester.scrollUntilVisible(up, 100, scrollable: list);
      await tester.pumpAndSettle();
      final before = rig.headPosition('spot-1').pan;
      await tester.tap(up);
      await tester.pump();
      expect(
        rig.headPosition('spot-1').pan,
        closeTo(before + 1 / rig.travelDeg(rig.entry('spot-1')!).pan, 1e-9),
      );
      final light = find.byKey(const Key('jog:spot-1:light'));
      await tester.ensureVisible(light);
      await tester.pumpAndSettle();
      await tester.tap(light);
      await tester.pump();
      expect(rig.manual('spot-1').intensity, 1);

      final aim = find.byKey(const Key('aim:spot-1:wall-front'));
      await tester.scrollUntilVisible(aim, 100, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(aim);
      await tester.pump();
      final m = rig.manual('spot-1');
      final hit = rig.placement('spot-1')!.hit(rig.venue, m.pan!, m.tilt!)!;
      expect(hit.surface.id, 'wall-front');

      // The new presets are there too, and aim where they say.
      final corner = find.byKey(const Key('aim:spot-1:corner-fr'));
      await tester.scrollUntilVisible(corner, 100, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(corner);
      await tester.pump();
      final target = rig.venue.aimTestPoints
          .firstWhere((a) => a.id == 'corner-fr')
          .point;
      final dir = rig
          .placement('spot-1')!
          .beamDirection(rig.manual('spot-1').pan!, rig.manual('spot-1').tilt!);
      final want = (target - rig.placement('spot-1')!.position).normalized;
      expect(dir.distanceTo(want), lessThan(1e-3));
      for (final sid in ['ceiling', 'wall-back', 'corner-fl', 'corner-bl']) {
        expect(find.byKey(Key('aim:spot-1:$sid')), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
