import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../protocols/artnet.dart';
import '../protocols/sacn.dart';

/// A software stand-in for an ENTTEC ODE Mk3: two DMX output ports fed by
/// Art-Net or sACN, answering ArtPoll like the real node.
///
/// Lets the whole output path be tested on one machine with no hardware.
class VirtualNode {
  VirtualNode({
    this.shortName = 'Virtual ODE Mk3',
    this.longName = 'DJRizzDMX simulator: 2-port Art-Net/sACN node',
    this.artNetPortAddresses = const [0, 1],
    this.sacnUniverses = const [1, 2],
    this.artNetPort = ArtNet.port,
    this.sacnPort = Sacn.port,
    this.bindAddress,
  });

  final String shortName;
  final String longName;

  /// Port-Address each DMX port listens to (port 1 first).
  final List<int> artNetPortAddresses;

  /// sACN universe each DMX port listens to (port 1 first).
  final List<int> sacnUniverses;
  final int artNetPort;
  final int sacnPort;
  final InternetAddress? bindAddress;

  RawDatagramSocket? _artNet;
  RawDatagramSocket? _sacn;

  late final List<NodePort> ports = [
    for (var i = 0; i < artNetPortAddresses.length; i++) NodePort(i + 1),
  ];

  final _updates = StreamController<NodePort>.broadcast();

  /// Fires each time a port receives a frame.
  Stream<NodePort> get updates => _updates.stream;

  int get boundArtNetPort => _artNet?.port ?? artNetPort;
  int get boundSacnPort => _sacn?.port ?? sacnPort;

  Future<void> start({bool artNet = true, bool sacn = true}) async {
    final address = bindAddress ?? InternetAddress.anyIPv4;
    if (artNet) {
      _artNet =
          await RawDatagramSocket.bind(address, artNetPort, reuseAddress: true);
      _artNet!.listen((e) => _onArtNet(e));
    }
    if (sacn) {
      _sacn =
          await RawDatagramSocket.bind(address, sacnPort, reuseAddress: true);
      _sacn!.listen((e) => _onSacn(e));
    }
  }

  /// Also listen to sACN multicast for this node's universes.
  void joinSacnMulticast() {
    for (final u in sacnUniverses) {
      _sacn?.joinMulticast(InternetAddress(Sacn.multicastAddress(u)));
    }
  }

  Future<void> stop() async {
    _artNet?.close();
    _sacn?.close();
    _artNet = null;
    _sacn = null;
    await _updates.close();
  }

  void _onArtNet(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final dg = _artNet?.receive();
    if (dg == null) return;
    final op = ArtNet.opCodeOf(dg.data);
    if (op == ArtNet.opPoll) {
      _artNet!.send(
        ArtNet.buildPollReply(
          ip: _replyIp(dg.address),
          shortName: shortName,
          longName: longName,
          outputUniverses: [for (final a in artNetPortAddresses) a & 0x0f],
          net: artNetPortAddresses.first >> 8,
          subNet: (artNetPortAddresses.first >> 4) & 0x0f,
        ),
        dg.address,
        dg.port,
      );
      return;
    }
    final dmx = ArtNet.parseDmx(dg.data);
    if (dmx == null) return;
    final i = artNetPortAddresses.indexOf(dmx.portAddress);
    if (i < 0) return;
    ports[i]._receive(dmx.data, 'Art-Net', dg.address.address, dmx.sequence);
    _updates.add(ports[i]);
  }

  void _onSacn(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final dg = _sacn?.receive();
    if (dg == null) return;
    final packet = Sacn.parseData(dg.data);
    if (packet == null || packet.startCode != 0) return;
    final i = sacnUniverses.indexOf(packet.universe);
    if (i < 0) return;
    if (packet.streamTerminated) {
      ports[i]._terminate();
    } else {
      ports[i]
          ._receive(packet.data, 'sACN', dg.address.address, packet.sequence);
    }
    _updates.add(ports[i]);
  }

  List<int> _replyIp(InternetAddress to) =>
      to.isLoopback ? [127, 0, 0, 1] : [0, 0, 0, 0];
}

/// One DMX output port on the virtual node.
class NodePort {
  NodePort(this.number);

  final int number;
  final Uint8List dmx = Uint8List(512);
  final Stopwatch _sinceLast = Stopwatch();
  final List<int> _recent = [];
  final Stopwatch _clock = Stopwatch()..start();

  int framesReceived = 0;
  int sequenceErrors = 0;
  String? protocol;
  String? source;
  bool terminated = false;
  int? _lastSequence;

  /// Time since the last frame, or null if none has arrived.
  Duration? get sinceLastFrame =>
      framesReceived == 0 ? null : _sinceLast.elapsed;

  /// Many fixtures blackout or freeze about a second after DMX stops.
  bool get signalLost =>
      terminated ||
      sinceLastFrame == null ||
      sinceLastFrame! > const Duration(seconds: 1);

  /// Frames per second over the last second.
  double get frameRate {
    final now = _clock.elapsedMilliseconds;
    _recent.removeWhere((t) => now - t > 1000);
    return _recent.length.toDouble();
  }

  void _receive(Uint8List data, String protocol, String source, int seq) {
    dmx.setRange(0, data.length, data);
    if (data.length < 512) dmx.fillRange(data.length, 512, 0);
    framesReceived++;
    terminated = false;
    this.protocol = protocol;
    this.source = source;
    if (seq != 0 && _lastSequence != null) {
      final expected = protocol == 'Art-Net'
          ? _lastSequence! % 255 + 1
          : (_lastSequence! + 1) & 0xff;
      if (seq != expected) sequenceErrors++;
    }
    _lastSequence = seq;
    _sinceLast
      ..reset()
      ..start();
    _recent.add(_clock.elapsedMilliseconds);
  }

  void _terminate() {
    terminated = true;
  }
}

/// Sends ArtPoll and collects the ArtPollReply packets that come back.
class ArtNetDiscovery {
  ArtNetDiscovery._();

  /// Polls [target] (default: limited broadcast) and returns every node
  /// that answers within [timeout].
  static Future<List<ArtPollReply>> poll({
    String target = '255.255.255.255',
    int port = ArtNet.port,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final replies = <String, ArtPollReply>{};
    final sub = socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      final reply = ArtNet.parsePollReply(dg.data);
      if (reply != null) {
        // Key by sender so nodes that report 0.0.0.0 are still distinct.
        replies['${dg.address.address}/${reply.shortName}'] = reply;
      }
    });
    socket.send(ArtNet.buildPoll(), InternetAddress(target), port);
    await Future<void>.delayed(timeout);
    await sub.cancel();
    socket.close();
    return replies.values.toList();
  }
}
