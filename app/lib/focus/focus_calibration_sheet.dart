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
  String? aimPointId,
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
          aimPointId: aimPointId,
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
    this.aimPointId,
  });

  final RigController rig;
  final String fixtureId;
  final String? targetLabel;

  /// The aim point the sheet was opened for (picked to start with).
  final String? aimPointId;

  @override
  State<FocusCalibrationPanel> createState() => _FocusCalibrationPanelState();
}

class _FocusCalibrationPanelState extends State<FocusCalibrationPanel> {
  final _distance = TextEditingController();

  /// The aim point picked for the next calibration point (null: wherever
  /// the head points now).
  late String? _aimId = widget.aimPointId;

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

  /// Aim points to calibrate against: every aim point but the back wall.
  List<AimPoint> get _aimPoints => [
    for (final a in rig.venue.aimTestPoints)
      if (!FocusCalibrationPlan.isBackWall(a.id)) a,
  ];

  /// Puts the beam setup [optics] in (zoom, gobo, prism, frost), aims at
  /// the picked point and starts focus at the model's guess.
  void _apply(OpticalState optics, {String? aimId}) {
    final aim = _aimPoints.where((a) => a.id == aimId).firstOrNull;
    final reached = rig.prepareFocusStep(
      id,
      FocusCalibrationStep(
        id: 'point',
        title: '',
        why: '',
        zoom: optics.zoom,
        inBeam: optics.elements.keys.toList(),
        throwRank: 0,
        target: aim,
      ),
    );
    final hit = rig.beamHit(id);
    final guess = hit == null
        ? null
        : rig.focusModel(id).predict(hit.distance, rig.manualOptics(id));
    if (guess != null) rig.setFocus(id, guess);
    if (!reached && aim != null) {
      _say('${rig.entry(id)?.label} cannot reach ${aim.label}');
    }
  }

  void _save() {
    double? measured;
    if (rig.placement(id) == null) {
      final ft = double.tryParse(_distance.text.trim());
      if (ft == null || ft <= 0) {
        _say('Type the measured throw distance first');
        return;
      }
      measured = fromFeet(ft);
    }
    final aim = _aimPoints.where((a) => a.id == _aimId).firstOrNull;
    final p = rig.saveFocusPoint(id, distance: measured, label: aim?.label);
    if (p == null) {
      _say('The beam is not landing on a surface of the venue');
      return;
    }
    _say(
      'Saved: sharp at ${toFeet(p.distance).toStringAsFixed(1)} '
      '$lengthUnit (${p.label})',
    );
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
        final model = rig.focusModel(id);
        final placed = rig.placement(id) != null;
        final need = FocusModel.minPoints - model.points.length;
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
                'Add calibration points: pick an aim point, pick the beam, '
                'turn focus until the edge (or gobo) is crisp, and save. '
                'At least ${FocusModel.minPoints} points at different '
                'distances are needed; more (other zooms, gobos, prisms) '
                'make it better. Focus is learnt against throw distance, so '
                'it works in every venue.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _status(context, model, placed),
              const SizedBox(height: 16),
              Text(
                need > 0
                    ? 'Add point ${model.points.length + 1} '
                          '($need more needed)'
                    : 'Add a point (optional)',
                key: Key('focus-add:$id'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (placed) ...[
                Text('1. Aim at', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                _aimChips(context),
                const SizedBox(height: 12),
              ],
              Text(
                placed ? '2. Beam' : '1. Beam',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              _beamChips(context, optics),
              const SizedBox(height: 12),
              Text(
                placed ? '3. Focus until sharp' : '2. Focus until sharp',
                style: theme.textTheme.labelLarge,
              ),
              _focusControls(context, optics, model, placed),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: Key('focus-save:$id'),
                icon: const Icon(Icons.center_focus_strong),
                label: const Text('Sharp: save point'),
                onPressed: _save,
              ),
              const SizedBox(height: 16),
              ..._points(context, model, optics),
              if (model.isEmpty) ..._copyFrom(context),
            ],
          ),
        );
      },
    );
  }

  Widget _aimChips(BuildContext context) {
    final p = rig.placement(id)!;
    final limits = rig.entry(id)?.limits ?? PanTiltLimits.none;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        ChoiceChip(
          key: Key('focus-aim:$id:now'),
          label: const Text('Where it points now'),
          selected: _aimId == null,
          onSelected: (_) => setState(() => _aimId = null),
        ),
        for (final a in _aimPoints)
          () {
            final aim = p.aimAt(a.point, limits: limits);
            final hit = aim == null
                ? null
                : rig.venue.throwTo(
                    p.position,
                    p.beamDirection(aim.pan, aim.tilt),
                  );
            return ChoiceChip(
              key: Key('focus-aim:$id:${a.id}'),
              label: Text(
                hit == null
                    ? a.label
                    : '${a.label} · '
                          '${toFeet(hit.distance).toStringAsFixed(0)} '
                          '$lengthUnit',
              ),
              selected: _aimId == a.id,
              onSelected: hit == null
                  ? null
                  : (_) {
                      setState(() => _aimId = a.id);
                      _apply(rig.manualOptics(id), aimId: a.id);
                    },
            );
          }(),
      ],
    );
  }

  Widget _beamChips(BuildContext context, FocusOptics optics) {
    final now = rig.manualOptics(id);
    final inBeam = {
      for (final e in now.elements.entries)
        if (e.value > 0.05) e.key,
    };
    final gobos = optics.elements
        .where((e) => e.kind == OpticalElementKind.gobo)
        .toList();
    final prisms = optics.elements
        .where((e) => e.kind == OpticalElementKind.prism)
        .toList();
    final frosts = optics.elements
        .where((e) => e.kind == OpticalElementKind.frost)
        .toList();
    void set(Set<String> elements, {double? zoom}) => _apply(
      OpticalState(
        zoom: zoom ?? now.zoom,
        elements: {for (final e in elements) e: 1.0},
      ),
      aimId: null,
    );
    final goboIn = gobos.where((g) => inBeam.contains(g.id)).firstOrNull;
    final prismIn = prisms.where((g) => inBeam.contains(g.id)).firstOrNull;
    Set<String> without(Iterable<OpticalElement> group) =>
        inBeam.difference({for (final g in group) g.id});
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          key: Key('focus-beam:$id:open'),
          label: const Text('Open'),
          selected: goboIn == null,
          onSelected: (_) => set(without(gobos)),
        ),
        for (final g in gobos)
          ChoiceChip(
            key: Key('focus-beam:$id:${g.id}'),
            label: Text(gobos.length == 1 ? 'Gobo' : g.label),
            selected: goboIn == g,
            onSelected: (_) => set({...without(gobos), g.id}),
          ),
        if (prisms.isNotEmpty) const SizedBox(width: 12),
        for (final pr in prisms)
          FilterChip(
            key: Key('focus-beam:$id:${pr.id}'),
            label: Text(prisms.length == 1 ? 'Prism' : pr.label),
            selected: prismIn == pr,
            onSelected: (on) => set({...without(prisms), if (on) pr.id}),
          ),
        for (final f in frosts)
          FilterChip(
            key: Key('focus-beam:$id:${f.id}'),
            label: Text(f.label),
            selected: inBeam.contains(f.id),
            onSelected: (on) => set({
              ...without([f]),
              if (on) f.id,
            }),
          ),
        if (optics.zoomChannel != null) ...[
          const SizedBox(width: 12),
          ChoiceChip(
            key: Key('focus-beam:$id:narrow'),
            label: const Text('Zoom narrow'),
            selected: (now.zoom - optics.narrowZoom).abs() < 0.02,
            onSelected: (_) => set(inBeam, zoom: optics.narrowZoom),
          ),
          ChoiceChip(
            key: Key('focus-beam:$id:wide'),
            label: const Text('Zoom wide'),
            selected: (now.zoom - (1 - optics.narrowZoom)).abs() < 0.02,
            onSelected: (_) => set(inBeam, zoom: 1 - optics.narrowZoom),
          ),
        ],
      ],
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
      else if (!model.isReady)
        '${model.points.length} point saved; add '
            '${FocusModel.minPoints - model.points.length} more at a '
            'different distance to turn on auto focus.'
      else if (model.throwRange case final r? when r.max / r.min < 1.3)
        'All points are at about the same distance: add one nearer or '
            'farther so focus can follow distance.'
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
          if (cal != null && model.isReady) ...[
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
              'Calibration points (kept with this fixture)',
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
