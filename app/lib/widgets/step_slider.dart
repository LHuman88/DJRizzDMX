import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// A slider with − and + arrow buttons either side that nudge the value by
/// [step]. Hold an arrow to keep stepping.
///
/// [id] keys the parts for tests: the slider is `Key(id)`, the arrows are
/// `Key('$id:-')` and `Key('$id:+')`.
class StepSlider extends StatelessWidget {
  const StepSlider({
    super.key,
    required this.id,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    required this.step,
    this.divisions,
    this.label,
  });

  final String id;
  final double value;
  final double min;
  final double max;

  /// How far one press of an arrow moves the value.
  final double step;
  final int? divisions;
  final String? label;

  /// Null disables the slider and its arrows.
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(min, max).toDouble();
    VoidCallback? nudge(double by) {
      final f = onChanged;
      if (f == null) return null;
      final next = (v + by).clamp(min, max).toDouble();
      if (next == v) return null;
      return () => f(next);
    }

    return Row(
      children: [
        StepButton(
          key: Key('$id:-'),
          icon: Icons.chevron_left,
          tooltip: 'Down one',
          onPressed: nudge(-step),
        ),
        Expanded(
          child: Slider(
            key: Key(id),
            value: v,
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            onChanged: onChanged,
          ),
        ),
        StepButton(
          key: Key('$id:+'),
          icon: Icons.chevron_right,
          tooltip: 'Up one',
          onPressed: nudge(step),
        ),
      ],
    );
  }
}

/// A small arrow button that repeats while held.
class StepButton extends StatefulWidget {
  const StepButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
  });

  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  State<StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<StepButton> {
  Timer? _repeat;

  void _start() {
    _repeat?.cancel();
    _repeat = Timer.periodic(const Duration(milliseconds: 70), (_) {
      // Read the latest callback each tick: it carries the latest value.
      final f = widget.onPressed;
      if (f == null) {
        _stop();
      } else {
        f();
      }
    });
  }

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: widget.onPressed == null ? null : (_) => _start(),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    // No tooltip: on touch screens it would fight the hold-to-repeat.
    child: IconButton(
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      iconSize: 22,
      icon: Icon(widget.icon, semanticLabel: widget.tooltip),
      onPressed: widget.onPressed,
    ),
  );
}
