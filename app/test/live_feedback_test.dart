import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:djrizzdmx/widgets/step_slider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_test.dart' show FakeConnection, pumpApp, refresh;

void main() {
  group('rig live tracking', () {
    late FakeConnection fake;
    late RigController rig;
    late DateTime now;

    setUp(() {
      fake = FakeConnection();
      now = DateTime(2026);
      rig = RigController(fake, clock: () => now);
    });

    Future<void> publish() async {
      fake.publish();
      await Future<void>.delayed(Duration.zero);
    }

    FixturePatchEntry e(String id) => rig.entry(id)!;
    List<int> offsetsOf(String id, String channel) {
      final o = rig.channelOffsets(e(id), channel)!;
      return [o.coarse, ?o.fine];
    }

    test('manual moves are not "driven"', () async {
      rig.setRaw('par-1', 'Red', 200);
      rig.setIntensity('par-1', 1);
      now = now.add(const Duration(seconds: 1));
      await publish();
      expect(rig.isDriven(e('par-1'), offsetsOf('par-1', 'Red')), isFalse);
      expect(
        rig.expectedValue(e('par-1'), offsetsOf('par-1', 'Red').first),
        200,
      );
    });

    test('the engine catching up is not "driven"', () async {
      rig.setIntensity('par-1', 1);
      // The engine hasn't caught up yet: it still sends the dimmer at 0.
      fake.engine.apply(
        const SetFixtureState('par-1', FixtureUpdate(intensity: 0)),
      );
      await publish();
      expect(fake.engine.frames[2]![0], 0);
      expect(rig.isDriven(e('par-1'), [0]), isFalse);
      // Still different well after the change: something else is in charge.
      now = now.add(const Duration(seconds: 1));
      await publish();
      expect(rig.isDriven(e('par-1'), [0]), isTrue);
      expect(rig.driversOf('par-1'), isEmpty);
    });

    test('grand master and blackout are not "driven"', () async {
      rig.setIntensity('par-1', 1);
      rig.setMaster(0.5);
      now = now.add(const Duration(seconds: 1));
      await publish();
      expect(rig.isDriven(e('par-1'), [0]), isFalse);
      rig.setBlackout(true);
      now = now.add(const Duration(seconds: 1));
      await publish();
      expect(rig.isDriven(e('par-1'), [0]), isFalse);
    });

    test('a group effect drives the channels it changes, named', () async {
      final g = rig.addGroup('Pars', ['par-1']);
      rig.setIntensity('par-1', 1);
      rig.startGroupEffect(
        g.id,
        const EffectSpec(
          attribute: EffectAttribute.color,
          palette: [Rgb(0, 0, 1)],
        ),
        name: 'Blue wash',
      );
      now = now.add(const Duration(seconds: 1));
      await publish();
      expect(rig.isDriven(e('par-1'), offsetsOf('par-1', 'Blue')), isTrue);
      // The dimmer is untouched by a colour effect.
      expect(rig.isDriven(e('par-1'), [0]), isFalse);
      expect(rig.driversOf('par-1', changes: {EffectAttribute.color}), [
        'Blue wash · Pars',
      ]);
      expect(
        rig.driversOf('par-1', changes: {EffectAttribute.position}),
        isEmpty,
      );

      // It stays marked for a moment after it stops, then clears.
      rig.stopGroupEffects(g.id);
      await publish();
      now = now.add(const Duration(milliseconds: 500));
      expect(rig.isDriven(e('par-1'), offsetsOf('par-1', 'Blue')), isTrue);
      now = now.add(RigController.hold);
      expect(rig.isDriven(e('par-1'), offsetsOf('par-1', 'Blue')), isFalse);
    });

    test('a live driver (AI Busk) is named on what it changes', () async {
      rig.setLiveDriver('AI Busk', ['beam-1']);
      // AI Busk sends looks straight to the engine.
      fake.send(
        const SetFixtureState(
          'beam-1',
          FixtureUpdate(intensity: 1, pan: 0.2, tilt: 0.8),
        ),
      );
      now = now.add(const Duration(seconds: 1));
      await publish();
      final pan = offsetsOf(
        'beam-1',
        rig
            .layoutOf(e('beam-1'))
            .controls
            .firstWhere((c) => c.kind == ControlKind.xyPad)
            .channels
            .first
            .key,
      );
      expect(rig.isDriven(e('beam-1'), pan), isTrue);
      expect(rig.driversOf('beam-1'), ['AI Busk']);
      expect(rig.driversOf('par-1'), isEmpty);
      final live = rig.livePanTilt(e('beam-1'))!;
      expect(live.pan, closeTo(0.2, 0.01));
      expect(live.tilt, closeTo(0.8, 0.01));
      rig.clearLiveDriver('AI Busk');
      expect(rig.driversOf('beam-1'), isEmpty);
    });
  });

  testWidgets('control page shows what another source is sending', (
    tester,
  ) async {
    final fake = await pumpApp(tester);
    final rig =
        (tester.state(find.byType(HomePage)) as dynamic).rig as RigController;
    await tester.tap(find.byKey(const Key('pick:par-1')));
    await tester.pump();
    expect(find.textContaining('Live from'), findsNothing);

    final g = rig.addGroup('Pars', ['par-1']);
    rig.startGroupEffect(
      g.id,
      const EffectSpec(attribute: EffectAttribute.intensity, low: 1, high: 1),
      name: 'Hold full',
    );
    await refresh(tester, fake);

    expect(find.text('Live from Hold full · Pars'), findsWidgets);
    // The dimmer is at 0 % on the control page but full is going out.
    final dimmer = rig
        .layoutOf(rig.entry('par-1')!)
        .controls
        .firstWhere(
          (c) => c.channels.any((ch) => ch.role == ChannelRole.intensity),
        );
    final out = tester.widget<Text>(
      find.byKey(Key('out:par-1:${dimmer.label}')),
    );
    expect(out.data, 'out 255');
    expect(out.style?.color, StepSlider.liveColor);
    final slider = tester.widget<StepSlider>(
      find.byWidgetPredicate(
        (w) => w is StepSlider && w.id == 'fader:par-1:${dimmer.channel.key}',
      ),
    );
    expect(slider.value, 0);
    expect(slider.live, 1);
    expect(slider.driven, isTrue);
    expect(
      find.byKey(Key('fader:par-1:${dimmer.channel.key}:live')),
      findsOneWidget,
    );

    rig.stopAllEffects();
    await refresh(tester, fake);
    await tester.pump(RigController.hold + const Duration(milliseconds: 100));
    await refresh(tester, fake);
  });
}
