import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// 512 channels as a 32 x 16 grid; brighter cells are higher values.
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 16 / 32 * 1.6,
      child: CustomPaint(
        painter: _MonitorPainter(data, highlight, scheme.primary),
      ),
    );
  }
}

class _MonitorPainter extends CustomPainter {
  _MonitorPainter(this.data, this.highlight, this.accent);

  final Uint8List? data;
  final Set<int> highlight;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    const cols = 16;
    const rows = 32;
    final w = size.width / cols;
    final h = size.height / rows;
    final fill = Paint();
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = accent;
    for (var i = 0; i < 512; i++) {
      final v = data?[i] ?? 0;
      final rect = Rect.fromLTWH(
        (i % cols) * w,
        (i ~/ cols) * h,
        w,
        h,
      ).deflate(0.75);
      fill.color = Color.lerp(
        const Color(0xFF1C1C24),
        const Color(0xFFFFE08A),
        v / 255,
      )!;
      canvas.drawRect(rect, fill);
      if (highlight.contains(i + 1)) canvas.drawRect(rect, outline);
    }
  }

  @override
  bool shouldRepaint(_MonitorPainter old) =>
      old.data != data || old.highlight != highlight;
}
