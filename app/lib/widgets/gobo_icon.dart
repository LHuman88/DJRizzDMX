import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A small drawing of a gobo, as the light it lets through: a white pattern
/// on a dark disc.
///
/// [shape] is the `djrizzGobo` key from the fixture profile. The drawings
/// are simplified tracings of the gobo wheel pages in each fixture's user
/// manual. An unknown or null [shape] draws a generic texture.
class GoboIcon extends StatelessWidget {
  const GoboIcon(this.shape, {super.key, this.size = 20});

  final String? shape;
  final double size;

  /// Every shape the painter knows, for tests and previews.
  static const shapes = <String>[
    'open',
    'aperture-xs',
    'aperture-s',
    'aperture-m',
    'aperture-l',
    'bar',
    'bar-diagonal',
    'bars-2',
    'bars-3',
    'bars-4',
    'cross-x',
    'star-4',
    'trefoil',
    'petals-3',
    'petals-8',
    'rosette',
    'sunburst',
    'burst',
    'triangle-concave',
    'triangle-outline',
    'triangles-scatter',
    'ring-of-dots',
    'ring-dashed',
    'ring-broken',
    'dots-few',
    'dots-cluster',
    'dots-grid',
    'dots-dense',
    'dots-radial',
    'dots-texture',
    'dashes-grid',
    'dashes-scatter',
    'cloud',
    'shards',
    'splash',
    'spiral',
    'vortex',
    'swirl-broken',
    'waves',
  ];

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _GoboPainter(shape)),
  );
}

class _GoboPainter extends CustomPainter {
  _GoboPainter(this.shape);

  final String? shape;

  static const _disc = Color(0xFF1E1E1E);
  static const _light = Color(0xFFFFF6E0);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    // Draw in a 24 x 24 box centred on (12, 12).
    canvas.scale(s / 24);
    canvas.drawCircle(const Offset(12, 12), 12, Paint()..color = _disc);
    canvas.clipPath(
      Path()
        ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 11)),
    );
    final fill = Paint()..color = _light;
    final line = Paint()
      ..color = _light
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    _draw(canvas, fill, line);
    canvas.restore();
  }

  void _draw(Canvas c, Paint fill, Paint line) {
    const o = Offset(12, 12);
    Offset polar(double r, double deg) {
      final a = deg * math.pi / 180;
      return o + Offset(r * math.cos(a), r * math.sin(a));
    }

    void dot(Offset p, double r) => c.drawCircle(p, r, fill);
    void seg(Offset a, Offset b, [double w = 1.6]) =>
        c.drawLine(a, b, Paint.from(line)..strokeWidth = w);
    void ringOf(int n, double r, double dr, [double start = -90]) {
      for (var i = 0; i < n; i++) {
        dot(polar(r, start + i * 360 / n), dr);
      }
    }

    // Deterministic pseudo-random points for textures.
    List<Offset> scatter(int n, int seed, double maxR) {
      final rnd = math.Random(seed);
      return [
        for (var i = 0; i < n; i++)
          polar(maxR * math.sqrt(rnd.nextDouble()), rnd.nextDouble() * 360),
      ];
    }

    switch (shape) {
      case 'open':
        dot(o, 8.5);
      case 'aperture-xs':
        dot(o, 1.6);
      case 'aperture-s':
        dot(o, 2.6);
      case 'aperture-m':
        dot(o, 3.8);
      case 'aperture-l':
        dot(o, 5);
      case 'bar':
        seg(polar(6, 200), polar(6, 20), 2.4);
      case 'bar-diagonal':
        seg(polar(6, 225), polar(6, 45), 2.4);
      case 'bars-2':
        for (final dy in [-2.2, 2.2]) {
          seg(Offset(7, 12 + dy), Offset(17, 12 + dy), 2.4);
        }
      case 'bars-3':
        for (final d in [-2.8, 0.0, 2.8]) {
          seg(polar(5, 210) + Offset(d, -d), polar(5, 30) + Offset(d, -d), 1.4);
        }
      case 'bars-4':
        for (final d in [-3.3, -1.1, 1.1, 3.3]) {
          seg(
            Offset(9.5 + d, 9.5 - d) + const Offset(-1.5, -1.5),
            Offset(9.5 + d, 9.5 - d) + const Offset(4.5, 4.5),
            1.3,
          );
        }
      case 'cross-x':
        seg(polar(6.5, 225), polar(6.5, 45), 2);
        seg(polar(6.5, 135), polar(6.5, 315), 2);
      case 'star-4':
        final p = Path();
        for (var i = 0; i < 8; i++) {
          final q = polar(i.isEven ? 7 : 2, -90 + i * 45 + 15);
          i == 0 ? p.moveTo(q.dx, q.dy) : p.lineTo(q.dx, q.dy);
        }
        c.drawPath(p..close(), fill);
      case 'trefoil':
        dot(o, 6.5);
        final cut = Paint()..color = _disc;
        for (var i = 0; i < 3; i++) {
          c.drawCircle(polar(6.5, -90 + i * 120), 2.6, cut);
        }
        c.drawCircle(o, 1.2, cut);
      case 'petals-3':
        for (var i = 0; i < 3; i++) {
          final a = -90 + i * 120.0;
          c.save();
          c.translate(polar(4.5, a).dx, polar(4.5, a).dy);
          c.rotate((a + 90) * math.pi / 180);
          c.drawOval(
            Rect.fromCenter(center: Offset.zero, width: 6.5, height: 2.6),
            fill,
          );
          c.restore();
        }
      case 'petals-8' || 'rosette':
        final n = shape == 'rosette' ? 12 : 8;
        for (var i = 0; i < n; i++) {
          final a = i * 360.0 / n;
          c.save();
          final q = polar(4.6, a);
          c.translate(q.dx, q.dy);
          c.rotate(a * math.pi / 180);
          c.drawOval(
            Rect.fromCenter(
              center: Offset.zero,
              width: 6,
              height: n == 8 ? 2.6 : 1.6,
            ),
            fill,
          );
          c.restore();
        }
        if (shape == 'rosette') dot(o, 1.4);
      case 'sunburst' || 'burst':
        final n = shape == 'sunburst' ? 16 : 8;
        final inner = shape == 'sunburst' ? 3.5 : 2.0;
        for (var i = 0; i < n; i++) {
          seg(polar(inner, i * 360 / n), polar(8, i * 360 / n), 1.1);
        }
      case 'triangle-concave' || 'triangle-outline':
        final p = Path();
        for (var i = 0; i < 3; i++) {
          final q = polar(7, -90 + i * 120.0);
          final mid = polar(
            shape == 'triangle-concave' ? 1.2 : 3.5,
            -30 + i * 120.0,
          );
          i == 0 ? p.moveTo(q.dx, q.dy) : p.lineTo(q.dx, q.dy);
          p.quadraticBezierTo(
            mid.dx,
            mid.dy,
            polar(7, 30 + i * 120.0).dx,
            polar(7, 30 + i * 120.0).dy,
          );
        }
        p.close();
        if (shape == 'triangle-concave') {
          c.drawPath(p, fill);
        } else {
          c.drawPath(p, Paint.from(line)..strokeWidth = 1.4);
        }
      case 'triangles-scatter':
        final rnd = math.Random(7);
        for (final q in scatter(9, 3, 7.5)) {
          final r = 1.6 + rnd.nextDouble();
          final a = rnd.nextDouble() * 120;
          final p = Path();
          for (var i = 0; i < 3; i++) {
            final v =
                q + Offset.fromDirection((a + i * 120) * math.pi / 180, r);
            i == 0 ? p.moveTo(v.dx, v.dy) : p.lineTo(v.dx, v.dy);
          }
          c.drawPath(p..close(), fill);
        }
      case 'ring-of-dots':
        ringOf(10, 6.5, 1.3);
      case 'ring-dashed':
        for (var i = 0; i < 6; i++) {
          c.drawArc(
            Rect.fromCircle(center: o, radius: 6),
            (i * 60 + 10) * math.pi / 180,
            35 * math.pi / 180,
            false,
            Paint.from(line)..strokeWidth = 1.8,
          );
        }
      case 'ring-broken':
        for (final start in [20.0, 200.0]) {
          c.drawArc(
            Rect.fromCircle(center: o, radius: 6),
            start * math.pi / 180,
            130 * math.pi / 180,
            false,
            Paint.from(line)..strokeWidth = 2,
          );
        }
      case 'dots-few':
        for (final q in const [
          Offset(9, 9),
          Offset(15, 10),
          Offset(10, 15),
          Offset(15.5, 15.5),
          Offset(12.5, 12),
        ]) {
          dot(q, 1.4);
        }
      case 'dots-cluster':
        ringOf(7, 4.5, 1.2);
        dot(o, 1.2);
      case 'dots-grid':
        for (var x = -1; x <= 1; x++) {
          for (var y = -1; y <= 1; y++) {
            dot(o + Offset(x * 3.2, y * 3.2), 1.1);
          }
        }
        ringOf(8, 6.5, 0.9, -67.5);
      case 'dots-dense':
        for (final q in scatter(40, 11, 9)) {
          dot(q, 0.65);
        }
      case 'dots-radial':
        dot(o, 1.1);
        ringOf(6, 3.5, 0.9);
        ringOf(10, 7, 0.9, -72);
      case 'dots-texture':
        for (final q in scatter(28, 5, 7.5)) {
          dot(q, 0.8);
        }
      case 'dashes-grid':
        for (var x = -1; x <= 1; x++) {
          for (var y = -1; y <= 1; y++) {
            final q = o + Offset(x * 4.0, y * 4.0);
            final vertical = (x + y).isEven;
            seg(
              q - Offset(vertical ? 0 : 1.4, vertical ? 1.4 : 0),
              q + Offset(vertical ? 0 : 1.4, vertical ? 1.4 : 0),
              1.2,
            );
          }
        }
      case 'dashes-scatter':
        final rnd = math.Random(4);
        for (final q in scatter(10, 9, 7)) {
          final a = rnd.nextDouble() * math.pi;
          seg(
            q - Offset.fromDirection(a, 1.3),
            q + Offset.fromDirection(a, 1.3),
            1.1,
          );
        }
      case 'cloud':
        for (final q in scatter(14, 21, 5)) {
          dot(q, 1.7);
        }
      case 'shards':
        final rnd = math.Random(2);
        for (final q in [...scatter(7, 13, 6), o]) {
          final p = Path();
          final a = rnd.nextDouble() * 360;
          for (var i = 0; i < 4; i++) {
            final v =
                q +
                Offset.fromDirection(
                  (a + i * 90 + rnd.nextDouble() * 30) * math.pi / 180,
                  1.5,
                );
            i == 0 ? p.moveTo(v.dx, v.dy) : p.lineTo(v.dx, v.dy);
          }
          c.drawPath(p..close(), fill);
        }
      case 'splash':
        final rnd = math.Random(8);
        for (final q in scatter(12, 17, 7)) {
          final a = rnd.nextDouble() * math.pi;
          seg(
            q,
            q + Offset.fromDirection(a, 1.5 + rnd.nextDouble() * 1.5),
            1.2,
          );
        }
      case 'spiral':
        final p = Path()..moveTo(12, 12);
        for (var t = 0.0; t <= 4 * math.pi; t += 0.2) {
          final q = o + Offset.fromDirection(t, 0.6 * t);
          p.lineTo(q.dx, q.dy);
        }
        c.drawPath(p, Paint.from(line)..strokeWidth = 1.3);
      case 'vortex':
        for (var i = 0; i < 8; i++) {
          final a0 = i * math.pi / 4;
          final p = Path();
          for (var t = 0.0; t <= 1.0; t += 0.1) {
            final q = o + Offset.fromDirection(a0 + t * 2.2, 1.5 + t * 7);
            t == 0 ? p.moveTo(q.dx, q.dy) : p.lineTo(q.dx, q.dy);
          }
          c.drawPath(p, Paint.from(line)..strokeWidth = 1.0);
        }
      case 'swirl-broken':
        for (final (r, start) in [(6.0, 30.0), (3.8, 220.0), (6.0, 210.0)]) {
          c.drawArc(
            Rect.fromCircle(center: o, radius: r),
            start * math.pi / 180,
            110 * math.pi / 180,
            false,
            Paint.from(line)..strokeWidth = 1.6,
          );
        }
      case 'waves':
        for (final y in [-6.0, -3.0, 0.0, 3.0, 6.0]) {
          final p = Path()..moveTo(3, 12 + y);
          for (var x = 3.0; x <= 21; x += 1) {
            p.lineTo(x, 12 + y + 0.8 * math.sin(x * 0.9));
          }
          c.drawPath(p, Paint.from(line)..strokeWidth = 1.2);
        }
      default:
        for (final q in scatter(10, 1, 7)) {
          dot(q, 1.1);
        }
    }
  }

  @override
  bool shouldRepaint(_GoboPainter old) => old.shape != shape;
}
