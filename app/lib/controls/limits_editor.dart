import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../widgets/step_slider.dart';

/// Sets a moving head's pan and tilt limits: one range per axis, each end
/// with −/+ arrows that move it 1°.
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
  });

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
        ],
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
