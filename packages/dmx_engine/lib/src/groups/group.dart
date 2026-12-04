import '../engine/commands.dart';
import '../fixtures/library.dart';
import '../fixtures/profile.dart';

/// A named, ordered set of fixtures that are controlled together, such as
/// "Movers" or "Pars".
///
/// Order matters: chases, phase spread, fans and wings follow it, so the
/// first fixture is where a chase starts and a fan's left end.
class FixtureGroup {
  const FixtureGroup({
    required this.id,
    required this.name,
    this.fixtureIds = const [],
  });

  final String id;
  final String name;

  /// Member fixture ids, in group order. No duplicates.
  final List<String> fixtureIds;

  bool get isEmpty => fixtureIds.isEmpty;
  int get length => fixtureIds.length;
  bool contains(String fixtureId) => fixtureIds.contains(fixtureId);

  FixtureGroup copyWith({String? name, List<String>? fixtureIds}) =>
      FixtureGroup(
        id: id,
        name: name ?? this.name,
        fixtureIds: fixtureIds ?? this.fixtureIds,
      );

  /// This group with only the members in [patch], in the same order. Used
  /// when fixtures are removed from the patch.
  FixtureGroup prunedTo(Iterable<String> patchIds) {
    final keep = patchIds.toSet();
    return copyWith(fixtureIds: [
      for (final id in fixtureIds)
        if (keep.contains(id)) id,
    ]);
  }

  /// Generated sub-groups, one tap from any group: odd and even members
  /// (1st, 3rd, … and 2nd, 4th, …), and left and right halves (the middle
  /// member of an odd-sized group goes in neither half).
  List<FixtureGroup> subGroups() {
    final n = fixtureIds.length;
    if (n < 2) return const [];
    FixtureGroup sub(String suffix, String label, bool Function(int) keep) =>
        FixtureGroup(
          id: '$id:$suffix',
          name: '$name $label',
          fixtureIds: [
            for (var i = 0; i < n; i++)
              if (keep(i)) fixtureIds[i],
          ],
        );
    return [
      sub('odd', 'odd', (i) => i.isEven),
      sub('even', 'even', (i) => i.isOdd),
      sub('left', 'left', (i) => i < n ~/ 2),
      sub('right', 'right', (i) => i >= n - n ~/ 2),
    ];
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'fixtures': fixtureIds,
      };

  factory FixtureGroup.fromJson(Map json) {
    final seen = <String>{};
    return FixtureGroup(
      id: json['id'] as String,
      name: json['name'] as String,
      fixtureIds: [
        for (final f in (json['fixtures'] as List? ?? const []))
          if (seen.add(f as String)) f,
      ],
    );
  }

  /// Sensible starting groups for [patch]: one per fixture model with two or
  /// more units, "Movers" when more than one moving model is patched, and
  /// "All". Fixtures keep their patch order inside each group.
  static List<FixtureGroup> suggest(
    List<FixturePatchEntry> patch,
    FixtureLibrary library,
  ) {
    final byModel = <String, List<FixturePatchEntry>>{};
    for (final e in patch) {
      byModel.putIfAbsent(e.profileKey, () => []).add(e);
    }
    bool moves(FixturePatchEntry e) =>
        library.tryGet(e.profileKey)?.channels.values.any(
            (c) => c.role == ChannelRole.pan || c.role == ChannelRole.tilt) ??
        false;

    String plural(String name) => name.endsWith('s') ? name : '${name}s';
    final out = <FixtureGroup>[];
    for (final MapEntry(key: key, value: members) in byModel.entries) {
      if (members.length < 2) continue;
      final name = plural(library.tryGet(key)?.name ?? members.first.label);
      out.add(FixtureGroup(
        id: 'model-$key',
        name: name,
        fixtureIds: [for (final e in members) e.id],
      ));
    }
    final movers = [
      for (final e in patch)
        if (moves(e)) e.id,
    ];
    final moverModels = {
      for (final e in patch)
        if (moves(e)) e.profileKey,
    };
    if (movers.length >= 2 && moverModels.length >= 2) {
      out.add(FixtureGroup(id: 'movers', name: 'Movers', fixtureIds: movers));
    }
    if (patch.length >= 2) {
      out.add(FixtureGroup(
        id: 'all',
        name: 'All',
        fixtureIds: [for (final e in patch) e.id],
      ));
    }
    return out;
  }
}
