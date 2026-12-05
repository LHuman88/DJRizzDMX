import '../busk/busk.dart';
import '../effects/effect.dart';
import '../fixtures/render.dart';

/// A layer above the programmer that can change what a fixture puts out.
enum LayerKind {
  /// A running group or busk effect.
  effect,

  /// A group master below full.
  groupMaster,

  /// The busker screen's flash.
  flash,

  /// The busker screen's strobe.
  strobe,
}

/// One layer that is changing a fixture's output right now, so the control
/// pages can say who is in charge of a channel.
class FixtureLayer {
  const FixtureLayer(this.kind, {this.id, this.attribute});

  final LayerKind kind;

  /// The effect's run id or the group master's id.
  final String? id;

  /// For effects: what the effect moves.
  final EffectAttribute? attribute;

  /// What the layer changes. Masters, flash and strobe change intensity.
  EffectAttribute get changes => attribute ?? EffectAttribute.intensity;

  @override
  bool operator ==(Object other) =>
      other is FixtureLayer &&
      other.kind == kind &&
      other.id == id &&
      other.attribute == attribute;

  @override
  int get hashCode => Object.hash(kind, id, attribute);

  @override
  String toString() => 'FixtureLayer(${kind.name}, $id, ${attribute?.name})';
}

/// Every fixture with at least one layer over it, and those layers in the
/// order they are applied. Effects at level 0 and masters at full are left
/// out: they change nothing.
Map<String, List<FixtureLayer>> fixtureLayers(
  ShowState state, {
  BuskState busk = const BuskState(),
}) {
  final out = <String, List<FixtureLayer>>{};
  for (final f in state.patch.fixtures) {
    final id = f.id;
    final layers = <FixtureLayer>[
      for (final e in state.effects.running.values)
        if (e.touches(id) && e.level > 0)
          FixtureLayer(
            LayerKind.effect,
            id: e.id,
            attribute: e.spec.attribute,
          ),
      for (final m in state.effects.masters.entries)
        if (m.value.fixtureIds.contains(id) && m.value.level < 1)
          FixtureLayer(LayerKind.groupMaster, id: m.key),
      if (busk.flash.contains(id)) const FixtureLayer(LayerKind.flash),
      if (busk.strobe.contains(id)) const FixtureLayer(LayerKind.strobe),
    ];
    if (layers.isNotEmpty) out[id] = layers;
  }
  return out;
}
