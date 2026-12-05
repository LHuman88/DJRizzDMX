import 'dart:math' as math;

import '../fixtures/limits.dart';
import 'geometry.dart';
import 'venue.dart';

/// One fixture as the venue brief sees it.
class VenueBriefFixture {
  const VenueBriefFixture({
    required this.id,
    required this.label,
    required this.model,
    required this.canMove,
    this.placement,
    this.limits = PanTiltLimits.none,
  });

  final String id;
  final String label;

  /// Display name of the fixture model, e.g. "ADJ Hydro Beam X12".
  final String model;

  /// True for moving heads (the fixture has pan and tilt).
  final bool canMove;

  /// Where it sits, or null if it hasn't been placed in the venue yet.
  final FixturePlacement? placement;

  /// The pan/tilt limits set on the Patch page.
  final PanTiltLimits limits;
}

/// The room and where each fixture sits, as plain JSON for an AI lighting
/// designer (AI Busk) or any other tool that plans looks from geometry.
///
/// Everything is in metres in venue axes: origin on the floor at the front
/// centre of the DJ booth, x to the DJ's right, y forward into the room,
/// z up. Numbers are rounded to centimetres so the prompt stays short.
abstract final class VenueBrief {
  static Map<String, dynamic> describe(
    Venue venue,
    List<VenueBriefFixture> fixtures,
  ) {
    final size = venue.roomSize;
    final aimPoints = venue.aimTestPoints;
    return {
      if (venue.name.isNotEmpty) 'name': venue.name,
      'units': 'metres',
      'axes': 'origin on the floor at the front centre of the DJ booth; '
          'x to the DJ\'s right, y forward into the room, z up',
      if (size != null)
        'room': {
          'width': _r(size.width),
          'depth': _r(size.depth),
          'height': _r(size.height),
          'backWallBehindDj': _r(size.behindDj),
        },
      'surfaces': [
        for (final s in venue.surfaces)
          {
            'id': s.id,
            'name': s.name,
            'kind': s.kind.name,
            'centre': _v(s.centre),
            'size': [_r(s.width), _r(s.height)],
          },
      ],
      if (venue.zones.isNotEmpty)
        'zones': [
          for (final z in venue.zones)
            {
              'id': z.id,
              'name': z.name,
              'kind': z.kind.name,
              'min': _v(z.min),
              'max': _v(z.max),
            },
        ],
      if (venue.points.isNotEmpty)
        'points': [
          for (final p in venue.points)
            {
              'id': p.id,
              'name': p.name,
              'at': _v(p.point),
              if (p.radius > 0) 'objectRadius': _r(p.radius),
            },
        ],
      'aimPoints': [
        for (final a in aimPoints)
          {'id': a.id, 'label': a.label, 'at': _v(a.point)},
      ],
      'fixtures': [
        for (final f in fixtures) _fixture(venue, f, aimPoints),
      ],
    };
  }

  static Map<String, dynamic> _fixture(
    Venue venue,
    VenueBriefFixture f,
    List<AimPoint> aimPoints,
  ) {
    final p = f.placement;
    final base = {
      'id': f.id,
      'label': f.label,
      'model': f.model,
      'canMove': f.canMove,
    };
    if (p == null) return {...base, 'placed': false};
    final o = p.orientation;
    final mount = o.pitch == 0 && o.roll == 0
        ? 'upright'
        : o.pitch == 0 && o.roll == 180
            ? 'hung'
            : 'custom';
    // Where the fixture's own front faces, as a compass heading.
    final front = o.toVenue(const Vec3(0, 1, 0));
    final heading = _deg(math.atan2(front.x, front.y));
    return {
      ...base,
      'placed': true,
      'position': _v(p.position),
      'mount': mount,
      'heading': _r((heading + 360) % 360, 1),
      if (mount == 'custom') 'orientation': o.toJson(),
      if (f.canMove) ...{
        'panRangeDeg': p.panRangeDeg,
        'tiltRangeDeg': p.tiltRangeDeg,
        'reaches': [
          for (final a in aimPoints)
            if (p.aimAt(a.point, limits: f.limits) != null) a.id,
        ],
      },
      'throwTo': {
        for (final s in venue.surfaces)
          if (_throw(p.position, s) case final d?) s.id: _r(d),
      },
    };
  }

  /// Distance from [from] to the centre of [s], when [from] is on its lit
  /// (room) side.
  static double? _throw(Vec3 from, VenueSurface s) {
    final d = s.centre - from;
    if (d.dot(s.normal) >= 0) return null;
    return d.length;
  }

  static double _r(double v, [int places = 2]) {
    final k = math.pow(10, places);
    return (v * k).round() / k;
  }

  static List<double> _v(Vec3 v) => [_r(v.x), _r(v.y), _r(v.z)];

  static double _deg(double rad) => rad * 180 / math.pi;
}
