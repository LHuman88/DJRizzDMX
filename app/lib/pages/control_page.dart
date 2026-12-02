import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../controls/channel_controls.dart';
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

  @override
  void didUpdateWidget(FixtureControlPanel old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id) _unlocked = false;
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
        final columns = (box.maxWidth / 420).floor().clamp(1, 3);
        final width = (box.maxWidth - 32 - (columns - 1) * 12) / columns;
        return ListView(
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
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final c in cards) SizedBox(width: width, child: c),
              ],
            ),
          ],
        );
      },
    );
  }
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
        padding: const EdgeInsets.all(12),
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
            for (final c in children) ...[const Divider(height: 20), c],
          ],
        ),
      ),
    );
  }
}
