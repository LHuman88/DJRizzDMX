import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../units.dart';
import '../widgets/step_slider.dart';

/// Opens focus calibration for fixture [fixtureId]. With [target] (a point
/// in the venue, e.g. tapped in the 3D view) the head is aimed there first,
/// so a row can be captured for that throw straight away.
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
  _focusAtGuess(rig, fixtureId);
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

/// Sets focus to what the table says for where the beam lands now.
void _focusAtGuess(RigController rig, String id) {
  final hit = rig.beamHit(id);
  final o = rig.focusOptics(id);
  if (hit == null || o == null) return;
  final guess = rig
      .focusModel(id)
      .predict(hit.distance, rig.manualOptics(id), narrowEnd: o.narrowZoom);
  if (guess != null) rig.setFocus(id, guess);
}

/// Focus calibration for one fixture, as tables entered by hand: open-beam
/// rows (throw distance and focus) at zoom narrow and, for fixtures that
/// zoom, at zoom wide; and one offset per gobo wheel and prism. Each row
/// can be typed in, or captured from where the beam lands and the focus
/// set now.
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

  /// Aim points to focus against: every aim point but the back wall.
  List<AimPoint> get _aimPoints => [
    for (final a in rig.venue.aimTestPoints)
      if (!FocusCalibration.isBackWall(a.id)) a,
  ];

  /// The hand-measured throw when the fixture isn't placed, in metres.
  double? get _measured {
    final ft = double.tryParse(_distance.text.trim());
    return ft == null || ft <= 0 ? null : fromFeet(ft);
  }

  double? get _throwNow =>
      rig.placement(id) == null ? _measured : rig.beamHit(id)?.distance;

  void _capture(FocusZoom zoom) {
    if (rig.placement(id) == null && _measured == null) {
      _say('Type the measured throw distance first');
      return;
    }
    final row = rig.captureFocusRow(id, zoom, distance: _measured);
    if (row == null) {
      _say('The beam is not landing on a surface of the venue');
      return;
    }
    _say(
      'Added: sharp at ${toFeet(row.distance).toStringAsFixed(1)} '
      '$lengthUnit, focus ${_dmx(row.focus)}',
    );
  }

  /// Sets [element]'s offset to what makes the focus now sharp at the
  /// throw now, given the open-beam table.
  void _captureOffset(FocusOptics optics, OpticalElement element) {
    final d = _throwNow;
    final model = rig.focusModel(id);
    if (d == null) {
      _say('No throw distance: aim the beam at the venue or type it');
      return;
    }
    final now = rig.manualOptics(id);
    final base = model
        .withOffset(element.id, null)
        .predict(
          d,
          OpticalState(
            zoom: now.zoom,
            elements: {
              for (final e in now.elements.entries)
                if (e.key != element.id) e.key: e.value,
            },
          ),
          narrowEnd: optics.narrowZoom,
        );
    if (base == null) {
      _say('Fill in the open-beam table first');
      return;
    }
    rig.setFocusModel(
      id,
      model.withOffset(element.id, rig.manualFocus(id) - base),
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
        final zooms = optics.zoomChannel != null;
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
                'Type the focus that is sharp at each throw distance, or aim '
                'the beam, focus by eye and press Capture. Fill in the open '
                'beam (no gobo, no prism)${zooms ? ' at zoom narrow and wide' : ''}'
                ', then an offset for each gobo wheel and prism. Between '
                'rows focus follows distance; one row is a fixed focus. '
                'Tables are kept with this fixture, so they work in every venue.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _status(context, model, placed),
              const SizedBox(height: 16),
              Text('Set the beam', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              if (placed) ...[_aimChips(context), const SizedBox(height: 8)],
              _beamChips(context, optics),
              const SizedBox(height: 8),
              _focusControls(context, optics, model, placed),
              const SizedBox(height: 16),
              _table(
                context,
                model,
                FocusZoom.narrow,
                zooms ? 'Open beam, zoom narrow' : 'Open beam',
              ),
              if (zooms) ...[
                const SizedBox(height: 12),
                _table(context, model, FocusZoom.wide, 'Open beam, zoom wide'),
              ],
              const SizedBox(height: 16),
              _offsets(context, model, optics),
              const SizedBox(height: 16),
              ..._copyFrom(context, model),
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
      if (!model.isReady)
        'No open-beam rows yet: add one to turn on auto focus.'
      else
        '${model.rowCount} open-beam row${model.rowCount == 1 ? '' : 's'}, '
            '${model.offsets.length} offset${model.offsets.length == 1 ? '' : 's'}.',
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
          for (final l in lines) Text(l),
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

  Widget _aimChips(BuildContext context) {
    final p = rig.placement(id)!;
    final limits = rig.entry(id)?.limits ?? PanTiltLimits.none;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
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
                      rig.aimAt(id, a.point);
                      _focusAtGuess(rig, id);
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
    final gobos = [
      for (final e in optics.elements)
        if (e.kind == OpticalElementKind.gobo) e,
    ];
    final prisms = [
      for (final e in optics.elements)
        if (e.kind == OpticalElementKind.prism) e,
    ];
    void set(Set<String> elements, {double? zoom}) {
      rig.setFocusBeam(id, zoom: zoom, inBeam: elements);
      _focusAtGuess(rig, id);
    }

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
          selected: goboIn == null && prismIn == null,
          onSelected: (_) => set(const {}),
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

  String _dmx(double v) => (v * 255).toStringAsFixed(v * 255 % 1 == 0 ? 0 : 1);

  Widget _focusControls(
    BuildContext context,
    FocusOptics optics,
    FocusModel model,
    bool placed,
  ) {
    final theme = Theme.of(context);
    final focus = rig.manualFocus(id);
    final d = _throwNow;
    final now = rig.manualOptics(id);
    final suggestion = d == null
        ? null
        : model.predict(d, now, narrowEnd: optics.narrowZoom);
    final unmeasured = model.isReady ? model.unmeasured(now) : const <String>{};
    final zoomKey = optics.zoomChannel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 110,
              child: Text(
                'Focus ${_dmx(focus)}',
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
                child: Text('Zoom ${(now.zoom * 100).round()}%'),
              ),
              Expanded(
                child: StepSlider(
                  id: 'focus-zoom:$id',
                  value: now.zoom,
                  step: 1 / 255,
                  onChanged: (v) => rig.setFocusBeam(id, zoom: v),
                ),
              ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (suggestion != null)
              TextButton(
                key: Key('focus-suggest:$id'),
                onPressed: () => rig.setFocus(id, suggestion),
                child: Text('Table says ${_dmx(suggestion)}'),
              ),
            if (unmeasured.isNotEmpty)
              Text(
                'No offset yet for: '
                '${unmeasured.map((e) => optics.element(e)?.label ?? e).join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.amber),
              ),
          ],
        ),
        if (!placed)
          TextField(
            key: Key('focus-distance:$id'),
            controller: _distance,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Measured throw ($lengthUnit)',
              helperText: 'From the head to where the beam lands',
              isDense: true,
            ),
          ),
      ],
    );
  }

  Widget _table(
    BuildContext context,
    FocusModel model,
    FocusZoom zoom,
    String title,
  ) {
    final theme = Theme.of(context);
    final rows = model.rows(zoom);
    final z = zoom.name;
    return Card(
      key: Key('focus-table:$id:$z'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
                TextButton.icon(
                  key: Key('focus-add-row:$id:$z'),
                  icon: const Icon(Icons.add),
                  label: const Text('Add row'),
                  onPressed: () {
                    final last = rows.isEmpty ? null : rows.last;
                    rig.setFocusModel(
                      id,
                      model.withRow(
                        zoom,
                        FocusRow(
                          distance:
                              (last?.distance ?? fromFeet(5)) + fromFeet(5),
                          focus: last?.focus ?? rig.manualFocus(id),
                        ),
                      ),
                    );
                  },
                ),
                FilledButton.tonalIcon(
                  key: Key('focus-capture:$id:$z'),
                  icon: const Icon(Icons.center_focus_strong),
                  label: const Text('Capture'),
                  onPressed: () => _capture(zoom),
                ),
              ],
            ),
            if (rows.isEmpty)
              Text(
                'No rows. Capture where the beam lands now, or Add row and '
                'type the numbers.',
                style: theme.textTheme.bodySmall,
              ),
            for (final (i, r) in rows.indexed)
              Row(
                key: Key('focus-row:$id:$z:$i'),
                children: [
                  Expanded(
                    child: _NumField(
                      key: Key('focus-row:$id:$z:$i:distance'),
                      label: 'Throw ($lengthUnit)',
                      value: toFeet(r.distance),
                      onChanged: (v) {
                        if (v <= 0) return;
                        rig.setFocusModel(
                          id,
                          model.withRowAt(
                            zoom,
                            i,
                            r.copyWith(distance: fromFeet(v)),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _NumField(
                      key: Key('focus-row:$id:$z:$i:focus'),
                      label: 'Focus (DMX 0–255)',
                      value: r.focus * 255,
                      onChanged: (v) => rig.setFocusModel(
                        id,
                        model.withRowAt(
                          zoom,
                          i,
                          r.copyWith(focus: (v / 255).clamp(0.0, 1.0)),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Set focus to this row',
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () => rig.setFocus(id, r.focus),
                  ),
                  IconButton(
                    key: Key('focus-row:$id:$z:$i:delete'),
                    tooltip: 'Delete row',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () =>
                        rig.setFocusModel(id, model.withoutRow(zoom, i)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _offsets(BuildContext context, FocusModel model, FocusOptics optics) {
    final theme = Theme.of(context);
    final elements = [
      for (final e in optics.elements)
        if (e.kind == OpticalElementKind.gobo ||
            e.kind == OpticalElementKind.prism)
          e,
    ];
    if (elements.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Gobo and prism offsets', style: theme.textTheme.titleSmall),
            Text(
              'Added to the open-beam focus whenever that gobo wheel or prism '
              'is in, in DMX steps. Capture puts that element in by itself, '
              'and works out the offset from the focus you set.',
              style: theme.textTheme.bodySmall,
            ),
            for (final e in elements)
              Row(
                key: Key('focus-offset:$id:${e.id}'),
                children: [
                  Expanded(flex: 3, child: Text(e.label)),
                  Expanded(
                    flex: 2,
                    child: _NumField(
                      key: Key('focus-offset:$id:${e.id}:value'),
                      label: 'Offset',
                      value: (model.offsets[e.id] ?? 0) * 255,
                      onChanged: (v) => rig.setFocusModel(
                        id,
                        model.withOffset(e.id, v / 255),
                      ),
                    ),
                  ),
                  TextButton(
                    key: Key('focus-offset:$id:${e.id}:try'),
                    onPressed: () {
                      final others = {
                        for (final o in rig.manualOptics(id).elements.keys)
                          if (optics.element(o)?.kind != e.kind) o,
                      };
                      rig.setFocusBeam(id, inBeam: {...others, e.id});
                      _focusAtGuess(rig, id);
                    },
                    child: const Text('Put in'),
                  ),
                  TextButton(
                    key: Key('focus-offset:$id:${e.id}:capture'),
                    onPressed: () => _captureOffset(optics, e),
                    child: const Text('Capture'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _copyFrom(BuildContext context, FocusModel model) {
    final sources = rig.calibrationSources(id);
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (sources.isNotEmpty) ...[
            const Text('Copy the tables from:'),
            for (final s in sources)
              OutlinedButton(
                key: Key('focus-copy:$id:$s'),
                onPressed: () async {
                  if (!model.isEmpty &&
                      !await _confirm(
                        'Replace this calibration?',
                        'The tables of ${rig.entry(s)?.label ?? s} replace '
                            'this fixture\'s.',
                        'Replace',
                      )) {
                    return;
                  }
                  rig.copyCalibration(s, id);
                },
                child: Text(rig.entry(s)?.label ?? s),
              ),
          ],
          if (!model.isEmpty)
            TextButton(
              key: Key('focus-clear:$id'),
              onPressed: () async {
                if (await _confirm(
                  'Forget this calibration?',
                  'Every row and offset for this fixture is deleted.',
                  'Forget',
                )) {
                  rig.clearFocusModel(id);
                }
              },
              child: const Text('Forget all'),
            ),
        ],
      ),
    ];
  }

  Future<bool> _confirm(String title, String body, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(ok),
            ),
          ],
        ),
      ) ==
      true;
}

/// A number typed by hand; applies on Enter or when focus leaves.
class _NumField extends StatefulWidget {
  const _NumField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<_NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<_NumField> {
  late final _c = TextEditingController(text: _fmt(widget.value));
  final _focus = FocusNode();

  static String _fmt(double v) =>
      v.toStringAsFixed(v.roundToDouble() == v ? 0 : 1);

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_NumField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.value != widget.value) {
      _c.text = _fmt(widget.value);
    }
  }

  void _commit() {
    final v = double.tryParse(_c.text.trim());
    if (v == null || !v.isFinite) {
      _c.text = _fmt(widget.value);
      return;
    }
    if ((v - widget.value).abs() > 1e-9) widget.onChanged(v);
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    focusNode: _focus,
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    decoration: InputDecoration(labelText: widget.label, isDense: true),
    onSubmitted: (_) => _commit(),
  );
}
