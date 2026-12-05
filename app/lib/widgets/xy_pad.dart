import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

/// Drag to set pan (x) and tilt (y), both 0–1. With [limits], the area the
/// head may not reach is shaded. [live], when given, is where the head is
/// really pointing (pan, tilt), drawn as an amber ring; [driven] makes it
/// bold, for when another source is moving the head.
class XyPad extends StatelessWidget {
  const XyPad({
    super.key,
    required this.x,
    required this.y,
    required this.onChanged,
    this.limits = PanTiltLimits.none,
    this.live,
    this.driven = false,
  });

  final ({double pan, double tilt})? live;
  final bool driven;

  final double x;
  final double y;
  final PanTiltLimits limits;
  final void Function(double x, double y) onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(
        builder: (context, box) {
          void update(Offset p) => onChanged(
            (p.dx / box.maxWidth).clamp(0.0, 1.0),
            (1 - p.dy / box.maxHeight).clamp(0.0, 1.0),
          );
          return GestureDetector(
            onPanDown: (d) => update(d.localPosition),
            onPanUpdate: (d) => update(d.localPosition),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C24),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: CustomPaint(
                painter: _PadPainter(
                  x,
                  y,
                  scheme.primary,
                  limits,
                  live,
                  driven,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.x, this.y, this.color, this.limits, this.live, this.driven);

  final ({double pan, double tilt})? live;
  final bool driven;

  final double x;
  final double y;
  final Color color;
  final PanTiltLimits limits;

  @override
  void paint(Canvas canvas, Size size) {
    if (!limits.isNone) {
      // Shade everything, then cut out the allowed area. Sampled along pan
      // so a curved tilt limit draws the same way.
      Offset at(double pan, double tilt) =>
          Offset(pan * size.width, (1 - tilt) * size.height);
      final pr = limits.panRange;
      const steps = 48;
      final top = <Offset>[], bottom = <Offset>[];
      for (var i = 0; i <= steps; i++) {
        final pan = pr.min + (pr.max - pr.min) * i / steps;
        final t = limits.tiltRangeAt(pan);
        top.add(at(pan, t.max));
        bottom.add(at(pan, t.min));
      }
      final allowed = Path()..addPolygon([...top, ...bottom.reversed], true);
      final blocked = Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        allowed,
      );
      canvas.drawPath(blocked, Paint()..color = const Color(0x55FF3B30));
      canvas.drawPath(
        allowed,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = const Color(0xAAFF3B30),
      );
    }
    final grid = Paint()..color = const Color(0x22FFFFFF);
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      grid,
    );
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      grid,
    );
    canvas.drawCircle(
      Offset(x * size.width, (1 - y) * size.height),
      12,
      Paint()..color = color,
    );
    if (live case final l?) {
      final at = Offset(l.pan * size.width, (1 - l.tilt) * size.height);
      const amber = Color(0xFFFFB300);
      if (driven) {
        canvas.drawLine(
          Offset(x * size.width, (1 - y) * size.height),
          at,
          Paint()
            ..color = amber.withValues(alpha: 0.4)
            ..strokeWidth = 1.5,
        );
      }
      canvas.drawCircle(
        at,
        driven ? 9 : 7,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = driven ? 3 : 2
          ..color = driven ? amber : amber.withValues(alpha: 0.7),
      );
    }
  }

  @override
  bool shouldRepaint(_PadPainter old) =>
      old.x != x ||
      old.y != y ||
      old.limits != limits ||
      old.live != live ||
      old.driven != driven;
}
