import 'dart:convert';
import 'dart:typed_data';

/// Art-Net 4 packet encoding and decoding.
///
/// Only the packets DJRizzDMX needs: ArtDmx (DMX data), ArtPoll (discovery)
/// and ArtPollReply (a node announcing itself).
class ArtNet {
  ArtNet._();

  static const int port = 6454;
  static const int protocolVersion = 14;

  static const int opPoll = 0x2000;
  static const int opPollReply = 0x2100;
  static const int opDmx = 0x5000;

  static final Uint8List id =
      Uint8List.fromList([0x41, 0x72, 0x74, 0x2d, 0x4e, 0x65, 0x74, 0x00]);

  /// Largest valid 15-bit Port-Address (Net:SubNet:Universe).
  static const int maxPortAddress = 0x7fff;

  /// Builds an ArtDmx packet.
  ///
  /// [portAddress] is the 15-bit Art-Net Port-Address (0 = 0:0:0).
  /// [sequence] is 1–255, or 0 to disable re-ordering at the receiver.
  /// [data] holds the DMX slots after the start code; its length is padded
  /// to an even number between 2 and 512 as the spec requires.
  static Uint8List buildDmx({
    required int portAddress,
    required Uint8List data,
    int sequence = 0,
    int physical = 0,
  }) {
    _checkPortAddress(portAddress);
    if (data.length > 512) {
      throw ArgumentError.value(data.length, 'data.length', 'max 512');
    }
    var length = data.length < 2 ? 2 : data.length;
    if (length.isOdd) length++;
    final packet = Uint8List(18 + length);
    packet.setRange(0, 8, id);
    packet[8] = opDmx & 0xff; // OpCode is little-endian.
    packet[9] = opDmx >> 8;
    packet[10] = 0; // ProtVer is big-endian.
    packet[11] = protocolVersion;
    packet[12] = sequence & 0xff;
    packet[13] = physical & 0xff;
    packet[14] = portAddress & 0xff; // SubUni: SubNet (high nibble) + Universe.
    packet[15] = (portAddress >> 8) & 0x7f; // Net.
    packet[16] = length >> 8;
    packet[17] = length & 0xff;
    packet.setRange(18, 18 + data.length, data);
    return packet;
  }

  /// Builds an ArtPoll packet asking every node to reply with ArtPollReply.
  static Uint8List buildPoll({int flags = 0x00, int diagPriority = 0x10}) {
    final packet = Uint8List(14);
    packet.setRange(0, 8, id);
    packet[8] = opPoll & 0xff;
    packet[9] = opPoll >> 8;
    packet[10] = 0;
    packet[11] = protocolVersion;
    packet[12] = flags;
    packet[13] = diagPriority;
    return packet;
  }

  /// Returns the OpCode of an Art-Net packet, or null if [packet] is not one.
  static int? opCodeOf(Uint8List packet) {
    if (packet.length < 10) return null;
    for (var i = 0; i < 8; i++) {
      if (packet[i] != id[i]) return null;
    }
    return packet[8] | (packet[9] << 8);
  }

  /// Decodes an ArtDmx packet, or returns null if [packet] is not one.
  static ArtDmxPacket? parseDmx(Uint8List packet) {
    if (opCodeOf(packet) != opDmx || packet.length < 18) return null;
    final length = (packet[16] << 8) | packet[17];
    if (length > 512 || packet.length < 18 + length) return null;
    return ArtDmxPacket(
      sequence: packet[12],
      physical: packet[13],
      portAddress: ((packet[15] & 0x7f) << 8) | packet[14],
      data: Uint8List.fromList(packet.sublist(18, 18 + length)),
    );
  }

  /// Builds an ArtPollReply. Used by the simulator to pretend to be a node.
  static Uint8List buildPollReply({
    required List<int> ip,
    required String shortName,
    required String longName,
    List<int> mac = const [0, 0, 0, 0, 0, 0],
    int net = 0,
    int subNet = 0,
    List<int> outputUniverses = const [0, 1],
    int oem = 0,
    int estaManufacturer = 0,
  }) {
    if (outputUniverses.length > 4) {
      throw ArgumentError('ArtPollReply carries at most 4 ports');
    }
    final p = Uint8List(239);
    p.setRange(0, 8, id);
    p[8] = opPollReply & 0xff;
    p[9] = opPollReply >> 8;
    p.setRange(10, 14, ip);
    p[14] = port & 0xff; // Port is little-endian, always 6454.
    p[15] = port >> 8;
    p[18] = net & 0x7f;
    p[19] = subNet & 0x0f;
    p[20] = oem >> 8;
    p[21] = oem & 0xff;
    p[24] = estaManufacturer & 0xff;
    p[25] = estaManufacturer >> 8;
    _writeString(p, 26, 18, shortName);
    _writeString(p, 44, 64, longName);
    p[172] = 0;
    p[173] = outputUniverses.length;
    for (var i = 0; i < outputUniverses.length; i++) {
      p[174 + i] = 0x80; // Port can output DMX512.
      p[182 + i] = 0x80; // GoodOutputA: data is being transmitted.
      p[190 + i] = outputUniverses[i] & 0x0f; // SwOut.
    }
    p.setRange(201, 207, mac);
    p.setRange(207, 211, ip); // BindIp.
    p[211] = 1; // BindIndex.
    return p;
  }

  /// Decodes an ArtPollReply, or returns null if [packet] is not one.
  static ArtPollReply? parsePollReply(Uint8List packet) {
    if (opCodeOf(packet) != opPollReply || packet.length < 207) return null;
    final net = packet[18] & 0x7f;
    final subNet = packet[19] & 0x0f;
    final numPorts = packet[173].clamp(0, 4);
    final outputs = <int>[];
    for (var i = 0; i < numPorts; i++) {
      if (packet[174 + i] & 0x80 != 0) {
        outputs.add((net << 8) | (subNet << 4) | (packet[190 + i] & 0x0f));
      }
    }
    return ArtPollReply(
      ip: '${packet[10]}.${packet[11]}.${packet[12]}.${packet[13]}',
      shortName: _readString(packet, 26, 18),
      longName: _readString(packet, 44, 64),
      outputPortAddresses: outputs,
      mac: packet
          .sublist(201, 207)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(':'),
    );
  }

  /// Formats a Port-Address the way consoles show it, e.g. `0:0:1`.
  static String formatPortAddress(int portAddress) {
    _checkPortAddress(portAddress);
    return '${portAddress >> 8}:${(portAddress >> 4) & 0x0f}:'
        '${portAddress & 0x0f}';
  }

  static void _checkPortAddress(int portAddress) {
    if (portAddress < 0 || portAddress > maxPortAddress) {
      throw RangeError.range(portAddress, 0, maxPortAddress, 'portAddress');
    }
  }

  static void _writeString(Uint8List p, int offset, int size, String s) {
    final bytes = ascii.encode(s.replaceAll(RegExp(r'[^\x20-\x7e]'), '?'));
    final n = bytes.length < size - 1 ? bytes.length : size - 1;
    p.setRange(offset, offset + n, bytes);
  }

  static String _readString(Uint8List p, int offset, int size) {
    var end = offset;
    while (end < offset + size && p[end] != 0) {
      end++;
    }
    return ascii.decode(p.sublist(offset, end), allowInvalid: true);
  }
}

class ArtDmxPacket {
  const ArtDmxPacket({
    required this.sequence,
    required this.physical,
    required this.portAddress,
    required this.data,
  });

  final int sequence;
  final int physical;
  final int portAddress;
  final Uint8List data;
}

class ArtPollReply {
  const ArtPollReply({
    required this.ip,
    required this.shortName,
    required this.longName,
    required this.outputPortAddresses,
    required this.mac,
  });

  final String ip;
  final String shortName;
  final String longName;

  /// Port-Addresses of the node's DMX output ports, in port order.
  final List<int> outputPortAddresses;
  final String mac;

  @override
  String toString() => '$shortName ($ip) outputs '
      '${outputPortAddresses.map(ArtNet.formatPortAddress).join(', ')}';
}
