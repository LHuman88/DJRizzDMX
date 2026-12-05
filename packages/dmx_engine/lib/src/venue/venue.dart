import 'dart:math' as math;

import '../fixtures/limits.dart';
import 'geometry.dart';

/// What a venue surface is, so aiming can pick "the back wall" or "the
/// floor" by meaning rather than by id.
enum SurfaceKind { floor, wall, ceiling, stage, screen, other }

/// A flat rectangle in the venue: a wall, the floor, a ceiling, a stage
/// front. Corners are [origin], origin + [u], origin + [v] and
/// origin + u + v. The side that faces [normal] (u × v) is the lit side.
class VenueSurface {
  const VenueSurface({
    required this.id,
    required this.name,
    required this.kind,
    required this.origin,
    required this.u,
    required this.v,
  });

  final String id;
  final String name;
  final SurfaceKind kind;
  final Vec3 origin;
  final Vec3 u;
  final Vec3 v;

  Vec3 get normal => u.cross(v).normalized;
  Vec3 get centre => origin + u * 0.5 + v * 0.5;
  double get width => u.length;
  double get height => v.length;

  /// The point at fractions ([a], [b]) along [u] and [v]: (0.5, 0.5) is the
  /// centre, (0, 0) the origin corner.
  Vec3 pointAt(double a, double b) => origin + u * a + v * b;

  /// Where a ray from [from] along [dir] hits this surface, as distance
  /// along the ray, or null if it misses or runs parallel.
  double? intersect(Vec3 from, Vec3 dir) {
    final n = u.cross(v);
    final denom = dir.dot(n);
    if (denom.abs() < 1e-12) return null;
    final t = (origin - from).dot(n) / denom;
    if (t <= 1e-9) return null;
    final hit = from + dir * t;
    final rel = hit - origin;
    final a = rel.dot(u) / u.dot(u);
    final b = rel.dot(v) / v.dot(v);
    const eps = 1e-9;
    if (a < -eps || a > 1 + eps || b < -eps || b > 1 + eps) return null;
    return t;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'origin': origin.toJson(),
        'u': u.toJson(),
        'v': v.toJson(),
      };

  factory VenueSurface.fromJson(Map json) => VenueSurface(
        id: json['id'] as String,
        name: json['name'] as String,
        kind: _enumByName(SurfaceKind.values, json['kind'], SurfaceKind.other),
        origin: Vec3.fromJson(json['origin']),
        u: Vec3.fromJson(json['u']),
        v: Vec3.fromJson(json['v']),
      );
}

/// Why a region of the venue matters to the lights.
enum ZoneKind {
  /// Where the crowd stands. Future safety: keep beams out of eye level here.
  audience,

  /// The DJ booth or stage.
  stage,

  /// Never put a beam here (a mirror, a doorway, the bride's table).
  keepOut,
}

/// An axis-aligned box in the venue, from [min] to [max] corners.
class VenueZone {
  const VenueZone({
    required this.id,
    required this.name,
    required this.kind,
    required this.min,
    required this.max,
  });

  final String id;
  final String name;
  final ZoneKind kind;
  final Vec3 min;
  final Vec3 max;

  bool contains(Vec3 p) =>
      p.x >= min.x &&
      p.x <= max.x &&
      p.y >= min.y &&
      p.y <= max.y &&
      p.z >= min.z &&
      p.z <= max.z;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'min': min.toJson(),
        'max': max.toJson(),
      };

  factory VenueZone.fromJson(Map json) => VenueZone(
        id: json['id'] as String,
        name: json['name'] as String,
        kind: _enumByName(ZoneKind.values, json['kind'], ZoneKind.keepOut),
        min: Vec3.fromJson(json['min']),
        max: Vec3.fromJson(json['max']),
      );
}

/// A named spot in the room that the show is built around: the dance
/// floor centre, the stage, where the presenter stands, the mirror ball.
/// Used as an aim test and calibration target, and told to AI Busk.
///
/// A point with a [radius] is an object in the air (a mirror ball, a
/// presenter): a beam that passes through it stops there, so focus is set
/// for the object rather than the wall behind it.
class VenuePoint {
  const VenuePoint({
    required this.id,
    required this.name,
    required this.point,
    this.radius = 0,
  });

  final String id;
  final String name;
  final Vec3 point;

  /// Metres. Zero for a spot on a surface (floor, stage).
  final double radius;

  VenuePoint copyWith({String? name, Vec3? point, double? radius}) =>
      VenuePoint(
        id: id,
        name: name ?? this.name,
        point: point ?? this.point,
        radius: radius ?? this.radius,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'point': point.toJson(),
        if (radius > 0) 'radius': radius,
      };

  factory VenuePoint.fromJson(Map json) => VenuePoint(
        id: json['id'] as String,
        name: json['name'] as String,
        point: Vec3.fromJson(json['point']),
        radius: (json['radius'] as num? ?? 0).toDouble(),
      );

  /// Where these start in a box room [width] × [depth] × [height] with
  /// the back wall [behindDj] behind the DJ: the dance floor in the middle
  /// of the room, the stage to the DJ's left, the presenter to the DJ's
  /// right (chest height), the mirror ball over the dance floor.
  static List<VenuePoint> defaults({
    required double width,
    required double depth,
    required double height,
    double behindDj = 1,
  }) {
    final mid = math.max(1.0, depth / 2 - behindDj);
    final w = width / 2;
    return [
      VenuePoint(
          id: 'dance-floor',
          name: 'Dance floor center',
          point: Vec3(0, mid, 0)),
      VenuePoint(
          id: 'stage',
          name: 'Stage center',
          point: Vec3(-w / 2, math.min(2.5, mid), 0)),
      VenuePoint(
          id: 'presenter',
          name: 'Presenter center',
          point: Vec3(w / 2, math.min(2, mid), 1.3),
          radius: 0.3),
      VenuePoint(
          id: 'mirror-ball',
          name: 'Mirror ball',
          point: Vec3(0, mid, math.max(0.5, height - 0.6)),
          radius: 0.2),
    ];
  }
}

/// How far a beam travels before it lands on something: a surface, or a
/// [VenuePoint] object (mirror ball, presenter) in its way.
class BeamTarget {
  const BeamTarget(this.id, this.name, this.distance);

  /// A surface id, or `point:<id>` for a [VenuePoint].
  final String id;
  final String name;

  /// Metres from the fixture's pivot.
  final double distance;
}

/// Where a beam lands.
class SurfaceHit {
  const SurfaceHit(this.surface, this.point, this.distance);
  final VenueSurface surface;
  final Vec3 point;

  /// Throw distance from the fixture's pivot, in metres.
  final double distance;
}

/// The room: its surfaces and zones. Fixture placements live with each
/// fixture in the event file.
class Venue {
  const Venue({
    this.name = '',
    this.surfaces = const [],
    this.zones = const [],
    this.points = const [],
  });

  /// A plain box room [width] × [depth] × [height] metres. The DJ reference
  /// point (origin) is centred left-to-right, [behindDj] metres in front of
  /// the back wall.
  factory Venue.room({
    String name = '',
    required double width,
    required double depth,
    required double height,
    double behindDj = 1,
    List<VenuePoint>? points,
  }) {
    final x0 = -width / 2, x1 = width / 2;
    final y0 = -behindDj, y1 = depth - behindDj;
    return Venue(
        name: name,
        points: points ??
            VenuePoint.defaults(
              width: width,
              depth: depth,
              height: height,
              behindDj: behindDj,
            ),
        surfaces: [
          // Each surface is wound so its normal faces into the room.
          VenueSurface(
              id: 'floor',
              name: 'Floor',
              kind: SurfaceKind.floor,
              origin: Vec3(x0, y0, 0),
              u: Vec3(width, 0, 0),
              v: Vec3(0, depth, 0)),
          VenueSurface(
              id: 'ceiling',
              name: 'Ceiling',
              kind: SurfaceKind.ceiling,
              origin: Vec3(x0, y0, height),
              u: Vec3(0, depth, 0),
              v: Vec3(width, 0, 0)),
          VenueSurface(
              id: 'wall-front',
              name: 'Front wall (facing the DJ)',
              kind: SurfaceKind.wall,
              origin: Vec3(x0, y1, 0),
              u: Vec3(width, 0, 0),
              v: Vec3(0, 0, height)),
          VenueSurface(
              id: 'wall-back',
              name: 'Back wall (behind the DJ)',
              kind: SurfaceKind.wall,
              origin: Vec3(x0, y0, 0),
              u: Vec3(0, 0, height),
              v: Vec3(width, 0, 0)),
          VenueSurface(
              id: 'wall-left',
              name: 'Left wall',
              kind: SurfaceKind.wall,
              origin: Vec3(x0, y0, 0),
              u: Vec3(0, depth, 0),
              v: Vec3(0, 0, height)),
          VenueSurface(
              id: 'wall-right',
              name: 'Right wall',
              kind: SurfaceKind.wall,
              origin: Vec3(x1, y0, 0),
              u: Vec3(0, 0, height),
              v: Vec3(0, depth, 0)),
        ]);
  }

  final String name;
  final List<VenueSurface> surfaces;
  final List<VenueZone> zones;

  /// Named spots in the room (see [VenuePoint]).
  final List<VenuePoint> points;

  VenuePoint? point(String id) => points.where((p) => p.id == id).firstOrNull;

  /// Width, depth and height if this venue is a box from [Venue.room].
  ({double width, double depth, double height, double behindDj})? get roomSize {
    final floor = surface('floor');
    final ceiling = surface('ceiling');
    if (floor == null || ceiling == null) return null;
    return (
      width: floor.u.length,
      depth: floor.v.length,
      height: ceiling.origin.z,
      behindDj: -floor.origin.y,
    );
  }

  /// Named points to aim a test beam at: the centre of the floor, ceiling
  /// and each wall, then the four upper corners of a box room, then the
  /// venue's own [points] (ids `point:<id>`). Surfaces the
  /// venue lacks are left out, and corners need a [Venue.room] box.
  List<AimPoint> get aimTestPoints {
    final points = <AimPoint>[];
    for (final (sid, label) in const [
      ('floor', 'Floor center'),
      ('ceiling', 'Ceiling center'),
      ('wall-front', 'Front wall center'),
      ('wall-back', 'Back wall center'),
      ('wall-left', 'Left wall center'),
      ('wall-right', 'Right wall center'),
    ]) {
      if (surface(sid) case final s?) {
        points.add(AimPoint(sid, label, s.centre));
      }
    }
    if (roomSize case final r?) {
      final x0 = -r.width / 2, x1 = r.width / 2;
      final y0 = -r.behindDj, y1 = r.depth - r.behindDj;
      points.addAll([
        AimPoint('corner-fl', 'FL upper corner', Vec3(x0, y1, r.height)),
        AimPoint('corner-fr', 'FR upper corner', Vec3(x1, y1, r.height)),
        AimPoint('corner-bl', 'BL upper corner', Vec3(x0, y0, r.height)),
        AimPoint('corner-br', 'BR upper corner', Vec3(x1, y0, r.height)),
      ]);
    }
    for (final p in this.points) {
      points.add(AimPoint('point:${p.id}', p.name, p.point));
    }
    return points;
  }

  VenueSurface? surface(String id) {
    for (final s in surfaces) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// The first surface a ray from [from] along [dir] hits.
  SurfaceHit? raycast(Vec3 from, Vec3 dir) {
    SurfaceHit? best;
    for (final s in surfaces) {
      final t = s.intersect(from, dir);
      if (t != null && (best == null || t < best.distance)) {
        best = SurfaceHit(s, from + dir * t, t);
      }
    }
    return best;
  }

  /// How far a ray from [from] along [dir] goes before it lands: on a
  /// surface, or on a [VenuePoint] object with a radius that is in the way.
  BeamTarget? throwTo(Vec3 from, Vec3 dir) {
    final hit = raycast(from, dir);
    BeamTarget? best = hit == null
        ? null
        : BeamTarget(hit.surface.id, hit.surface.name, hit.distance);
    final d = dir.normalized;
    for (final p in points) {
      if (p.radius <= 0) continue;
      final rel = p.point - from;
      final t = rel.dot(d);
      if (t <= 0) continue;
      final miss = (rel - d * t).length;
      if (miss > p.radius) continue;
      if (best == null || t < best.distance) {
        best = BeamTarget('point:${p.id}', p.name, t);
      }
    }
    return best;
  }

  Venue copyWith({
    String? name,
    List<VenueSurface>? surfaces,
    List<VenueZone>? zones,
    List<VenuePoint>? points,
  }) =>
      Venue(
        name: name ?? this.name,
        surfaces: surfaces ?? this.surfaces,
        zones: zones ?? this.zones,
        points: points ?? this.points,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'units': 'm',
        'axes': 'x=right,y=forward,z=up',
        'surfaces': [for (final s in surfaces) s.toJson()],
        'zones': [for (final z in zones) z.toJson()],
        if (points.isNotEmpty) 'points': [for (final p in points) p.toJson()],
      };

  factory Venue.fromJson(Map json) {
    final units = json['units'] ?? 'm';
    if (units != 'm') {
      throw FormatException('Venue units must be metres, got "$units"');
    }
    final venue = Venue(
      name: json['name'] as String? ?? '',
      surfaces: [
        for (final s in (json['surfaces'] as List? ?? const []))
          VenueSurface.fromJson(s as Map),
      ],
      zones: [
        for (final z in (json['zones'] as List? ?? const []))
          VenueZone.fromJson(z as Map),
      ],
      points: [
        for (final p in (json['points'] as List? ?? const []))
          VenuePoint.fromJson(p as Map),
      ],
    );
    // Files from before room points get the default ones.
    if (json['points'] == null) {
      if (venue.roomSize case final r?) {
        return venue.copyWith(
          points: VenuePoint.defaults(
            width: r.width,
            depth: r.depth,
            height: r.height,
            behindDj: r.behindDj,
          ),
        );
      }
    }
    return venue;
  }
}

/// A named place in the venue to aim at, such as a wall's centre or an
/// upper corner. Front is the wall the DJ faces; left and right are as the
/// DJ sees them.
class AimPoint {
  const AimPoint(this.id, this.label, this.point);
  final String id;
  final String label;
  final Vec3 point;
}

/// A pan/tilt pair in the engine's normalised 0–1 units (0.5 is the middle
/// of the fixture's range).
typedef PanTilt = ({double pan, double tilt});

/// Where one fixture sits in the venue, which way it faces, and how its
/// pan/tilt DMX values map to real angles. This is what lets the app (and
/// later an AI designer) aim a beam at a point in the room.
class FixturePlacement {
  const FixturePlacement({
    required this.position,
    this.orientation = const FixtureOrientation(),
    this.panZero = 0.5,
    this.tiltZero = 0.5,
    this.panRangeDeg = 540,
    this.tiltRangeDeg = 270,
    this.panReversed = false,
    this.tiltReversed = false,
  });

  /// The pivot point where the pan and tilt axes cross, in metres.
  final Vec3 position;

  /// The base's mounting: yaw is the zero heading, the venue direction the
  /// fixture's front faces.
  final FixtureOrientation orientation;

  /// Zero azimuth: the pan value (0–1) at which the head faces the
  /// fixture's front, so a beam tilted forward travels along the zero
  /// heading.
  final double panZero;

  /// Zero tilt: the tilt value (0–1) at which the beam points straight out
  /// of the head along the base axis (straight up on an upright fixture,
  /// straight down when hung).
  final double tiltZero;

  /// Full mechanical pan and tilt travel across DMX 0–255 (or 0–65535).
  final double panRangeDeg;
  final double tiltRangeDeg;

  /// Set when increasing pan turns the head counter-clockwise seen from the
  /// base's top, or when increasing tilt swings the beam towards the back.
  final bool panReversed;
  final bool tiltReversed;

  /// The beam's direction in venue axes at normalised [pan] and [tilt].
  Vec3 beamDirection(double pan, double tilt) {
    final p = _rad((pan - panZero) * panRangeDeg * (panReversed ? -1 : 1));
    final t = _rad((tilt - tiltZero) * tiltRangeDeg * (tiltReversed ? -1 : 1));
    final local = Vec3(
      math.sin(t) * math.sin(p),
      math.sin(t) * math.cos(p),
      math.cos(t),
    );
    return orientation.toVenue(local);
  }

  /// The pan/tilt that points the beam at [target], or null if it is out of
  /// reach. Moving heads can reach most points two ways (pan one way and
  /// tilt forward, or pan 180° round and tilt back).
  ///
  /// Without [from] this picks the natural one, the way a person would aim:
  /// pan turns the head to face the target (the smallest turn from pan
  /// zero) and tilt leans forward from the base axis. The answer depends
  /// only on the target, so the same aim button always gives the same pan
  /// and tilt. The flipped solution is used only when the natural one is
  /// outside the travel or [limits].
  ///
  /// With [from] (smooth moves and sweeps) it picks whichever solution is
  /// the shortest move from there.
  /// Positions outside [limits] are never picked; if no solution is inside
  /// them the target counts as out of reach.
  PanTilt? aimAt(
    Vec3 target, {
    PanTilt? from,
    PanTiltLimits limits = PanTiltLimits.none,
  }) {
    final rel = target - position;
    if (rel.length < 1e-9) return null;
    final local = orientation.toFixture(rel.normalized);
    final t0 = _deg(math.acos(local.z.clamp(-1.0, 1.0)));
    final straight = t0 < 1e-6 || t0 > 180 - 1e-6;
    final p0 = straight
        ? (from == null ? 0.0 : _panDeg(from.pan))
        : _deg(math.atan2(local.x, local.y));

    final candidates = <PanTilt>[];
    for (final (pBase, t) in [(p0, t0), (p0 + 180, -t0)]) {
      for (var k = -3; k <= 3; k++) {
        final pan = _panNorm(pBase + 360 * k);
        final tilt = _tiltNorm(t);
        const eps = 1e-9;
        if (pan >= -eps && pan <= 1 + eps && tilt >= -eps && tilt <= 1 + eps) {
          final c = (pan: pan.clamp(0.0, 1.0), tilt: tilt.clamp(0.0, 1.0));
          if (limits.contains(c.pan, c.tilt, eps: 1e-6)) candidates.add(c);
        }
      }
    }
    if (candidates.isEmpty) return null;
    double cost(PanTilt c) {
      if (from != null) {
        return (c.pan - from.pan).abs() * panRangeDeg +
            (c.tilt - from.tilt).abs() * tiltRangeDeg;
      }
      // Natural aim: tilt leaning forward beats any pan saving, then the
      // smallest pan turn from zero, then (for an exact tie, such as a
      // target straight behind) the lower pan value.
      final backwards = _tiltDeg(c.tilt) < -1e-6 ? 1e6 : 0.0;
      return backwards + _panDeg(c.pan).abs() + c.pan * 1e-6;
    }

    candidates.sort((a, b) => cost(a).compareTo(cost(b)));
    return candidates.first;
  }

  /// Where the beam lands in [venue] at [pan] and [tilt].
  SurfaceHit? hit(Venue venue, double pan, double tilt) =>
      venue.raycast(position, beamDirection(pan, tilt));

  double _panDeg(double pan) =>
      (pan - panZero) * panRangeDeg * (panReversed ? -1 : 1);
  double _tiltDeg(double tilt) =>
      (tilt - tiltZero) * tiltRangeDeg * (tiltReversed ? -1 : 1);
  double _panNorm(double deg) =>
      panZero + deg * (panReversed ? -1 : 1) / panRangeDeg;
  double _tiltNorm(double deg) =>
      tiltZero + deg * (tiltReversed ? -1 : 1) / tiltRangeDeg;

  FixturePlacement copyWith({
    Vec3? position,
    FixtureOrientation? orientation,
    double? panZero,
    double? tiltZero,
    double? panRangeDeg,
    double? tiltRangeDeg,
    bool? panReversed,
    bool? tiltReversed,
  }) =>
      FixturePlacement(
        position: position ?? this.position,
        orientation: orientation ?? this.orientation,
        panZero: panZero ?? this.panZero,
        tiltZero: tiltZero ?? this.tiltZero,
        panRangeDeg: panRangeDeg ?? this.panRangeDeg,
        tiltRangeDeg: tiltRangeDeg ?? this.tiltRangeDeg,
        panReversed: panReversed ?? this.panReversed,
        tiltReversed: tiltReversed ?? this.tiltReversed,
      );

  Map<String, dynamic> toJson() => {
        'position': position.toJson(),
        'orientation': orientation.toJson(),
        'panZero': panZero,
        'tiltZero': tiltZero,
        'panRangeDeg': panRangeDeg,
        'tiltRangeDeg': tiltRangeDeg,
        if (panReversed) 'panReversed': true,
        if (tiltReversed) 'tiltReversed': true,
      };

  factory FixturePlacement.fromJson(Map json) => FixturePlacement(
        position: Vec3.fromJson(json['position']),
        orientation: json['orientation'] == null
            ? const FixtureOrientation()
            : FixtureOrientation.fromJson(json['orientation'] as Map),
        panZero: (json['panZero'] as num? ?? 0.5).toDouble(),
        tiltZero: (json['tiltZero'] as num? ?? 0.5).toDouble(),
        panRangeDeg: (json['panRangeDeg'] as num? ?? 540).toDouble(),
        tiltRangeDeg: (json['tiltRangeDeg'] as num? ?? 270).toDouble(),
        panReversed: json['panReversed'] as bool? ?? false,
        tiltReversed: json['tiltReversed'] as bool? ?? false,
      );
}

/// Beam footprint helpers for keeping gobos tight as throw distance
/// changes. Per-fixture focus against throw is in `focus/focus_model.dart`.
abstract final class BeamMath {
  /// Diameter of the spot a beam of [beamAngleDeg] makes at [distance].
  static double spotDiameter(double beamAngleDeg, double distance) =>
      2 * distance * math.tan(_rad(beamAngleDeg) / 2);

  /// The beam angle that keeps a spot [diameter] wide at [distance].
  static double beamAngleFor(double diameter, double distance) =>
      _deg(2 * math.atan(diameter / (2 * distance)));
}

double _rad(double deg) => deg * math.pi / 180;
double _deg(double rad) => rad * 180 / math.pi;

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}
