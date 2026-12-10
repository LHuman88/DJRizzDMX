import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'event_test.dart' show rigOf;
import 'widget_test.dart' show FakeConnection, pumpApp, refresh;

/// Focus Hybrid on a stand at the DJ booth, front facing the room.
const placement = FixturePlacement(
  position: Vec3(-1.5, 0, 1.6),
  orientation: FixtureOrientation.upright(),
);

/// Focus channel offset in the Focus Hybrid's 25ch mode.
const focusAt = 17;

void main() {
  group('RigController focus calibration', () {
    late FakeConnection fake;
    late RigController rig;

    setUp(() {
      fake = FakeConnection();
      rig = RigController(fake);
      rig.setPlacement('focus-1', placement);
    });
    tearDown(() => rig.dispose());

    test('only fixtures with a focus channel take part', () {
      expect(rig.hasFocusChannel('focus-1'), isTrue);
      expect(rig.hasFocusChannel('beam-1'), isTrue);
      expect(rig.hasFocusChannel('spot-1'), isTrue);
      expect(rig.hasFocusChannel('par-1'), isFalse);
    });

    test('captured table rows drive focus wherever the head points', () {
      final venue = rig.venue;
      final floor = venue.aimTestPoints.firstWhere((a) => a.id == 'floor');
      final wall = venue.aimTestPoints.firstWhere((a) => a.id == 'wall-front');
      rig.beginHandFocus('focus-1');
      expect(rig.autoFocusActive('focus-1'), isFalse);

      expect(rig.aimAt('focus-1', floor.point), isTrue);
      rig.setFocusBeam('focus-1', inBeam: const []);
      expect(rig.focusZoomNow('focus-1'), FocusZoom.narrow);
      rig.setFocus('focus-1', 0.8);
      final r1 = rig.captureFocusRow('focus-1', FocusZoom.narrow)!;
      expect(r1.distance, closeTo(rig.beamHit('focus-1')!.distance, 1e-9));

      expect(rig.aimAt('focus-1', wall.point), isTrue);
      rig.setFocus('focus-1', 0.4);
      rig.captureFocusRow('focus-1', FocusZoom.narrow);
      expect(rig.focusModel('focus-1').narrow, hasLength(2));

      // Hand focus back: the engine now focuses for wherever the head is.
      rig.endHandFocus('focus-1');
      expect(rig.autoFocusActive('focus-1'), isTrue);
      rig.aimAt('focus-1', floor.point);
      fake.publish();
      expect(fake.engine.frames[1]![focusAt], closeTo(0.8 * 255, 1));
      rig.aimAt('focus-1', wall.point);
      fake.publish();
      expect(fake.engine.frames[1]![focusAt], closeTo(0.4 * 255, 1));

      // A gobo offset is added when that wheel is in.
      rig.setFocusModel(
        'focus-1',
        rig
            .focusModel('focus-1')
            .withOffset('gobo:Rotating Gobo Wheel', 20 / 255),
      );
      rig.setFocusBeam('focus-1', inBeam: const ['gobo:Rotating Gobo Wheel']);
      fake.publish();
      expect(fake.engine.frames[1]![focusAt], closeTo(0.4 * 255 + 20, 1));

      rig.setAutoFocusEnabled('focus-1', false);
      fake.publish();
      expect(fake.engine.state.autoFocus.readings, isEmpty);
    });

    test('without a placement, a measured distance is used', () {
      rig.setPlacement('spot-1', null);
      rig.setFocus('spot-1', 0.5);
      expect(rig.captureFocusRow('spot-1', FocusZoom.narrow), isNull);
      final r = rig.captureFocusRow('spot-1', FocusZoom.wide, distance: 6);
      expect(r!.distance, 6);
      expect(rig.focusModel('spot-1').wide, hasLength(1));
    });

    test('tables copy between fixtures of the same type only', () {
      final patch = [
        ...rig.patch,
        FixturePatchEntry(
          id: 'focus-2',
          label: 'Focus 2',
          profileKey: rig.entry('focus-1')!.profileKey,
          mode: rig.entry('focus-1')!.mode,
          universe: 2,
          address: 400,
        ),
      ];
      expect(rig.applyPatch(patch), isEmpty);
      rig.captureFocusRow('focus-1', FocusZoom.narrow, distance: 4);
      expect(rig.calibrationSources('focus-2'), ['focus-1']);
      expect(rig.calibrationSources('spot-1'), isEmpty);
      expect(rig.copyCalibration('focus-1', 'focus-2'), isTrue);
      expect(rig.focusModel('focus-2').narrow.single.distance, 4);
      expect(rig.copyCalibration('focus-1', 'spot-1'), isFalse);
    });

    test('calibration is kept per fixture, outside the event', () async {
      final dir = await Directory.systemTemp.createTemp('focus');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/fixture-calibration.json');
      await rig.loadCalibration(file);
      rig.setFocus('focus-1', 0.6);
      rig.captureFocusRow('focus-1', FocusZoom.narrow, distance: 5);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(file.existsSync(), isTrue);

      // A new venue and a new event: the model is still there.
      final rig2 = RigController(FakeConnection());
      addTearDown(rig2.dispose);
      await rig2.loadCalibration(file);
      rig2.loadEvent(
        ShowEvent(fixtures: [for (final e in rig.patch) EventFixture(e)]),
      );
      expect(rig2.focusModel('focus-1').narrow.single.focus, closeTo(0.6, .01));

      // The event carries a copy for another computer.
      final event = rig.toEvent();
      expect(
        event.extensions[FixtureCalibrationBook.eventKey],
        contains('focus-1'),
      );
      final rig3 = RigController(FakeConnection());
      addTearDown(rig3.dispose);
      rig3.loadEvent(
        const EventCodec().decode(const EventCodec().encode(event)),
      );
      expect(rig3.focusModel('focus-1').narrow, hasLength(1));
    });

    test('a model never applies to a fixture of another type', () {
      rig.setFocus('focus-1', 0.6);
      rig.captureFocusRow('focus-1', FocusZoom.narrow, distance: 5);
      final patch = [
        for (final e in rig.patch)
          e.id == 'focus-1'
              ? e.copyWith(profileKey: Fixtures.hydroSpot1, mode: '22ch')
              : e,
      ];
      // Moves the spot out of the way so the new one fits.
      rig.applyPatch([
        for (final e in patch)
          if (e.id != 'spot-1') e,
      ]);
      expect(rig.focusModel('focus-1').isEmpty, isTrue);
    });
  });

  testWidgets('Control page opens focus calibration tables', (tester) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);
    rig.setPlacement('focus-1', placement);
    await tester.tap(find.byKey(const Key('nav:Control')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('focus-calibration')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('focus-cal:focus-1')), findsOneWidget);

    Future<void> tap(String key) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    // Zoom narrow: capture at the floor.
    await tap('focus-aim:focus-1:floor');
    expect(rig.beamHit('focus-1')!.id, 'floor');
    await tap('focus-beam:focus-1:open');
    await tap('focus-beam:focus-1:narrow');
    expect(rig.manualOptics('focus-1').elements, isEmpty);
    await tap('focus:focus-1:+');
    await tap('focus-capture:focus-1:narrow');
    expect(rig.focusModel('focus-1').narrow, hasLength(1));
    expect(find.byKey(const Key('focus-row:focus-1:narrow:0')), findsOneWidget);

    // Zoom wide: add a row by hand and type the numbers.
    await tap('focus-add-row:focus-1:wide');
    expect(rig.focusModel('focus-1').wide, hasLength(1));
    final dist = find.descendant(
      of: find.byKey(const Key('focus-row:focus-1:wide:0:distance')),
      matching: find.byType(TextField),
    );
    await tester.enterText(dist, '20');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      rig.focusModel('focus-1').wide.single.distance,
      closeTo(20 * 0.3048, 1e-9),
    );
    final focus = find.descendant(
      of: find.byKey(const Key('focus-row:focus-1:wide:0:focus')),
      matching: find.byType(TextField),
    );
    await tester.enterText(focus, '100');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      rig.focusModel('focus-1').wide.single.focus,
      closeTo(100 / 255, 1e-9),
    );

    // A gobo offset from the focus set by eye.
    await tap('focus-offset:focus-1:gobo:Rotating Gobo Wheel:try');
    expect(
      rig.manualOptics('focus-1').elements.keys,
      contains('gobo:Rotating Gobo Wheel'),
    );
    await tap('focus:focus-1:+');
    await tap('focus:focus-1:+');
    await tap('focus-offset:focus-1:gobo:Rotating Gobo Wheel:capture');
    expect(
      rig.focusModel('focus-1').offsets['gobo:Rotating Gobo Wheel'],
      isNotNull,
    );
    // The back wall is never offered.
    expect(find.byKey(const Key('focus-aim:focus-1:wall-back')), findsNothing);

    // While open, focus is by hand; closing hands it back.
    await refresh(tester, fake);
    expect(rig.autoFocusActive('focus-1'), isFalse);
    Navigator.of(tester.element(find.byKey(const Key('focus-cal:focus-1'))))
        .pop();
    await tester.pumpAndSettle();
    expect(rig.autoFocusActive('focus-1'), isTrue);
    expect(find.text('Auto focus on'), findsOneWidget);
  });

  testWidgets('3D venue focus targets open calibration aimed there', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    rig.setPlacement('focus-1', placement);
    await tester.tap(find.byKey(const Key('nav:Venue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('v3d-fixture:focus-1')));
    await tester.pumpAndSettle();
    final layer = find.byKey(const Key('v3d-layer:focus'));
    expect(layer, findsOneWidget);
    if (find.byKey(const Key('v3d-focus:focus:floor')).evaluate().isEmpty) {
      await tester.tap(layer);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('v3d-focus:focus:floor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('focus-cal:focus-1')), findsOneWidget);
    expect(rig.beamHit('focus-1')!.id, 'floor');
    expect(rig.autoFocusActive('focus-1'), isFalse);
  });

  testWidgets('room points: edit X/Y/Z on the Venue page, aim in 3D', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    rig.setPlacement('focus-1', placement);
    await tester.tap(find.byKey(const Key('nav:Venue')));
    await tester.pumpAndSettle();
    for (final id in ['dance-floor', 'stage', 'presenter', 'mirror-ball']) {
      expect(find.byKey(Key('v3d-aim:point:$id')), findsOneWidget);
    }
    final x = find.descendant(
      of: find.byKey(const Key('room-point:stage:X')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(x);
    await tester.enterText(x, '-6');
    await tester.pump();
    expect(rig.venue.point('stage')!.point.x, closeTo(-6 * 0.3048, 1e-9));
    // Changing the room size keeps the points.
    final w = find.descendant(
      of: find.byKey(const Key('room-width')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(w);
    await tester.enterText(w, '40');
    await tester.pump();
    expect(rig.venue.point('stage')!.point.x, closeTo(-6 * 0.3048, 1e-9));

    await tester.tap(find.byKey(const Key('v3d-aim:point:dance-floor')));
    await tester.pump();
    expect(rig.beamHit('focus-1')!.id, 'floor');
    // AI Busk hears about them.
    expect([
      for (final p in rig.venueBrief()['points'] as List) p['id'],
    ], contains('mirror-ball'));
  });
}
