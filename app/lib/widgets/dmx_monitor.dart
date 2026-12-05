import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// 512 channels as a compact grid (32 across, or 16 on a narrow screen),
/// each cell showing its DMX value; brighter cells are higher values.
class DmxMonitor extends StatelessWidget {
  const DmxMonitor({
    super.key,
    required this.universe,
    required this.data,
    this.highlight = const {},
  });

  final int universe;
  final Uint8List? data;

  /// 1-based addresses to outline (e.g. the selected fixture).
  final Set<int> highlight;

  /// Height of one cell, in logical pixels.
  static const cellHeight = 16.0;

  /// Columns for a monitor [width] wide.
  static int columnsFor(double width) => width >= 560 ? 32 : 16;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final font = DefaultTextStyle.of(context).style.fontFamily;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = columnsFor(box.maxWidth);
        return SizedBox(
          height: (512 / cols) * cellHeight,
          width: double.infinity,
          child: CustomPaint(
            painter: _MonitorPainter(
              data,
              highlight,
              scheme.primary,
              cols,
              font,
            ),
          ),
        );
      },
    );
  }
}

class _MonitorPainter extends CustomPainter {
  _MonitorPainter(this.data, this.highlight, this.accent, this.cols, this.font);

  final Uint8List? data;
  final Set<int> highlight;
  final Color accent;
  final int cols;
  final String? font;

  /// Laid-out value labels, by font, value and whether the cell is bright.
  static final Map<(String?, int, bool), TextPainter> _labels = {};

  TextPainter _label(int v, bool bright) =>
      _labels.putIfAbsent((font, v, bright), () {
        return TextPainter(
          text: TextSpan(
            text: '$v',
            style: TextStyle(
              fontFamily: font,
              fontSize: 9,
              height: 1,
              color: bright
                  ? const Color(0xFF1C1C24)
                  : (v == 0 ? Colors.white24 : Colors.white70),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
      });

  @override
  void paint(Canvas canvas, Size size) {
    final rows = (512 / cols).ceil();
    final w = size.width / cols;
    final h = size.height / rows;
    final fill = Paint();
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = accent;
    final showText = w >= 14;
    for (var i = 0; i < 512; i++) {
      final v = data?[i] ?? 0;
      final rect = Rect.fromLTWH(
        (i % cols) * w,
        (i ~/ cols) * h,
        w,
        h,
      ).deflate(0.5);
      fill.color = Color.lerp(
        const Color(0xFF1C1C24),
        const Color(0xFFFFE08A),
        v / 255,
      )!;
      canvas.drawRect(rect, fill);
      if (highlight.contains(i + 1)) canvas.drawRect(rect, outline);
      if (showText) {
        final t = _label(v, v > 150);
        t.paint(canvas, rect.center - Offset(t.width / 2, t.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(_MonitorPainter old) =>
      old.data != data ||
      old.highlight != highlight ||
      old.cols != cols ||
      old.font != font;
}
