import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final cid = Uint8List.fromList(List.generate(16, (i) => i));

  test('encodes a full-universe E1.31 data packet exactly', () {
    final data = Uint8List(512)
      ..[0] = 10
      ..[511] = 20;
    final p = Sacn.buildData(
      universe: 2,
      data: data,
      cid: cid,
      sourceName: 'DJRizzDMX',
      sequence: 5,
    );
    expect(p.length, 638);
    // Root layer.
    expect(p.sublist(0, 16), [
      0x00, 0x10, 0x00, 0x00, //
      0x41, 0x53, 0x43, 0x2d, 0x45, 0x31, 0x2e, 0x31, 0x37, 0x00, 0x00, 0x00,
    ]);
    expect(p.sublist(16, 22), [0x72, 0x6e, 0, 0, 0, 4]);
    expect(p.sublist(22, 38), cid);
    // Framing layer.
    expect(p.sublist(38, 44), [0x72, 0x58, 0, 0, 0, 2]);
    expect(String.fromCharCodes(p.sublist(44, 53)), 'DJRizzDMX');
    expect(p[53], 0);
    expect(p[108], 100); // priority
    expect(p.sublist(109, 115), [0, 0, 5, 0, 0, 2]);
    // DMP layer.
    expect(p.sublist(115, 126),
        [0x72, 0x0b, 0x02, 0xa1, 0, 0, 0, 1, 0x02, 0x01, 0x00]);
    expect(p[126], 10);
    expect(p[637], 20);
  });

  test('round-trips and flags stream termination', () {
    final p = Sacn.parseData(Sacn.buildData(
      universe: 63999,
      data: Uint8List(512),
      cid: cid,
      sourceName: 'x',
      priority: 150,
      options: Sacn.optionStreamTerminated,
    ))!;
    expect(p.universe, 63999);
    expect(p.priority, 150);
    expect(p.streamTerminated, isTrue);
    expect(p.sourceName, 'x');
    expect(p.data.length, 512);
  });

  test('validates universe and priority', () {
    expect(
        () => Sacn.buildData(
            universe: 0, data: Uint8List(1), cid: cid, sourceName: ''),
        throwsRangeError);
    expect(
        () => Sacn.buildData(
            universe: 1,
            data: Uint8List(1),
            cid: cid,
            sourceName: '',
            priority: 201),
        throwsRangeError);
  });

  test('multicast address follows the universe number', () {
    expect(Sacn.multicastAddress(1), '239.255.0.1');
    expect(Sacn.multicastAddress(513), '239.255.2.1');
  });

  test('random CIDs are version 4 UUIDs', () {
    final c = Sacn.randomCid();
    expect(c.length, 16);
    expect(c[6] >> 4, 4);
  });
}
