import 'package:material_ui/material_ui.dart';

/// Drag to set pan (x) and tilt (y), both 0–1.
class XyPad extends StatelessWidget {
  const XyPad({
    super.key,
    required this.x,
    required this.y,
    required this.onChanged,
  });

  final double x;
  final double y;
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
              child: CustomPaint(painter: _PadPainter(x, y, scheme.primary)),
            ),
          );
        },
      ),
    );
  }
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.x, this.y, this.color);

  final double x;
  final double y;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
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
  }

  @override
  bool shouldRepaint(_PadPainter old) => old.x != x || old.y != y;
}
