import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

import '../tool/gen_builtin_fixtures.dart' as gen;

void main() {
  final library = FixtureLibrary.builtin();

  test('the embedded library matches fixtures/*.json', () {
    final expected = gen.generate(Directory('fixtures'));
    final actual =
        File('lib/src/fixtures/builtin_fixtures.g.dart').readAsStringSync();
    expect(actual, expected,
        reason: 'Run: dart run tool/gen_builtin_fixtures.dart');
  });

  test('has the four target fixtures with every DMX mode', () {
    Map<String, int> counts(String key) =>
        {for (final m in library[key].modes) m.shortName: m.channelCount};
    expect(counts(Fixtures.focusHybrid), {'19ch': 19, '23ch': 23, '25ch': 25});
    expect(counts(Fixtures.hydroSpot1), {'17ch': 17, '20ch': 20, '22ch': 22});
    expect(counts(Fixtures.hydroBeamX12), {'14ch': 14, '18ch': 18});
    expect(counts(Fixtures.freedomParHex4), {'6ch': 6, '8ch': 8, '12ch': 12});
  });

  for (final profile in library.profiles) {
    group(profile.displayName, () {
      test('every channel covers 0-255 with no gaps or overlaps', () {
        for (final c in profile.channels.values) {
          var next = 0;
          for (final cap in c.capabilities) {
            expect(cap.start, next,
                reason: '${c.key}: capability $cap should start at $next');
            expect(cap.end, greaterThanOrEqualTo(cap.start));
            next = cap.end + 1;
          }
          expect(next, 256, reason: '${c.key} ends at ${next - 1}');
          expect(c.capabilityAt(c.defaultValue), isNotNull);
        }
      });

      test('wheel slots point at real wheels and slots', () {
        for (final c in profile.channels.values) {
          for (final cap in c.capabilities.where((c) =>
              c.type == 'WheelSlot' ||
              c.type == 'WheelShake' ||
              c.type == 'WheelRotation')) {
            final wheel = profile.wheels[cap.wheel];
            expect(wheel, isNotNull, reason: '${c.key}: ${cap.wheel}');
            final n = cap.slotNumber;
            if (n != null) {
              expect(n, inInclusiveRange(1, wheel!.slots.length + 0.5));
            }
          }
        }
      });

      test('each mode uses each channel byte once', () {
        for (final m in profile.modes) {
          final seen = <String>{};
          for (final s in m.slots.whereType<ModeSlot>()) {
            expect(seen.add('${s.channel.key}/${s.byte}'), isTrue,
                reason: '${m.shortName} repeats ${s.channel.key}');
          }
        }
      });

      test('special-function channels are protected', () {
        for (final c in profile.channels.values) {
          if (c.key == 'Special Functions' || c.key == 'Dimmer Mode') {
            expect(c.isProtected, isTrue, reason: c.key);
          }
        }
      });
    });
  }

  test('Focus Hybrid 25ch layout matches the ADJ chart', () {
    final m = library[Fixtures.focusHybrid].mode('25ch');
    String label(ModeSlot? s) =>
        s!.byte == 0 ? s.channel.key : '${s.channel.key} fine';
    expect(m.slots.map(label).toList(), [
      'Pan', 'Pan fine', 'Tilt', 'Tilt fine', 'Color Wheel', //
      'Rotating Gobo Wheel', 'Gobo Rotation', 'Static Gobo Wheel', 'Shutter',
      'Dimmer', 'Dimmer fine', 'Prism 1', 'Prism 1 Rotation',
      'Prism 1 Macros', 'Prism 2', 'Prism 2 Rotation', 'Prism 2 Macros',
      'Focus', 'Zoom', 'Zoom fine', 'Frost', 'Dimmer Mode', 'Dim Curve',
      'Pan/Tilt Speed', 'Special Functions',
    ]);
  });

  test('Hydro Beam X12 lamp commands are on the special channel', () {
    final special =
        library[Fixtures.hydroBeamX12].channels['Special Functions']!;
    expect(special.capabilityAt(135)!.props['djrizzCommand'], 'lampOn');
    expect(special.capabilityAt(235)!.props['djrizzCommand'], 'lampOff');
    expect(special.isProtected, isTrue);
  });

  test('unknown modes give a helpful error', () {
    expect(() => library[Fixtures.focusHybrid].mode('99ch'),
        throwsA(isA<ArgumentError>()));
  });
}
