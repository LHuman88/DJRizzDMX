import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// A slider with − and + arrow buttons either side that nudge the value by
/// [step]. Hold an arrow to keep stepping.
///
/// [id] keys the parts for tests: the slider is `Key(id)`, the arrows are
/// `Key('$id:-')` and `Key('$id:+')`.
///
/// [live], when given, is the value actually going out. It shows as a tick
/// on the track; when [driven] (another source is in charge) the track
/// also fills to it in [liveColor], so you can watch the output move while
/// the thumb stays where you set it.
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
    this.live,
    this.driven = false,
  });

  /// Colour of the live-output marker.
  static const liveColor = Color(0xFFFFB300);

  final String id;
  final double value;
  final double min;
  final double max;

  /// How far one press of an arrow moves the value.
  final double step;
  final int? divisions;
  final String? label;

  /// The value going out now, in the same units as [value].
  final double? live;

  /// True when something other than this control is setting the output.
  final bool driven;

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
        Expanded(child: _slider(context, v)),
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

extension on StepSlider {
  Widget _slider(BuildContext context, double v) {
    final slider = Slider(
      key: Key(id),
      value: v,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChanged: onChanged,
    );
    final l = live;
    if (l == null || max <= min) return slider;
    final theme = SliderTheme.of(context);
    return SliderTheme(
      data: theme.copyWith(
        trackShape: LiveTrackShape(
          inner: theme.trackShape ?? const RoundedRectSliderTrackShape(),
          live: ((l - min) / (max - min)).clamp(0.0, 1.0),
          driven: driven,
          color: StepSlider.liveColor,
        ),
      ),
      child: KeyedSubtree(key: Key('$id:live'), child: slider),
    );
  }
}

/// Paints [inner] and then the live-output marker at [live] (0–1 along the
/// track): a tick, plus a fill from the start of the track when [driven].
class LiveTrackShape extends SliderTrackShape {
  const LiveTrackShape({
    required this.inner,
    required this.live,
    required this.color,
    this.driven = false,
  });

  final SliderTrackShape inner;
  final double live;
  final Color color;
  final bool driven;

  @override
  bool get isRounded => inner.isRounded;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => inner.getPreferredRect(
    parentBox: parentBox,
    offset: offset,
    sliderTheme: sliderTheme,
    isEnabled: isEnabled,
    isDiscrete: isDiscrete,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    inner.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
      textDirection: textDirection,
    );
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final t = textDirection == TextDirection.rtl ? 1 - live : live;
    final x = track.left + track.width * t;
    final canvas = context.canvas;
    if (driven) {
      final fill = Rect.fromLTRB(
        textDirection == TextDirection.rtl ? x : track.left,
        track.top,
        textDirection == TextDirection.rtl ? track.right : x,
        track.bottom,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(fill, Radius.circular(track.height / 2)),
        Paint()..color = color.withValues(alpha: 0.55),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, track.center.dy),
          width: 4,
          height: track.height + 12,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = driven ? color : color.withValues(alpha: 0.8),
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
