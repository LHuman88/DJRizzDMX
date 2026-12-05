import 'package:dmx_engine/dmx_engine.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show FakeConnection;

/// Aim-at-a-point worked out by hand, end to end: venue point → pan/tilt
/// degrees → DMX bytes on the wire. Defaults unless stated: pan zero and
/// tilt zero at the middle of travel (270° of 540°, 135° of 270°), tilt
/// zero = beam straight out of the base.
void main() {
  late FakeConnection fake;
  late RigController rig;

  setUp(() {
    fake = FakeConnection();
    rig = RigController(fake);
  });
  tearDown(() => rig.dispose());

  ({double pan, double tilt}) aimDeg(String id, Vec3 target) {
    expect(rig.aimAt(id, target), isTrue, reason: 'aim at $target');
    final m = rig.manual(id);
    final t = rig.travelDeg(rig.entry(id)!);
    return (pan: m.pan! * t.pan, tilt: m.tilt! * t.tilt);
  }

  /// Pan and tilt (coarse, fine) bytes for fixture [id] from the engine.
  ({List<int> pan, List<int> tilt}) bytes(String id) {
    fake.engine.tick();
    final e = rig.entry(id)!;
    final frame = fake.engine.frames[e.universe]!;
    List<int> axis(ChannelRole role) => [
      for (var i = 0; i < rig.modeOf(e).slots.length; i++)
        if (rig.modeOf(e).slots[i] case final s? when s.channel.role == role)
          frame[e.address - 1 + i],
    ];
    return (pan: axis(ChannelRole.pan), tilt: axis(ChannelRole.tilt));
  }

  for (final id in ['focus-1', 'spot-1', 'beam-1']) {
    group('$id upright on a 1 m stand at the DJ spot, facing the room', () {
      setUp(() {
        rig.setPlacement(id, const FixturePlacement(position: Vec3(0, 0, 1)));
      });

      test('level, straight ahead: pan 270°, tilt 135+90 = 225°', () {
        final a = aimDeg(id, const Vec3(0, 10, 1));
        expect(a.pan, closeTo(270, 1e-6));
        expect(a.tilt, closeTo(225, 1e-6));
        // 0.5 × 65535 = 32767.5 → 32768 = 128/0.
        // 225/270 × 65535 = 54612.4999… (5/6 isn't exact) → 54612 = 213/84.
        final b = bytes(id);
        expect(b.pan, [128, 0]);
        expect(b.tilt, [213, 84]);
      });

      test("level, to the DJ's right: pan 270+90 = 360°", () {
        final a = aimDeg(id, const Vec3(10, 0, 1));
        expect(a.pan, closeTo(360, 1e-6));
        expect(a.tilt, closeTo(225, 1e-6));
        // 360/540 × 65535 = 43690 = 170/170.
        expect(bytes(id).pan, [170, 170]);
      });

      test("level, to the DJ's left: pan 270−90 = 180°", () {
        final a = aimDeg(id, const Vec3(-10, 0, 1));
        expect(a.pan, closeTo(180, 1e-6));
        expect(bytes(id).pan, [85, 85]); // 21845
      });

      test('from 4 m up, the floor 4 m ahead is 45° below level', () {
        rig.setPlacement(id, const FixturePlacement(position: Vec3(0, 0, 4)));
        // 135° forward from straight up: the very end of the tilt travel.
        final a = aimDeg(id, const Vec3(0, 4, 0));
        expect(a.pan, closeTo(270, 1e-6));
        expect(a.tilt, closeTo(135 + 135, 1e-6)); // 45° below level
      });

      test('the same target gives the same answer wherever the head was', () {
        rig.setPanTilt(id, 0.1, 0.9);
        final a = aimDeg(id, const Vec3(-5, 6, 2));
        rig.setPanTilt(id, 0.9, 0.1);
        final b = aimDeg(id, const Vec3(-5, 6, 2));
        expect(a.pan, closeTo(b.pan, 1e-9));
        expect(a.tilt, closeTo(b.tilt, 1e-9));
        // Left of ahead, so pan below 270°, and tilt leaning forward.
        expect(a.pan, lessThan(270));
        expect(a.tilt, greaterThan(135));
      });

      test('straight down through the stand is out of reach', () {
        expect(rig.aimAt(id, const Vec3(0, 0, 0)), isFalse);
      });
    });
  }

  group('Focus Hybrid hung from a 3 m truss, facing the room', () {
    setUp(() {
      rig.setPlacement(
        'focus-1',
        const FixturePlacement(
          position: Vec3(0, 0, 3),
          orientation: FixtureOrientation.hung(),
        ),
      );
    });

    test('floor 4 m ahead: tilt 135 + atan(4/3) = 188.13°, pan 270°', () {
      final a = aimDeg('focus-1', const Vec3(0, 4, 0));
      expect(a.pan, closeTo(270, 1e-6));
      expect(a.tilt, closeTo(135 + 53.130102, 1e-5));
    });

    test("level to the DJ's right: hung, so pan goes down to 180°", () {
      // Upside down, the head's clockwise is the room's anticlockwise.
      final a = aimDeg('focus-1', const Vec3(4, 0, 3));
      expect(a.pan, closeTo(180, 1e-6));
      expect(a.tilt, closeTo(225, 1e-6));
    });
  });

  test('heading 90 (front faces the DJ\'s right) turns everything 90°', () {
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(
        position: Vec3(0, 0, 1),
        orientation: FixtureOrientation.upright(90),
      ),
    );
    expect(aimDeg('focus-1', const Vec3(10, 0, 1)).pan, closeTo(270, 1e-6));
    expect(aimDeg('focus-1', const Vec3(0, 10, 1)).pan, closeTo(180, 1e-6));
  });

  test('630° pan and a calibrated pan zero of 162°', () {
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(
        position: Vec3(0, 0, 1),
        panZero: 162 / 630,
        panRangeDeg: 630,
      ),
    );
    // 90° right of the heading: 162 + 90 = 252°.
    expect(aimDeg('focus-1', const Vec3(10, 0, 1)).pan, closeTo(252, 1e-6));
  });

  test('8-bit mode (Focus Hybrid 19ch) sends coarse only', () {
    rig.applyPatch([
      for (final e in rig.patch)
        e.id == 'focus-1' ? e.copyWith(mode: '19ch') : e,
    ]);
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(position: Vec3(0, 0, 1)),
    );
    aimDeg('focus-1', const Vec3(10, 0, 1));
    final b = bytes('focus-1');
    expect(b.pan, [170]); // 2/3 × 255
    expect(b.tilt, [212]); // 5/6 × 255 = 212.4999… → 212
  });
}
