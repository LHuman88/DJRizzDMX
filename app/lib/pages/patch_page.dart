import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../controls/limits_editor.dart';
import '../rig_controller.dart';

/// Where each fixture sits: start address, universe and DMX mode (channel
/// count). Edits go live as soon as the whole patch is valid; while it isn't,
/// the problems are listed and the engine keeps the last good patch.
class PatchPage extends StatefulWidget {
  const PatchPage({super.key, required this.rig});

  final RigController rig;

  @override
  State<PatchPage> createState() => _PatchPageState();
}

class _PatchPageState extends State<PatchPage> {
  late final List<FixturePatchEntry> _draft = List.of(widget.rig.patch);
  final Map<String, TextEditingController> _address = {};
  final Map<String, TextEditingController> _labels = {};
  final Set<String> _badNumber = {};
  List<PatchIssue> _issues = const [];

  RigController get rig => widget.rig;

  @override
  void dispose() {
    // Leaving the page ends a limit sweep; the head goes back to its look.
    // (No notify: listeners may be mid-teardown, and only this page shows
    // the sweep.)
    rig.stopSweep(notify: false);
    for (final c in [..._address.values, ..._labels.values]) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _addressCtl(FixturePatchEntry e) => _address
      .putIfAbsent(e.id, () => TextEditingController(text: '${e.address}'));

  TextEditingController _labelCtl(FixturePatchEntry e) =>
      _labels.putIfAbsent(e.id, () => TextEditingController(text: e.label));

  void _update(FixturePatchEntry e, {bool syncAddress = false}) {
    final i = _draft.indexWhere((d) => d.id == e.id);
    setState(() {
      _draft[i] = e;
      if (syncAddress) {
        _addressCtl(e).text = '${e.address}';
        _badNumber.remove(e.id);
      }
    });
    _commit();
  }

  void _commit() {
    if (_badNumber.isNotEmpty) {
      setState(() => _issues = rig.validator.validate(_draft));
      return;
    }
    final issues = rig.applyPatch(_draft);
    setState(() => _issues = issues);
  }

  void _remove(FixturePatchEntry e) {
    setState(() {
      _draft.removeWhere((d) => d.id == e.id);
      _address.remove(e.id)?.dispose();
      _labels.remove(e.id)?.dispose();
      _badNumber.remove(e.id);
    });
    _commit();
  }

  Future<void> _add() async {
    final added = await showDialog<FixturePatchEntry>(
      context: context,
      builder: (_) => _AddFixtureDialog(rig: rig, draft: _draft),
    );
    if (added == null) return;
    setState(() => _draft.add(added));
    _commit();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final live = _issues.isEmpty && _badNumber.isEmpty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(child: Text('Patch', style: text.titleLarge)),
            FilledButton.icon(
              key: const Key('add-fixture'),
              icon: const Icon(Icons.add),
              label: const Text('Add fixture'),
              onPressed: _add,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          key: const Key('patch-status'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: live ? const Color(0x2234C759) : const Color(0x33FF3B30),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            live
                ? 'Patch is live. Set each fixture\'s address and mode to match '
                      'its menu.'
                : 'Not sent: fix the problems below. The fixtures keep the '
                      'last good patch until then.',
          ),
        ),
        const SizedBox(height: 12),
        for (final u in rig.universes) ...[
          Text('Universe $u', style: text.titleSmall),
          const SizedBox(height: 4),
          _UniverseBar(
            key: Key('universe-bar:$u'),
            rig: rig,
            entries: [
              for (final e in _draft)
                if (e.universe == u) e,
            ],
            issues: _issues,
          ),
          const SizedBox(height: 12),
        ],
        for (final e in _draft) _entryCard(context, e),
      ],
    );
  }

  Widget _entryCard(BuildContext context, FixturePatchEntry e) {
    final text = Theme.of(context).textTheme;
    final profile = rig.library.tryGet(e.profileKey);
    final mode = rig.validator.modeOf(e);
    final issues = [
      for (final i in _issues)
        if (i.fixtureId == e.id) i,
    ];
    final hasPanTilt =
        mode?.slots.any(
          (s) =>
              s != null &&
              (s.channel.role == ChannelRole.pan ||
                  s.channel.role == ChannelRole.tilt),
        ) ??
        false;
    final free = mode == null
        ? null
        : rig.validator.nextFreeAddress(
            _draft,
            e.universe,
            mode.channelCount,
            excludeId: e.id,
          );

    return Card(
      key: Key('patch:${e.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    profile?.displayName ?? e.profileKey,
                    style: text.titleMedium,
                  ),
                ),
                if (mode != null)
                  Text(
                    'Uses ${e.address}–${e.address + mode.channelCount - 1}',
                    style: text.bodyMedium,
                  ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _remove(e),
                ),
              ],
            ),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    key: Key('label:${e.id}'),
                    controller: _labelCtl(e),
                    decoration: const InputDecoration(labelText: 'Name'),
                    onChanged: (v) => _update(e.copyWith(label: v)),
                  ),
                ),
                if (profile != null)
                  SizedBox(
                    width: 240,
                    child: DropdownButtonFormField<String>(
                      key: Key('mode:${e.id}'),
                      initialValue: mode?.shortName,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'DMX mode (channels)',
                      ),
                      items: [
                        for (final m in profile.modes)
                          DropdownMenuItem(
                            value: m.shortName,
                            child: Text('${m.channelCount} ch · ${m.name}'),
                          ),
                      ],
                      onChanged: profile.modes.length < 2
                          ? null
                          : (v) => _update(e.copyWith(mode: v)),
                    ),
                  ),
                SizedBox(
                  width: 110,
                  child: DropdownButtonFormField<int>(
                    key: Key('universe:${e.id}'),
                    initialValue: e.universe,
                    decoration: const InputDecoration(labelText: 'Universe'),
                    items: [
                      for (final u in rig.universes)
                        DropdownMenuItem(value: u, child: Text('$u')),
                    ],
                    onChanged: (v) => _update(e.copyWith(universe: v)),
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: TextField(
                    key: Key('address:${e.id}'),
                    controller: _addressCtl(e),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Start address',
                      errorText: _badNumber.contains(e.id) ? '1–512' : null,
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v.trim());
                      if (n == null) {
                        setState(() => _badNumber.add(e.id));
                        _commit();
                        return;
                      }
                      _badNumber.remove(e.id);
                      _update(e.copyWith(address: n));
                    },
                  ),
                ),
                if (issues.isNotEmpty || _badNumber.contains(e.id))
                  TextButton(
                    key: Key('next-free:${e.id}'),
                    onPressed: free == null || free == e.address
                        ? null
                        : () => _update(
                            e.copyWith(address: free),
                            syncAddress: true,
                          ),
                    child: Text(
                      free == null ? 'Universe full' : 'Next free: $free',
                    ),
                  ),
                if (hasPanTilt) ...[
                  FilterChip(
                    label: const Text('Invert pan'),
                    selected: e.invertPan,
                    onSelected: (v) => _update(e.copyWith(invertPan: v)),
                  ),
                  FilterChip(
                    label: const Text('Invert tilt'),
                    selected: e.invertTilt,
                    onSelected: (v) => _update(e.copyWith(invertTilt: v)),
                  ),
                ],
              ],
            ),
            if (hasPanTilt) ...[
              const Divider(height: 24),
              PanTiltLimitsEditor(
                id: e.id,
                limits: e.limits,
                travel: rig.travelDeg(e),
                onChanged: (l) {
                  _update(e.copyWith(limits: l));
                  if (l.isNone && rig.sweep?.id == e.id) rig.stopSweep();
                },
                sweeping: rig.sweep?.id == e.id ? rig.sweep!.axis : null,
                onSweep: (axis) =>
                    axis == null ? rig.stopSweep() : rig.startSweep(e.id, axis),
              ),
            ],
            for (final i in issues)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  i.message,
                  style: text.bodySmall?.copyWith(color: Colors.redAccent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 512 channels in a strip, one block per fixture; overlaps show red.
class _UniverseBar extends StatelessWidget {
  const _UniverseBar({
    super.key,
    required this.rig,
    required this.entries,
    required this.issues,
  });

  final RigController rig;
  final List<FixturePatchEntry> entries;
  final List<PatchIssue> issues;

  @override
  Widget build(BuildContext context) {
    final bad = {for (final i in issues) i.fixtureId};
    return LayoutBuilder(
      builder: (context, box) {
        final scale = box.maxWidth / 512;
        return SizedBox(
          height: 28,
          child: Stack(
            children: [
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C24),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              for (final e in entries)
                if (rig.validator.channelCount(e) case final n?)
                  Positioned(
                    left: ((e.address - 1).clamp(0, 511)) * scale,
                    width: (n * scale).clamp(
                      2.0,
                      box.maxWidth - (e.address - 1).clamp(0, 511) * scale,
                    ),
                    top: 2,
                    bottom: 2,
                    child: Tooltip(
                      message: '${e.label}: ${e.address}–${e.address + n - 1}',
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: bad.contains(e.id)
                              ? Colors.redAccent.withValues(alpha: 0.7)
                              : Theme.of(context).colorScheme.primary
                                    .withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          e.label,
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _AddFixtureDialog extends StatefulWidget {
  const _AddFixtureDialog({required this.rig, required this.draft});

  final RigController rig;
  final List<FixturePatchEntry> draft;

  @override
  State<_AddFixtureDialog> createState() => _AddFixtureDialogState();
}

class _AddFixtureDialogState extends State<_AddFixtureDialog> {
  late FixtureProfile _profile = widget.rig.library.profiles.first;
  late FixtureMode _mode = _profile.modes.last;
  int _universe = 1;

  @override
  Widget build(BuildContext context) {
    final rig = widget.rig;
    final address = rig.validator.nextFreeAddress(
      widget.draft,
      _universe,
      _mode.channelCount,
    );
    return AlertDialog(
      title: const Text('Add fixture'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<FixtureProfile>(
              key: const Key('add:profile'),
              initialValue: _profile,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Fixture type'),
              items: [
                for (final p in rig.library.profiles)
                  DropdownMenuItem(value: p, child: Text(p.displayName)),
              ],
              onChanged: (p) => setState(() {
                _profile = p!;
                _mode = p.modes.last;
              }),
            ),
            DropdownButtonFormField<FixtureMode>(
              key: ValueKey('add:mode:${_profile.key}'),
              initialValue: _mode,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'DMX mode'),
              items: [
                for (final m in _profile.modes)
                  DropdownMenuItem(
                    value: m,
                    child: Text('${m.channelCount} ch · ${m.name}'),
                  ),
              ],
              onChanged: (m) => setState(() => _mode = m!),
            ),
            DropdownButtonFormField<int>(
              initialValue: _universe,
              decoration: const InputDecoration(labelText: 'Universe'),
              items: [
                for (final u in rig.universes)
                  DropdownMenuItem(value: u, child: Text('$u')),
              ],
              onChanged: (u) => setState(() => _universe = u!),
            ),
            const SizedBox(height: 12),
            Text(
              address == null
                  ? 'No room for ${_mode.channelCount} channels in universe '
                        '$_universe.'
                  : 'Will start at address $address '
                        '($address–${address + _mode.channelCount - 1}).',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('add:confirm'),
          onPressed: address == null
              ? null
              : () {
                  final ids = {for (final e in widget.draft) e.id};
                  final base = _profile.key.split('/').last;
                  var n = 1;
                  while (ids.contains('$base-$n')) {
                    n++;
                  }
                  final sameType = widget.draft
                      .where((e) => e.profileKey == _profile.key)
                      .length;
                  Navigator.pop(
                    context,
                    FixturePatchEntry(
                      id: '$base-$n',
                      label: sameType == 0
                          ? _profile.name
                          : '${_profile.name} ${sameType + 1}',
                      profileKey: _profile.key,
                      mode: _mode.shortName,
                      universe: _universe,
                      address: address,
                    ),
                  );
                },
          child: const Text('Add'),
        ),
      ],
    );
  }
}
