import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../units.dart';
import '../widgets/step_slider.dart';

/// Opens focus calibration for fixture [fixtureId]. With [target] (a point
/// in the venue, e.g. tapped in the 3D view) the head is aimed there first,
/// so a sharp focus can be saved for that throw straight away.
///
/// While the sheet is open, auto focus leaves this fixture alone and the
/// focus slider drives it by hand. Closing hands focus back to auto focus.
Future<void> showFocusCalibration(
  BuildContext context,
  RigController rig,
  String fixtureId, {
  Vec3? target,
  String? targetLabel,
}) async {
  if (!rig.hasFocusChannel(fixtureId)) return;
  rig.beginHandFocus(fixtureId);
  if (target != null) rig.aimAt(fixtureId, target);
  // Start from the model's best guess for where the beam is now.
  final hit = rig.beamHit(fixtureId);
  final guess = hit == null
      ? null
      : rig
            .focusModel(fixtureId)
            .predict(hit.distance, rig.manualOptics(fixtureId));
  if (guess != null) rig.setFocus(fixtureId, guess);
  if ((rig.manual(fixtureId).intensity ?? 0) <= 0) {
    rig.setIntensity(fixtureId, 1);
  }
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: FocusCalibrationPanel(
          rig: rig,
          fixtureId: fixtureId,
          targetLabel: targetLabel,
        ),
      ),
    );
  } finally {
    rig.endHandFocus(fixtureId);
  }
}

/// Guided focus calibration for one fixture: the steps still to do, a fine
/// focus control, "Sharp: save" and the points measured so far.
class FocusCalibrationPanel extends StatefulWidget {
  const FocusCalibrationPanel({
    super.key,
    required this.rig,
    required this.fixtureId,
    this.targetLabel,
  });

  final RigController rig;
  final String fixtureId;
  final String? targetLabel;

  @override
  State<FocusCalibrationPanel> createState() => _FocusCalibrationPanelState();
}

class _FocusCalibrationPanelState extends State<FocusCalibrationPanel> {
  String? _stepId;
  final _distance = TextEditingController();

  RigController get rig => widget.rig;
  String get id => widget.fixtureId;

  @override
  void dispose() {
    _distance.dispose();
    super.dispose();
  }

  void _say(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  void _setUp(FocusCalibrationStep step) {
    setState(() => _stepId = step.id);
    final reached = rig.prepareFocusStep(id, step);
    final hit = rig.beamHit(id);
    final guess = hit == null
        ? null
        : rig.focusModel(id).predict(hit.distance, step.optics);
    if (guess != null) rig.setFocus(id, guess);
    if (!reached) {
      _say(
        'Cannot reach ${step.target?.label ?? 'the target'}; '
        'jog the head to a surface at that distance',
      );
    }
  }

  void _save(FocusCalibrationPlan? plan) {
    double? measured;
    if (rig.placement(id) == null) {
      final ft = double.tryParse(_distance.text.trim());
      if (ft == null || ft <= 0) {
        _say('Type the measured throw distance first');
        return;
      }
      measured = fromFeet(ft);
    }
    final p = rig.saveFocusPoint(id, distance: measured);
    if (p == null) {
      _say('The beam is not landing on a surface of the venue');
      return;
    }
    _say(
      'Saved: sharp at ${toFeet(p.distance).toStringAsFixed(1)} '
      '$lengthUnit (${p.label})',
    );
    // Move on to the next step.
    if (plan != null) {
      final next = plan.remaining(rig.focusModel(id)).firstOrNull;
      setState(() => _stepId = next?.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: rig,
      builder: (context, _) {
        final e = rig.entry(id);
        final optics = rig.focusOptics(id);
        if (e == null || optics == null) {
          return const Center(child: Text('This fixture has no focus'));
        }
        final theme = Theme.of(context);
        final plan = rig.focusPlan(id);
        final model = rig.focusModel(id);
        final placed = rig.placement(id) != null;
        final remaining = plan?.remaining(model) ?? const [];
        final current =
            plan?.steps.where((s) => s.id == _stepId).firstOrNull ??
            remaining.firstOrNull;
        return SingleChildScrollView(
          key: Key('focus-cal:$id'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${e.label}: focus calibration',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Focus is learnt against throw distance, so this fixture '
                'stays sharp in every venue once it is done. Start with the '
                'open beam (no gobo or prism) near and far, at narrow and '
                'wide zoom, then add the gobo, prism and frost corrections. '
                'Turn focus until the beam edge (or gobo) is crisp, then '
                'save. The back wall is never used.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _status(context, model, placed),
              const SizedBox(height: 12),
              _focusControls(context, optics, model, placed),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: Key('focus-save:$id'),
                icon: const Icon(Icons.center_focus_strong),
                label: Text(
                  current == null
                      ? 'Sharp: save point'
                      : 'Sharp: save for "${current.title}"',
                ),
                onPressed: () => _save(plan),
              ),
              const SizedBox(height: 16),
              if (plan != null) ..._steps(context, plan, model, current),
              const SizedBox(height: 16),
              ..._points(context, model, optics),
              if (model.isEmpty) ..._copyFrom(context),
            ],
          ),
        );
      },
    );
  }

  Widget _status(BuildContext context, FocusModel model, bool placed) {
    final theme = Theme.of(context);
    final cal = rig.calibrationOf(id);
    final hit = rig.beamHit(id);
    final range = model.throwRange;
    final err = (model.rmsError * 255).round();
    final lines = <String>[
      if (!placed)
        'Not placed in the venue: measure each throw with a tape and type it '
            'below. Place the fixture on the Venue page to aim automatically.'
      else if (hit == null)
        'The beam is not landing on the venue.'
      else
        'Beam lands on ${hit.name}, '
            '${toFeet(hit.distance).toStringAsFixed(1)} $lengthUnit away'
            '${widget.targetLabel == null ? '' : ' (${widget.targetLabel})'}.',
      if (model.isEmpty)
        'Not calibrated yet.'
      else
        '${model.points.length} point${model.points.length == 1 ? '' : 's'}'
            '${range == null ? '' : ', ${toFeet(range.min).toStringAsFixed(0)}–'
                      '${toFeet(range.max).toStringAsFixed(0)} $lengthUnit'}'
            '${model.coverage.isEmpty ? '' : '; follows ${model.coverage.map((c) => _elementName(c)).join(', ')}'}'
            '${model.points.length > 2 ? (err < 1 ? '; fits every point' : '; fit error about $err DMX') : ''}.',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines) Text(l, key: Key('focus-status:$id:$l')),
          if (cal != null && !model.isEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Text('Auto focus during shows'),
                Switch(
                  key: Key('focus-auto:$id'),
                  value: cal.autoFocus,
                  onChanged: (v) => rig.setAutoFocusEnabled(id, v),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Trim ${(cal.trim * 255).round()}',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.end,
                  ),
                ),
                SizedBox(
                  width: 180,
                  child: StepSlider(
                    id: 'focus-trim:$id',
                    value: cal.trim,
                    min: -0.25,
                    max: 0.25,
                    step: 1 / 255,
                    onChanged: (v) => rig.setFocusTrim(id, v),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _focusControls(
    BuildContext context,
    FocusOptics optics,
    FocusModel model,
    bool placed,
  ) {
    final theme = Theme.of(context);
    final focus = rig.manualFocus(id);
    final hit = rig.beamHit(id);
    final now = rig.manualOptics(id);
    final suggestion = hit == null ? null : model.predict(hit.distance, now);
    final unmeasured = model.unmeasured(now);
    String dmx(double v) {
      if (!optics.focusHasFine) return '${(v * 255).round()}';
      final v16 = (v * 65535).round();
      return '${v16 >> 8}/${v16 & 0xff}';
    }

    final zoomKey = optics.zoomChannel;
    final zoom = now.zoom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 110,
              child: Text(
                'Focus ${dmx(focus)}',
                key: Key('focus-value:$id'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            Expanded(
              child: StepSlider(
                id: 'focus:$id',
                value: focus,
                // One press is one DMX step (a quarter step with fine).
                step: optics.focusHasFine ? 1 / 1024 : 1 / 255,
                onChanged: (v) => rig.setFocus(id, v),
              ),
            ),
          ],
        ),
        if (zoomKey != null)
          Row(
            children: [
              SizedBox(
                width: 110,
                child: Text('Zoom ${(zoom * 100).round()}%'),
              ),
              Expanded(
                child: StepSlider(
                  id: 'focus-zoom:$id',
                  value: zoom,
                  step: 1 / 255,
                  onChanged: (v) {
                    final b = optics.setup(v, now.elements.keys);
                    rig.setRaw(
                      id,
                      zoomKey,
                      b.channels[zoomKey]!,
                      fine: b.fine[zoomKey],
                    );
                  },
                ),
              ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              now.elements.isEmpty
                  ? 'In the beam: nothing (open)'
                  : 'In the beam: ${now.elements.keys.map(_elementName).join(', ')}',
              style: theme.textTheme.bodySmall,
            ),
            if (suggestion != null)
              TextButton(
                key: Key('focus-suggest:$id'),
                onPressed: () => rig.setFocus(id, suggestion),
                child: Text('Model says ${dmx(suggestion)}'),
              ),
            if (unmeasured.isNotEmpty && !model.isEmpty)
              Text(
                'Not measured yet: ${unmeasured.map(_elementName).join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.amber),
              ),
          ],
        ),
        if (!placed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              key: Key('focus-distance:$id'),
              controller: _distance,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Measured throw ($lengthUnit)',
                helperText: 'From the head to where the beam lands',
                isDense: true,
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _steps(
    BuildContext context,
    FocusCalibrationPlan plan,
    FocusModel model,
    FocusCalibrationStep? current,
  ) {
    final theme = Theme.of(context);
    final done = (plan.progress(model) * 100).round();
    return [
      Text('Steps ($done% done)', style: theme.textTheme.titleMedium),
      if (rig.placement(id) != null && !plan.hasThrowRange)
        Text(
          'This room gives little difference between near and far throws. '
          'Calibrate distance in a bigger room, or jog the head to the '
          'farthest surface by hand.',
          style: theme.textTheme.bodySmall?.copyWith(color: Colors.amber),
        ),
      for (final s in plan.steps)
        Card(
          key: Key('focus-step:$id:${s.id}'),
          color: s.id == current?.id
              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
              : null,
          child: ListTile(
            leading: Icon(
              s.isDone(model)
                  ? Icons.check_circle
                  : s.optional
                  ? Icons.radio_button_unchecked
                  : Icons.circle_outlined,
              color: s.isDone(model) ? Colors.green : null,
            ),
            title: Text(s.optional ? '${s.title} (optional)' : s.title),
            subtitle: Text(
              [s.why, if (s.target case final t?) 'Aim: ${t.label}'].join('\n'),
            ),
            isThreeLine: s.target != null,
            trailing: OutlinedButton(
              key: Key('focus-step-go:$id:${s.id}'),
              onPressed: () => _setUp(s),
              child: const Text('Set up'),
            ),
            onTap: () => setState(() => _stepId = s.id),
          ),
        ),
    ];
  }

  List<Widget> _points(
    BuildContext context,
    FocusModel model,
    FocusOptics optics,
  ) {
    if (model.isEmpty) return const [];
    final theme = Theme.of(context);
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              'Saved points (kept with this fixture)',
              style: theme.textTheme.titleMedium,
            ),
          ),
          TextButton(
            key: Key('focus-clear:$id'),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Forget this calibration?'),
                  content: const Text(
                    'All focus points for this fixture are deleted.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Forget'),
                    ),
                  ],
                ),
              );
              if (ok == true) rig.clearFocusModel(id);
            },
            child: const Text('Forget all'),
          ),
        ],
      ),
      for (final (i, p) in model.points.indexed)
        ListTile(
          key: Key('focus-point:$id:$i'),
          dense: true,
          title: Text(
            '${toFeet(p.distance).toStringAsFixed(1)} $lengthUnit · '
            'focus ${(p.focus * 255).round()}'
            '${optics.zoomChannel == null ? '' : ' · zoom ${(p.optics.zoom * 100).round()}%'}',
          ),
          subtitle: Text(
            [
              if (p.label.isNotEmpty) p.label,
              p.optics.elements.isEmpty
                  ? 'open'
                  : p.optics.elements.keys.map(_elementName).join(', '),
            ].join(' · '),
          ),
          trailing: IconButton(
            tooltip: 'Delete point',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => rig.deleteFocusPoint(id, i),
          ),
        ),
    ];
  }

  List<Widget> _copyFrom(BuildContext context) {
    final sources = rig.calibrationSources(id);
    if (sources.isEmpty) return const [];
    return [
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Start from the calibration of:'),
          for (final s in sources)
            OutlinedButton(
              key: Key('focus-copy:$id:$s'),
              onPressed: () => rig.copyCalibration(s, id),
              child: Text(rig.entry(s)?.label ?? s),
            ),
        ],
      ),
    ];
  }

  String _elementName(String elementId) {
    if (elementId == 'throw distance' ||
        elementId == 'zoom' ||
        elementId == 'zoom × distance') {
      return elementId;
    }
    return rig.focusOptics(id)?.element(elementId)?.label ?? elementId;
  }
}
