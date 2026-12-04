import 'dart:async';
import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/app.dart';
import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Runs the real engine in-process, ticking only when told to, so widget
/// tests stay deterministic.
class FakeConnection implements EngineConnection {
  final sink = LoopbackSink();
  late final engine = DmxEngine(sinks: [sink]);
  final _snapshots = StreamController<EngineSnapshot>.broadcast();
  final sent = <EngineCommand>[];

  @override
  Stream<EngineSnapshot> get snapshots => _snapshots.stream;

  @override
  void send(EngineCommand command) {
    sent.add(command);
    engine.apply(command);
  }

  @override
  void setOutputs(List<OutputConfig> outputs) {}

  void publish() {
    engine.tick();
    _snapshots.add(
      EngineSnapshot(
        frames: {
          for (final e in engine.frames.entries)
            e.key: Uint8List.fromList(e.value),
        },
        outputs: const [OutputStatus('Loopback (no hardware)', 2, null)],
        ticks: 1,
        meanLateMicros: 0,
        maxLateMicros: 0,
        skipped: 0,
      ),
    );
  }

  @override
  Future<void> shutdown() => _snapshots.close();
}

Future<FakeConnection> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1400, 1000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = FakeConnection();
  await tester.pumpWidget(DJRizzApp(connect: () async => fake));
  await tester.pump();
  return fake;
}

Future<void> refresh(WidgetTester tester, FakeConnection fake) async {
  fake.publish();
  await tester.pump();
}

void main() {
  testWidgets('drives the engine and shows the outputs', (tester) async {
    final fake = await pumpApp(tester);

    expect(find.text('DJRizzDMX'), findsOneWidget);
    expect(fake.sent.first, isA<SetPatch>());

    // Full intensity on the first fixture (Focus Hybrid).
    await tester.drag(
      find.byKey(const Key('fader:focus-1:Dimmer')),
      const Offset(800, 0),
    );
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![9], 255);

    await tester.tap(find.byKey(const Key('nav:Output')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Loopback'), findsOneWidget);

    await tester.tap(find.byKey(const Key('blackout')));
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![9], 0);
    expect(find.text('BLACKOUT ON'), findsOneWidget);
  });

  testWidgets('wheel slots, ranges and special functions', (tester) async {
    final fake = await pumpApp(tester);
    final hybrid = FixtureLibrary.builtin()[Fixtures.focusHybrid];
    final red = hybrid.channels['Color Wheel']!.capabilities.firstWhere(
      (c) => c.slotNumber == 2,
    );

    await tester.tap(
      find.byKey(Key('option:focus-1:Color Wheel:${red.start}')),
    );
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![4], red.midpoint);

    // Shutter: pick strobe, then a fader within the strobe range appears.
    final strobe = find.byKey(const Key('option:focus-1:Shutter:64'));
    await tester.ensureVisible(strobe);
    await tester.pumpAndSettle();
    await tester.tap(strobe);
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![8], inInclusiveRange(64, 95));
    expect(find.byKey(const Key('within:focus-1:Shutter')), findsOneWidget);

    // Special functions are locked until unlocked.
    final menu = find.byKey(const Key('menu:focus-1:Special Functions'));
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<RangeOption>>(menu).onChanged, isNull);
    await tester.ensureVisible(find.byKey(const Key('unlock-special')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unlock-special')));
    await tester.pump();
    expect(
      tester.widget<DropdownButton<RangeOption>>(menu).onChanged,
      isNotNull,
    );

    // Reset puts everything back.
    await tester.drag(
      find.byKey(const Key('panel:focus-1')),
      const Offset(0, 5000),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reset-fixture')));
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![4], 0);
    expect(fake.engine.frames[1]![8], 32);
  });

  testWidgets('gobo shake: checkbox, speed and rotate slider', (tester) async {
    final fake = await pumpApp(tester);
    final hybrid = FixtureLibrary.builtin()[Fixtures.focusHybrid];
    final patched = fake.engine.state.patch.byId('focus-1')!;
    final layout = FixtureControlLayout.of(hybrid, patched.mode);
    final c = layout.controls.firstWhere(
      (c) => c.label == 'Rotating Gobo Wheel',
    );
    expect(c.kind, ControlKind.goboShake);
    final wheel = patched.address - 1 + c.offsets[0];
    final rotation = patched.address - 1 + c.offsets[1];
    const id = 'focus-1';
    const key = 'Rotating Gobo Wheel';
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await refresh(tester, fake);
    }

    // Pick gobo 4, then tick Shake: gobo 4's shake range is sent.
    final gobo4 = hybrid.channels[key]!.capabilities.firstWhere(
      (x) => x.type == 'WheelSlot' && x.slotNumber == 4,
    );
    await tap(find.byKey(Key('option:$id:$key:${gobo4.start}')));
    expect(fake.engine.frames[1]![wheel], gobo4.midpoint);
    await tap(find.byKey(const Key('shake:$id:$key')));
    expect(fake.engine.frames[1]![wheel], inInclusiveRange(106, 119));
    expect(
      find.textContaining('= DMX ${fake.engine.frames[1]![wheel]}'),
      findsOneWidget,
    );

    // Full speed shake.
    await tester.drag(
      find.byKey(const Key('shakeSpeed:$id:$key')),
      const Offset(1000, 0),
    );
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![wheel], 119);

    // Rotate fully CW, then stop.
    final spin = find.byKey(const Key('spin:$id:$key'));
    await tester.ensureVisible(spin);
    await tester.pumpAndSettle();
    await tester.drag(spin, const Offset(-1000, 0));
    await refresh(tester, fake);
    expect(fake.engine.frames[1]![rotation], 128);
    await tap(find.byTooltip('Stop rotation').first);
    expect(fake.engine.frames[1]![rotation], inInclusiveRange(190, 192));
    // The gobo keeps shaking while it rotates.
    expect(fake.engine.frames[1]![wheel], 119);

    // Untick Shake: back to the plain gobo.
    await tap(find.byKey(const Key('shake:$id:$key')));
    expect(fake.engine.frames[1]![wheel], gobo4.midpoint);
  });

  testWidgets('par colour mixer drives the emitters', (tester) async {
    final fake = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('pick:par-1')));
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('fader:par-1:Dimmer')),
      const Offset(800, 0),
    );
    await tester.tap(find.byKey(const Key('swatch:par-1:Red')));
    await refresh(tester, fake);
    // 8ch: dimmer, R, G, B, A, W, UV, strobe.
    expect(fake.engine.frames[2]!.sublist(0, 7), [255, 255, 0, 0, 0, 0, 0]);

    await tester.drag(
      find.byKey(const Key('emitter:par-1:UV')),
      const Offset(800, 0),
    );
    await refresh(tester, fake);
    expect(fake.engine.frames[2]![6], 255);
  });

  for (final profile in FixtureLibrary.builtin().profiles) {
    for (final mode in profile.modes) {
      for (final size in const [Size(1400, 1000), Size(820, 1180)]) {
        testWidgets(
          'control page builds for ${profile.displayName} ${mode.shortName} '
          'at ${size.width.round()} wide',
          (tester) async {
            final fake = await pumpApp(tester, size: size);
            fake.publish();
            final home = tester.state(find.byType(HomePage));
            final rig = (home as dynamic).rig as RigController;
            final issues = rig.applyPatch([
              FixturePatchEntry(
                id: 'x',
                label: 'Test',
                profileKey: profile.key,
                mode: mode.shortName,
                universe: 1,
                address: 1,
              ),
            ]);
            expect(issues, isEmpty);
            await refresh(tester, fake);
            expect(find.byKey(const Key('panel:x')), findsOneWidget);
            expect(tester.takeException(), isNull);
            // Scroll to the bottom to build every card.
            await tester.drag(
              find.byKey(const Key('panel:x')),
              const Offset(0, -5000),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('patch page: address, mode and validation', (tester) async {
    final fake = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();

    SetPatch lastPatch() => fake.sent.whereType<SetPatch>().last;
    final before = fake.sent.whereType<SetPatch>().length;

    // Move the Hydro Spot onto the Focus Hybrid: rejected, nothing sent.
    await tester.enterText(find.byKey(const Key('address:spot-1')), '10');
    await tester.pump();
    expect(fake.sent.whereType<SetPatch>().length, before);
    expect(find.textContaining('overlaps'), findsNWidgets(2));
    expect(find.textContaining('Not sent'), findsOneWidget);

    // Past 512.
    await tester.enterText(find.byKey(const Key('address:spot-1')), '500');
    await tester.pump();
    expect(find.textContaining('past 512'), findsOneWidget);

    // Next free address fixes it and goes live.
    final next = find.byKey(const Key('next-free:spot-1'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pump();
    expect(find.textContaining('Patch is live'), findsOneWidget);
    final spot = lastPatch().fixtures.firstWhere((f) => f.id == 'spot-1');
    expect(spot.address, 26);

    // Valid edit goes live straight away.
    await tester.enterText(find.byKey(const Key('address:par-1')), '100');
    await tester.pump();
    expect(
      lastPatch().fixtures.firstWhere((f) => f.id == 'par-1').address,
      100,
    );

    // Switch the Focus Hybrid to 19ch.
    final mode = find.byKey(const Key('mode:focus-1'));
    await tester.ensureVisible(mode);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('19 ch · Basic 19-channel').last);
    await tester.pumpAndSettle();
    expect(
      lastPatch().fixtures.firstWhere((f) => f.id == 'focus-1').mode,
      '19ch',
    );
  });

  testWidgets('patch page: add a fixture at the next free address', (
    tester,
  ) async {
    final fake = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-fixture')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add:confirm')));
    await tester.pumpAndSettle();
    final patch = fake.sent.whereType<SetPatch>().last.fixtures;
    expect(patch, hasLength(5));
    // Default type is the first profile, in its largest mode, after the
    // movers on universe 1.
    expect(patch.last.universe, 1);
    expect(patch.last.address, 66);
  });
}
