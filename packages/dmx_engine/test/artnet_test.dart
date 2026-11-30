import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  group('ArtDmx', () {
    test('encodes the header exactly', () {
      final data = Uint8List(512)
        ..[0] = 255
        ..[511] = 7;
      final p = ArtNet.buildDmx(portAddress: 0x0123, data: data, sequence: 9);
      expect(p.length, 18 + 512);
      expect(p.sublist(0, 18), [
        0x41, 0x72, 0x74, 0x2d, 0x4e, 0x65, 0x74, 0x00, // "Art-Net\0"
        0x00, 0x50, // OpDmx, little-endian
        0x00, 0x0e, // ProtVer 14
        9, // sequence
        0, // physical
        0x23, // SubUni
        0x01, // Net
        0x02, 0x00, // length 512, big-endian
      ]);
      expect(p[18], 255);
      expect(p.last, 7);
    });

    test('pads odd and tiny lengths to an even count', () {
      expect(ArtNet.buildDmx(portAddress: 0, data: Uint8List(3)).length, 22);
      expect(ArtNet.buildDmx(portAddress: 0, data: Uint8List(0)).length, 20);
    });

    test('rejects out-of-range port addresses', () {
      expect(() => ArtNet.buildDmx(portAddress: 0x8000, data: Uint8List(2)),
          throwsRangeError);
    });

    test('round-trips through the parser', () {
      final data = Uint8List.fromList(List.generate(512, (i) => i & 0xff));
      final parsed = ArtNet.parseDmx(
          ArtNet.buildDmx(portAddress: 1, data: data, sequence: 200))!;
      expect(parsed.portAddress, 1);
      expect(parsed.sequence, 200);
      expect(parsed.data, data);
    });

    test('formats Port-Addresses as Net:SubNet:Universe', () {
      expect(ArtNet.formatPortAddress(0), '0:0:0');
      expect(ArtNet.formatPortAddress(0x0123), '1:2:3');
    });
  });

  group('ArtPoll', () {
    test('encodes ArtPoll', () {
      expect(ArtNet.buildPoll(), [
        0x41, 0x72, 0x74, 0x2d, 0x4e, 0x65, 0x74, 0x00, //
        0x00, 0x20, 0x00, 0x0e, 0x00, 0x10,
      ]);
      expect(ArtNet.opCodeOf(ArtNet.buildPoll()), ArtNet.opPoll);
    });

    test('round-trips ArtPollReply', () {
      final p = ArtNet.buildPollReply(
        ip: [192, 168, 0, 10],
        shortName: 'ODE Mk3',
        longName: 'ENTTEC ODE Mk3',
        mac: [0, 0x50, 0xc2, 1, 2, 3],
        outputUniverses: [0, 1],
      );
      expect(p.length, 239);
      final r = ArtNet.parsePollReply(p)!;
      expect(r.ip, '192.168.0.10');
      expect(r.shortName, 'ODE Mk3');
      expect(r.longName, 'ENTTEC ODE Mk3');
      expect(r.outputPortAddresses, [0, 1]);
      expect(r.mac, '00:50:c2:01:02:03');
    });

    test('ignores packets that are not Art-Net', () {
      expect(ArtNet.opCodeOf(Uint8List(20)), isNull);
      expect(ArtNet.parseDmx(ArtNet.buildPoll()), isNull);
    });
  });
}
