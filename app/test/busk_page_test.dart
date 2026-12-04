import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/busk/busk_controller.dart';
import 'package:djrizzdmx/home_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_test.dart';

/// A 24" 1080p touch screen.
const bigScreen = Size(1920, 1080);

Future<FakeConnection> openBusk(
  WidgetTester tester, {
  Size size = bigScreen,
}) async {
  final fake = await pumpApp(tester, size: size);
  await tester.tap(find.byKey(const Key('nav:Busk')));
  await tester.pump();
  return fake;
}

BuskState lastBusk(FakeConnection fake) =>
    fake.sent.whereType<SetBusk>().last.busk;

BuskController buskOf(WidgetTester tester) =>
    (tester.state(find.byType(HomePage)) as dynamic).busk as BuskController;

void main() {
  testWidgets('lays out on a large touch screen with groups and masters', (
    tester,
  ) async {
    await openBusk(tester);
    expect(tester.takeException(), isNull);
    for (final id in ['all', 'movers', 'pars']) {
      expect(find.byKey(Key('busk-group:$id')), findsOneWidget);
      expect(find.byKey(Key('busk-strip:$id')), findsOneWidget);
    }
    expect(find.byKey(const Key('busk-tap')), findsOneWidget);
    expect(find.byKey(const Key('busk-blackout')), findsOneWidget);
    expect(find.byKey(const Key('busk-punt')), findsOneWidget);
    expect(find.byKey(const Key('busk-fx:circle')), findsOneWidget);
  });

  testWidgets('also fits an iPad in portrait', (tester) async {
    await openBusk(tester, size: const Size(820, 1180));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('busk-tap')), findsOneWidget);
  });

  testWidgets('effect pads start and stop effects on the selected group', (
    tester,
  ) async {
    final fake = await openBusk(tester);
    await tester.tap(find.byKey(const Key('busk-group:movers')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-fx:circle')));
    await tester.pump();
    final start = fake.sent.whereType<StartEffect>().last;
    expect(start.spec.attribute, EffectAttribute.position);
    expect(start.spec.shape, MotionShape.circle);
    expect(start.fixtureIds, ['focus-1', 'spot-1', 'beam-1']);
    expect(start.travelDeg.keys, hasLength(3));

    // Circle again on the same selection stops it.
    await tester.tap(find.byKey(const Key('busk-fx:circle')));
    await tester.pump();
    expect(fake.sent.last, isA<StopEffect>());
    expect(buskOf(tester).effects, isEmpty);

    // Movement effects skip the par.
    await tester.tap(find.byKey(const Key('busk-group:all')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-fx:figure8')));
    await tester.tap(find.byKey(const Key('busk-fx:rainbow')));
    await tester.pump();
    final effects = buskOf(tester).effects;
    expect(effects.first.fixtureIds, isNot(contains('par-1')));
    expect(effects.last.fixtureIds, contains('par-1'));
    // The engine runs them: the par's colour moves.
    expect(fake.engine.state.effects.running.keys, hasLength(2));
  });

  testWidgets('colour pad colours the selection and brings it up', (
    tester,
  ) async {
    final fake = await openBusk(tester);
    await tester.tap(find.byKey(const Key('busk-group:pars')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-color:Blue')));
    await tester.pump();
    await refresh(tester, fake);
    // Hex-4 8ch on universe 2: dimmer, R, G, B, ...
    expect(fake.engine.frames[2]!.sublist(0, 4), [255, 0, 0, 255]);
  });

  testWidgets('flash is held only while pressed', (tester) async {
    final fake = await openBusk(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('busk-flash:pars'))),
    );
    await tester.pump();
    expect(lastBusk(fake).flash, {'par-1'});
    await refresh(tester, fake);
    expect(fake.engine.frames[2]![0], 255);
    await gesture.up();
    await tester.pump();
    expect(lastBusk(fake).flash, isEmpty);
  });

  testWidgets('strobe holds, is capped at 3 Hz, and unlocks only on hold', (
    tester,
  ) async {
    final fake = await openBusk(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('busk-strobe'))),
    );
    await tester.pump();
    expect(lastBusk(fake).strobe, hasLength(4));
    await g.up();
    await tester.pump();
    expect(lastBusk(fake).strobe, isEmpty);

    expect(find.byKey(const Key('busk-strobe-rate:10')), findsNothing);
    await tester.tap(find.byKey(const Key('busk-strobe-unlock')));
    await tester.pump();
    expect(find.byKey(const Key('busk-strobe-rate:10')), findsNothing);
    await tester.longPress(find.byKey(const Key('busk-strobe-unlock')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-strobe-rate:10')));
    await tester.pump();
    expect(lastBusk(fake).effectiveStrobeHz, 10);
  });

  testWidgets('group fader masters its fixtures', (tester) async {
    final fake = await openBusk(tester);
    final fader = find.descendant(
      of: find.byKey(const Key('busk-strip:movers')),
      matching: find.byType(GestureDetector),
    );
    final box = tester.getRect(fader.first);
    await tester.tapAt(Offset(box.center.dx, box.top + box.height * 0.75));
    await tester.pump();
    final m = fake.sent.whereType<SetGroupMaster>().last;
    expect(m.level, closeTo(0.25, 0.02));
    expect(m.fixtureIds, ['focus-1', 'spot-1', 'beam-1']);
  });

  testWidgets('tap tempo sets the BPM', (tester) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    expect(busk.bpm, 120);
    busk.setBpm(128.0);
    await tester.pump();
    expect(find.text('128.0'), findsOneWidget);
    expect(fake.sent.whereType<SetTempo>().last.bpm, 128);
    await tester.tap(find.byKey(const Key('busk-half')));
    await tester.pump();
    expect(fake.sent.whereType<SetTempo>().last.bpm, 64);
    await tester.tap(find.byKey(const Key('busk-sync')));
    await tester.pump();
    expect((fake.sent.last as ResyncBeat).bar, isTrue);
  });

  testWidgets('lock ignores pads except blackout and punt', (tester) async {
    final fake = await openBusk(tester);
    await tester.tap(find.byKey(const Key('busk-lock')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-fx:pulse')));
    await tester.pump();
    expect(fake.sent.whereType<StartEffect>(), isEmpty);

    await tester.tap(find.byKey(const Key('busk-blackout')));
    await tester.pump();
    expect(fake.sent.whereType<SetBlackout>().last.on, isTrue);

    await tester.tap(find.byKey(const Key('busk-punt')));
    await tester.pump();
    await refresh(tester, fake);
    // Punt clears blackout and brings every fixture up warm.
    expect(fake.sent.whereType<SetBlackout>().last.on, isFalse);
    expect(fake.engine.frames[2]![0], greaterThan(150));
  });

  testWidgets('quantised effects wait for the next beat', (tester) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    // Slow tempo, so the test is nowhere near a bar line: a bar is 8 s.
    busk.setBpm(30);
    await tester.tap(find.text('On Bar'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-fx:pulse')));
    await tester.pump();
    expect(busk.quantize, Quantize.bar);
    // Not yet: it waits for the bar line.
    expect(fake.sent.whereType<StartEffect>(), isEmpty);
    await tester.pump(const Duration(milliseconds: 8100));
    expect(fake.sent.whereType<StartEffect>(), hasLength(1));
  });

  testWidgets('shows saved fixture groups and uses their masters', (
    tester,
  ) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    final g = busk.rig.addGroup('Beams', ['beam-1', 'spot-1']);
    await tester.pump();
    expect(find.byKey(const Key('busk-group:movers')), findsNothing);
    expect(find.byKey(Key('busk-group:${g.id}')), findsOneWidget);
    busk.setGroupLevel(g.id, 0.5);
    expect(busk.rig.groupMaster(g.id), 0.5);
    final m = fake.sent.whereType<SetGroupMaster>().last;
    expect(m.groupId, g.id);
    expect(m.fixtureIds, ['beam-1', 'spot-1']);
  });
}
