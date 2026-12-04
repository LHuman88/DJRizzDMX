import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// sACN (ANSI E1.31) data packet encoding and decoding.
class Sacn {
  Sacn._();

  static const int port = 5568;
  static const int minUniverse = 1;
  static const int maxUniverse = 63999;
  static const int defaultPriority = 100;

  static const int optionPreview = 0x80;
  static const int optionStreamTerminated = 0x40;
  static const int optionForceSync = 0x20;

  static const List<int> _acnPacketId = [
    0x41, 0x53, 0x43, 0x2d, 0x45, 0x31, 0x2e, 0x31, 0x37, 0x00, 0x00, 0x00, //
  ];

  /// Builds an E1.31 data packet carrying [data] (up to 512 slots, start
  /// code 0 is added).
  static Uint8List buildData({
    required int universe,
    required Uint8List data,
    required Uint8List cid,
    required String sourceName,
    int sequence = 0,
    int priority = defaultPriority,
    int options = 0,
    int syncAddress = 0,
  }) {
    if (universe < minUniverse || universe > maxUniverse) {
      throw RangeError.range(universe, minUniverse, maxUniverse, 'universe');
    }
    if (cid.length != 16) throw ArgumentError('CID must be 16 bytes');
    if (data.length > 512) {
      throw ArgumentError.value(data.length, 'data.length', 'max 512');
    }
    if (priority < 0 || priority > 200) {
      throw RangeError.range(priority, 0, 200, 'priority');
    }
    final slots = data.length;
    final total = 126 + slots;
    final p = ByteData(total);
    final bytes = p.buffer.asUint8List();

    // Root layer.
    p.setUint16(0, 0x0010);
    p.setUint16(2, 0x0000);
    bytes.setRange(4, 16, _acnPacketId);
    p.setUint16(16, 0x7000 | (total - 16));
    p.setUint32(18, 0x00000004); // VECTOR_ROOT_E131_DATA
    bytes.setRange(22, 38, cid);

    // Framing layer.
    p.setUint16(38, 0x7000 | (total - 38));
    p.setUint32(40, 0x00000002); // VECTOR_E131_DATA_PACKET
    final name = utf8.encode(sourceName);
    bytes.setRange(44, 44 + min(name.length, 63), name);
    p.setUint8(108, priority);
    p.setUint16(109, syncAddress);
    p.setUint8(111, sequence & 0xff);
    p.setUint8(112, options);
    p.setUint16(113, universe);

    // DMP layer.
    p.setUint16(115, 0x7000 | (total - 115));
    p.setUint8(117, 0x02); // VECTOR_DMP_SET_PROPERTY
    p.setUint8(118, 0xa1); // Address type and data type.
    p.setUint16(119, 0x0000); // First property address.
    p.setUint16(121, 0x0001); // Address increment.
    p.setUint16(123, slots + 1); // Property value count incl. start code.
    p.setUint8(125, 0x00); // DMX start code.
    bytes.setRange(126, 126 + slots, data);
    return bytes;
  }

  /// Decodes an E1.31 data packet, or returns null if [packet] is not one.
  static SacnDataPacket? parseData(Uint8List packet) {
    if (packet.length < 126) return null;
    for (var i = 0; i < 12; i++) {
      if (packet[4 + i] != _acnPacketId[i]) return null;
    }
    final p = ByteData.sublistView(packet);
    if (p.getUint32(18) != 4 || p.getUint32(40) != 2 || p.getUint8(117) != 2) {
      return null;
    }
    final count = p.getUint16(123);
    if (count < 1 || count > 513 || packet.length < 125 + count) return null;
    var nameEnd = 44;
    while (nameEnd < 108 && packet[nameEnd] != 0) {
      nameEnd++;
    }
    return SacnDataPacket(
      universe: p.getUint16(113),
      priority: p.getUint8(108),
      sequence: p.getUint8(111),
      options: p.getUint8(112),
      sourceName:
          utf8.decode(packet.sublist(44, nameEnd), allowMalformed: true),
      cid: Uint8List.fromList(packet.sublist(22, 38)),
      startCode: p.getUint8(125),
      data: Uint8List.fromList(packet.sublist(126, 125 + count)),
    );
  }

  /// The multicast group for [universe]: 239.255.hi.lo.
  static String multicastAddress(int universe) =>
      '239.255.${(universe >> 8) & 0xff}.${universe & 0xff}';

  /// A random component identifier (version 4 UUID bytes).
  static Uint8List randomCid([Random? random]) {
    final r = random ?? Random.secure();
    final cid = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
    cid[6] = (cid[6] & 0x0f) | 0x40;
    cid[8] = (cid[8] & 0x3f) | 0x80;
    return cid;
  }
}

class SacnDataPacket {
  const SacnDataPacket({
    required this.universe,
    required this.priority,
    required this.sequence,
    required this.options,
    required this.sourceName,
    required this.cid,
    required this.startCode,
    required this.data,
  });

  final int universe;
  final int priority;
  final int sequence;
  final int options;
  final String sourceName;
  final Uint8List cid;
  final int startCode;
  final Uint8List data;

  bool get streamTerminated => options & Sacn.optionStreamTerminated != 0;
  bool get preview => options & Sacn.optionPreview != 0;
}
