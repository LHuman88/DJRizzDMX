import 'dart:async';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

const rig = SetPatch([
  FixturePatchEntry(
      id: 'focus',
      label: 'Focus Hybrid',
      profileKey: Fixtures.focusHybrid,
      mode: '25ch',
      universe: 1,
      address: 1),
  FixturePatchEntry(
      id: 'spot',
      label: 'Hydro Spot 1',
      profileKey: Fixtures.hydroSpot1,
      mode: '22ch',
      universe: 1,
      address: 26),
  FixturePatchEntry(
      id: 'beam',
      label: 'Hydro Beam X12',
      profileKey: Fixtures.hydroBeamX12,
      mode: '18ch',
      universe: 1,
      address: 48),
  FixturePatchEntry(
      id: 'par',
      label: 'Freedom Par Hex-4',
      profileKey: Fixtures.freedomParHex4,
      mode: '8ch',
      universe: 2,
      address: 1),
]);

void main() {
  test('every tick sends full frames for both universes', () {
    final sink = LoopbackSink();
    final engine = DmxEngine(sinks: [sink])
      ..apply(rig)
      ..apply(const SetFixtureState('par', FixtureUpdate(intensity: 1)))
      ..tick();
    expect(sink.framesSent, 2);
    expect(sink.latest[1]!.length, 512);
    expect(sink.latest[2]!.length, 512);
    expect(sink.latest[2]![0], 255);
    expect(sink.latest[1]![25], 128); // spot pan centred at address 26
    engine.tick();
    expect(sink.framesSent, 4); // unchanged state is still sent
  });

  test('runs at about 40 Hz without drifting', () async {
    final sink = LoopbackSink();
    final engine = DmxEngine(sinks: [sink]);
    await engine.start();
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    await engine.stop();
    final perUniverse = sink.framesSent / 2;
    expect(perUniverse, inInclusiveRange(36, 41));
    printOnFailure('${engine.stats}');
  });

  test('commands: master, blackout, raw channels, clear', () {
    final sink = LoopbackSink();
    final engine = DmxEngine(sinks: [sink])
      ..apply(rig)
      ..apply(const SetFixtureState('focus', FixtureUpdate(intensity: 1)))
      ..apply(const SetGrandMaster(0.5))
      ..tick();
    expect(sink.latest[1]![9], 0x80);
    engine
      ..apply(const SetBlackout(true))
      ..tick();
    expect(sink.latest[1]![9], 0);
    engine
      ..apply(const SetBlackout(false))
      ..apply(const SetUniverseChannel(2, 100, 42))
      ..tick();
    expect(sink.latest[2]![99], 42);
    engine
      ..apply(const ClearProgrammer())
      ..tick();
    expect(sink.latest[2]![99], 0);
    expect(sink.latest[1]![9], 0);
  });

  group('over the network to a virtual ODE Mk3', () {
    late VirtualNode node;

    setUp(() async {
      node = VirtualNode(
          artNetPort: 0,
          sacnPort: 0,
          bindAddress: InternetAddress.loopbackIPv4);
      await node.start();
    });
    tearDown(() => node.stop());

    Future<void> runFor(DmxEngine engine, Duration d) async {
      await engine.start();
      await Future<void>.delayed(d);
      await engine.stop();
    }

    test('Art-Net lands on ports 1 and 2', () async {
      final engine = DmxEngine(sinks: [
        ArtNetSink(host: '127.0.0.1', port: node.boundArtNetPort),
      ])
        ..apply(rig)
        ..apply(const SetFixtureState('beam', FixtureUpdate(intensity: 1)))
        ..apply(const SetFixtureState(
            'par', FixtureUpdate(intensity: 1, color: Rgb.blue)));
      await runFor(engine, const Duration(milliseconds: 500));
      final p1 = node.ports[0];
      final p2 = node.ports[1];
      expect(p1.protocol, 'Art-Net');
      expect(p1.framesReceived, greaterThan(15));
      expect(p1.sequenceErrors, 0);
      expect(p1.dmx[48 + 10], 255); // beam dimmer at 48 + 11 - 1
      expect(p2.dmx.sublist(0, 8), [255, 0, 0, 255, 0, 0, 0, 0]);
      expect(p1.dmx, engine.frames[1]);
    });

    test('sACN unicast lands and the stream is terminated on stop', () async {
      final engine = DmxEngine(sinks: [
        SacnSink(host: '127.0.0.1', port: node.boundSacnPort),
      ])
        ..apply(rig)
        ..apply(const SetFixtureState('focus', FixtureUpdate(intensity: 1)));
      await runFor(engine, const Duration(milliseconds: 300));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(node.ports[0].protocol, 'sACN');
      expect(node.ports[0].dmx[9], 255);
      expect(node.ports[0].sequenceErrors, 0);
      expect(node.ports[0].terminated, isTrue);
      expect(node.ports[1].terminated, isTrue);
      expect(node.ports[0].signalLost, isTrue);
    });

    test('ArtPoll discovers the node', () async {
      final nodes = await ArtNetDiscovery.poll(
        target: '127.0.0.1',
        port: node.boundArtNetPort,
        timeout: const Duration(milliseconds: 300),
      );
      expect(nodes, hasLength(1));
      expect(nodes.single.shortName, 'Virtual ODE Mk3');
      expect(nodes.single.outputPortAddresses, [0, 1]);
    });
  });

  test('EngineHost runs the engine in its own isolate', () async {
    final host = await EngineHost.spawn(
        snapshotInterval: const Duration(milliseconds: 20));
    host
      ..send(rig)
      ..send(const SetFixtureState('par', FixtureUpdate(intensity: 1)));
    final snap = await host.snapshots
        .firstWhere((s) => s.frames[2]![0] == 255)
        .timeout(const Duration(seconds: 2));
    expect(snap.outputs.single.description, 'Loopback (no hardware)');
    expect(snap.ticks, greaterThan(0));
    await host.shutdown();
  });
}
