import 'dart:io';
import 'dart:math' as math;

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

  group('FocusModel', () {
    // A made-up lens: focus is a line in 1/d that zoom tilts, the static
    // wheel sits behind the rotating one and the prism pulls focus in.
    double truth(double d, OpticalState o) {
      final u = 1 / d;
      return 0.25 +
          0.9 * u +
          0.12 * o.zoom -
          0.3 * u * o.zoom -
          0.06 * (o.elements['gobo:Static Gobo Wheel'] ?? 0) +
          0.08 * (o.elements['prism:Prism 1:1'] ?? 0);
    }

    FocusPoint pt(double d, OpticalState o) =>
        FocusPoint(distance: d, optics: o, focus: truth(d, o));

    const rot = OpticalState(elements: {'gobo:Rotating Gobo Wheel': 1});

    test('one point: that focus everywhere', () {
      final m = FocusModel(profileKey: 'x', points: [pt(5, rot)]);
      expect(m.predict(5, rot), closeTo(truth(5, rot), 1e-9));
      expect(m.predict(12, rot), closeTo(truth(5, rot), 1e-9));
      expect(m.coverage, isEmpty);
    });

    test('two throws: exact along the distance line', () {
      final m = FocusModel(profileKey: 'x', points: [pt(3, rot), pt(10, rot)]);
      for (final d in [2.0, 4.0, 7.0, 15.0]) {
        expect(m.predict(d, rot), closeTo(truth(d, rot), 1e-6), reason: '$d');
      }
      // Without zoom data, zoom changes nothing.
      const wide =
          OpticalState(zoom: 1, elements: {'gobo:Rotating Gobo Wheel': 1});
      expect(m.predict(7, wide), closeTo(truth(7, rot), 1e-6));
      expect(m.coverage, ['throw distance']);
    });

    test('the guided steps recover distance, zoom, wheels and prisms', () {
      const wide =
          OpticalState(zoom: 1, elements: {'gobo:Rotating Gobo Wheel': 1});
      const stat = OpticalState(elements: {'gobo:Static Gobo Wheel': 1});
      const prism = OpticalState(elements: {
        'gobo:Rotating Gobo Wheel': 1,
        'prism:Prism 1:1': 1,
      });
      final m = FocusModel(profileKey: 'x', points: [
        pt(3, rot),
        pt(11, rot),
        pt(11, wide),
        pt(3, wide),
        pt(11, stat),
        pt(11, prism),
      ]);
      for (final d in [2.5, 4.0, 6.0, 9.0, 14.0]) {
        for (final z in [0.0, 0.3, 0.7, 1.0]) {
          final o =
              OpticalState(zoom: z, elements: {'gobo:Rotating Gobo Wheel': 1});
          expect(m.predict(d, o), closeTo(truth(d, o), 1e-6),
              reason: 'd=$d z=$z');
        }
        // Wheel and prism offsets carry to other throws.
        expect(m.predict(d, stat), closeTo(truth(d, stat), 1e-6));
        expect(m.predict(d, prism), closeTo(truth(d, prism), 1e-6));
      }
      expect(m.rmsError, lessThan(1e-6));
      expect(m.correction('prism:Prism 1:1'), closeTo(0.08, 1e-6));
      expect(m.unmeasured(const OpticalState(elements: {'frost:Frost': 1})),
          {'frost:Frost'});
    });

    test('open-beam calibration: every gobo wheel gets a correction', () {
      const open = OpticalState();
      const openWide = OpticalState(zoom: 1);
      const stat = OpticalState(elements: {'gobo:Static Gobo Wheel': 1});
      double t2(double d, OpticalState o) =>
          truth(d, o) + 0.03 * (o.elements['gobo:Rotating Gobo Wheel'] ?? 0);
      FocusPoint q(double d, OpticalState o) =>
          FocusPoint(distance: d, optics: o, focus: t2(d, o));
      final m = FocusModel(profileKey: 'x', points: [
        q(3, open),
        q(11, open),
        q(11, openWide),
        q(3, openWide),
        q(11, rot),
        q(11, stat),
      ]);
      for (final d in [2.5, 6.0, 14.0]) {
        for (final o in [open, rot, stat]) {
          expect(m.predict(d, o), closeTo(t2(d, o), 1e-6), reason: '$d $o');
        }
      }
      expect(m.correction('gobo:Rotating Gobo Wheel'), closeTo(0.03, 1e-6));
      expect(m.correction('gobo:Static Gobo Wheel'), closeTo(-0.06, 1e-6));
    });

    test('measuring the same setup and throw again replaces the point', () {
      var m = FocusModel(profileKey: 'x', points: [pt(5, rot)]);
      m = m.withPoint(const FocusPoint(distance: 5.05, optics: rot, focus: .5));
      expect(m.points, hasLength(1));
      expect(m.points.single.focus, 0.5);
      m = m.withPoint(pt(9, rot));
      expect(m.points, hasLength(2));
    });

    test('noisy points still fit sensibly', () {
      final r = math.Random(1);
      final pts = [
        for (final d in [3.0, 5.0, 8.0, 12.0])
          FocusPoint(
              distance: d,
              optics: rot,
              focus: truth(d, rot) + (r.nextDouble() - 0.5) * 0.01),
      ];
      final m = FocusModel(profileKey: 'x', points: pts);
      expect(m.predict(6, rot), closeTo(truth(6, rot), 0.01));
      expect(m.rmsError, lessThan(0.01));
    });

    test('JSON round trip', () {
      final m = FocusModel(profileKey: Fixtures.focusHybrid, points: [
        FocusPoint(
            distance: 4,
            optics: rot,
            focus: 0.4,
            label: 'Floor center',
            at: DateTime.utc(2026, 12, 5)),
        pt(9, rot),
      ]);
      final back = FocusModel.fromJson(m.toJson());
      expect(back.profileKey, Fixtures.focusHybrid);
      expect(back.points.first.label, 'Floor center');
      expect(back.predict(6, rot), m.predict(6, rot));
    });
  });

  group('FocusCalibrationPlan', () {
    final f = patch(Fixtures.focusHybrid, '25ch');
    final optics = FocusOptics.of(f)!;
    final venue = Venue.room(width: 9, depth: 12, height: 3.6, behindDj: 1);
    const placement = FixturePlacement(
      position: Vec3(-2, 0, 1.5),
      orientation: FixtureOrientation.upright(),
    );

    test('picks near and far targets the fixture can reach', () {
      final plan = FocusCalibrationPlan.build(optics,
          placement: placement, venue: venue);
      expect(plan.hasThrowRange, isTrue);
      expect(plan.far!.distance, greaterThan(plan.near!.distance * 2));
      expect(plan.steps.first.target, plan.near!.point);
      expect(plan.steps[1].target, plan.far!.point);
      expect(
          [for (final s in plan.steps) s.id],
          containsAllInOrder([
            'open-near-narrow',
            'open-far-narrow',
            'open-far-wide',
            'open-near-wide',
            'gobo-far-gobo:Rotating Gobo Wheel',
            'gobo-far-gobo:Static Gobo Wheel',
            'prism-far-prism:Prism 1:1',
          ]));
      // The first four have nothing in the beam.
      for (final st in plan.steps.take(4)) {
        expect(st.inBeam, isEmpty);
        expect(st.optional, isFalse);
      }
      expect(plan.steps[2].zoom, isNot(plan.steps[0].zoom));
    });

    test('never aims at the back wall', () {
      // Hung on the back truss facing the room: the back wall is close.
      const back = FixturePlacement(
        position: Vec3(0, -0.5, 3),
        orientation: FixtureOrientation.hung(),
      );
      final plan =
          FocusCalibrationPlan.build(optics, placement: back, venue: venue);
      expect(plan.near, isNotNull);
      for (final st in plan.steps) {
        final t = st.target;
        if (t == null) continue;
        expect(FocusCalibrationPlan.isBackWall(t.id), isFalse, reason: t.id);
        expect(t.id, isNot(startsWith('corner')));
        expect(t.id, isNot('point:mirror-ball'));
      }
    });

    test('steps complete as points are saved, in any venue', () {
      final plan = FocusCalibrationPlan.build(optics);
      expect(plan.steps.first.target, isNull);
      var m = FocusModel(profileKey: f.profile.key);
      expect(plan.progress(m), 0);
      final first = plan.steps[0], second = plan.steps[1];
      m = m
          .withPoint(FocusPoint(distance: 4, optics: first.optics, focus: 0.5));
      expect(first.isDone(m), isTrue);
      expect(second.isDone(m), isFalse);
      // Too close to the first throw to teach anything.
      m = m.withPoint(
          FocusPoint(distance: 5, optics: second.optics, focus: 0.45));
      expect(second.isDone(m), isFalse);
      m = m.withPoint(
          FocusPoint(distance: 10, optics: second.optics, focus: 0.35));
      expect(second.isDone(m), isTrue);
      expect(plan.remaining(m).first.id, 'open-far-wide');
    });
  });

  group('auto focus in the engine', () {
    final venue = Venue.room(width: 9, depth: 12, height: 3.6, behindDj: 1);
    const placement = FixturePlacement(
      position: Vec3(0, 0, 1.5),
      orientation: FixtureOrientation.upright(),
    );
    final model = FocusModel(profileKey: Fixtures.focusHybrid, points: [
      const FocusPoint(
          distance: 2,
          optics: OpticalState(elements: {'gobo:Rotating Gobo Wheel': 1}),
          focus: 0.8),
      const FocusPoint(
          distance: 10,
          optics: OpticalState(elements: {'gobo:Rotating Gobo Wheel': 1}),
          focus: 0.4),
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
      final m2 = model.withPoint(const FocusPoint(
        distance: 10,
        optics: OpticalState(elements: {
          'gobo:Rotating Gobo Wheel': 1,
          'prism:Prism 1:1': 1,
        }),
        focus: 0.5,
      ));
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
      expect(
          e.state.autoFocus.readings['focus-1']!.unmeasured, {'frost:Frost'});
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
                profileKey: Fixtures.hydroSpot1, points: model.points)),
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
    final model = FocusModel(profileKey: Fixtures.hydroBeamX12, points: [
      const FocusPoint(distance: 4, optics: OpticalState(), focus: 0.9),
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
      expect(back.fixtures['beam-1']!.focus.points.single.focus, 0.9);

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
