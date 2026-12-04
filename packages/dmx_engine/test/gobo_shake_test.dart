import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  ChannelControl gobo(String fixture, String mode, String label) =>
      FixtureControlLayout.of(library[fixture], library[fixture].mode(mode))
          .controls
          .firstWhere((c) => c.label == label);

  group('Focus Hybrid rotating gobo wheel', () {
    final c = gobo(Fixtures.focusHybrid, '25ch', 'Rotating Gobo Wheel');
    final g = c.goboShake!;

    test('merges the wheel and the gobo rotation channel', () {
      expect(c.kind, ControlKind.goboShake);
      expect([for (final ch in c.channels) ch.name],
          ['Rotating Gobo Wheel', 'Gobo Rotation']);
      expect(g.spinsWheel, isFalse);
      expect(g.canSpin, isTrue);
      expect(c.parts, hasLength(2));
    });

    test('shake value follows the selected gobo', () {
      // Chart: gobo 4 shake slow→fast is 106–119.
      expect(g.wheelValue(4, shake: true, shakeSpeed: 0), 106);
      expect(g.wheelValue(4, shake: true, shakeSpeed: 1), 119);
      expect(g.wheelValue(9, shake: true, shakeSpeed: 0), 176);
      expect(g.wheelValue(4), inInclusiveRange(24, 32));
      // Open (slot 1) has no shake range: the plain slot is sent.
      expect(g.canShake(1), isFalse);
      expect(g.wheelValue(1, shake: true), inInclusiveRange(0, 5));
    });

    test('reads values back', () {
      final s = g.readWheel(112)!;
      expect(s.slot, 4);
      expect(s.shake, isTrue);
      expect(s.shakeSpeed, closeTo(6 / 13, 1e-9));
      expect(g.readWheel(30)!.shake, isFalse);
      expect(g.readWheel(200), isNull); // wheel scroll
    });

    test('rotate slider: CW, stop, CCW on the rotation channel', () {
      // Chart: 128–189 fast→slow CW, 190–192 stop, 193–255 slow→fast CCW.
      expect(g.spinValue(0), 191);
      expect(g.spinValue(-1), 128);
      expect(g.spinValue(-0.03), closeTo(189, 1));
      expect(g.spinValue(1), 255);
      expect(g.spinValue(0.03), closeTo(193, 1));
      for (final v in [-1.0, -0.5, 0.0, 0.5, 1.0]) {
        expect(g.readSpin(g.spinValue(v)), closeTo(v, 0.02));
      }
      expect(g.readSpin(10), isNull); // index angle
    });
  });

  test('Focus Hybrid static wheel spins the whole wheel', () {
    final c = gobo(Fixtures.focusHybrid, '25ch', 'Static Gobo Wheel');
    final g = c.goboShake!;
    expect(c.channels, hasLength(1));
    expect(g.spinsWheel, isTrue);
    expect(g.wheelValue(16, shake: true, shakeSpeed: 1), 189);
    expect(g.spinValue(0), inInclusiveRange(222, 223));
    expect(g.spinValue(-1), 190);
    expect(g.spinValue(1), 255);
  });

  test('Hydro Beam X12 shakes every gobo, open included', () {
    final g = gobo(Fixtures.hydroBeamX12, '18ch', 'Gobo Wheel').goboShake!;
    expect(g.canShake(1), isTrue);
    expect(g.wheelValue(1, shake: true, shakeSpeed: 0), 56);
    expect(g.wheelValue(17, shake: true, shakeSpeed: 1), 127);
    expect(g.spinsWheel, isTrue);
  });

  test('Hydro Spot 1 pairs its wheel with the gobo rotation channel', () {
    final c = gobo(Fixtures.hydroSpot1, '22ch', 'Gobo Wheel');
    final g = c.goboShake!;
    expect(g.rotation?.name, 'Gobo Rotation');
    expect(g.wheelValue(7, shake: true, shakeSpeed: 1), 189);
    expect(g.spinValue(0), inInclusiveRange(190, 193));
  });

  test('every shake-capable mode gets a shake control', () {
    for (final p in library.profiles) {
      for (final m in p.modes) {
        final l = FixtureControlLayout.of(p, m);
        for (final c in l.controls) {
          if (c.kind == ControlKind.wheel) {
            expect(GoboShake.hasShake(c.channel), isFalse,
                reason: '${p.name} ${m.shortName} ${c.label}');
          }
          if (c.kind == ControlKind.goboShake) {
            final g = c.goboShake!;
            expect(g.shakes, isNotEmpty);
            expect(g.canSpin, isTrue);
            for (final slot in g.slots.keys) {
              for (final t in [0.0, 0.5, 1.0]) {
                final v = g.wheelValue(slot, shake: true, shakeSpeed: t);
                final back = g.readWheel(v)!;
                expect(back.slot, slot);
                expect(back.shake, g.canShake(slot));
              }
            }
          }
        }
      }
    }
  });
}
