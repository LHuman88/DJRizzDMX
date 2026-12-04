import 'package:dmx_engine/dmx_engine.dart';

import '../rig_controller.dart';

/// A set of fixtures the busk screen selects and masters together. Order
/// matters: chases and phase spread run in this order.
class BuskGroup {
  const BuskGroup({
    required this.id,
    required this.name,
    required this.fixtureIds,
    this.saved = false,
  });

  final String id;
  final String name;
  final List<String> fixtureIds;

  /// One of the event's own fixture groups (from the Groups page), rather
  /// than one built from the patch.
  final bool saved;
}

/// The groups the busk screen shows: All, then the event's saved fixture
/// groups. With no saved groups, [autoGroups] stand in.
List<BuskGroup> buskGroups(RigController rig) {
  final saved = rig.groups;
  if (saved.isEmpty) return autoGroups(rig);
  return [
    BuskGroup(
      id: 'all',
      name: 'All',
      fixtureIds: [for (final e in rig.patch) e.id],
    ),
    for (final g in saved)
      if (g.fixtureIds.isNotEmpty)
        BuskGroup(
          id: g.id,
          name: g.name,
          fixtureIds: g.fixtureIds,
          saved: true,
        ),
  ];
}

/// Groups built from the patch: All, Movers, Pars, and one per fixture
/// model when there's more than one model of that kind.
///
/// Used until the event has saved groups of its own.
List<BuskGroup> autoGroups(RigController rig) {
  final patch = rig.patch;
  if (patch.isEmpty) return const [];
  bool hasRole(FixturePatchEntry e, ChannelRole role) =>
      rig.modeOf(e).slots.any((s) => s != null && s.channel.role == role);

  final movers = [
    for (final e in patch)
      if (hasRole(e, ChannelRole.pan)) e.id,
  ];
  final pars = [
    for (final e in patch)
      if (!hasRole(e, ChannelRole.pan)) e.id,
  ];
  final byModel = <String, List<FixturePatchEntry>>{};
  for (final e in patch) {
    byModel.putIfAbsent(e.profileKey, () => []).add(e);
  }

  return [
    BuskGroup(
      id: 'all',
      name: 'All',
      fixtureIds: [for (final e in patch) e.id],
    ),
    if (movers.isNotEmpty && pars.isNotEmpty) ...[
      BuskGroup(id: 'movers', name: 'Movers', fixtureIds: movers),
      BuskGroup(id: 'pars', name: 'Pars', fixtureIds: pars),
    ],
    // One per model, unless that would just repeat Movers or Pars.
    if (byModel.length > 1)
      for (final MapEntry(key: key, value: list) in byModel.entries)
        if (!_same(list, movers) && !_same(list, pars))
          BuskGroup(
            id: 'model:$key',
            name: _modelName(rig, list.first),
            fixtureIds: [for (final e in list) e.id],
          ),
  ];
}

bool _same(List<FixturePatchEntry> list, List<String> ids) =>
    list.length == ids.length && list.every((e) => ids.contains(e.id));

String _modelName(RigController rig, FixturePatchEntry e) {
  final name = rig.profileOf(e).name;
  // Short names fit the fader strips: "Hydro Beam X12", "Freedom Par Hex-4".
  return name;
}
