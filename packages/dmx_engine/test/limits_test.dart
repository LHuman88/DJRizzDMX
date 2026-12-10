import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  PatchedFixture focus({
    PanTiltLimits limits = PanTiltLimits.none,
    bool invertPan = false,
    bool invertTilt = false,
  }) =>
      PatchedFixture(
        id: 'focus-1',
        label: 'Focus',
        profile: library[Fixtures.focusHybrid],
        mode: library[Fixtures.focusHybrid].mode('25ch'),
        universe: 1,
        address: 1,
        invertPan: invertPan,
        invertTilt: invertTilt,
        limits: limits,
      );

  /// Pan and tilt as 16-bit values (Focus Hybrid 25ch: pan 1-2, tilt 3-4).
  (int, int) panTilt(PatchedFixture f, FixtureState s) {
    final b = Uint8List(512);
    Renderer.renderFixture(f, s, 1, b);
    return ((b[0] << 8) | b[1], (b[2] << 8) | b[3]);
  }

  int v16(double v) => (v * 65535).round();

  const limits = PanTiltLimits(
    panMin: 0.25,
    panMax: 0.75,
    tiltMin: 0.4,
    tiltMax: 0.6,
  );

  group('PanTiltLimits', () {
    test('none allows everything', () {
      expect(PanTiltLimits.none.isNone, isTrue);
      expect(PanTiltLimits.none.clamp(0, 1), (pan: 0.0, tilt: 1.0));
      expect(limits.isNone, isFalse);
    });

    test('clamps pan then tilt', () {
      expect(limits.clamp(0.1, 0.9), (pan: 0.25, tilt: 0.6));
      expect(limits.clamp(0.5, 0.5), (pan: 0.5, tilt: 0.5));
      expect(limits.contains(0.5, 0.5), isTrue);
      expect(limits.contains(0.8, 0.5), isFalse);
      expect(limits.contains(0.5, 0.3), isFalse);
    });

    test('min and max given the wrong way round still work', () {
      const swapped = PanTiltLimits(panMin: 0.75, panMax: 0.25);
      expect(swapped.clamp(0.9, 0.5).pan, 0.75);
      expect(swapped.clamp(0.1, 0.5).pan, 0.25);
    });

    test('json round trip, and none is left out of the patch entry', () {
      expect(PanTiltLimits.fromJson(limits.toJson()), limits);
      final e = demoRig.fixtures.first;
      expect(e.toJson().containsKey('limits'), isFalse);
      final limited = e.copyWith(limits: limits);
      expect(limited.toJson()['limits'], {
        'pan': [0.25, 0.75],
        'tilt': [0.4, 0.6],
      });
      expect(FixturePatchEntry.fromJson(limited.toJson()).limits, limits);
    });

    test('rejects values outside 0-1', () {
      expect(
        () => PanTiltLimits.fromJson({
          'pan': [-0.1, 1],
        }),
        throwsFormatException,
      );
    });
  });

  group('renderer', () {
    test('clamps the programmer position to the limits', () {
      final f = focus(limits: limits);
      expect(panTilt(f, FixtureState(pan: 0, tilt: 1)), (v16(0.25), v16(0.6)));
      expect(panTilt(f, FixtureState(pan: 0.5, tilt: 0.45)),
          (v16(0.5), v16(0.45)));
    });

    test('an unset axis rests at its default, clamped', () {
      const high = PanTiltLimits(tiltMin: 0.7, tiltMax: 0.9);
      final (pan, tilt) = panTilt(focus(limits: high), FixtureState());
      expect(pan, 128 << 8); // default, untouched
      expect(tilt, v16(0.7));
    });

    test('limits are in programmer units, before invert', () {
      final f = focus(limits: limits, invertPan: true, invertTilt: true);
      expect(panTilt(f, FixtureState(pan: 0, tilt: 1)), (v16(0.75), v16(0.4)));
    });

    test('raw values on the pan and tilt channels are clamped too', () {
      final f = focus(limits: limits);
      final s = FixtureState(channels: {'Pan': 0, 'Tilt': 255});
      expect(panTilt(f, s), (v16(0.25), v16(0.6)));
    });

    test('without limits output is unchanged', () {
      expect(panTilt(focus(), FixtureState(pan: 0, tilt: 1)), (0, 65535));
    });
  });

  group('aiming', () {
    const mover = FixturePlacement(position: Vec3(0, 0, 3));

    test('never picks a position outside the limits', () {
      // Straight at a point in front: reachable two ways; keep pan in the
      // upper half so only one of them is allowed.
      const target = Vec3(0, 5, 0);
      final free = mover.aimAt(target)!;
      const upper = PanTiltLimits(panMin: 0.6);
      final limited = mover.aimAt(target, limits: upper)!;
      expect(upper.contains(limited.pan, limited.tilt), isTrue);
      expect(limited, isNot(free));
      expect(
          mover
              .beamDirection(limited.pan, limited.tilt)
              .dot((target - mover.position).normalized),
          closeTo(1, 1e-9));
    });

    test('is out of reach when no solution is inside the limits', () {
      const tiny = PanTiltLimits(tiltMin: 0.49, tiltMax: 0.51);
      expect(mover.aimAt(const Vec3(0, 5, 0), limits: tiny), isNull);
    });
  });

  group('event files', () {
    test('limits survive a save and load', () {
      final e = ShowEvent(fixtures: [
        EventFixture(demoRig.fixtures.first.copyWith(limits: limits)),
      ]);
      const codec = EventCodec();
      final back = codec.decode(codec.encode(e));
      expect(back.fixtures.single.patch.limits, limits);
    });

    test('schema 1 files open and upgrade to the current schema', () {
      const codec = EventCodec();
      final v1 = {...codec.toJson(ShowEvent(name: 'Old')), 'schemaVersion': 1};
      expect(codec.fromJson(v1).name, 'Old');
      expect(eventSchemaVersion, 3);
    });
  });
}
