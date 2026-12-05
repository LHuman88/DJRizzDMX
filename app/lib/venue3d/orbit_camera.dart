import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:dmx_engine/dmx_engine.dart';

/// A point projected onto the screen: where it lands and how far in front
/// of the camera it is (for sorting and sizing).
typedef Projected = ({Offset at, double depth});

/// A perspective camera that orbits a target point in venue space.
///
/// [yaw] turns the camera round the room like a compass seen from above:
/// 0 looks from behind the DJ into the room (+Y), 90 looks from the DJ's
/// left towards their right. [pitch] is the angle above the horizon (90
/// looks straight down). Venue axes are x right, y forward, z up, metres.
class OrbitCamera {
  OrbitCamera({
    this.target = Vec3.zero,
    this.yaw = -30,
    this.pitch = 32,
    this.distance = 12,
    this.fovDeg = 50,
  });

  Vec3 target;
  double yaw;
  double pitch;
  double distance;
  final double fovDeg;

  static const near = 0.05;

  OrbitCamera copy() => OrbitCamera(
    target: target,
    yaw: yaw,
    pitch: pitch,
    distance: distance,
    fovDeg: fovDeg,
  );

  /// Where the camera is.
  Vec3 get eye {
    final y = _rad(yaw), p = _rad(pitch);
    return target +
        Vec3(
              -math.cos(p) * math.sin(y),
              -math.cos(p) * math.cos(y),
              math.sin(p),
            ) *
            distance;
  }

  /// Camera axes in venue space: right, up and forward (into the screen).
  ({Vec3 right, Vec3 up, Vec3 forward}) get basis {
    final f = (target - eye).normalized;
    // Looking straight down the up axis has no defined "right"; use the
    // yaw so the view stays oriented like the orbit.
    var r = f.cross(const Vec3(0, 0, 1));
    if (r.length < 1e-6) {
      final y = _rad(yaw);
      r = Vec3(math.cos(y), -math.sin(y), 0);
    }
    r = r.normalized;
    return (right: r, up: r.cross(f), forward: f);
  }

  /// Focal length in pixels for a viewport of [size].
  double focal(Size size) => size.height / 2 / math.tan(_rad(fovDeg) / 2);

  /// [p] in camera space: x right, y up, z forward (depth).
  Vec3 toCamera(Vec3 p) {
    final b = basis;
    final d = p - eye;
    return Vec3(d.dot(b.right), d.dot(b.up), d.dot(b.forward));
  }

  Offset _screen(Vec3 c, Size size) {
    final f = focal(size);
    return Offset(
      size.width / 2 + c.x * f / c.z,
      size.height / 2 - c.y * f / c.z,
    );
  }

  /// Where [p] lands on a viewport of [size], or null if it is behind the
  /// camera.
  Projected? project(Vec3 p, Size size) {
    final c = toCamera(p);
    if (c.z < near) return null;
    return (at: _screen(c, size), depth: c.z);
  }

  /// The line from [a] to [b] on screen, clipped where it passes behind
  /// the camera, or null if it is entirely behind.
  (Offset, Offset)? projectLine(Vec3 a, Vec3 b, Size size) {
    var ca = toCamera(a), cb = toCamera(b);
    if (ca.z < near && cb.z < near) return null;
    if (ca.z < near) ca = _clip(cb, ca);
    if (cb.z < near) cb = _clip(ca, cb);
    return (_screen(ca, size), _screen(cb, size));
  }

  /// A flat polygon on screen, clipped to the near plane, or null if it is
  /// entirely behind the camera.
  List<Offset>? projectPolygon(List<Vec3> points, Size size) {
    final cam = [for (final p in points) toCamera(p)];
    final out = <Vec3>[];
    for (var i = 0; i < cam.length; i++) {
      final a = cam[i], b = cam[(i + 1) % cam.length];
      final ina = a.z >= near, inb = b.z >= near;
      if (ina) out.add(a);
      if (ina != inb) out.add(_clip(ina ? a : b, ina ? b : a));
    }
    if (out.length < 3) return null;
    return [for (final c in out) _screen(c, size)];
  }

  /// The point between [inside] and [outside] (camera space) that sits on
  /// the near plane.
  static Vec3 _clip(Vec3 inside, Vec3 outside) {
    final t = (inside.z - near) / (inside.z - outside.z);
    return inside + (outside - inside) * t;
  }

  /// The ray from the eye through screen point [s] on a viewport of [size].
  ({Vec3 from, Vec3 dir}) ray(Offset s, Size size) {
    final b = basis;
    final f = focal(size);
    final dir =
        b.forward +
        b.right * ((s.dx - size.width / 2) / f) +
        b.up * ((size.height / 2 - s.dy) / f);
    return (from: eye, dir: dir.normalized);
  }

  /// Where the ray through [s] meets the horizontal plane at height [z],
  /// or null if it runs away from it.
  Vec3? onPlane(Offset s, Size size, double z) {
    final r = ray(s, size);
    if (r.dir.z.abs() < 1e-9) return null;
    final t = (z - r.from.z) / r.dir.z;
    if (t <= 0) return null;
    return r.from + r.dir * t;
  }

  /// Orbits by a screen drag of [delta] pixels.
  void orbit(Offset delta) {
    yaw = (yaw + delta.dx * 0.4) % 360;
    pitch = (pitch + delta.dy * 0.3).clamp(-10.0, 89.9);
  }

  /// Moves the target by a screen drag of [delta] pixels, so the room
  /// follows the finger.
  void pan(Offset delta, Size size) {
    final b = basis;
    final k = distance / focal(size);
    target = target - b.right * (delta.dx * k) + b.up * (delta.dy * k);
  }

  /// Zooms by [factor] (above 1 moves closer).
  void zoom(double factor) {
    distance = (distance / factor).clamp(1.0, 200.0);
  }

  /// Frames [min]–[max] for a viewport of [size].
  void frame(Vec3 min, Vec3 max, Size size) {
    target = (min + max) * 0.5;
    final radius = (max - min).length / 2;
    final aspect = size.height <= 0 ? 1.0 : size.width / size.height;
    final half = _rad(fovDeg) / 2;
    final halfH = math.atan(math.tan(half) * math.min(1.0, aspect));
    distance = (radius / math.sin(halfH) * 1.02).clamp(1.0, 200.0);
  }

  static double _rad(double deg) => deg * math.pi / 180;
}
