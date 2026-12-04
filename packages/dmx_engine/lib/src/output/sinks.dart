import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../protocols/artnet.dart';
import '../protocols/sacn.dart';

/// Somewhere DMX frames go: a network node, a USB interface, or memory.
///
/// The engine calls [send] once per universe per tick with a full 512-slot
/// frame. [send] must not block: network sinks fire and forget.
abstract class DmxSink {
  String get description;

  /// The app universes (1-based) this sink carries.
  Iterable<int> get universes;

  Future<void> open();
  void send(int universe, Uint8List frame);
  Future<void> close();

  /// Number of frames handed to the transport since [open].
  int get framesSent;

  /// The last send error, or null when the sink is healthy.
  Object? get lastError;
}

/// Sends ArtDmx unicast (or broadcast) to an Art-Net node such as the
/// ENTTEC ODE Mk3.
class ArtNetSink implements DmxSink {
  /// [portAddresses] maps app universe → Art-Net Port-Address. The default
  /// maps universe 1 → 0:0:0 and 2 → 0:0:1, which is how ODE Mk3 ports 1 and
  /// 2 must be set in its web page.
  ArtNetSink({
    required this.host,
    Map<int, int>? portAddresses,
    this.port = ArtNet.port,
  }) : portAddresses = portAddresses ?? const {1: 0, 2: 1};

  final String host;
  final int port;
  final Map<int, int> portAddresses;

  RawDatagramSocket? _socket;
  late final InternetAddress _address = InternetAddress(host);
  final Map<int, int> _sequence = {};
  int _framesSent = 0;
  Object? _lastError;

  @override
  String get description => 'Art-Net to $host '
      '(${portAddresses.entries.map((e) => 'U${e.key}→${ArtNet.formatPortAddress(e.value)}').join(', ')})';

  @override
  Iterable<int> get universes => portAddresses.keys;

  @override
  int get framesSent => _framesSent;

  @override
  Object? get lastError => _lastError;

  @override
  Future<void> open() async {
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _socket!.broadcastEnabled = true;
  }

  @override
  void send(int universe, Uint8List frame) {
    final portAddress = portAddresses[universe];
    final socket = _socket;
    if (portAddress == null || socket == null) return;
    // Sequence runs 1..255; 0 would tell the node to ignore ordering.
    final seq = (_sequence[universe] ?? 0) % 255 + 1;
    _sequence[universe] = seq;
    try {
      socket.send(
        ArtNet.buildDmx(portAddress: portAddress, data: frame, sequence: seq),
        _address,
        port,
      );
      _framesSent++;
      _lastError = null;
    } on SocketException catch (e) {
      _lastError = e;
    }
  }

  @override
  Future<void> close() async {
    _socket?.close();
    _socket = null;
  }
}

/// Sends sACN (E1.31). Unicast to [host] by default, because iPadOS needs a
/// special entitlement for multicast. Pass a null host for multicast.
class SacnSink implements DmxSink {
  SacnSink({
    this.host,
    Map<int, int>? universeMap,
    this.priority = Sacn.defaultPriority,
    this.sourceName = 'DJRizzDMX',
    this.port = Sacn.port,
    Uint8List? cid,
  })  : universeMap = universeMap ?? const {1: 1, 2: 2},
        cid = cid ?? Sacn.randomCid();

  final String? host;
  final int port;

  /// App universe → sACN universe.
  final Map<int, int> universeMap;
  final int priority;
  final String sourceName;
  final Uint8List cid;

  RawDatagramSocket? _socket;
  final Map<int, int> _sequence = {};
  int _framesSent = 0;
  Object? _lastError;

  @override
  String get description => 'sACN ${host == null ? 'multicast' : 'to $host'} '
      '(${universeMap.entries.map((e) => 'U${e.key}→${e.value}').join(', ')})';

  @override
  Iterable<int> get universes => universeMap.keys;

  @override
  int get framesSent => _framesSent;

  @override
  Object? get lastError => _lastError;

  @override
  Future<void> open() async {
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _socket!.multicastLoopback = true;
  }

  InternetAddress _target(int sacnUniverse) => host == null
      ? InternetAddress(Sacn.multicastAddress(sacnUniverse))
      : InternetAddress(host!);

  void _sendPacket(int universe, Uint8List frame, int options) {
    final sacnUniverse = universeMap[universe];
    final socket = _socket;
    if (sacnUniverse == null || socket == null) return;
    final seq = ((_sequence[universe] ?? -1) + 1) & 0xff;
    _sequence[universe] = seq;
    try {
      socket.send(
        Sacn.buildData(
          universe: sacnUniverse,
          data: frame,
          cid: cid,
          sourceName: sourceName,
          sequence: seq,
          priority: priority,
          options: options,
        ),
        _target(sacnUniverse),
        port,
      );
      _framesSent++;
      _lastError = null;
    } on SocketException catch (e) {
      _lastError = e;
    }
  }

  @override
  void send(int universe, Uint8List frame) => _sendPacket(universe, frame, 0);

  /// Sends three stream-terminated packets per universe (E1.31 6.2.6) so
  /// receivers release the universe at once instead of waiting 2.5 s.
  @override
  Future<void> close() async {
    if (_socket == null) return;
    final empty = Uint8List(512);
    for (var i = 0; i < 3; i++) {
      for (final u in universeMap.keys) {
        _sendPacket(u, empty, Sacn.optionStreamTerminated);
      }
    }
    _socket?.close();
    _socket = null;
  }
}

/// Keeps the latest frame per universe in memory. Used by the simulator,
/// the on-screen monitor and tests.
class LoopbackSink implements DmxSink {
  LoopbackSink({this.universes = const [1, 2]});

  @override
  final Iterable<int> universes;

  final Map<int, Uint8List> latest = {};
  final _controller = StreamController<(int, Uint8List)>.broadcast(sync: true);
  int _framesSent = 0;

  /// Every frame as it is sent: (universe, copy of frame).
  Stream<(int, Uint8List)> get frames => _controller.stream;

  @override
  String get description => 'Loopback (no hardware)';

  @override
  int get framesSent => _framesSent;

  @override
  Object? get lastError => null;

  @override
  Future<void> open() async {}

  @override
  void send(int universe, Uint8List frame) {
    final copy = Uint8List.fromList(frame);
    latest[universe] = copy;
    _framesSent++;
    if (_controller.hasListener) _controller.add((universe, copy));
  }

  @override
  Future<void> close() async {}
}
