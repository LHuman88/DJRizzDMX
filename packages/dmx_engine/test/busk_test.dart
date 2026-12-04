import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();
  final par = PatchedFixture(
    id: 'par',
    label: 'par',
    profile: library[Fixtures.freedomParHex4],
    mode: library[Fixtures.freedomParHex4].mode('8ch'),
    universe: 1,
    address: 1,
  );

  test('leaves fixtures alone when idle', () {
    final r = BuskRunner();
    final base = FixtureState(intensity: 0.4);
    expect(identical(r.apply(par, base), base), isTrue);
  });

  test('flash forces full', () {
    final r = BuskRunner()..setState(const BuskState(flash: {'par'}));
    expect(r.apply(par, FixtureState()).intensity, 1);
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

  test('SetBusk drives DMX output, over effects', () {
    final engine = DmxEngine()..apply(demoRig);
    engine.apply(const StartEffect('dim', ['par-1'],
        EffectSpec(attribute: EffectAttribute.intensity, high: 0, low: 0)));
    engine.apply(const SetBusk(BuskState(flash: {'par-1'})));
    engine.tick(elapsed: Duration.zero);
    // Hex-4 8ch at universe 2 address 1: dimmer is channel 1.
    expect(engine.frames[2]![0], 255);
    engine.apply(const SetBusk(BuskState()));
    engine.tick(elapsed: Duration.zero);
    expect(engine.frames[2]![0], 0);
  });

  test('blackout still wins over flash', () {
    final engine = DmxEngine()
      ..apply(demoRig)
      ..apply(const SetBusk(BuskState(flash: {'par-1'})))
      ..apply(const SetBlackout(true));
    engine.tick(elapsed: Duration.zero);
    expect(engine.frames[2]![0], 0);
  });
}
