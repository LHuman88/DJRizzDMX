import 'dart:convert';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  group('tilt limits that depend on pan', () {
    final limits = const PanTiltLimits(panMin: 0.1, panMax: 0.9).copyWith(
      tiltCurve: const [
        TiltPoint(pan: 0.7, min: 0.2, max: 0.5),
        TiltPoint(pan: 0.3, min: 0.4, max: 0.9),
      ],
    );

    test('interpolates between points and holds beyond them', () {
      expect(limits.tiltCurve.first.pan, 0.3);
      expect(limits.tiltRangeAt(0.3), (min: 0.4, max: 0.9));
      final mid = limits.tiltRangeAt(0.5);
      expect(mid.min, closeTo(0.3, 1e-9));
      expect(mid.max, closeTo(0.7, 1e-9));
      expect(limits.tiltRangeAt(0.0), (min: 0.4, max: 0.9));
      expect(limits.tiltRangeAt(1.0), (min: 0.2, max: 0.5));
      expect(limits.isNone, isFalse);
      expect(
        const PanTiltLimits(tiltCurve: [TiltPoint(pan: 0.5, min: 0, max: 1)])
            .isNone,
        isFalse,
      );
    });

    test('clamps pan first, then tilt within the curve', () {
      final c = limits.clamp(0.95, 0.95);
      expect(c.pan, 0.9);
      expect(c.tilt, closeTo(0.5, 1e-9));
      expect(limits.contains(0.3, 0.85), isTrue);
      expect(limits.contains(0.7, 0.85), isFalse);
    });

    test('JSON round trip; a bad point is refused', () {
      final back = PanTiltLimits.fromJson(
          jsonDecode(jsonEncode(limits.toJson())) as Map);
      expect(back, limits);
      expect(
        () => PanTiltLimits.fromJson({
          'tiltCurve': [
            {'pan': 2, 'min': 0, 'max': 1},
          ],
        }),
        throwsFormatException,
      );
    });

    test('the renderer keeps the head inside the curve', () {
      final e = DmxEngine(universes: const [1]);
      e.apply(SetPatch([
        FixturePatchEntry(
          id: 'm',
          label: 'Mover',
          profileKey: Fixtures.focusHybrid,
          mode: '25ch',
          universe: 1,
          address: 1,
          limits: limits,
        ),
      ]));
      e.apply(const SetFixtureState('m', FixtureUpdate(pan: 0.7, tilt: 1)));
      e.tick(elapsed: Duration.zero);
      final tilt = e.frames[1]![2] / 255;
      expect(tilt, closeTo(0.5, 0.01));
    });

    test('events with a curve save as schema 3', () {
      const codec = EventCodec();
      final ev = ShowEvent(
        name: 'x',
        fixtures: [
          EventFixture(FixturePatchEntry(
            id: 'm',
            label: 'Mover',
            profileKey: Fixtures.focusHybrid,
            mode: '25ch',
            universe: 1,
            address: 1,
            limits: limits,
          )),
        ],
      );
      final json = codec.toJson(ev);
      expect(json['schemaVersion'], 3);
      final back =
          codec.fromJson(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      expect(back.fixtures.single.patch.limits, limits);
      // A schema 2 file opens as it is.
      final v2 = codec.fromJson({...json, 'schemaVersion': 2});
      expect(v2.fixtures.single.id, 'm');
    });
  });

  group('custom movement paths', () {
    test('visit each point in order and come back', () {
      const pts = [PathPoint(-0.5, 0), PathPoint(0.5, 0), PathPoint(0, 0.5)];
      final a = EffectMath.shape(MotionShape.path, Waveform.sine, 0, pts);
      expect(a, (pan: -0.5, tilt: 0.0));
      final b = EffectMath.shape(MotionShape.path, Waveform.sine, 1 / 6, pts);
      expect(b.pan, closeTo(0, 1e-9));
      final c = EffectMath.shape(MotionShape.path, Waveform.sine, 2 / 3, pts);
      expect(c, (pan: 0.0, tilt: 0.5));
    });

    test('round trip through JSON, clamped', () {
      final s = EffectSpec.fromJson({
        'attribute': 'position',
        'shape': 'path',
        'path': [
          [0.2, -0.3],
          [2, 0],
        ],
      });
      expect(s.path, const [PathPoint(0.2, -0.3), PathPoint(0.5, 0)]);
      expect(EffectSpec.fromJson(s.toJson()), s);
    });
  });

  group('special effects', () {
    test('Claude JSON becomes safe layers', () {
      final fx = SpecialEffectDesigner.parse({
        'name': 'Neon zigzag',
        'summary': 'Zigzag sweep with a pink/cyan chase',
        'layers': [
          {
            'attribute': 'position',
            'waveform': 'sine',
            'shape': 'path',
            'cycleBeats': 8,
            'panSizeDeg': 400,
            'tiltSizeDeg': 30,
            'path': [
              [-0.5, 0],
              [-0.25, 0.5],
              [0, 0],
              [0.25, 0.5],
            ],
            'palette': [],
            'width': 0.5,
            'spreadEven': true,
            'spreadDeg': 90,
          },
          {
            'attribute': 'color',
            'palette': ['#ff00aa', '00ffff', 'nope'],
            'blend': 'step',
            'cycleBeats': 4,
          },
          {
            'attribute': 'intensity',
            'waveform': 'square',
            'cycleBeats': 0.125,
            'width': 0.3,
          },
          {'attribute': 'sparkles'},
        ],
      }, id: 'sfx-1', description: 'zigzag');
      expect(fx.name, 'Neon zigzag');
      expect(fx.layers, hasLength(3));
      expect(fx.layers[0].panSizeDeg, 180);
      expect(fx.layers[0].path, hasLength(4));
      expect(fx.layers[0].width, isNull);
      expect(fx.layers[1].palette, hasLength(2));
      expect(fx.layers[2].cycleBeats, 0.5);
      expect(fx.layers[2].width, 0.3);
      expect(fx.moves, isTrue);
      final back = SpecialEffect.fromJson(fx.toJson());
      expect(back.layers, fx.layers);
      expect(() => SpecialEffectDesigner.parse({'layers': []}, id: 'x'),
          throwsFormatException);
    });

    test('request carries the effect being refined', () async {
      late Map sent;
      final d = SpecialEffectDesigner(
        apiKey: 'k',
        transport: (m, u,
            {headers = const {}, body, timeout = Duration.zero}) async {
          sent = jsonDecode(body!) as Map;
          return HttpResult(
            200,
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {
                  'type': 'text',
                  'text': jsonEncode({
                    'name': 'Slow wave',
                    'summary': 's',
                    'layers': [
                      {'attribute': 'intensity', 'cycleBeats': 8},
                    ],
                  }),
                },
              ],
            }),
          );
        },
      );
      final cur = SpecialEffect(
        id: 'sfx-9',
        name: 'Wave',
        description: 'a wave',
        layers: const [EffectSpec(attribute: EffectAttribute.intensity)],
      );
      final out = await d.design(SpecialEffectRequest(
        description: 'a wave',
        fixtures: const [],
        current: cur,
        feedback: 'slower',
      ));
      expect(out.id, 'sfx-9');
      expect(out.layers.single.cycleBeats, 8);
      final prompt = (sent['messages'] as List).single['content'] as String;
      expect(prompt, contains('slower'));
      expect(prompt, contains('currentEffect'));
      expect(sent['model'], 'claude-opus-5-5');
    });

    test('saved in events', () {
      const codec = EventCodec();
      final ev = ShowEvent(name: 'x', specialEffects: [
        SpecialEffect(id: 'a', name: 'A', layers: const [
          EffectSpec(attribute: EffectAttribute.color, blend: ColorBlend.step),
        ]),
      ]);
      final back =
          codec.fromJson(jsonDecode(codec.encode(ev)) as Map<String, dynamic>);
      expect(back.specialEffects.single.name, 'A');
      expect(back.extensions.containsKey('specialEffects'), isFalse);
    });
  });

  test('design keys change with the setup and share a stale prefix', () {
    final rig = BuskRig(const [
      AiBuskGroup(id: 'g', label: 'G', fixtureIds: ['a']),
    ], const []);
    const b = BuskBiases();
    final k1 = BuskDesignCache.keyFor('song', b, rig, setup: 'one');
    final k2 = BuskDesignCache.keyFor('song', b, rig, setup: 'two');
    expect(k1, isNot(k2));
    expect(k1, BuskDesignCache.keyFor('song', b, rig, setup: 'one'));
    final prefix = BuskDesignCache.staleKeyPrefix('song', b, rig);
    expect(k1.startsWith(prefix) && k2.startsWith(prefix), isTrue);
    expect(BuskDesignCache.stableHash('abc'), '1a47e90b');
  });
}
