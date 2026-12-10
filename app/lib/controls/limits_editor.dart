import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../widgets/step_slider.dart';

/// Sets a moving head's pan and tilt limits: one range per axis, each end
/// with −/+ arrows that move it 1°, plus optional points that make the
/// tilt range depend on pan, and a copy from another fixture.
///
/// Values are in the same units as the pan and tilt controls (before any
/// invert). Degrees count from the start of the travel.
class PanTiltLimitsEditor extends StatelessWidget {
  const PanTiltLimitsEditor({
    super.key,
    required this.id,
    required this.limits,
    required this.travel,
    required this.onChanged,
    this.sweeping,
    this.onSweep,
    this.headPan,
    this.copySources = const [],
  });

  /// Where the head's pan is now (0–1), for "Add point here".
  final double? headPan;

  /// Other fixtures whose limits can be copied: id, label and limits.
  final List<({String id, String label, PanTiltLimits limits})> copySources;

  /// The axis being swept on the real fixture right now, if any.
  final SweepAxis? sweeping;

  /// Starts a sweep on an axis, or with null stops it.
  final ValueChanged<SweepAxis?>? onSweep;

  /// Fixture id, for keys.
  final String id;
  final PanTiltLimits limits;

  /// Full travel in degrees, to show and step the limits in degrees.
  final ({double pan, double tilt}) travel;
  final ValueChanged<PanTiltLimits> onChanged;

  @override
  Widget build(BuildContext context) {
    final on = !limits.isNone;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Pan and tilt limits', style: text.titleSmall),
            ),
            Switch(
              key: Key('limits:$id'),
              value: on,
              onChanged: (v) => onChanged(
                v
                    // A starting point that keeps the head off the extremes.
                    ? const PanTiltLimits(
                        panMin: 0.1,
                        panMax: 0.9,
                        tiltMin: 0.1,
                        tiltMax: 0.9,
                      )
                    : PanTiltLimits.none,
              ),
            ),
          ],
        ),
        if (on) ...[
          Text(
            'The head never goes outside these, whatever the controls, '
            'scenes or aiming ask for. Arrows move an end 1°. Sweep moves '
            'the real head back and forth between the two ends while you '
            'trim, so you can see the travel.',
            style: text.bodySmall,
          ),
          _AxisRange(
            id: 'limits:$id:pan',
            label: 'Pan',
            min: limits.panMin,
            max: limits.panMax,
            travelDeg: travel.pan,
            sweeping: sweeping == SweepAxis.pan,
            onSweep: onSweep == null
                ? null
                : (on) => onSweep!(on ? SweepAxis.pan : null),
            onChanged: (a, b) =>
                onChanged(limits.copyWith(panMin: a, panMax: b)),
          ),
          if (!limits.hasCurve)
            _AxisRange(
              id: 'limits:$id:tilt',
              label: 'Tilt',
              min: limits.tiltMin,
              max: limits.tiltMax,
              travelDeg: travel.tilt,
              sweeping: sweeping == SweepAxis.tilt,
              onSweep: onSweep == null
                  ? null
                  : (on) => onSweep!(on ? SweepAxis.tilt : null),
              onChanged: (a, b) =>
                  onChanged(limits.copyWith(tiltMin: a, tiltMax: b)),
            ),
          const SizedBox(height: 12),
          _curve(context),
        ],
        if (copySources.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Copy limits from', style: text.bodySmall),
              for (final s in copySources)
                OutlinedButton(
                  key: Key('limits-copy:$id:${s.id}'),
                  onPressed: () => onChanged(s.limits),
                  child: Text(s.label),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Tilt limit points along pan.
  Widget _curve(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final curve = limits.tiltCurve;
    String deg(double v, double range) => '${(v * range).toStringAsFixed(0)}°';
    void setPoint(int i, TiltPoint p) =>
        onChanged(limits.copyWith(tiltCurve: [...curve]..[i] = p));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Tilt limits by pan', style: text.titleSmall)),
            TextButton.icon(
              key: Key('limits:$id:curve:add'),
              icon: const Icon(Icons.add),
              label: Text(headPan == null ? 'Add point' : 'Add point here'),
              onPressed: () {
                final pr = limits.panRange;
                final pan = (headPan ?? (pr.min + pr.max) / 2)
                    .clamp(pr.min, pr.max)
                    .toDouble();
                final t = limits.tiltRangeAt(pan);
                onChanged(
                  limits.copyWith(
                    tiltCurve: [
                      ...curve,
                      TiltPoint(pan: pan, min: t.min, max: t.max),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        Text(
          curve.isEmpty
              ? 'Off: the same tilt range at every pan. Add points to let the '
                    'tilt range change with pan, e.g. down onto the floor over '
                    'the stage but above head height over the crowd. Add point '
                    'here uses where the head points now.'
              : 'Between points the tilt range changes in a straight line; '
                    'beyond the first and last point it stays at that point\'s '
                    'range.',
          style: text.bodySmall,
        ),
        for (final (i, p) in curve.indexed)
          Padding(
            key: Key('limits:$id:curve:$i'),
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'At pan ${deg(p.pan, travel.pan)}: tilt '
                        '${deg(p.min, travel.tilt)} to ${deg(p.max, travel.tilt)}',
                      ),
                    ),
                    IconButton(
                      key: Key('limits:$id:curve:$i:delete'),
                      tooltip: 'Delete point',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => onChanged(
                        limits.copyWith(tiltCurve: [...curve]..removeAt(i)),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 44, child: Text('Pan')),
                    Expanded(
                      child: StepSlider(
                        id: 'limits:$id:curve:$i:pan',
                        value: p.pan,
                        step: 1 / travel.pan,
                        onChanged: (v) => setPoint(i, p.copyWith(pan: v)),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 44, child: Text('Tilt')),
                    Expanded(
                      child: RangeSlider(
                        key: Key('limits:$id:curve:$i:tilt'),
                        values: RangeValues(p.min, p.max),
                        onChanged: (r) =>
                            setPoint(i, p.copyWith(min: r.start, max: r.end)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AxisRange extends StatelessWidget {
  const _AxisRange({
    required this.id,
    required this.label,
    required this.min,
    required this.max,
    required this.travelDeg,
    required this.onChanged,
    this.sweeping = false,
    this.onSweep,
  });

  final bool sweeping;
  final ValueChanged<bool>? onSweep;
  final String id;
  final String label;
  final double min;
  final double max;
  final double travelDeg;
  final void Function(double min, double max) onChanged;

  @override
  Widget build(BuildContext context) {
    final step = 1 / travelDeg;
    String deg(double v) => '${(v * travelDeg).toStringAsFixed(0)}°';
    VoidCallback? nudge(bool lower, double by) {
      final a = lower ? (min + by).clamp(0.0, max) : min;
      final b = lower ? max : (max + by).clamp(min, 1.0);
      if (a == min && b == max) return null;
      return () => onChanged(a, b);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '$label ${deg(min)} to ${deg(max)} '
                '(of ${travelDeg.round()}°)',
              ),
            ),
            if (onSweep != null)
              sweeping
                  ? FilledButton.icon(
                      key: Key('$id:sweep'),
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop sweep'),
                      onPressed: () => onSweep!(false),
                    )
                  : OutlinedButton.icon(
                      key: Key('$id:sweep'),
                      icon: const Icon(Icons.swap_horiz),
                      label: Text('Sweep ${label.toLowerCase()}'),
                      onPressed: () => onSweep!(true),
                    ),
          ],
        ),
        Row(
          children: [
            StepButton(
              key: Key('$id:min:-'),
              icon: Icons.chevron_left,
              tooltip: '$label minimum down one degree',
              onPressed: nudge(true, -step),
            ),
            StepButton(
              key: Key('$id:min:+'),
              icon: Icons.chevron_right,
              tooltip: '$label minimum up one degree',
              onPressed: nudge(true, step),
            ),
            Expanded(
              child: RangeSlider(
                key: Key(id),
                values: RangeValues(min, max),
                onChanged: (r) => onChanged(r.start, r.end),
              ),
            ),
            StepButton(
              key: Key('$id:max:-'),
              icon: Icons.chevron_left,
              tooltip: '$label maximum down one degree',
              onPressed: nudge(false, -step),
            ),
            StepButton(
              key: Key('$id:max:+'),
              icon: Icons.chevron_right,
              tooltip: '$label maximum up one degree',
              onPressed: nudge(false, step),
            ),
          ],
        ),
      ],
    );
  }
}
