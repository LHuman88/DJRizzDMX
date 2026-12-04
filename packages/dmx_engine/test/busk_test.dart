import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  PatchedFixture fixture(String id, String key, String mode, int address) =>
      PatchedFixture(
        id: id,
        label: id,
        profile: library[key],
        mode: library[key].mode(mode),
        universe: 1,
        address: address,
      );

  final focus = fixture('focus', Fixtures.focusHybrid, '25ch', 1);
  final spot = fixture('spot', Fixtures.hydroSpot1, '22ch', 26);
  final par = fixture('par', Fixtures.freedomParHex4, '8ch', 100);

  group('BuskRunner', () {
    test('leaves fixtures alone when idle', () {
      final r = BuskRunner();
      final base = FixtureState(intensity: 0.4);
      expect(identical(r.apply(focus, base), base), isTrue);
    });

    test('group level scales intensity; flash forces full', () {
      final r = BuskRunner()..setState(const BuskState(levels: {'focus': 0.5}));
      expect(r.apply(focus, FixtureState(intensity: 0.8)).intensity, 0.4);
      r.setState(const BuskState(levels: {'focus': 0}, flash: {'focus'}));
      expect(r.apply(focus, FixtureState()).intensity, 1);
    });

    test('pulse follows the beat at the set tempo', () {
      final r = BuskRunner()
        ..setState(const BuskState(bpm: 120, effects: [
          BuskEffect(
              id: 'p',
              kind: BuskEffectKind.pulse,
              fixtureIds: ['focus'],
              rateBeats: 1),
        ]));
      // Phase 0: trough.
      expect(r.apply(focus, FixtureState()).intensity, closeTo(0, 1e-9));
      // 120 BPM = 2 beats/s, so a quarter second is half a cycle: peak.
      r.advance(0.25);
      expect(r.apply(focus, FixtureState()).intensity, closeTo(1, 1e-9));
      expect(r.beats, closeTo(0.5, 1e-9));
    });

    test('speed master doubles the rate; size master halves the depth', () {
      final r = BuskRunner()
        ..setState(const BuskState(bpm: 60, speed: 2, size: 0.5, effects: [
          BuskEffect(
              id: 'p',
              kind: BuskEffectKind.pulse,
              fixtureIds: ['focus'],
              rateBeats: 4),
        ]));
      r.advance(1); // 1 beat at 60 BPM, speed 2 => half of a 4-beat cycle.
      expect(r.phaseOf('p'), closeTo(0.5, 1e-9));
      // Peak at half depth: 1 - 0.5 + 0.5 * 1.
      expect(r.apply(focus, FixtureState()).intensity, closeTo(1, 1e-9));
      r.advance(1); // back to the trough.
      expect(r.apply(focus, FixtureState()).intensity, closeTo(0.5, 1e-9));
    });

    test('chase lights one fixture at a time in group order', () {
      final r = BuskRunner()
        ..setState(const BuskState(bpm: 60, effects: [
          BuskEffect(
              id: 'c',
              kind: BuskEffectKind.chase,
              fixtureIds: ['focus', 'spot', 'par'],
              rateBeats: 3),
        ]));
      List<double> levels() => [
            for (final f in [focus, spot, par])
              r.apply(f, FixtureState()).intensity!,
          ];
      r.advance(0.5);
      expect(levels(), [1, 0, 0]);
      r.advance(1);
      expect(levels(), [0, 1, 0]);
      r.advance(1);
      expect(levels(), [0, 0, 1]);
    });

    test('rainbow spreads hue across the group and lights dark fixtures', () {
      final r = BuskRunner()
        ..setState(const BuskState(effects: [
          BuskEffect(
              id: 'r',
              kind: BuskEffectKind.rainbow,
              fixtureIds: ['focus', 'par']),
        ]));
      final a = r.apply(focus, FixtureState());
      final b = r.apply(par, FixtureState());
      expect(a.color, const Rgb(1, 0, 0));
      expect(b.color!.distanceTo(const Rgb(0, 1, 1)), lessThan(1e-9));
      expect(a.intensity, 1);
    });

    test('position effects move movers around their programmed position', () {
      final r = BuskRunner()
        ..setState(const BuskState(bpm: 60, effects: [
          BuskEffect(
              id: 'circle',
              kind: BuskEffectKind.circle,
              fixtureIds: ['focus', 'par'],
              rateBeats: 4,
              spread: 0),
        ]));
      r.advance(1); // quarter cycle: full pan offset.
      final s = r.apply(focus, FixtureState(pan: 0.3, tilt: 0.6));
      expect(s.pan, closeTo(0.45, 1e-9));
      expect(s.tilt, closeTo(0.6, 1e-9));
      // The par has no pan or tilt: untouched.
      final p = r.apply(par, FixtureState());
      expect(p.pan, isNull);
    });

    test('strobe is capped at 3 Hz unless unlocked', () {
      expect(const BuskState(strobeHz: 10).effectiveStrobeHz, 3);
      expect(
          const BuskState(strobeHz: 10, strobeUnlocked: true).effectiveStrobeHz,
          10);
      expect(
          const BuskState(strobeHz: 50, strobeUnlocked: true).effectiveStrobeHz,
          BuskState.strobeMaxHz);
      final r = BuskRunner()
        ..setState(const BuskState(strobe: {'par'}, strobeHz: 2));
      expect(r.apply(par, FixtureState()).intensity, 1);
      r.advance(0.2); // 0.4 of a 2 Hz cycle: off.
      expect(r.apply(par, FixtureState(intensity: 1)).intensity, 0);
    });

    test('resync restarts cycles; beat snaps to the nearest beat', () {
      final r = BuskRunner()
        ..setState(const BuskState(bpm: 60, effects: [
          BuskEffect(
              id: 'p',
              kind: BuskEffectKind.pulse,
              fixtureIds: ['focus'],
              rateBeats: 4),
        ]));
      r.advance(1.1);
      r.beat();
      expect(r.beats, closeTo(1, 1e-9));
      expect(r.phaseOf('p'), closeTo(0.25, 1e-9));
      r.resync();
      expect(r.beats, 0);
      expect(r.phaseOf('p'), 0);
    });
  });

  group('engine', () {
    test('SetBusk drives DMX output', () {
      final engine = DmxEngine()..apply(demoRig);
      engine.apply(const SetBusk(BuskState(flash: {'par-1'})));
      engine.tick(dt: 0);
      // Hex-4 8ch at universe 2 address 1: dimmer is channel 1.
      expect(engine.frames[2]![0], 255);
      engine.apply(const SetBusk(BuskState()));
      engine.tick(dt: 0);
      expect(engine.frames[2]![0], 0);
    });

    test('blackout still wins over flash', () {
      final engine = DmxEngine()
        ..apply(demoRig)
        ..apply(const SetBusk(BuskState(flash: {'par-1'})))
        ..apply(const SetBlackout(true));
      engine.tick(dt: 0);
      expect(engine.frames[2]![0], 0);
    });
  });

  group('TapTempo', () {
    test('averages taps and resets after a pause', () {
      final t = TapTempo();
      Duration ms(int v) => Duration(milliseconds: v);
      expect(t.tap(ms(0)), isNull);
      expect(t.tap(ms(500)), closeTo(120, 1e-9));
      expect(t.tap(ms(1000)), closeTo(120, 1e-9));
      expect(t.tap(ms(1520)), closeTo(60 * 3 / 1.52, 1e-9));
      // A long gap starts over.
      expect(t.tap(ms(6000)), isNull);
      expect(t.count, 1);
    });
  });

  test('hsv', () {
    expect(hsv(0, 1, 1), const Rgb(1, 0, 0));
    expect(hsv(120, 1, 1), const Rgb(0, 1, 0));
    expect(hsv(240, 1, 1), const Rgb(0, 0, 1));
  });
}
