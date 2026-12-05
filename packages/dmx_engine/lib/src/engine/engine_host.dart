import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../output/sinks.dart';
import 'commands.dart';
import 'engine.dart';
import '../focus/auto_focus.dart';
import 'output_layers.dart';

/// Where to send DMX. Plain data, so it can cross into the engine isolate,
/// which builds the actual sockets.
sealed class OutputConfig {
  const OutputConfig();

  DmxSink createSink();
}

class ArtNetOutput extends OutputConfig {
  /// Defaults suit an ENTTEC ODE Mk3 with port 1 on Art-Net 0:0:0 and
  /// port 2 on 0:0:1.
  const ArtNetOutput({
    required this.host,
    this.portAddresses = const {1: 0, 2: 1},
    this.port = 6454,
  });

  final String host;
  final Map<int, int> portAddresses;
  final int port;

  @override
  DmxSink createSink() =>
      ArtNetSink(host: host, portAddresses: portAddresses, port: port);
}

class SacnOutput extends OutputConfig {
  const SacnOutput({
    this.host,
    this.universeMap = const {1: 1, 2: 2},
    this.priority = 100,
    this.port = 5568,
  });

  /// Unicast target; null for multicast.
  final String? host;
  final Map<int, int> universeMap;
  final int priority;
  final int port;

  @override
  DmxSink createSink() => SacnSink(
      host: host, universeMap: universeMap, priority: priority, port: port);
}

class LoopbackOutput extends OutputConfig {
  const LoopbackOutput();

  @override
  DmxSink createSink() => LoopbackSink();
}

/// A periodic view of the engine for the UI: the frames being sent and how
/// the outputs and timing are doing.
class EngineSnapshot {
  const EngineSnapshot({
    required this.frames,
    required this.outputs,
    required this.ticks,
    required this.meanLateMicros,
    required this.maxLateMicros,
    required this.skipped,
    this.beat = 0,
    this.bpm = 120,
    this.runningEffects = const [],
    this.layers = const {},
    this.autoFocus = const {},
  });

  final Map<int, Uint8List> frames;
  final List<OutputStatus> outputs;
  final int ticks;
  final int meanLateMicros;
  final int maxLateMicros;
  final int skipped;

  /// The engine's beat clock: beats elapsed, and tempo.
  final double beat;
  final double bpm;

  /// Ids of the effects running now, in start order.
  final List<String> runningEffects;

  /// Fixtures whose output something other than the programmer is
  /// changing: effects, group masters, busk flash and strobe.
  final Map<String, List<FixtureLayer>> layers;

  /// What auto focus is doing per fixture id: throw distance and focus.
  final Map<String, AutoFocusReading> autoFocus;
}

class OutputStatus {
  const OutputStatus(this.description, this.framesSent, this.error);

  final String description;
  final int framesSent;
  final String? error;

  bool get ok => error == null;
}

/// How a UI talks to an engine: commands in, snapshots out.
abstract interface class EngineConnection {
  Stream<EngineSnapshot> get snapshots;
  void send(EngineCommand command);
  void setOutputs(List<OutputConfig> outputs);
  Future<void> shutdown();
}

/// Runs a [DmxEngine] in its own isolate. The UI talks to it only through
/// commands and reads it only through snapshots.
class EngineHost implements EngineConnection {
  EngineHost._(this._isolate, this._commands, this._snapshots, this._exit);

  final Isolate _isolate;
  final SendPort _commands;
  final Stream<EngineSnapshot> _snapshots;
  final ReceivePort _exit;

  /// Snapshots at roughly [spawn]'s `snapshotInterval`.
  @override
  Stream<EngineSnapshot> get snapshots => _snapshots;

  static Future<EngineHost> spawn({
    List<OutputConfig> outputs = const [LoopbackOutput()],
    double hz = 40,
    Duration snapshotInterval = const Duration(milliseconds: 50),
  }) async {
    final fromEngine = ReceivePort();
    final exit = ReceivePort();
    final isolate = await Isolate.spawn(
      _main,
      _Boot(fromEngine.sendPort, outputs, hz, snapshotInterval),
      debugName: 'dmx-engine',
      onExit: exit.sendPort,
    );
    final stream = fromEngine.asBroadcastStream();
    final commands = await stream.first as SendPort;
    final snapshots = stream
        .where((m) => m is EngineSnapshot)
        .cast<EngineSnapshot>()
        .asBroadcastStream();
    return EngineHost._(isolate, commands, snapshots, exit);
  }

  @override
  void send(EngineCommand command) => _commands.send(command);

  @override
  void setOutputs(List<OutputConfig> outputs) =>
      _commands.send(_SetOutputs(outputs));

  /// Stops output cleanly (sACN sends stream-terminated packets) and ends
  /// the isolate.
  @override
  Future<void> shutdown() async {
    final done = _exit.first;
    _commands.send(const _Shutdown());
    await done.timeout(const Duration(seconds: 2), onTimeout: () {
      _isolate.kill(priority: Isolate.immediate);
    });
    _exit.close();
  }

  static Future<void> _main(_Boot boot) async {
    final inbox = ReceivePort();
    boot.toHost.send(inbox.sendPort);
    final engine = DmxEngine(
      hz: boot.hz,
      sinks: [for (final o in boot.outputs) o.createSink()],
    );
    await engine.start();
    final snapshotTimer = Timer.periodic(boot.snapshotInterval, (_) {
      final s = engine.stats;
      boot.toHost.send(EngineSnapshot(
        frames: {
          for (final e in engine.frames.entries)
            e.key: Uint8List.fromList(e.value),
        },
        outputs: [
          for (final sink in engine.sinks)
            OutputStatus(
                sink.description, sink.framesSent, sink.lastError?.toString()),
        ],
        ticks: s.ticks,
        meanLateMicros: s.mean.inMicroseconds,
        maxLateMicros: s.max.inMicroseconds,
        skipped: s.skipped,
        beat: engine.state.effects.beat,
        bpm: engine.state.effects.bpm,
        runningEffects: engine.state.effects.running.keys.toList(),
        layers: engine.layers,
        autoFocus: Map.of(engine.state.autoFocus.readings),
      ));
    });
    await for (final message in inbox) {
      switch (message) {
        case EngineCommand():
          engine.apply(message);
        case _SetOutputs(:final outputs):
          await engine.setSinks([for (final o in outputs) o.createSink()]);
        case _Shutdown():
          snapshotTimer.cancel();
          await engine.stop();
          inbox.close();
      }
    }
    Isolate.exit();
  }
}

class _Boot {
  const _Boot(this.toHost, this.outputs, this.hz, this.snapshotInterval);
  final SendPort toHost;
  final List<OutputConfig> outputs;
  final double hz;
  final Duration snapshotInterval;
}

class _SetOutputs {
  const _SetOutputs(this.outputs);
  final List<OutputConfig> outputs;
}

class _Shutdown {
  const _Shutdown();
}
