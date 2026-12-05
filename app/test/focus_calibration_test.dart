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

    test('guided steps build a model that then drives focus', () {
      final plan = rig.focusPlan('focus-1')!;
      expect(plan.hasThrowRange, isTrue);

      // Step 1 and 2: near and far, focused by hand.
      final near = plan.steps[0], far = plan.steps[1];
      expect(rig.prepareFocusStep('focus-1', near), isTrue);
      expect(rig.manualOptics('focus-1').sameSetup(near.optics), isTrue);
      expect(rig.autoFocusActive('focus-1'), isFalse);
      rig.setFocus('focus-1', 0.8);
      final p1 = rig.saveFocusPoint('focus-1')!;
      expect(p1.distance, closeTo(plan.near!.distance, 1e-6));

      expect(rig.prepareFocusStep('focus-1', far), isTrue);
      rig.setFocus('focus-1', 0.4);
      rig.saveFocusPoint('focus-1');
      expect(near.isDone(rig.focusModel('focus-1')), isTrue);
      expect(far.isDone(rig.focusModel('focus-1')), isTrue);

      // Hand focus back: the engine now focuses for wherever the head is.
      rig.endHandFocus('focus-1');
      expect(rig.autoFocusActive('focus-1'), isTrue);
      rig.aimAt('focus-1', plan.near!.point.point);
      fake.publish();
      final atNear = fake.engine.frames[1]![focusAt];
      expect(atNear, closeTo(0.8 * 255, 1));
      rig.aimAt('focus-1', plan.far!.point.point);
      fake.publish();
      expect(fake.engine.frames[1]![focusAt], closeTo(0.4 * 255, 1));

      expect(fake.engine.state.autoFocus.readings['focus-1'], isNotNull);

      rig.setAutoFocusEnabled('focus-1', false);
      fake.publish();
      expect(fake.engine.state.autoFocus.readings, isEmpty);
    });

    test('without a placement, a measured distance is used', () {
      rig.setPlacement('spot-1', null);
      rig.setFocus('spot-1', 0.5);
      expect(rig.saveFocusPoint('spot-1'), isNull);
      final p = rig.saveFocusPoint('spot-1', distance: 6);
      expect(p!.distance, 6);
      expect(rig.focusModel('spot-1').points, hasLength(1));
    });

    test('calibration is kept per fixture, outside the event', () async {
      final dir = await Directory.systemTemp.createTemp('focus');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/fixture-calibration.json');
      await rig.loadCalibration(file);
      rig.setFocus('focus-1', 0.6);
      rig.saveFocusPoint('focus-1', distance: 5);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(file.existsSync(), isTrue);

      // A new venue and a new event: the model is still there.
      final rig2 = RigController(FakeConnection());
      addTearDown(rig2.dispose);
      await rig2.loadCalibration(file);
      rig2.loadEvent(
        ShowEvent(fixtures: [for (final e in rig.patch) EventFixture(e)]),
      );
      expect(rig2.focusModel('focus-1').points.single.focus, closeTo(0.6, .01));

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
      expect(rig3.focusModel('focus-1').points, hasLength(1));
    });

    test('a model never applies to a fixture of another type', () {
      rig.setFocus('focus-1', 0.6);
      rig.saveFocusPoint('focus-1', distance: 5);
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

  testWidgets('Control page opens focus calibration and saves a point', (
    tester,
  ) async {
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

    // Point 1: floor, open beam, zoom narrow.
    expect(find.text('Add point 1 (2 more needed)'), findsOneWidget);
    await tap('focus-aim:focus-1:floor');
    expect(rig.beamHit('focus-1')!.id, 'floor');
    await tap('focus-beam:focus-1:open');
    await tap('focus-beam:focus-1:narrow');
    expect(rig.manualOptics('focus-1').elements, isEmpty);
    await tap('focus:focus-1:+');
    await tap('focus-save:focus-1');
    expect(rig.focusModel('focus-1').points, hasLength(1));
    expect(rig.focusModel('focus-1').points.single.label, 'Floor center');
    expect(find.byKey(const Key('focus-point:focus-1:0')), findsOneWidget);
    expect(find.text('Add point 2 (1 more needed)'), findsOneWidget);

    // Point 2: front wall, gobo in and a prism, zoom wide.
    await tap('focus-aim:focus-1:wall-front');
    await tap('focus-beam:focus-1:gobo:Rotating Gobo Wheel');
    await tap('focus-beam:focus-1:prism:Prism 1:1');
    await tap('focus-beam:focus-1:wide');
    expect(rig.beamHit('focus-1')!.id, 'wall-front');
    expect(rig.manualOptics('focus-1').elements.keys.toSet(), {
      'gobo:Rotating Gobo Wheel',
      'prism:Prism 1:1',
    });
    await tap('focus-save:focus-1');
    expect(rig.focusModel('focus-1').isReady, isTrue);
    expect(find.text('Add a point (optional)'), findsOneWidget);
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
