import 'dart:convert';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  group('EffectMath.offsets', () {
    List<double> offs(int n, EffectSpec s) => EffectMath.offsets(n, s).offsets;
    const base = EffectSpec(attribute: EffectAttribute.intensity);

    test('spread 0 moves everything together', () {
      expect(offs(4, base), [0, 0, 0, 0]);
    });

    test('even spread puts one cycle across the group', () {
      final o = offs(4, base.copyWith(spreadEven: true));
      expect(o, [0, 0.75, 0.5, 0.25]);
    });

    test('spread is per fixture, as on MagicQ', () {
      final o = offs(4, base.copyWith(spreadDeg: 90));
      expect(o, [0, 0.75, 0.5, 0.25]);
      expect(offs(4, base.copyWith(spreadDeg: 180)), [0, 0.5, 0, 0.5]);
    });

    test('offset shifts the whole effect', () {
      expect(offs(2, base.copyWith(offsetDeg: 90)), [0.25, 0.25]);
    });

    test('reverse order starts at the last fixture', () {
      final o =
          offs(3, base.copyWith(spreadDeg: 90, order: EffectOrder.reverse));
      expect(o, [0.5, 0.75, 0]);
    });

    test('two wings mirror around the middle', () {
      final r = EffectMath.offsets(4, base.copyWith(spreadDeg: 90, wings: 2));
      expect(r.offsets, [0, 0.75, 0.75, 0]);
      expect(r.steps, 2);
    });

    test('blocks make neighbours move together', () {
      final r =
          EffectMath.offsets(4, base.copyWith(spreadEven: true, blocks: 2));
      expect(r.offsets, [0, 0, 0.5, 0.5]);
      expect(r.steps, 2);
    });

    test('centre-out starts in the middle', () {
      final r = EffectMath.offsets(
          5, base.copyWith(spreadEven: true, order: EffectOrder.centerOut));
      expect(r.steps, 3);
      expect(r.offsets[2], 0);
      expect(r.offsets[1], r.offsets[3]);
      expect(r.offsets[0], r.offsets[4]);
    });

    test('random order is the same every time for a seed', () {
      final s =
          base.copyWith(spreadEven: true, order: EffectOrder.random, seed: 3);
      expect(offs(6, s), offs(6, s));
      expect(offs(6, s).toSet().length, 6);
    });
  });

  group('EffectMath waveforms and fans', () {
    test('waveforms', () {
      expect(EffectMath.wave(Waveform.sine, 0), closeTo(0, 1e-9));
      expect(EffectMath.wave(Waveform.sine, 0.5), closeTo(1, 1e-9));
      expect(EffectMath.wave(Waveform.triangle, 0.25), 0.5);
      expect(EffectMath.wave(Waveform.rampUp, 0.3), closeTo(0.3, 1e-9));
      expect(EffectMath.wave(Waveform.square, 0.2, width: 0.25), 1);
      expect(EffectMath.wave(Waveform.square, 0.3, width: 0.25), 0);
      final r = EffectMath.wave(Waveform.random, 0.1, cycle: 4);
      expect(r, inInclusiveRange(0, 1));
      expect(EffectMath.wave(Waveform.random, 0.9, cycle: 4), r);
    });

    test('colour steps and fades through the palette', () {
      const p = [Rgb(1, 0, 0), Rgb(0, 0, 1)];
      expect(EffectMath.color(p, ColorBlend.step, 0.6), const Rgb(0, 0, 1));
      final mid = EffectMath.color(p, ColorBlend.fade, 0.25);
      expect(mid.r, closeTo(0.5, 1e-9));
      expect(mid.b, closeTo(0.5, 1e-9));
    });

    test('fan spreads evenly from one end to the other', () {
      expect(EffectMath.fan(3, 1), [-0.5, 0, 0.5]);
      expect(EffectMath.fan(3, 1, mirror: true), [0.5, -0.5, 0.5]);
      expect(EffectMath.fan(1, 1), [0]);
    });
  });

  group('EffectSpec JSON', () {
    test('round trips', () {
      for (final p in EffectLibrary.builtins) {
        final back =
            EffectSpec.fromJson(jsonDecode(jsonEncode(p.spec.toJson())) as Map);
        expect(back, p.spec, reason: p.name);
      }
    });

    test('tolerates unknown keys, fills defaults and clamps', () {
      final s = EffectSpec.fromJson({
        'attribute': 'color',
        'palette': [
          '#ff0000',
          [0, 0, 2]
        ],
        'cycleBeats': 0,
        'why': 'Claude said so',
      });
      expect(s.palette, [const Rgb(1, 0, 0), const Rgb(0, 0, 1)]);
      expect(s.cycleBeats, 0.125);
    });

    test('refuses an unknown attribute', () {
      expect(() => EffectSpec.fromJson({'attribute': 'smoke'}),
          throwsFormatException);
      expect(() => EffectSpec.fromJson({}), throwsFormatException);
    });
  });

  group('engine effects', () {
    late DmxEngine engine;
    // Four Freedom Par Hex-4s (8ch: dimmer first) and two Hydro Beam X12s.
    final pars = [for (var i = 0; i < 4; i++) 'par$i'];
    setUp(() {
      engine = DmxEngine();
      engine.apply(SetPatch([
        for (var i = 0; i < 4; i++)
          FixturePatchEntry(
            id: pars[i],
            label: 'Par ${i + 1}',
            profileKey: Fixtures.freedomParHex4,
            mode: '8ch',
            universe: 2,
            address: 1 + i * 8,
          ),
        const FixturePatchEntry(
          id: 'beam',
          label: 'Beam',
          profileKey: Fixtures.hydroBeamX12,
          mode: '18ch',
          universe: 1,
          address: 1,
          limits: PanTiltLimits(panMin: 0.4, panMax: 0.6, tiltMin: 0.5),
        ),
      ]));
    });

    FixtureState stateOf(String id) => engine.state.effects
        .resolve(engine.state.patch.byId(id)!, engine.state.stateOf(id));

    test('a full-spread square chase lights one par at a time', () {
      engine.apply(StartEffect('c', pars, EffectLibrary.dimmerChase.spec));
      for (var step = 0; step < 4; step++) {
        engine.state.effects.beat = step * 0.5 + 0.1; // 2 beats per cycle
        final lit = [for (final p in pars) stateOf(p).intensity];
        expect(lit.where((v) => v == 1).length, 1, reason: 'step $step');
        expect(lit[step], 1);
      }
    });

    test('effects reach the DMX output and follow the beat clock', () {
      engine.apply(const SetTempo(120));
      engine.apply(StartEffect('p', [pars.first], EffectLibrary.pulse.spec));
      engine.tick(elapsed: Duration.zero);
      final dimmer = engine.frames[2]![0];
      expect(dimmer, 255); // ramp down starts at the top
      engine.tick(elapsed: const Duration(milliseconds: 250)); // half a beat
      expect(engine.frames[2]![0], closeTo(255 * 0.55, 2));
    });

    test('tempo changes do not make effects jump', () {
      engine.apply(const SetTempo(60));
      engine.tick(elapsed: const Duration(seconds: 2));
      expect(engine.state.effects.beat, closeTo(0.25, 1e-9)); // clamped dt
      engine.state.effects.beat = 3.4;
      engine.apply(const SetTempo(180));
      expect(engine.state.effects.beat, 3.4);
      engine.apply(const ResyncBeat());
      expect(engine.state.effects.beat, 3);
      engine.apply(const SetTempo(999));
      expect(engine.state.effects.bpm, 300);
    });

    test('level crossfades from the programmer value', () {
      engine.apply(SetFixtureState(
          pars.first, const FixtureUpdate(intensity: 0.2, color: Rgb.white)));
      engine.apply(StartEffect(
          'c',
          [pars.first],
          const EffectSpec(
              attribute: EffectAttribute.color,
              palette: [Rgb(1, 0, 0)],
              blend: ColorBlend.step),
          level: 0.5));
      expect(stateOf(pars.first).color, const Rgb(1, 0.5, 0.5));
      expect(stateOf(pars.first).intensity, 0.2);
      engine.apply(const SetEffectLevel('c', 0));
      expect(stateOf(pars.first).color, Rgb.white);
    });

    test('the latest effect wins on the same attribute', () {
      engine.apply(StartEffect(
          'a',
          pars,
          const EffectSpec(
              attribute: EffectAttribute.intensity, low: 0.3, high: 0.3)));
      engine.apply(StartEffect(
          'b',
          pars.sublist(0, 2),
          const EffectSpec(
              attribute: EffectAttribute.intensity, low: 0.7, high: 0.7)));
      expect(stateOf(pars[0]).intensity, 0.7);
      expect(stateOf(pars[3]).intensity, 0.3);
      engine.apply(const StopEffect('b'));
      expect(stateOf(pars[0]).intensity, 0.3);
      engine.apply(const StopAllEffects());
      expect(stateOf(pars[0]).intensity, isNull);
    });

    test('clearing the programmer stops effects', () {
      engine.apply(StartEffect('a', pars, EffectLibrary.pulse.spec));
      engine.apply(const ClearProgrammer());
      expect(engine.state.effects.running, isEmpty);
    });

    test('group masters scale intensity', () {
      for (final p in pars) {
        engine.apply(SetFixtureState(p, const FixtureUpdate(intensity: 1)));
      }
      engine.apply(SetGroupMaster('g', pars.sublist(0, 2), 0.5));
      engine.apply(SetGroupMaster('h', [pars[0]], 0.5));
      expect(stateOf(pars[0]).intensity, 0.25);
      expect(stateOf(pars[1]).intensity, 0.5);
      expect(stateOf(pars[2]).intensity, 1);
      engine.apply(const SetGroupMaster('g', [], null));
      expect(stateOf(pars[1]).intensity, 1);
      engine.tick(elapsed: Duration.zero);
      expect(engine.frames[2]![0], 128); // par 1 dimmer at 0.5
    });

    test('position effects stay inside pan/tilt limits without flattening', () {
      engine.apply(
          SetFixtureState('beam', const FixtureUpdate(pan: 0.55, tilt: 0.9)));
      engine.apply(const StartEffect(
          'm',
          ['beam'],
          EffectSpec(
              attribute: EffectAttribute.position,
              panSizeDeg: 54,
              tiltSizeDeg: 54)));
      final limits = engine.state.patch.byId('beam')!.limits;
      final pans = <double>[];
      for (var i = 0; i < 40; i++) {
        engine.state.effects.beat = i / 10;
        final s = stateOf('beam');
        expect(limits.contains(s.pan!, s.tilt!), isTrue);
        pans.add(s.pan!);
      }
      // 54° of 540° pan is ±0.05; centre moved in to 0.55 fits exactly.
      expect(pans.reduce((a, b) => a > b ? a : b), closeTo(0.6, 1e-6));
      expect(pans.reduce((a, b) => a < b ? a : b), closeTo(0.5, 1e-6));
    });

    test('position size is in real degrees per fixture travel', () {
      final p = EffectLayer.positionAt(
        const EffectSpec(
            attribute: EffectAttribute.position,
            shape: MotionShape.panSweep,
            waveform: Waveform.triangle,
            panSizeDeg: 90),
        0.5,
        centre: (pan: 0.5, tilt: 0.5),
        travel: (pan: 360, tilt: 180),
      );
      expect(p.pan, closeTo(0.625, 1e-9)); // +45° of 360°
    });
  });

  group('FixtureGroup', () {
    final library = FixtureLibrary.builtin();

    test('suggests groups by model, movers and all', () {
      final g = FixtureGroup.suggest(demoRig.fixtures, library);
      // One of each model: no per-model groups.
      final names = [for (final x in g) x.name];
      expect(names, contains('All'));
      expect(names, contains('Movers'));
      final movers = g.firstWhere((x) => x.id == 'movers');
      expect(movers.fixtureIds.length, 3);
    });

    test('generates odd/even and halves', () {
      const g = FixtureGroup(
          id: 'g', name: 'Pars', fixtureIds: ['a', 'b', 'c', 'd', 'e']);
      final s = {for (final x in g.subGroups()) x.id: x.fixtureIds};
      expect(s['g:odd'], ['a', 'c', 'e']);
      expect(s['g:even'], ['b', 'd']);
      expect(s['g:left'], ['a', 'b']);
      expect(s['g:right'], ['d', 'e']);
    });

    test('drops duplicate and missing members', () {
      final g = FixtureGroup.fromJson({
        'id': 'g',
        'name': 'G',
        'fixtures': ['a', 'b', 'a', 'z'],
      }).prunedTo(['a', 'b']);
      expect(g.fixtureIds, ['a', 'b']);
    });
  });
}
