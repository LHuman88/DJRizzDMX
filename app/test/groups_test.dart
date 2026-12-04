import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'event_test.dart' show rigOf;
import 'widget_test.dart' show pumpApp, refresh;

void main() {
  testWidgets('build a group, control it together and run a chase', (
    tester,
  ) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);

    await tester.tap(find.byKey(const Key('nav:Groups')));
    await tester.pumpAndSettle();
    expect(find.textContaining('No groups yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('group:suggest')));
    await tester.pumpAndSettle();
    final movers = rig.groups.firstWhere((g) => g.name == 'Movers');
    expect(movers.fixtureIds, ['focus-1', 'spot-1', 'beam-1']);
    expect(rig.groups.any((g) => g.name == 'All'), isTrue);
    expect(rig.dirty, isTrue);

    await tester.tap(find.byKey(Key('group:pick:${movers.id}')));
    await tester.pumpAndSettle();

    // Remove one member; order is kept.
    await tester.tap(find.byKey(const Key('member:remove:spot-1')));
    await tester.pumpAndSettle();
    expect(rig.group(movers.id)!.fixtureIds, ['focus-1', 'beam-1']);

    // Intensity for all three movers at once.
    final up = find.byKey(const Key('group:intensity:+'));
    await tester.ensureVisible(up);
    await tester.tap(up);
    await tester.pump();
    for (final id in ['focus-1', 'beam-1']) {
      expect(rig.manual(id).intensity, closeTo(0.01, 1e-9));
    }
    rig.setGroupIntensity(movers.id, 1);

    // Run the built-in dimmer chase.
    final chase = find.byKey(const Key('fx:run:dimmer-chase'));
    await tester.ensureVisible(chase);
    await tester.tap(chase);
    await tester.pump();
    final start = fake.sent.whereType<StartEffect>().last;
    expect(start.fixtureIds, ['focus-1', 'beam-1']);
    expect(rig.effectsOn(movers.id).single.name, 'Dimmer chase');

    // On the engine: one mover lit at a time.
    fake.engine.state.effects.beat = 0.1;
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![9], 255); // Focus Hybrid dimmer
    fake.engine.state.effects.beat = 1.1;
    fake.engine.tick(elapsed: Duration.zero);
    expect(fake.engine.frames[1]![9], 0);

    // A colour effect runs alongside; a second dimmer effect replaces the
    // first.
    await tester.tap(find.byKey(const Key('fx:run:rainbow')));
    await tester.tap(find.byKey(const Key('fx:run:pulse')));
    await tester.pump();
    expect(rig.effectsOn(movers.id).map((r) => r.name), [
      'Rainbow wave',
      'Pulse',
    ]);

    // The group master scales intensity.
    rig.setGroupMaster(movers.id, 0.5);
    expect(fake.sent.last, isA<SetGroupMaster>());

    await tester.tap(find.byKey(const Key('fx:stopAll')));
    await tester.pump();
    expect(rig.runningEffects, isEmpty);
    expect(fake.engine.state.effects.running, isEmpty);
  });

  testWidgets('fan spreads movers by real degrees inside limits', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    final g = rig.addGroup('Movers', ['focus-1', 'spot-1', 'beam-1']);
    rig.fanGroup(g.id, panDeg: 54, centre: (pan: 0.5, tilt: 0.5));
    expect(rig.manual('focus-1').pan, closeTo(0.45, 1e-9));
    expect(rig.manual('spot-1').pan, closeTo(0.5, 1e-9));
    expect(rig.manual('beam-1').pan, closeTo(0.55, 1e-9));
    // Mirror: ends out, middle in.
    rig.fanGroup(
      g.id,
      tiltDeg: 27,
      mirror: true,
      centre: (pan: 0.5, tilt: 0.5),
    );
    expect(rig.manual('focus-1').tilt, closeTo(0.55, 1e-9));
    expect(rig.manual('spot-1').tilt, closeTo(0.45, 1e-9));
  });

  testWidgets('tap tempo sets the BPM', (tester) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);
    final t0 = DateTime(2026);
    for (var i = 0; i < 4; i++) {
      rig.tapTempo(t0.add(Duration(milliseconds: 500 * i)));
    }
    expect(rig.bpm, closeTo(120, 1e-6));
    expect(fake.sent.whereType<SetTempo>().last.bpm, closeTo(120, 1e-6));
    expect(fake.sent.last, isA<ResyncBeat>());
  });

  testWidgets('groups and saved effects go in the event and come back', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    final g = rig.addGroup('Pair', ['par-1', 'focus-1']);
    rig.saveEffectPreset('Slow rainbow', g.id, EffectLibrary.rainbow.spec);
    final text = const EventCodec().encode(rig.toEvent());
    rig.deleteGroup(g.id);
    expect(rig.groups, isEmpty);
    rig.loadEvent(const EventCodec().decode(text));
    expect(rig.groups.single.fixtureIds, ['par-1', 'focus-1']);
    expect(rig.effectPresets.single.name, 'Slow rainbow');

    // Removing a fixture from the patch drops it from groups.
    rig.applyPatch([
      for (final e in rig.patch)
        if (e.id != 'par-1') e,
    ]);
    expect(rig.groups.single.fixtureIds, ['focus-1']);
  });
}
