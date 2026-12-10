import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../busk/busk_controller.dart';
import '../settings/app_settings.dart';
import 'special_effect_studio.dart';

/// Opens the AI special effect generator. With [editing], refines a saved
/// effect instead of starting a new one.
Future<void> showSpecialEffectStudio(
  BuildContext context, {
  required BuskController busk,
  required AppSettings settings,
  SpecialEffect? editing,
  SpecialEffectDesigner Function(String apiKey, String effort)? designer,
}) async {
  final studio = SpecialEffectStudio(
    busk: busk,
    settings: settings,
    editing: editing,
    designer: designer,
  );
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.85,
        child: SpecialEffectPanel(studio: studio),
      ),
    );
  } finally {
    studio.dispose();
  }
}

class SpecialEffectPanel extends StatefulWidget {
  const SpecialEffectPanel({super.key, required this.studio});
  final SpecialEffectStudio studio;

  @override
  State<SpecialEffectPanel> createState() => _SpecialEffectPanelState();
}

class _SpecialEffectPanelState extends State<SpecialEffectPanel> {
  final _describe = TextEditingController();
  final _refine = TextEditingController();
  late final _name = TextEditingController(
    text: widget.studio.draft?.name ?? '',
  );

  SpecialEffectStudio get studio => widget.studio;

  @override
  void dispose() {
    _describe.dispose();
    _refine.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: studio,
      builder: (context, _) {
        final theme = Theme.of(context);
        final d = studio.draft;
        final sel = studio.busk.selectedFixtures.length;
        return ListView(
          key: const Key('sfx-studio'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text('AI special effect', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Describe the effect: movement, colours, timing, anything. '
              'Claude builds it from the rig\'s effect engine, beat-locked. '
              'Test runs it on the $sel fixture${sel == 1 ? '' : 's'} '
              'selected on the busk screen; refine it in words until it is '
              'right, then save it with a name. Strobe stays capped.',
              style: theme.textTheme.bodySmall,
            ),
            if (!studio.hasKey)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Add your Claude API key on the Patch page to use this.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            if (d == null) ...[
              TextField(
                key: const Key('sfx-describe'),
                controller: _describe,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Describe the effect',
                  hintText:
                      'e.g. "movers draw a slow figure of a star on the '
                      'back wall while the colour steps pink, cyan, white '
                      'on every bar"',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('sfx-generate'),
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Create'),
                onPressed: studio.busy
                    ? null
                    : () => studio.generate(_describe.text),
              ),
            ] else ...[
              _draftCard(context, d),
              const SizedBox(height: 12),
              TextField(
                key: const Key('sfx-refine'),
                controller: _refine,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'What should change?',
                  hintText: 'e.g. "half the speed, and wider on pan"',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('sfx-refine-go'),
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('Refine'),
                    onPressed: studio.busy
                        ? null
                        : () async {
                            await studio.refine(_refine.text);
                            if (studio.error == null) _refine.clear();
                          },
                  ),
                  OutlinedButton.icon(
                    key: const Key('sfx-undo'),
                    icon: const Icon(Icons.undo),
                    label: const Text('Undo'),
                    onPressed: studio.history.isEmpty || studio.busy
                        ? null
                        : studio.undo,
                  ),
                ],
              ),
            ],
            if (studio.busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (studio.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  studio.error!,
                  key: const Key('sfx-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _draftCard(BuildContext context, SpecialEffect d) {
    final theme = Theme.of(context);
    if (_name.text.isEmpty) _name.text = d.name;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              d.summary.isEmpty ? d.name : d.summary,
              key: const Key('sfx-summary'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            for (final l in d.layers)
              Text('• ${_describeLayer(l)}', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                studio.testing
                    ? FilledButton.icon(
                        key: const Key('sfx-test'),
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop test'),
                        onPressed: studio.stopTest,
                      )
                    : FilledButton.icon(
                        key: const Key('sfx-test'),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Test on the rig'),
                        onPressed: studio.test,
                      ),
                SizedBox(
                  width: 220,
                  child: TextField(
                    key: const Key('sfx-name'),
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      isDense: true,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('sfx-save'),
                  icon: const Icon(Icons.save_outlined),
                  label: Text(d.id.isEmpty ? 'Save' : 'Save changes'),
                  onPressed: () {
                    final saved = studio.save(_name.text);
                    if (saved != null) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(content: Text('Saved "${saved.name}"')),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One line on what a layer does, for the operator.
String _describeLayer(EffectSpec l) {
  final speed = '${_beats(l.cycleBeats)} per cycle';
  final spread = l.spreadEven
      ? 'spread across the fixtures'
      : l.spreadDeg == 0
      ? 'all together'
      : '${l.spreadDeg.round()}° apart';
  return switch (l.attribute) {
    EffectAttribute.intensity =>
      'Intensity ${l.waveform.name} ${(l.low * 100).round()}–'
          '${(l.high * 100).round()}%, $speed, $spread',
    EffectAttribute.color =>
      'Colour ${l.blend == ColorBlend.step ? 'steps' : 'fades'} through '
          '${l.palette.isEmpty ? 'a rainbow' : '${l.palette.length} colours'}, '
          '$speed, $spread',
    EffectAttribute.position =>
      'Movement: ${l.shape == MotionShape.path ? 'custom path (${l.path.length} points)' : l.shape.name}, '
          '${l.panSizeDeg.round()}° × ${l.tiltSizeDeg.round()}°, $speed, $spread',
  };
}

String _beats(double b) => b == 4
    ? '1 bar'
    : b % 4 == 0
    ? '${(b / 4).round()} bars'
    : b == 1
    ? '1 beat'
    : '${b.toStringAsFixed(b % 1 == 0 ? 0 : 2)} beats';
