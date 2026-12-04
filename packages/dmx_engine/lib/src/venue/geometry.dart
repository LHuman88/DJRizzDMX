import 'dart:math' as math;

/// A point or direction in venue space, in metres.
///
/// Venue axes (see docs/requirements.md, "Venue model"): origin on the floor
/// at a reference point you choose (by default the front centre of the DJ
/// booth), +X to the DJ's right when facing the room, +Y forward from the DJ
/// into the room, +Z up.
class Vec3 {
  const Vec3(this.x, this.y, this.z);

  static const zero = Vec3(0, 0, 0);

  final double x;
  final double y;
  final double z;

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double k) => Vec3(x * k, y * k, z * k);
  Vec3 operator -() => Vec3(-x, -y, -z);

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 cross(Vec3 o) =>
      Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);

  double get length => math.sqrt(dot(this));

  Vec3 get normalized {
    final l = length;
    if (l == 0) throw StateError('Cannot normalise a zero vector');
    return this * (1 / l);
  }

  double distanceTo(Vec3 o) => (this - o).length;

  List<double> toJson() => [x, y, z];

  factory Vec3.fromJson(Object? json) {
    if (json is! List || json.length != 3) {
      throw FormatException('Expected [x, y, z], got $json');
    }
    return Vec3(
      (json[0] as num).toDouble(),
      (json[1] as num).toDouble(),
      (json[2] as num).toDouble(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'Vec3($x, $y, $z)';
}

/// How a fixture's base sits in the venue, in degrees.
///
/// The fixture's own axes: +Y is its front (the side the display or logo
/// faces, which is where the head points at pan zero), +Z goes from the base
/// towards the head, +X is to its right. Rotations apply roll, then pitch,
/// then yaw:
///
/// * [yaw] (the fixture's zero heading): turns the front about venue +Z,
///   clockwise seen from above, like a compass. 0 faces +Y (into the room),
///   90 faces +X (DJ's right), 180 faces the DJ.
/// * [pitch]: tips the front up (positive) or down. A fixture on the back
///   wall with its base against the wall, head pointing into the room, is
///   pitch -90.
/// * [roll]: turns about the front axis. A fixture hung upside down from a
///   truss or T-bar is roll 180.
class FixtureOrientation {
  const FixtureOrientation({this.yaw = 0, this.pitch = 0, this.roll = 0});

  /// Standing on the floor or a stand, base down.
  const FixtureOrientation.upright([double yaw = 0]) : this(yaw: yaw);

  /// Hung upside down from a truss or T-bar.
  const FixtureOrientation.hung([double yaw = 0]) : this(yaw: yaw, roll: 180);

  final double yaw;
  final double pitch;
  final double roll;

  /// Row-major 3×3 rotation from fixture axes to venue axes.
  List<double> get matrix {
    final rz = _rotZ(-_rad(yaw));
    final rx = _rotX(_rad(pitch));
    final ry = _rotY(_rad(roll));
    return _mul(rz, _mul(rx, ry));
  }

  /// [v] in fixture axes, expressed in venue axes.
  Vec3 toVenue(Vec3 v) => _apply(matrix, v);

  /// [v] in venue axes, expressed in fixture axes.
  Vec3 toFixture(Vec3 v) => _apply(_transpose(matrix), v);

  Map<String, dynamic> toJson() => {'yaw': yaw, 'pitch': pitch, 'roll': roll};

  factory FixtureOrientation.fromJson(Map json) => FixtureOrientation(
        yaw: (json['yaw'] as num? ?? 0).toDouble(),
        pitch: (json['pitch'] as num? ?? 0).toDouble(),
        roll: (json['roll'] as num? ?? 0).toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      other is FixtureOrientation &&
      other.yaw == yaw &&
      other.pitch == pitch &&
      other.roll == roll;

  @override
  int get hashCode => Object.hash(yaw, pitch, roll);
}

double _rad(double deg) => deg * math.pi / 180;

List<double> _rotZ(double a) {
  final c = math.cos(a), s = math.sin(a);
  return [c, -s, 0, s, c, 0, 0, 0, 1];
}

List<double> _rotX(double a) {
  final c = math.cos(a), s = math.sin(a);
  return [1, 0, 0, 0, c, -s, 0, s, c];
}

List<double> _rotY(double a) {
  final c = math.cos(a), s = math.sin(a);
  return [c, 0, s, 0, 1, 0, -s, 0, c];
}

List<double> _mul(List<double> a, List<double> b) => [
      for (var r = 0; r < 3; r++)
        for (var c = 0; c < 3; c++)
          a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c],
    ];

List<double> _transpose(List<double> m) =>
    [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]];

Vec3 _apply(List<double> m, Vec3 v) => Vec3(
      m[0] * v.x + m[1] * v.y + m[2] * v.z,
      m[3] * v.x + m[4] * v.y + m[5] * v.z,
      m[6] * v.x + m[7] * v.y + m[8] * v.z,
    );
