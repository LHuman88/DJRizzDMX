import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../controls/channel_controls.dart';
import '../rig_controller.dart';
import '../widgets/step_slider.dart';
import '../widgets/xy_pad.dart';

/// Fixture groups: build ordered groups of fixtures, control them together
/// (intensity, colour, position, fan, master) and run group effects
/// (chases, waves, circles) locked to the tempo.
class GroupsPage extends StatefulWidget {
  const GroupsPage({super.key, required this.rig});

  final RigController rig;

  @override
  State<GroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends State<GroupsPage> {
  String? _selected;

  RigController get rig => widget.rig;

  Future<String?> _askName(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('group:nameField'),
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('group:nameOk'),
            onPressed: () => Navigator.pop(context, c.text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _newGroup() async {
    final name = await _askName('New group');
    if (name == null || name.trim().isEmpty) return;
    final g = rig.addGroup(name.trim(), const []);
    setState(() => _selected = g.id);
  }

  @override
  Widget build(BuildContext context) {
    final groups = rig.groups;
    final current =
        rig.group(_selected ?? '') ?? (groups.isEmpty ? null : groups.first);
    final header = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          key: const Key('group:new'),
          onPressed: _newGroup,
          icon: const Icon(Icons.add),
          label: const Text('New group'),
        ),
        OutlinedButton.icon(
          key: const Key('group:suggest'),
          onPressed: () {
            final n = rig.addSuggestedGroups();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  n == 0
                      ? 'No new groups to suggest'
                      : 'Added $n suggested group${n == 1 ? '' : 's'}',
                ),
              ),
            );
          },
          icon: const Icon(Icons.auto_awesome),
          label: const Text('Suggest groups'),
        ),
        _TempoBar(rig: rig),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final list = _GroupList(
          rig: rig,
          selectedId: current?.id,
          onSelect: (id) => setState(() => _selected = id),
          horizontal: !wide,
        );
        final panel = current == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No groups yet. Tap Suggest groups to start from the '
                    'patch, or New group to build your own.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : _GroupPanel(
                key: ValueKey(current.id),
                rig: rig,
                group: current,
                onRename: () async {
                  final n = await _askName(
                    'Rename group',
                    initial: current.name,
                  );
                  if (n != null && n.trim().isNotEmpty) {
                    rig.updateGroup(current.id, name: n.trim());
                  }
                },
                onSaveSubGroup: (g) {
                  final added = rig.addGroup(g.name, g.fixtureIds);
                  setState(() => _selected = added.id);
                },
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.all(12), child: header),
            if (!wide) SizedBox(height: 56, child: list),
            Expanded(
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: 240, child: list),
                        const VerticalDivider(width: 1),
                        Expanded(child: panel),
                      ],
                    )
                  : panel,
            ),
          ],
        );
      },
    );
  }
}

class _GroupList extends StatelessWidget {
  const _GroupList({
    required this.rig,
    required this.selectedId,
    required this.onSelect,
    required this.horizontal,
  });

  final RigController rig;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final groups = rig.groups;
    if (horizontal) {
      return ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: Key('group:pick:${g.id}'),
                label: Text('${g.name} (${g.length})'),
                selected: g.id == selectedId,
                onSelected: (_) => onSelect(g.id),
              ),
            ),
        ],
      );
    }
    return ReorderableListView(
      buildDefaultDragHandles: false,
      onReorderItem: (from, to) => rig.moveGroup(groups[from].id, to),
      children: [
        for (var i = 0; i < groups.length; i++)
          ListTile(
            key: Key('group:pick:${groups[i].id}'),
            selected: groups[i].id == selectedId,
            title: Text(groups[i].name),
            subtitle: Text(
              '${groups[i].length} fixture${groups[i].length == 1 ? '' : 's'}'
              '${rig.effectsOn(groups[i].id).isEmpty ? '' : ' · FX'}',
            ),
            trailing: ReorderableDragStartListener(
              index: i,
              child: const Icon(Icons.drag_handle),
            ),
            onTap: () => onSelect(groups[i].id),
          ),
      ],
    );
  }
}

/// Tempo: BPM with step arrows, tap and resync.
class _TempoBar extends StatelessWidget {
  const _TempoBar({required this.rig});

  final RigController rig;

  @override
  Widget build(BuildContext context) {
    final beat = rig.snapshot?.beat ?? 0;
    final onBeat = (beat % 1) < 0.15;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.circle,
          size: 14,
          color: onBeat ? Theme.of(context).colorScheme.primary : Colors.grey,
        ),
        const SizedBox(width: 6),
        StepButton(
          key: const Key('tempo:-'),
          icon: Icons.chevron_left,
          onPressed: () => rig.setTempo(rig.bpm.roundToDouble() - 1),
        ),
        SizedBox(
          width: 76,
          child: Text(
            '${rig.bpm.toStringAsFixed(1)} BPM',
            key: const Key('tempo:bpm'),
            textAlign: TextAlign.center,
          ),
        ),
        StepButton(
          key: const Key('tempo:+'),
          icon: Icons.chevron_right,
          onPressed: () => rig.setTempo(rig.bpm.roundToDouble() + 1),
        ),
        const SizedBox(width: 6),
        FilledButton.tonal(
          key: const Key('tempo:tap'),
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: rig.tapTempo,
          child: const Text('Tap'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          key: const Key('tempo:sync'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () => rig.resyncBeat(bar: true),
          child: const Text('Sync bar'),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: const Key('fx:stopAll'),
          onPressed: rig.runningEffects.isEmpty ? null : rig.stopAllEffects,
          child: const Text('Stop all FX'),
        ),
      ],
    );
  }
}

class _GroupPanel extends StatefulWidget {
  const _GroupPanel({
    super.key,
    required this.rig,
    required this.group,
    required this.onRename,
    required this.onSaveSubGroup,
  });

  final RigController rig;
  final FixtureGroup group;
  final VoidCallback onRename;
  final ValueChanged<FixtureGroup> onSaveSubGroup;

  @override
  State<_GroupPanel> createState() => _GroupPanelState();
}

class _GroupPanelState extends State<_GroupPanel> {
  double _fanPan = 0;
  double _fanTilt = 0;
  bool _fanMirror = false;
  ({double pan, double tilt})? _fanCentre;

  RigController get rig => widget.rig;
  FixtureGroup get g => widget.group;

  Widget _section(String title, List<Widget> children, {Widget? trailing}) =>
      Card(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  bool _moves(FixturePatchEntry e) => rig
      .profileOf(e)
      .channels
      .values
      .any((c) => c.role == ChannelRole.pan || c.role == ChannelRole.tilt);

  void _fan() {
    _fanCentre ??= rig.groupPosition(g.id);
    rig.fanGroup(
      g.id,
      panDeg: _fanPan,
      tiltDeg: _fanTilt,
      mirror: _fanMirror,
      centre: _fanCentre,
    );
  }

  @override
  Widget build(BuildContext context) {
    final members = [for (final id in g.fixtureIds) ?rig.entry(id)];
    final others = [
      for (final e in rig.patch)
        if (!g.contains(e.id)) e,
    ];
    final movers = members.where(_moves).toList();
    final pos = rig.groupPosition(g.id);
    final limits = movers.length == 1 ? movers.first.limits : null;
    // The slider shows the members' average level.
    final intensity = members.isEmpty
        ? 0.0
        : members
                  .map((e) => rig.manual(e.id).intensity ?? 0)
                  .reduce((a, b) => a + b) /
              members.length;
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      children: [
        _section(
          '${g.name} · members in order',
          [
            if (members.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Add fixtures below. Order sets chase direction.'),
              ),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorderItem: (from, to) {
                final ids = [...g.fixtureIds];
                final id = ids.removeAt(from);
                ids.insert(to, id);
                rig.updateGroup(g.id, fixtureIds: ids);
              },
              children: [
                for (var i = 0; i < members.length; i++)
                  ListTile(
                    key: Key('member:${members[i].id}'),
                    dense: true,
                    leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
                    title: Text(members[i].label),
                    subtitle: Text(rig.profileOf(members[i]).name),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: Key('member:remove:${members[i].id}'),
                          tooltip: 'Remove from group',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => rig.updateGroup(
                            g.id,
                            fixtureIds: [...g.fixtureIds]
                              ..remove(members[i].id),
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (others.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in others)
                    ActionChip(
                      key: Key('member:add:${e.id}'),
                      avatar: const Icon(Icons.add, size: 18),
                      label: Text(e.label),
                      onPressed: () => rig.updateGroup(
                        g.id,
                        fixtureIds: [...g.fixtureIds, e.id],
                      ),
                    ),
                ],
              ),
            ],
            if (g.length >= 2) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Make a sub-group:'),
                  for (final sub in g.subGroups())
                    OutlinedButton(
                      key: Key('subgroup:${sub.id}'),
                      onPressed: () => widget.onSaveSubGroup(sub),
                      child: Text(sub.name.substring(g.name.length + 1)),
                    ),
                ],
              ),
            ],
          ],
          trailing: Wrap(
            children: [
              IconButton(
                key: const Key('group:rename'),
                tooltip: 'Rename',
                icon: const Icon(Icons.edit),
                onPressed: widget.onRename,
              ),
              IconButton(
                key: const Key('group:delete'),
                tooltip: 'Delete group',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => rig.deleteGroup(g.id),
              ),
            ],
          ),
        ),
        if (members.isNotEmpty)
          _section('Control together', [
            Text('Intensity ${(intensity * 100).round()}%'),
            StepSlider(
              id: 'group:intensity',
              value: intensity,
              step: 0.01,
              onChanged: (v) => rig.setGroupIntensity(g.id, v),
            ),
            Text(
              'Group master ${(rig.groupMaster(g.id) * 100).round()}% '
              '(scales intensity, effects included)',
            ),
            StepSlider(
              id: 'group:master',
              value: rig.groupMaster(g.id),
              step: 0.01,
              onChanged: (v) => rig.setGroupMaster(g.id, v),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (name, rgb) in ColorMixControl.swatches)
                  Tooltip(
                    message: name,
                    child: InkWell(
                      key: Key('group:swatch:$name'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => rig.setGroupColor(g.id, rgb),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: rgbColor(rgb),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (movers.isNotEmpty && pos != null) ...[
              const SizedBox(height: 12),
              Text(
                'Position: all ${movers.length} mover'
                '${movers.length == 1 ? '' : 's'} together',
              ),
              const SizedBox(height: 8),
              Center(
                child: SizedBox(
                  width: 260,
                  child: XyPad(
                    key: const Key('group:xy'),
                    x: pos.pan,
                    y: pos.tilt,
                    limits: limits ?? PanTiltLimits.none,
                    onChanged: (x, y) {
                      _fanCentre = (pan: x, tilt: y);
                      if (_fanPan == 0 && _fanTilt == 0) {
                        rig.setGroupPanTilt(g.id, x, y);
                      } else {
                        _fan();
                      }
                    },
                  ),
                ),
              ),
              if (movers.length >= 2) ...[
                const SizedBox(height: 8),
                Text('Fan pan ${_fanPan.round()}°'),
                StepSlider(
                  id: 'group:fanPan',
                  value: _fanPan,
                  min: -180,
                  max: 180,
                  step: 1,
                  onChanged: (v) {
                    setState(() => _fanPan = v);
                    _fan();
                  },
                ),
                Text('Fan tilt ${_fanTilt.round()}°'),
                StepSlider(
                  id: 'group:fanTilt',
                  value: _fanTilt,
                  min: -90,
                  max: 90,
                  step: 1,
                  onChanged: (v) {
                    setState(() => _fanTilt = v);
                    _fan();
                  },
                ),
                SwitchListTile(
                  key: const Key('group:fanMirror'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mirror fan (V shape)'),
                  value: _fanMirror,
                  onChanged: (v) {
                    setState(() => _fanMirror = v);
                    _fan();
                  },
                ),
              ],
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('group:reset'),
                onPressed: () {
                  setState(() {
                    _fanPan = 0;
                    _fanTilt = 0;
                    _fanCentre = null;
                  });
                  rig.resetGroup(g.id);
                },
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset group'),
              ),
            ),
          ]),
        if (members.isNotEmpty)
          _EffectsSection(rig: rig, group: g, hasMovers: movers.isNotEmpty),
      ],
    );
  }
}

class _EffectsSection extends StatefulWidget {
  const _EffectsSection({
    required this.rig,
    required this.group,
    required this.hasMovers,
  });

  final RigController rig;
  final FixtureGroup group;
  final bool hasMovers;

  @override
  State<_EffectsSection> createState() => _EffectsSectionState();
}

class _EffectsSectionState extends State<_EffectsSection> {
  EffectSpec _spec = EffectLibrary.dimmerChase.spec;
  bool _editing = false;

  RigController get rig => widget.rig;
  FixtureGroup get g => widget.group;

  Iterable<EffectPreset> get _presets => [
    ...EffectLibrary.builtins.where(
      (p) => widget.hasMovers || p.spec.attribute != EffectAttribute.position,
    ),
    ...rig.effectPresets.where((p) => p.groupId == null || p.groupId == g.id),
  ];

  @override
  Widget build(BuildContext context) {
    final running = rig.effectsOn(g.id);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Group effects',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in _presets)
                  FilledButton.tonal(
                    key: Key('fx:run:${p.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(96, 48),
                      backgroundColor:
                          running.any(
                            (r) => r.name == p.name && r.spec == p.spec,
                          )
                          ? scheme.primaryContainer
                          : null,
                    ),
                    onPressed: () =>
                        rig.startGroupEffect(g.id, p.spec, name: p.name),
                    onLongPress: () => setState(() {
                      _spec = p.spec;
                      _editing = true;
                    }),
                    child: Text(p.name),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Tap to run (replaces the effect on the same attribute). '
              'Long-press to edit a copy.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final r in running)
              Row(
                key: Key('fx:running:${r.runId}'),
                children: [
                  SizedBox(width: 140, child: Text(r.name)),
                  Expanded(
                    child: Slider(
                      key: Key('fx:level:${r.runId}'),
                      value: r.level,
                      onChanged: (v) => rig.setEffectLevel(r.runId, v),
                    ),
                  ),
                  IconButton(
                    key: Key('fx:edit:${r.runId}'),
                    tooltip: 'Edit',
                    icon: const Icon(Icons.tune),
                    onPressed: () => setState(() {
                      _spec = r.spec;
                      _editing = true;
                    }),
                  ),
                  IconButton(
                    key: Key('fx:stop:${r.runId}'),
                    tooltip: 'Stop',
                    icon: const Icon(Icons.stop_circle_outlined),
                    onPressed: () => rig.stopEffect(r.runId),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('fx:editor'),
                onPressed: () => setState(() => _editing = !_editing),
                icon: Icon(_editing ? Icons.expand_less : Icons.expand_more),
                label: const Text('Effect editor'),
              ),
            ),
            if (_editing)
              EffectEditor(
                spec: _spec,
                allowPosition: widget.hasMovers,
                onChanged: (s) => setState(() => _spec = s),
                onRun: () => rig.startGroupEffect(
                  g.id,
                  _spec,
                  name: 'Custom ${_spec.attribute.name}',
                ),
                onSave: () async {
                  final c = TextEditingController();
                  final name = await showDialog<String>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Save effect'),
                      content: TextField(
                        key: const Key('fx:saveName'),
                        controller: c,
                        autofocus: true,
                        decoration: const InputDecoration(labelText: 'Name'),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          key: const Key('fx:saveOk'),
                          onPressed: () => Navigator.pop(context, c.text),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  );
                  if (name != null && name.trim().isNotEmpty) {
                    rig.saveEffectPreset(name.trim(), g.id, _spec);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Edits every parameter of an [EffectSpec].
class EffectEditor extends StatelessWidget {
  const EffectEditor({
    super.key,
    required this.spec,
    required this.onChanged,
    this.onRun,
    this.onSave,
    this.allowPosition = true,
  });

  final EffectSpec spec;
  final ValueChanged<EffectSpec> onChanged;
  final VoidCallback? onRun;
  final VoidCallback? onSave;
  final bool allowPosition;

  static String _label(Enum e) => switch (e) {
    EffectAttribute.intensity => 'Intensity',
    EffectAttribute.color => 'Colour',
    EffectAttribute.position => 'Position',
    Waveform.sine => 'Sine',
    Waveform.triangle => 'Triangle',
    Waveform.rampUp => 'Ramp up',
    Waveform.rampDown => 'Ramp down',
    Waveform.square => 'Square (chase)',
    Waveform.random => 'Random',
    MotionShape.circle => 'Circle',
    MotionShape.figure8 => 'Figure-8',
    MotionShape.panSweep => 'Pan sweep',
    MotionShape.tiltSweep => 'Tilt sweep',
    MotionShape.path => 'Custom path',
    EffectOrder.forward => 'Group order',
    EffectOrder.reverse => 'Reverse',
    EffectOrder.centerOut => 'Centre out',
    EffectOrder.outsideIn => 'Outside in',
    EffectOrder.random => 'Random',
    ColorBlend.step => 'Step',
    ColorBlend.fade => 'Fade',
    _ => e.name,
  };

  Widget _pick<T extends Enum>(
    String key,
    String label,
    List<T> values,
    T value,
    ValueChanged<T> onPick,
  ) => SizedBox(
    width: 200,
    child: DropdownButtonFormField<T>(
      key: Key('fx:$key'),
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final v in values)
          DropdownMenuItem(value: v, child: Text(_label(v))),
      ],
      onChanged: (v) {
        if (v != null) onPick(v);
      },
    ),
  );

  Widget _slider(
    String key,
    String label,
    double value,
    double min,
    double max,
    double step,
    ValueChanged<double> onSet,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      StepSlider(
        id: 'fx:$key',
        value: value,
        min: min,
        max: max,
        step: step,
        onChanged: onSet,
      ),
    ],
  );

  static const _beats = [0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0];

  @override
  Widget build(BuildContext context) {
    final s = spec;
    final attrs = [
      EffectAttribute.intensity,
      EffectAttribute.color,
      if (allowPosition) EffectAttribute.position,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _pick(
              'attribute',
              'Drives',
              attrs,
              attrs.contains(s.attribute) ? s.attribute : attrs.first,
              (v) => onChanged(s.copyWith(attribute: v)),
            ),
            if (s.attribute == EffectAttribute.position)
              _pick(
                'shape',
                'Shape',
                MotionShape.values,
                s.shape,
                (v) => onChanged(s.copyWith(shape: v)),
              ),
            if (s.attribute != EffectAttribute.color)
              _pick(
                'waveform',
                'Waveform',
                Waveform.values,
                s.waveform,
                (v) => onChanged(s.copyWith(waveform: v)),
              ),
            if (s.attribute == EffectAttribute.color)
              _pick(
                'blend',
                'Colour change',
                ColorBlend.values,
                s.blend,
                (v) => onChanged(s.copyWith(blend: v)),
              ),
            _pick(
              'order',
              'Order',
              EffectOrder.values,
              s.order,
              (v) => onChanged(s.copyWith(order: v)),
            ),
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<double>(
                key: const Key('fx:beats'),
                initialValue: _beats.contains(s.cycleBeats)
                    ? s.cycleBeats
                    : null,
                decoration: const InputDecoration(labelText: 'Cycle (beats)'),
                items: [
                  for (final b in _beats)
                    DropdownMenuItem(
                      value: b,
                      child: Text(
                        b < 1
                            ? '1/${(1 / b).round()} beat'
                            : '${b.round()} beat${b == 1 ? '' : 's'}'
                                  '${b >= 4 ? ' (${(b / 4).round()} bar${b == 4 ? '' : 's'})' : ''}',
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) onChanged(s.copyWith(cycleBeats: v));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const Key('fx:spreadEven'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Spread one cycle evenly across the group'),
          value: s.spreadEven,
          onChanged: (v) => onChanged(s.copyWith(spreadEven: v)),
        ),
        if (!s.spreadEven)
          _slider(
            'spread',
            'Spread ${s.spreadDeg.round()}° per fixture '
                '(0 = together, 180 = alternate)',
            s.spreadDeg,
            0,
            360,
            1,
            (v) => onChanged(s.copyWith(spreadDeg: v.roundToDouble())),
          ),
        _slider(
          'offset',
          'Offset ${s.offsetDeg.round()}°',
          s.offsetDeg,
          0,
          360,
          1,
          (v) => onChanged(s.copyWith(offsetDeg: v.roundToDouble())),
        ),
        _slider(
          'wings',
          'Wings ${s.wings} ${s.wings == 1 ? '(off)' : '(mirrored)'}',
          s.wings.toDouble(),
          1,
          4,
          1,
          (v) => onChanged(s.copyWith(wings: v.round())),
        ),
        _slider(
          'blocks',
          'Blocks of ${s.blocks}',
          s.blocks.toDouble(),
          1,
          8,
          1,
          (v) => onChanged(s.copyWith(blocks: v.round())),
        ),
        if (s.attribute == EffectAttribute.intensity) ...[
          _slider(
            'low',
            'Low ${(s.low * 100).round()}%',
            s.low,
            0,
            1,
            0.01,
            (v) => onChanged(s.copyWith(low: v)),
          ),
          _slider(
            'high',
            'High ${(s.high * 100).round()}%',
            s.high,
            0,
            1,
            0.01,
            (v) => onChanged(s.copyWith(high: v)),
          ),
          if (s.waveform == Waveform.square)
            _slider(
              'width',
              s.width == null
                  ? 'On time: one step (auto)'
                  : 'On time ${(s.width! * 100).round()}% of the cycle',
              s.width ?? 0,
              0,
              1,
              0.01,
              (v) => onChanged(s.copyWith(width: () => v <= 0 ? null : v)),
            ),
        ],
        if (s.attribute == EffectAttribute.position) ...[
          _slider(
            'panSize',
            'Pan size ${s.panSizeDeg.round()}°',
            s.panSizeDeg,
            0,
            270,
            1,
            (v) => onChanged(s.copyWith(panSizeDeg: v.roundToDouble())),
          ),
          _slider(
            'tiltSize',
            'Tilt size ${s.tiltSizeDeg.round()}°',
            s.tiltSizeDeg,
            0,
            135,
            1,
            (v) => onChanged(s.copyWith(tiltSizeDeg: v.roundToDouble())),
          ),
        ],
        if (s.attribute == EffectAttribute.color) ...[
          const Text('Palette (empty = rainbow). Tap a swatch to add it.'),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < s.palette.length; i++)
                InputChip(
                  key: Key('fx:palette:$i'),
                  avatar: CircleAvatar(backgroundColor: rgbColor(s.palette[i])),
                  label: Text('${i + 1}'),
                  onDeleted: () => onChanged(
                    s.copyWith(palette: [...s.palette]..removeAt(i)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (name, rgb) in ColorMixControl.swatches)
                Tooltip(
                  message: name,
                  child: InkWell(
                    key: Key('fx:addColor:$name'),
                    onTap: () =>
                        onChanged(s.copyWith(palette: [...s.palette, rgb])),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: rgbColor(rgb),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            if (onRun != null)
              FilledButton.icon(
                key: const Key('fx:runCustom'),
                onPressed: onRun,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Run on group'),
              ),
            if (onSave != null)
              OutlinedButton.icon(
                key: const Key('fx:save'),
                onPressed: onSave,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save to event'),
              ),
          ],
        ),
      ],
    );
  }
}
