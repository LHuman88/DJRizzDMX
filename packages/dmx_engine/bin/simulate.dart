// Virtual ENTTEC ODE Mk3: listens for Art-Net and sACN, answers ArtPoll and
// shows what each of its two DMX ports would output.
//
//   dart run dmx_engine:simulate            # monitor only
//   dart run dmx_engine:simulate --demo     # also run the demo show into it
//   dart run dmx_engine:simulate --sacn     # demo over sACN instead of Art-Net
import 'dart:async';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';

Future<void> main(List<String> args) async {
  final demo = args.contains('--demo') || args.contains('--sacn');
  final node = VirtualNode();
  try {
    await node.start();
  } on SocketException catch (e) {
    stderr.writeln('Could not open ports 6454/5568 (${e.message}). '
        'Is another Art-Net/sACN app running?');
    exit(1);
  }
  stdout.writeln('${node.shortName} listening: Art-Net 6454 '
      '(port 1 = 0:0:0, port 2 = 0:0:1), sACN 5568 (universes 1, 2). '
      'Ctrl+C to stop.');

  DmxEngine? engine;
  Timer? show;
  if (demo) {
    engine = DmxEngine(sinks: [
      args.contains('--sacn')
          ? SacnSink(host: '127.0.0.1')
          : ArtNetSink(host: '127.0.0.1'),
    ])
      ..apply(demoRig);
    await engine.start();
    final clock = Stopwatch()..start();
    show = Timer.periodic(const Duration(milliseconds: 25), (_) {
      demoFrame(clock.elapsedMilliseconds / 1000).forEach(engine!.apply);
    });
  }

  final screen = Timer.periodic(const Duration(seconds: 1), (_) {
    stdout.write('\x1b[2J\x1b[H');
    stdout.writeln('${node.shortName}  ${DateTime.now()}');
    for (final p in node.ports) {
      final state = p.signalLost
          ? (p.terminated ? 'STREAM TERMINATED' : 'NO SIGNAL')
          : '${p.frameRate.toStringAsFixed(0)} fps';
      stdout.writeln('\nPort ${p.number}: $state  '
          '${p.protocol ?? ''} ${p.source ?? ''}  '
          'frames ${p.framesReceived}, sequence errors ${p.sequenceErrors}');
      stdout.write(dmxTable(p.dmx, rows: 8));
    }
    if (engine != null) stdout.writeln('\nEngine: ${engine.stats}');
  });

  await ProcessSignal.sigint.watch().first;
  screen.cancel();
  show?.cancel();
  await engine?.stop();
  await node.stop();
  exit(0);
}

/// Channel values 16 per row, first [rows] rows.
String dmxTable(List<int> dmx, {int rows = 32}) {
  final b = StringBuffer();
  for (var r = 0; r < rows; r++) {
    b.write('${(r * 16 + 1).toString().padLeft(3)}: ');
    for (var c = 0; c < 16; c++) {
      b.write(dmx[r * 16 + c].toString().padLeft(4));
    }
    b.writeln();
  }
  return b.toString();
}
