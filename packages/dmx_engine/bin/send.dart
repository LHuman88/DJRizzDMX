// Runs the demo show to a real node, e.g. the ODE Mk3 once it arrives.
//
//   dart run dmx_engine:send 192.168.0.10            # Art-Net
//   dart run dmx_engine:send 192.168.0.10 --sacn     # sACN unicast
//   dart run dmx_engine:send 192.168.0.10 --still    # hold one look, no motion
import 'dart:async';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';

Future<void> main(List<String> args) async {
  final hosts = args.where((a) => !a.startsWith('--')).toList();
  if (hosts.isEmpty) {
    stderr.writeln(
        'Usage: dart run dmx_engine:send <node-ip> [--sacn] [--still]');
    exit(64);
  }
  final sink = args.contains('--sacn')
      ? SacnSink(host: hosts.first)
      : ArtNetSink(host: hosts.first);
  final engine = DmxEngine(sinks: [sink])..apply(demoRig);
  await engine.start();
  print('Sending to ${sink.description} at 40 Hz. Ctrl+C to stop.');
  final clock = Stopwatch()..start();
  final still = args.contains('--still');
  final show = Timer.periodic(const Duration(milliseconds: 25), (_) {
    demoFrame(still ? 0 : clock.elapsedMilliseconds / 1000)
        .forEach(engine.apply);
  });
  final status = Timer.periodic(const Duration(seconds: 5), (_) {
    print(
        '${engine.stats}${sink.lastError != null ? '  ERROR ${sink.lastError}' : ''}');
  });
  await ProcessSignal.sigint.watch().first;
  show.cancel();
  status.cancel();
  await engine.stop();
  exit(0);
}
