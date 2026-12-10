import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  PatchedFixture patch(String key, String mode, {String id = 'f1'}) =>
      PatchedFixture(
        id: id,
        label: key,
        profile: library[key],
        mode: library[key].mode(mode),
        universe: 1,
        address: 1,
      );

  group('FocusOptics', () {
    test('Focus Hybrid: focus, zoom, both gobo wheels, prisms and frost', () {
      final o = FocusOptics.of(patch(Fixtures.focusHybrid, '25ch'))!;
      expect(o.focusChannel, 'Focus');
      expect(o.zoomChannel, 'Zoom');
      expect(o.focusHasFine, isFalse);
      expect([
        for (final e in o.elements) e.id
      ], [
        'gobo:Rotating Gobo Wheel',
        'gobo:Static Gobo Wheel',
        'prism:Prism 1:1',
        'prism:Prism 2:1',
        'macro:Prism 1 Macros',
        'macro:Prism 2 Macros',
        'frost:Frost',
      ]);
    });

    test('Hydro Beam X12: 16-bit focus, no zoom', () {
      final o = FocusOptics.of(patch(Fixtures.hydroBeamX12, '18ch'))!;
      expect(o.focusHasFine, isTrue);
      expect(o.zoomChannel, isNull);
      expect(o.elements.map((e) => e.kind).toSet(), {
        OpticalElementKind.gobo,
        OpticalElementKind.prism,
        OpticalElementKind.frost,
      });
      // Starts at full focus (PR 11), fine byte included.
      expect(o.focusOf(FixtureState()), 1.0);
    });

    test('Hydro Spot 1: two prisms on one channel are told apart', () {
      final o = FocusOptics.of(patch(Fixtures.hydroSpot1, '22ch'))!;
      final prisms = o.elements
          .where((e) => e.kind == OpticalElementKind.prism)
          .map((e) => e.id);
      expect(prisms, ['prism:Prism:1', 'prism:Prism:2']);
      final st = o.read(FixtureState(channels: {'Prism': 100}));
      expect(st.elements.keys, ['prism:Prism:2']);
    });

    test('Freedom Par has no focus', () {
      expect(FocusOptics.of(patch(Fixtures.freedomParHex4, '8ch')), isNull);
    });

    test('reads what is in the beam from channel values', () {
      final o = FocusOptics.of(patch(Fixtures.focusHybrid, '25ch'))!;
      expect(o.read(FixtureState()).elements, isEmpty);
      final s = o.setup(0.5, ['gobo:Static Gobo Wheel', 'prism:Prism 1:1']);
      final st = o.read(FixtureState(channels: s.channels, fine: s.fine));
      expect(st.elements.keys.toSet(),
          {'gobo:Static Gobo Wheel', 'prism:Prism 1:1'});
      expect(st.zoom, closeTo(0.5, 0.002));
      // Frost is an amount.
      final fr = o.read(FixtureState(channels: {'Frost': 128}));
      expect(fr.elements['frost:Frost'], closeTo(0.5, 0.01));
    });
  });

  group('FocusModel (calibration tables)', () {
    const open = OpticalState();
    const rot = OpticalState(elements: {'gobo:Rotating Gobo Wheel': 1});

    test('one row: that focus everywhere', () {
      final m = FocusModel(
          profileKey: 'x', narrow: const [FocusRow(distance: 5, focus: 0.4)]);
      expect(m.isReady, isTrue);
      expect(m.predict(5, open), closeTo(0.4, 1e-9));
      expect(m.predict(20, open), closeTo(0.4, 1e-9));
    });

    test('rows interpolate in 1/distance and extrapolate the end segment', () {
      final m = FocusModel(profileKey: 'x', narrow: const [
        FocusRow(distance: 10, focus: 0.3),
        FocusRow(distance: 2, focus: 0.7),
        FocusRow(distance: 4, focus: 0.5),
      ]);
      expect(m.narrow.map((r) => r.distance), [2, 4, 10]);
      expect(m.predict(2, open), closeTo(0.7, 1e-9));
      expect(m.predict(4, open), closeTo(0.5, 1e-9));
      // Halfway between 1/4 and 1/10 in 1/d.
      final u = (1 / 4 + 1 / 10) / 2;
      expect(m.predict(1 / u, open), closeTo(0.4, 1e-9));
      // Beyond the far row the last segment carries on (and clamps).
      expect(m.predict(40, open)!, lessThan(0.3));
      expect(m.predict(0.1, open), 1.0);
    });

    test('zoom blends the narrow and wide tables', () {
      final m = FocusModel(
        profileKey: 'x',
        narrow: const [FocusRow(distance: 5, focus: 0.4)],
        wide: const [FocusRow(distance: 5, focus: 0.6)],
      );
      expect(m.predict(5, const OpticalState(zoom: 0)), closeTo(0.4, 1e-9));
      expect(m.predict(5, const OpticalState(zoom: 1)), closeTo(0.6, 1e-9));
      expect(m.predict(5, const OpticalState(zoom: 0.5)), closeTo(0.5, 1e-9));
      // A fixture whose zoom channel is narrow at the top end.
      expect(m.predict(5, const OpticalState(zoom: 1), narrowEnd: 1),
          closeTo(0.4, 1e-9));
      // One table only: it is used at every zoom.
      final w = FocusModel(
          profileKey: 'x', wide: const [FocusRow(distance: 5, focus: 0.6)]);
      expect(w.predict(5, const OpticalState(zoom: 0)), closeTo(0.6, 1e-9));
    });

    test('gobo and prism offsets add; frost is never reported', () {
      final m = FocusModel(
        profileKey: 'x',
        narrow: const [FocusRow(distance: 5, focus: 0.4)],
        offsets: const {'gobo:Rotating Gobo Wheel': 0.05},
      );
      expect(m.predict(5, rot), closeTo(0.45, 1e-9));
      const both = OpticalState(elements: {
        'gobo:Rotating Gobo Wheel': 1,
        'prism:Prism 1:1': 1,
        'frost:Frost': 1,
      });
      expect(m.unmeasured(both), {'prism:Prism 1:1'});
      final m2 = m.withOffset('prism:Prism 1:1', -0.1);
      expect(m2.predict(5, both), closeTo(0.35, 1e-9));
      expect(m2.withOffset('prism:Prism 1:1', null).offsets.keys,
          ['gobo:Rotating Gobo Wheel']);
    });

    test('a row at the same throw replaces the old one; edit and delete', () {
      var m = FocusModel(profileKey: 'x')
          .withRow(FocusZoom.narrow, const FocusRow(distance: 5, focus: 0.4))
          .withRow(FocusZoom.narrow, const FocusRow(distance: 5, focus: 0.45))
          .withRow(FocusZoom.wide, const FocusRow(distance: 3, focus: 0.5));
      expect(m.narrow.single.focus, 0.45);
      m = m.withRowAt(
          FocusZoom.wide, 0, const FocusRow(distance: 3.5, focus: 0.55));
      expect(m.wide.single.distance, 3.5);
      m = m.withoutRow(FocusZoom.narrow, 0);
      expect(m.narrow, isEmpty);
      expect(m.isReady, isTrue);
    });

    test('JSON round trip, and old point calibrations become rows', () {
      final m = FocusModel(
        profileKey: Fixtures.focusHybrid,
        narrow: const [FocusRow(distance: 2, focus: 0.7)],
        wide: const [FocusRow(distance: 8, focus: 0.3)],
        offsets: const {'prism:Prism 1:1': 0.02},
      );
      final back = FocusModel.fromJson(m.toJson());
      expect(back.narrow, m.narrow);
      expect(back.wide, m.wide);
      expect(back.offsets, m.offsets);

      final old = FocusModel.fromJson({
        'profile': Fixtures.focusHybrid,
        'points': [
          {'distance': 3, 'zoom': 0, 'focus': 0.6},
          {'distance': 9, 'zoom': 1, 'focus': 0.35},
          {
            'distance': 9,
            'zoom': 0,
            'elements': {'gobo:Rotating Gobo Wheel': 1},
            'focus': 0.5,
          },
        ],
      });
      expect(old.narrow.single.distance, 3);
      expect(old.wide.single.focus, 0.35);
    });
  });

  test('focus targets never include the wall behind the DJ', () {
    expect(FocusCalibration.isBackWall('wall-back'), isTrue);
    expect(FocusCalibration.isBackWall('corner-br'), isTrue);
    expect(FocusCalibration.isBackWall('wall-front'), isFalse);
  });

  group('auto focus in the engine', () {
    final venue = Venue.room(width: 9, depth: 12, height: 3.6, behindDj: 1);
    const placement = FixturePlacement(
      position: Vec3(0, 0, 1.5),
      orientation: FixtureOrientation.upright(),
    );
    final model = FocusModel(profileKey: Fixtures.focusHybrid, narrow: [
      const FocusRow(distance: 2, focus: 0.8),
      const FocusRow(distance: 10, focus: 0.4),
    ]);

    DmxEngine engine() {
      final e = DmxEngine(universes: const [1]);
      e.apply(const SetPatch([
        FixturePatchEntry(
          id: 'focus-1',
          label: 'Focus',
          profileKey: Fixtures.focusHybrid,
          mode: '25ch',
          universe: 1,
          address: 1,
        ),
      ]));
      e.apply(SetAutoFocus(venue, {
        'focus-1': AutoFocusFixture(placement: placement, model: model),
      }));
      return e;
    }

    const focusAt = 17; // 0-based offset of Focus in 25ch mode.

    test('focus follows the throw as the head moves', () {
      final e = engine();
      final floor = placement.aimAt(const Vec3(0, 2, 0))!;
      e.apply(SetFixtureState(
          'focus-1', FixtureUpdate(pan: floor.pan, tilt: floor.tilt)));
      e.tick(elapsed: Duration.zero);
      final r1 = e.state.autoFocus.readings['focus-1']!;
      expect(r1.surface, 'floor');
      expect(r1.focus,
          closeTo(model.predict(r1.distance, const OpticalState())!, 1e-9));
      final near = e.frames[1]![focusAt];

      final wall = placement.aimAt(const Vec3(0, 11, 1.5))!;
      e.apply(SetFixtureState(
          'focus-1', FixtureUpdate(pan: wall.pan, tilt: wall.tilt)));
      e.tick(elapsed: Duration.zero);
      final r2 = e.state.autoFocus.readings['focus-1']!;
      expect(r2.surface, 'wall-front');
      expect(r2.distance, closeTo(11, 1e-6));
      expect(e.frames[1]![focusAt], lessThan(near));
      expect(e.frames[1]![focusAt], (r2.focus * 255).round());
    });

    test('effects that move the head move the focus with it', () {
      final e = engine();
      final floor = placement.aimAt(const Vec3(0, 3, 0))!;
      e.apply(SetFixtureState(
          'focus-1', FixtureUpdate(pan: floor.pan, tilt: floor.tilt)));
      e.apply(const StartEffect(
        'sweep',
        ['focus-1'],
        EffectSpec(
          attribute: EffectAttribute.position,
          shape: MotionShape.tiltSweep,
          tiltSizeDeg: 60,
        ),
      ));
      final seen = <int>{};
      for (var i = 0; i < 40; i++) {
        e.tick(elapsed: const Duration(milliseconds: 50));
        seen.add(e.frames[1]![focusAt]);
      }
      expect(seen.length, greaterThan(3));
    });

    test('gobo, prism and frost corrections apply', () {
      final e = engine();
      final m2 = model
          .withOffset('gobo:Rotating Gobo Wheel', 0)
          .withOffset('prism:Prism 1:1', 0.1);
      e.apply(SetAutoFocus(venue, {
        'focus-1': AutoFocusFixture(placement: placement, model: m2),
      }));
      final wall = placement.aimAt(const Vec3(0, 11, 1.5))!;
      e.apply(SetFixtureState(
          'focus-1',
          FixtureUpdate(
              pan: wall.pan,
              tilt: wall.tilt,
              channels: {'Rotating Gobo Wheel': 10})));
      e.tick(elapsed: Duration.zero);
      final plain = e.frames[1]![focusAt];
      e.apply(const SetFixtureState(
          'focus-1', FixtureUpdate(channels: {'Prism 1': 100})));
      e.tick(elapsed: Duration.zero);
      expect(e.frames[1]![focusAt], greaterThan(plain));
      e.apply(const SetFixtureState(
          'focus-1', FixtureUpdate(channels: {'Frost': 255})));
      e.tick(elapsed: Duration.zero);
      // Frost is not modelled, so nothing counts as unmeasured.
      expect(e.state.autoFocus.readings['focus-1']!.unmeasured, isEmpty);
      e.apply(const SetFixtureState(
          'focus-1', FixtureUpdate(channels: {'Static Gobo Wheel': 20})));
      e.tick(elapsed: Duration.zero);
      expect(e.state.autoFocus.readings['focus-1']!.unmeasured,
          contains('gobo:Static Gobo Wheel'));
    });

    test('off, another profile or no model: the programmer focus stands', () {
      final e = engine();
      e.apply(const SetFixtureState(
          'focus-1', FixtureUpdate(channels: {'Focus': 77})));
      e.apply(SetAutoFocus(venue, {
        'focus-1': AutoFocusFixture(
            placement: placement, model: model, enabled: false),
      }));
      e.tick(elapsed: Duration.zero);
      expect(e.frames[1]![focusAt], 77);
      e.apply(SetAutoFocus(venue, {
        'focus-1': AutoFocusFixture(
            placement: placement,
            model: FocusModel(
                profileKey: Fixtures.hydroSpot1, narrow: model.narrow)),
      }));
      e.tick(elapsed: Duration.zero);
      expect(e.frames[1]![focusAt], 77);
      expect(e.state.autoFocus.readings, isEmpty);
    });

    test('a beam on the mirror ball focuses on the ball, not the ceiling', () {
      final e = engine();
      final ball = venue.point('mirror-ball')!.point;
      final aim = placement.aimAt(ball)!;
      e.apply(SetFixtureState(
          'focus-1', FixtureUpdate(pan: aim.pan, tilt: aim.tilt)));
      e.tick(elapsed: Duration.zero);
      final r = e.state.autoFocus.readings['focus-1']!;
      expect(r.surface, 'point:mirror-ball');
      expect(r.distance, closeTo(placement.position.distanceTo(ball), 1e-6));
    });

    test('trim nudges the model', () {
      final e = engine();
      e.apply(SetAutoFocus(venue, {
        'focus-1':
            AutoFocusFixture(placement: placement, model: model, trim: 0.1),
      }));
      e.tick(elapsed: Duration.zero);
      final r = e.state.autoFocus.readings['focus-1']!;
      expect(
          r.focus,
          closeTo(
              model.predict(r.distance, const OpticalState())! + 0.1, 1e-9));
    });
  });

  group('FixtureCalibrationBook', () {
    final model = FocusModel(profileKey: Fixtures.hydroBeamX12, narrow: [
      const FocusRow(distance: 4, focus: 0.9),
    ]);

    test('only applies to the profile it was made on', () {
      final b =
          FixtureCalibrationBook({'beam-1': FixtureCalibration(focus: model)});
      expect(b.of('beam-1', Fixtures.hydroBeamX12), isNotNull);
      expect(b.of('beam-1', Fixtures.focusHybrid), isNull);
    });

    test('saves, loads, and survives a damaged entry', () async {
      final dir = await Directory.systemTemp.createTemp('cal');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/fixtures.json');
      final b = FixtureCalibrationBook({
        'beam-1': FixtureCalibration(focus: model, trim: 0.02),
      });
      await b.save(file);
      final back = await FixtureCalibrationBook.load(file);
      expect(back.fixtures['beam-1']!.trim, 0.02);
      expect(back.fixtures['beam-1']!.focus.narrow.single.focus, 0.9);

      final json = back.toJson();
      (json['fixtures'] as Map)['bad'] = {'focus': 3};
      expect(FixtureCalibrationBook.fromJson(json).fixtures.keys, ['beam-1']);
      expect(
          (await FixtureCalibrationBook.load(File('${dir.path}/none')))
              .fixtures,
          isEmpty);
    });

    test('an event copy fills gaps but never overwrites', () {
      final mine = FixtureCalibrationBook(
          {'beam-1': FixtureCalibration(focus: model, trim: 0.05)});
      final theirs = FixtureCalibrationBook({
        'beam-1': FixtureCalibration(focus: model),
        'beam-2': FixtureCalibration(focus: model),
      }).toEventJson(['beam-1', 'beam-2']);
      expect(mine.adoptMissing(theirs), isTrue);
      expect(mine.fixtures['beam-1']!.trim, 0.05);
      expect(mine.fixtures.keys, containsAll(['beam-1', 'beam-2']));
    });
  });
}
