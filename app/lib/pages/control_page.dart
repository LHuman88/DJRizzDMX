import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../controls/channel_controls.dart';
import '../controls/limits_editor.dart';
import '../focus/focus_calibration_sheet.dart';
import '../rig_controller.dart';

/// Manual control: pick a patched fixture and set every parameter it has.
///
/// The page is built from the fixture's profile and mode
/// ([FixtureControlLayout]), so a new fixture type gets a control page as
/// soon as its profile is added.
class ControlPage extends StatelessWidget {
  const ControlPage({
    super.key,
    required this.rig,
    required this.selectedId,
    required this.onSelect,
  });

  final RigController rig;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final patch = rig.patch;
    if (patch.isEmpty) {
      return const Center(
        child: Text('Nothing patched. Add a fixture on the Patch page.'),
      );
    }
    final entry = rig.entry(selectedId ?? '') ?? patch.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in patch)
                ChoiceChip(
                  key: Key('pick:${e.id}'),
                  label: Text(e.label),
                  selected: e.id == entry.id,
                  onSelected: (_) => onSelect(e.id),
                ),
            ],
          ),
        ),
        Expanded(
          child: FixtureControlPanel(rig: rig, entry: entry),
        ),
      ],
    );
  }
}

/// Every control for one fixture, grouped into sections.
class FixtureControlPanel extends StatefulWidget {
  const FixtureControlPanel({
    super.key,
    required this.rig,
    required this.entry,
  });

  final RigController rig;
  final FixturePatchEntry entry;

  @override
  State<FixtureControlPanel> createState() => _FixtureControlPanelState();
}

class _FixtureControlPanelState extends State<FixtureControlPanel> {
  bool _unlocked = false;

  bool _limitsOpen = false;

  @override
  void didUpdateWidget(FixtureControlPanel old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id) {
      _unlocked = false;
      if (widget.rig.sweep?.id == old.entry.id) widget.rig.stopSweep();
    }
  }

  @override
  void dispose() {
    // A limit sweep only runs while its editor is on screen.
    widget.rig.stopSweep(notify: false);
    super.dispose();
  }

  bool get _moves => widget.rig
      .modeOf(widget.entry)
      .slots
      .any(
        (s) =>
            s != null &&
            (s.channel.role == ChannelRole.pan ||
                s.channel.role == ChannelRole.tilt),
      );

  Widget _limitsCard(BuildContext context) {
    final rig = widget.rig;
    final e = widget.entry;
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: Key('limits-open:${e.id}'),
              onTap: () => setState(() => _limitsOpen = !_limitsOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.fence, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Pan and tilt limits: '
                        '${e.limits.isNone
                            ? 'off'
                            : e.limits.hasCurve
                            ? 'on, tilt by pan'
                            : 'on'}',
                        style: text.titleSmall,
                      ),
                    ),
                    Icon(_limitsOpen ? Icons.expand_less : Icons.expand_more),
                  ],
                ),
              ),
            ),
            if (_limitsOpen)
              PanTiltLimitsEditor(
                id: e.id,
                limits: e.limits,
                travel: rig.travelDeg(e),
                headPan: rig.headPosition(e.id).pan,
                copySources: rig.limitSources(e.id),
                onChanged: (l) => rig.setLimits(e.id, l),
                sweeping: rig.sweep?.id == e.id ? rig.sweep!.axis : null,
                onSweep: (axis) =>
                    axis == null ? rig.stopSweep() : rig.startSweep(e.id, axis),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rig = widget.rig;
    final entry = widget.entry;
    final profile = rig.profileOf(entry);
    final mode = rig.modeOf(entry);
    final layout = rig.layoutOf(entry);
    final text = Theme.of(context).textTheme;

    final header = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(entry.label, style: text.titleLarge),
              Text(
                '${profile.displayName} · ${mode.name} (${mode.channelCount} ch) · '
                'universe ${entry.universe} · address ${entry.address}–'
                '${entry.address + mode.channelCount - 1}',
                style: text.bodySmall,
              ),
            ],
          ),
        ),
        if (rig.hasFocusChannel(entry.id)) ...[
          OutlinedButton.icon(
            key: const Key('focus-calibration'),
            icon: Icon(
              rig.autoFocusActive(entry.id)
                  ? Icons.center_focus_strong
                  : Icons.center_focus_weak,
            ),
            label: Text(
              rig.autoFocusActive(entry.id) ? 'Auto focus on' : 'Focus setup',
            ),
            onPressed: () => showFocusCalibration(context, rig, entry.id),
          ),
          const SizedBox(width: 8),
        ],
        OutlinedButton.icon(
          key: const Key('reset-fixture'),
          icon: const Icon(Icons.restart_alt),
          label: const Text('Reset fixture'),
          onPressed: () => rig.resetFixture(entry.id),
        ),
      ],
    );

    final cards = <Widget>[
      for (final group in layout.groups)
        _SectionCard(
          key: Key('section:${group.section.name}'),
          title: group.section.title,
          protected: group.section == ControlSection.special,
          unlocked: _unlocked,
          onUnlock: (v) => setState(() => _unlocked = v),
          children: [
            for (final c in group.controls)
              buildChannelControl(
                rig: rig,
                entry: entry,
                layout: layout,
                control: c,
                enabled: !c.isProtected || _unlocked,
              ),
          ],
        ),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final columns = ((box.maxWidth - 32 + gap) / (340 + gap)).floor().clamp(
          1,
          4,
        );
        final width = (box.maxWidth - 32 - (columns - 1) * gap) / columns;
        // Masonry: each card goes in the column that is currently shortest,
        // so a tall card (pan/tilt) doesn't leave a hole beside short ones.
        final stacks = List.generate(columns, (_) => <Widget>[]);
        final heights = List.filled(columns, 0.0);
        for (final (i, group) in layout.groups.indexed) {
          var col = 0;
          for (var c = 1; c < columns; c++) {
            if (heights[c] < heights[col] - 1) col = c;
          }
          if (stacks[col].isNotEmpty) {
            stacks[col].add(const SizedBox(height: gap));
          }
          stacks[col].add(cards[i]);
          heights[col] += _estimateHeight(group, width) + gap;
        }
        final theme = Theme.of(context);
        return Theme(
          // Denser controls so more of the fixture fits on one screen.
          // Touch targets stay at least 36 px for the iPad.
          data: theme.copyWith(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            sliderTheme: theme.sliderTheme.copyWith(
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            ),
            chipTheme: theme.chipTheme.copyWith(
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
          ),
          child: ListView(
            key: Key('panel:${entry.id}'),
            padding: const EdgeInsets.all(16),
            children: [
              header,
              if (profile.notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    profile.notes.join(' '),
                    style: text.bodySmall?.copyWith(color: Colors.white38),
                  ),
                ),
              const SizedBox(height: 10),
              if (_moves) ...[_limitsCard(context), const SizedBox(height: 10)],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, stack) in stacks.indexed) ...[
                    if (i > 0) const SizedBox(width: gap),
                    SizedBox(
                      width: width,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: stack,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Rough rendered height of a section card, for balancing columns. Only
/// the relative sizes matter.
double _estimateHeight(ControlGroup group, double width) {
  // Chips per row, roughly 110 px each.
  final perRow = ((width - 24) / 110).floor().clamp(1, 8);
  var h = 44.0; // card title and padding
  for (final c in group.controls) {
    h += 34; // control header + divider
    switch (c.kind) {
      case ControlKind.fader:
        h += 36;
      case ControlKind.xyPad:
        h += 200 + 2 * 36 + 8;
      case ControlKind.colorMix:
        h += 44 + c.channels.length * 34;
      case ControlKind.wheel:
        final slots = c.options.where((o) => o.isSlot).length;
        h += (slots / perRow).ceil() * 38 + 44;
      case ControlKind.ranges:
        h += c.options.length <= 8
            ? (c.options.length / perRow).ceil() * 38
            : 44;
        if (c.options.any((o) => o.isProportional)) h += 36;
    }
  }
  return h;
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    super.key,
    required this.title,
    required this.children,
    this.protected = false,
    this.unlocked = false,
    this.onUnlock,
  });

  final String title;
  final List<Widget> children;
  final bool protected;
  final bool unlocked;
  final ValueChanged<bool>? onUnlock;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: text.titleMedium)),
                if (protected) ...[
                  const Text('Unlock'),
                  Switch(
                    key: const Key('unlock-special'),
                    value: unlocked,
                    onChanged: onUnlock,
                  ),
                ],
              ],
            ),
            if (protected && !unlocked)
              Text(
                'Resets, lamp and dimmer-mode settings. Unlock to change them.',
                style: text.bodySmall?.copyWith(color: Colors.orangeAccent),
              ),
            for (final c in children) ...[const Divider(height: 14), c],
          ],
        ),
      ),
    );
  }
}
