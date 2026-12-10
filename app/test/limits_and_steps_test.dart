import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:djrizzdmx/rig_controller.dart';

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

  testWidgets('pan and tilt limits from the control page', (tester) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);
    await tester.tap(find.byKey(const Key('nav:Control')));
    await tester.pumpAndSettle();

    // The limits editor folds away above the controls.
    await tester.tap(find.byKey(const Key('limits-open:focus-1')));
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

  group('sweep motion', () {
    test('dwells at each end and travels at a steady speed', () {
      // 0.25–0.75 of 540° is 270°: 2.25 s per pass at 120°/s.
      const lo = 0.25, hi = 0.75;
      expect(SweepMotion.passSeconds(lo, hi, 540), closeTo(2.25, 1e-9));
      expect(SweepMotion.at(0, lo, hi, 540), lo);
      expect(SweepMotion.at(0.3, lo, hi, 540), lo); // dwell
      expect(SweepMotion.at(0.4 + 1.125, lo, hi, 540), closeTo(0.5, 1e-9));
      expect(SweepMotion.at(0.4 + 2.25 + 0.1, lo, hi, 540), hi); // dwell
      expect(
        SweepMotion.at(0.8 + 2.25 + 1.125, lo, hi, 540),
        closeTo(0.5, 1e-9),
      ); // on the way back
      expect(SweepMotion.at(0.8 + 4.5 + 0.1, lo, hi, 540), lo); // looped
    });

    test('a short trim still takes long enough to see', () {
      expect(SweepMotion.passSeconds(0.5, 0.51, 540), 0.8);
    });
  });

  testWidgets('sweep moves the head between the limits as they are trimmed', (
    tester,
  ) async {
    final fake = await pumpApp(tester);
    final rig = rigOf(tester);
    var now = Duration.zero;
    rig.sweepElapsed = () => now;
    rig.setPanTilt('focus-1', 0.3, 0.6);
    await tester.tap(find.byKey(const Key('nav:Control')));
    await tester.pumpAndSettle();
    // The limits editor folds away above the controls.
    await tester.tap(find.byKey(const Key('limits-open:focus-1')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('limits:focus-1'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    int pan16() {
      final f = fake.engine.frames[1]!;
      return (f[0] << 8) | f[1];
    }

    int tilt16() {
      final f = fake.engine.frames[1]!;
      return (f[2] << 8) | f[3];
    }

    final sweep = find.byKey(const Key('limits:focus-1:pan:sweep'));
    await tester.ensureVisible(sweep);
    await tester.tap(sweep);
    await tester.pump();
    expect(rig.sweep, (id: 'focus-1', axis: SweepAxis.pan));
    expect(find.text('Stop sweep'), findsOneWidget);

    // Starts at the pan minimum, beam opened so it shows, tilt held.
    await refresh(tester, fake);
    expect(pan16(), (0.1 * 65535).round());
    expect(tilt16(), (0.6 * 65535).round());
    expect(fake.engine.frames[1]![9], 128); // dimmer 50%

    // At the far end after one pass and a dwell.
    final pass = SweepMotion.passSeconds(0.1, 0.9, 540);
    now = Duration(milliseconds: (400 + pass * 1000 + 100).round());
    await tester.pump(RigController.sweepTick);
    await refresh(tester, fake);
    expect(pan16(), (0.9 * 65535).round());

    // Trimming the maximum moves the far end straight away.
    final down = find.byKey(const Key('limits:focus-1:pan:max:-'));
    await tester.ensureVisible(down);
    await tester.tap(down);
    await tester.pump(RigController.sweepTick);
    await refresh(tester, fake);
    expect(pan16(), ((0.9 - 1 / 540) * 65535).round());

    // The programmer was never touched, and stopping puts the head back.
    expect(rig.manual('focus-1').pan, 0.3);
    await tester.ensureVisible(sweep);
    await tester.pump();
    await tester.tap(sweep);
    await tester.pump();
    expect(rig.sweep, isNull);
    await refresh(tester, fake);
    expect(pan16(), (0.3 * 65535).round());
    expect(fake.engine.frames[1]![9], 0);
  });

  testWidgets('turning limits off or leaving the page stops a sweep', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    await tester.tap(find.byKey(const Key('nav:Control')));
    await tester.pumpAndSettle();
    // The limits editor folds away above the controls.
    await tester.tap(find.byKey(const Key('limits-open:focus-1')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('limits:focus-1'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    rig.startSweep('focus-1', SweepAxis.tilt);
    await tester.pump();
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();
    expect(rig.sweep, isNull);

    await tester.tap(find.byKey(const Key('nav:Control')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('limits-open:focus-1')));
    await tester.pumpAndSettle();
    rig.startSweep('focus-1', SweepAxis.tilt);
    await tester.pump();
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(rig.sweep, isNull);
  });
}
