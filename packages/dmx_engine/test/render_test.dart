import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  PatchedFixture patch(String key, String mode, int address,
          {int universe = 1, bool invertPan = false, String? id}) =>
      PatchedFixture(
        id: id ?? '$key@$address',
        label: key,
        profile: library[key],
        mode: library[key].mode(mode),
        universe: universe,
        address: address,
        invertPan: invertPan,
      );

  Uint8List render(PatchedFixture f, FixtureState s, {double master = 1}) {
    final frame = Uint8List(512);
    Renderer.renderFixture(f, s, master, frame);
    return frame;
  }

  group('Focus Hybrid 25ch at address 1', () {
    final f = patch(Fixtures.focusHybrid, '25ch', 1);

    test('defaults: dark, centred, shutter open, specials at 0', () {
      final b = render(f, FixtureState());
      expect(b.sublist(0, 25), [
        128, 0, 128, 0, // pan, tilt centred
        0, 0, 0, 0, // colour open, gobos open
        32, // shutter open
        0, 0, // dimmer off
        0, 0, 0, 0, 0, 0, // prisms
        0, 0, 0, 0, // focus, zoom, frost
        0, 0, 0, 0, // dimmer mode, curve, speed, special
      ]);
    });

    test('16-bit dimmer, pan and tilt', () {
      final b = render(f, FixtureState(intensity: 1, pan: 0.25, tilt: 1));
      expect(b.sublist(0, 4), [0x40, 0x00, 0xff, 0xff]);
      expect(b.sublist(9, 11), [0xff, 0xff]);
      final half = render(f, FixtureState(intensity: 0.5));
      expect(half.sublist(9, 11), [0x80, 0x00]); // 32768 = 0x8000
    });

    test('grand master scales intensity only', () {
      final b = render(f, FixtureState(intensity: 1, pan: 1), master: 0.5);
      expect(b.sublist(9, 11), [0x80, 0x00]);
      expect(b[0], 0xff);
    });

    test('colour snaps to the nearest wheel slot', () {
      expect(render(f, FixtureState(color: Rgb.red))[4], 11); // Red 9-13
      expect(render(f, FixtureState(color: Rgb.blue))[4], 16); // Blue 14-18
      expect(render(f, FixtureState(color: Rgb.white))[4], 4); // Open 0-8
    });

    test('pan invert', () {
      final g = patch(Fixtures.focusHybrid, '25ch', 1, invertPan: true);
      expect(render(g, FixtureState(pan: 0)).sublist(0, 2), [0xff, 0xff]);
    });

    test('special functions only move on an explicit raw value', () {
      expect(render(f, FixtureState(intensity: 1, color: Rgb.red))[24], 0);
      expect(
          render(f, FixtureState(channels: {'Special Functions': 72}))[24], 72);
    });

    test('raw 16-bit zoom writes the fine byte', () {
      final b = render(
          f, FixtureState(channels: {'Zoom': 0x12}, fine: {'Zoom': 0x34}));
      expect(b.sublist(18, 20), [0x12, 0x34]);
    });

    test('a raw wheel value beats the colour snap', () {
      final s = FixtureState(color: Rgb.red, channels: {'Color Wheel': 20});
      expect(render(f, s)[4], 20);
    });

    test('updates can clear attributes', () {
      final s = FixtureState(intensity: 1, pan: 1, channels: {'Zoom': 9});
      const FixtureUpdate(
        clear: {FixtureAttribute.pan, FixtureAttribute.channels},
        tilt: 0,
      ).applyTo(s);
      expect(s.pan, isNull);
      expect(s.tilt, 0);
      expect(s.intensity, 1);
      expect(s.channels, isEmpty);
    });
  });

  test('Focus Hybrid 19ch is 8-bit', () {
    final f = patch(Fixtures.focusHybrid, '19ch', 101);
    final b = render(f, FixtureState(intensity: 1, pan: 0.5));
    expect(b[100], 128); // pan at address 101
    expect(b[100 + 7], 255); // dimmer is channel 8
  });

  test('Hydro Spot 1 picks a slot on either colour wheel', () {
    final f = patch(Fixtures.hydroSpot1, '22ch', 1);
    final yellow = render(f, FixtureState(color: const Rgb(1, 1, 0)));
    expect(yellow[4], 0); // wheel 1 open
    expect(yellow[5], 62); // wheel 2 Yellow 59-65
    final red = render(f, FixtureState(color: Rgb.red));
    expect(red[4], 20); // wheel 1 Red 17-23
    expect(red[5], 0);
  });

  group('Freedom Par Hex-4', () {
    test('8ch: dimmer plus RGBAW+UV mix', () {
      final f = patch(Fixtures.freedomParHex4, '8ch', 1);
      expect(
          render(f, FixtureState(intensity: 1, color: Rgb.red)).sublist(0, 8),
          [255, 255, 0, 0, 0, 0, 0, 0]);
      expect(
          render(f, FixtureState(intensity: 1, color: Rgb.white)).sublist(0, 8),
          [255, 0, 0, 0, 0, 255, 0, 0]);
      expect(
          render(f, FixtureState(intensity: 1, color: const Rgb(1, 0.5, 0)))
              .sublist(0, 8),
          [255, 0, 0, 0, 255, 0, 0, 0]); // orange → amber
    });

    test('6ch has no dimmer, so intensity scales the colour', () {
      final f = patch(Fixtures.freedomParHex4, '6ch', 1);
      expect(
          render(f, FixtureState(intensity: 0.5, color: Rgb.blue))
              .sublist(0, 6),
          [0, 0, 128, 0, 0, 0]);
      expect(render(f, FixtureState(color: Rgb.blue)).sublist(0, 6),
          [0, 0, 0, 0, 0, 0]);
    });

    test('mixColor keeps the total light for white', () {
      final m = Renderer.mixColor(
          Rgb.white, {'Red', 'Green', 'Blue', 'Amber', 'White', 'UV'});
      expect(m, {
        'White': 1.0,
        'Amber': 0.0,
        'Red': 0.0,
        'Green': 0.0,
        'Blue': 0.0,
        'UV': 0.0,
      });
    });
  });

  group('Hydro Beam X12', () {
    test('focus starts at 100% in both modes', () {
      final b14 =
          render(patch(Fixtures.hydroBeamX12, '14ch', 1), FixtureState());
      expect(b14[10], 255); // Focus
      final b18 =
          render(patch(Fixtures.hydroBeamX12, '18ch', 1), FixtureState());
      expect(b18.sublist(13, 15), [255, 255]); // Focus, Focus fine
    });

    test('a focus set by hand still wins over the default', () {
      final b = render(patch(Fixtures.hydroBeamX12, '14ch', 1),
          FixtureState()..channels['Focus'] = 40);
      expect(b[10], 40);
    });
  });

  group('ShowState rendering', () {
    test('blackout zeroes intensity but holds position', () {
      final state = ShowState(
          patch: Patch([
        patch(Fixtures.hydroBeamX12, '14ch', 1),
        patch(Fixtures.freedomParHex4, '8ch', 1, universe: 2),
      ]));
      state.stateOf('${Fixtures.hydroBeamX12}@1')
        ..intensity = 1
        ..pan = 1;
      state.stateOf('${Fixtures.freedomParHex4}@1').intensity = 1;
      state.blackout = true;
      final frames = {1: Uint8List(512), 2: Uint8List(512)};
      Renderer.render(state, frames);
      expect(frames[1]![0], 255); // pan held
      expect(frames[1]![9], 0); // dimmer
      expect(frames[2]![0], 0); // par dimmer
      expect(frames[2]![5], 255); // colour mix untouched, dimmer does the work
    });

    test('universe overrides apply last', () {
      final state = ShowState()..universeOverrides[2] = {512: 99};
      final frames = {1: Uint8List(512), 2: Uint8List(512)};
      Renderer.render(state, frames);
      expect(frames[2]![511], 99);
    });
  });

  group('Patch', () {
    test('rejects overlapping addresses', () {
      final p = Patch([patch(Fixtures.focusHybrid, '25ch', 1)]);
      expect(() => p.add(patch(Fixtures.hydroSpot1, '22ch', 25)),
          throwsA(isA<PatchConflict>()));
      p.add(patch(Fixtures.hydroSpot1, '22ch', 26));
      p.add(patch(Fixtures.hydroSpot1, '22ch', 25, universe: 2));
    });

    test('finds the next free address', () {
      final p = Patch([
        patch(Fixtures.focusHybrid, '25ch', 1),
        patch(Fixtures.hydroSpot1, '22ch', 40),
      ]);
      expect(p.nextFreeAddress(1, 8), 26);
      expect(p.nextFreeAddress(1, 20), 62);
      expect(p.nextFreeAddress(2, 25), 1);
    });

    test('rejects fixtures that run past channel 512', () {
      expect(() => patch(Fixtures.focusHybrid, '25ch', 490), throwsRangeError);
    });
  });
}
