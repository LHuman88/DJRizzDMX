import 'dart:async';
import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/app.dart';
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

void main() {
  testWidgets('drives the engine and shows the outputs', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fake = FakeConnection();
    await tester.pumpWidget(DJRizzApp(connect: () async => fake));
    await tester.pump();

    expect(find.text('DJRizzDMX'), findsOneWidget);
    expect(fake.sent.first, isA<SetPatch>());

    // Full intensity on the selected fixture (Focus Hybrid).
    await tester.drag(find.byKey(const Key('intensity')), const Offset(500, 0));
    fake.publish();
    await tester.pump();
    expect(fake.engine.frames[1]![9], 255);
    expect(find.textContaining('Loopback'), findsOneWidget);

    await tester.tap(find.byKey(const Key('blackout')));
    await tester.pump();
    fake.publish();
    expect(fake.engine.frames[1]![9], 0);
    expect(find.text('BLACKOUT ON'), findsOneWidget);
  });
}
