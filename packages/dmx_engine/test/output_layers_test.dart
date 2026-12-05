import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  test('an idle engine reports no layers', () {
    final engine = DmxEngine()..apply(demoRig);
    expect(engine.layers, isEmpty);
  });

  test('effects, masters, flash and strobe are reported per fixture', () {
    final engine = DmxEngine()
      ..apply(demoRig)
      ..apply(const StartEffect('fx1', ['par-1', 'spot-1'],
          EffectSpec(attribute: EffectAttribute.color)))
      ..apply(const StartEffect(
          'fx2', ['spot-1'], EffectSpec(attribute: EffectAttribute.position)))
      ..apply(const SetGroupMaster('g1', ['beam-1'], 0.5))
      ..apply(const SetBusk(BuskState(flash: {'par-1'}, strobe: {'beam-1'})));
    final layers = engine.layers;
    expect(layers['par-1'], [
      const FixtureLayer(LayerKind.effect,
          id: 'fx1', attribute: EffectAttribute.color),
      const FixtureLayer(LayerKind.flash),
    ]);
    expect(layers['spot-1']!.map((l) => l.changes), [
      EffectAttribute.color,
      EffectAttribute.position,
    ]);
    expect(layers['beam-1'], [
      const FixtureLayer(LayerKind.groupMaster, id: 'g1'),
      const FixtureLayer(LayerKind.strobe),
    ]);
    expect(layers['beam-1']!.first.changes, EffectAttribute.intensity);
    expect(layers.containsKey('focus-1'), isFalse);
  });

  test('effects at level 0 and masters at full change nothing', () {
    final engine = DmxEngine()
      ..apply(demoRig)
      ..apply(const StartEffect(
          'fx1', ['par-1'], EffectSpec(attribute: EffectAttribute.intensity),
          level: 0))
      ..apply(const SetGroupMaster('g1', ['par-1'], 1));
    expect(engine.layers, isEmpty);
  });
}
