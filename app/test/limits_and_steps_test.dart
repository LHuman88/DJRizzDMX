import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'event_test.dart' show rigOf;
import 'widget_test.dart' show pumpApp, refresh;

void main() {
  testWidgets('slider arrows step by one', (tester) async {
    await pumpApp(tester);
    final rig = rigOf(tester);

    // Dimmer: 1% per press.
    final up = find.byKey(const Key('fader:focus-1:Dimmer:+'));
    await tester.ensureVisible(up);
    await tester.tap(up);
    await tester.pump();
    await tester.tap(up);
    await tester.pump();
    expect(rig.manual('focus-1').intensity, closeTo(0.02, 1e-9));
    await tester.tap(find.byKey(const Key('fader:focus-1:Dimmer:-')));
    await tester.pump();
    expect(rig.manual('focus-1').intensity, closeTo(0.01, 1e-9));

    // Pan: 1° of the 540° travel per press.
    rig.setPanTilt('focus-1', 0.5, 0.5);
    await tester.pump();
    final pan = find.byKey(const Key('pan:focus-1:+'));
    await tester.ensureVisible(pan);
    await tester.tap(pan);
    await tester.pump();
    expect(rig.manual('focus-1').pan, closeTo(0.5 + 1 / 540, 1e-9));

    // Raw 16-bit channel: one coarse DMX value.
    rig.setRaw('focus-1', 'Zoom', 100, fine: 7);
    await tester.pump();
    final zoom = find.byKey(const Key('fader:focus-1:Zoom:+'));
    await tester.ensureVisible(zoom);
    await tester.tap(zoom);
    await tester.pump();
    expect(rig.manual('focus-1').raw['Zoom'], 101);
    expect(rig.manual('focus-1').fine['Zoom'], 7);

    // Grand master.
    rig.setMaster(0.5);
    await tester.tap(find.byKey(const Key('nav:Output')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('master:-')));
    await tester.pump();
    expect(rig.master, closeTo(0.49, 1e-9));
  });

  testWidgets('pan and tilt limits from the patch page', (tester) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const Key('limits:focus-1'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    var limits = rig.entry('focus-1')!.limits;
    expect(limits.isNone, isFalse);
    expect(fake.sent.whereType<SetPatch>().last.fixtures.first.limits, limits);

    // Tilt max down 1°.
    final down = find.byKey(const Key('limits:focus-1:tilt:max:-'));
    await tester.ensureVisible(down);
    await tester.tap(down);
    await tester.pump();
    expect(rig.entry('focus-1')!.limits.tiltMax, closeTo(0.9 - 1 / 270, 1e-9));
    limits = rig.entry('focus-1')!.limits;

    // Asking for a position outside the limits stops at the edge, in the
    // controls and on the wire.
    rig.setPanTilt('focus-1', 0, 1);
    expect(rig.manual('focus-1').pan, limits.panMin);
    expect(rig.manual('focus-1').tilt, limits.tiltMax);
    await refresh(tester, fake);
    final f = fake.engine.frames[1]!;
    expect((f[0] << 8) | f[1], (limits.panMin * 65535).round());
    expect((f[2] << 8) | f[3], (limits.tiltMax * 65535).round());

    // Saved with the event.
    final saved = rig.toEvent().fixtures.first.patch.limits;
    expect(saved, limits);
  });
}
