/// Soft limits on where a moving head may point, per fixture.
///
/// Values use the same normalised 0–1 units as the programmer's pan and tilt
/// (0.5 is the middle of the travel), before any pan/tilt invert in the
/// patch. The renderer clamps every pan/tilt it outputs to these limits, and
/// aiming never picks a position outside them.
///
/// Today the allowed area is a rectangle: one pan range and one tilt range.
/// The model is built around [tiltRangeAt] so that curved limits, where the
/// allowed tilt depends on the pan angle, can be added later without
/// touching the renderer or aiming: a future `tiltCurve` (points of pan →
/// tilt min/max, interpolated between them) only changes [tiltRangeAt].
/// Files with a curve will need a new event schema version so that an older
/// app refuses them instead of silently dropping the curve.
class PanTiltLimits {
  const PanTiltLimits({
    this.panMin = 0,
    this.panMax = 1,
    this.tiltMin = 0,
    this.tiltMax = 1,
  });

  /// No limits: the full travel on both axes.
  static const none = PanTiltLimits();

  final double panMin;
  final double panMax;
  final double tiltMin;
  final double tiltMax;

  /// True when this allows the full travel.
  bool get isNone => panMin <= 0 && panMax >= 1 && tiltMin <= 0 && tiltMax >= 1;

  /// The allowed pan range.
  ({double min, double max}) get panRange => _ordered(panMin, panMax);

  /// The allowed tilt range at [pan]. Flat for now; a curve would vary it.
  ({double min, double max}) tiltRangeAt(double pan) =>
      _ordered(tiltMin, tiltMax);

  /// [pan] and [tilt] moved to the nearest allowed position: pan is clamped
  /// first, then tilt within the range allowed at that pan.
  ({double pan, double tilt}) clamp(double pan, double tilt) {
    final p = panRange;
    final cp = pan.clamp(p.min, p.max).toDouble();
    final t = tiltRangeAt(cp);
    return (pan: cp, tilt: tilt.clamp(t.min, t.max).toDouble());
  }

  /// Whether [pan], [tilt] is inside the limits (within [eps]).
  bool contains(double pan, double tilt, {double eps = 1e-9}) {
    final p = panRange;
    if (pan < p.min - eps || pan > p.max + eps) return false;
    final t = tiltRangeAt(pan);
    return tilt >= t.min - eps && tilt <= t.max + eps;
  }

  PanTiltLimits copyWith({
    double? panMin,
    double? panMax,
    double? tiltMin,
    double? tiltMax,
  }) =>
      PanTiltLimits(
        panMin: panMin ?? this.panMin,
        panMax: panMax ?? this.panMax,
        tiltMin: tiltMin ?? this.tiltMin,
        tiltMax: tiltMax ?? this.tiltMax,
      );

  /// `{"pan": [min, max], "tilt": [min, max]}`. A future curve would add
  /// `"tiltCurve": [{"pan": p, "min": a, "max": b}, …]` alongside.
  Map<String, dynamic> toJson() => {
        'pan': [panMin, panMax],
        'tilt': [tiltMin, tiltMax],
      };

  factory PanTiltLimits.fromJson(Map json) {
    (double, double) pair(String key) {
      final v = json[key];
      if (v == null) return (0, 1);
      if (v is! List || v.length != 2) {
        throw FormatException('Expected $key: [min, max], got $v');
      }
      double n(Object? x) {
        final d = (x as num).toDouble();
        if (!d.isFinite || d < 0 || d > 1) {
          throw FormatException('$key limit $d is outside 0–1');
        }
        return d;
      }

      return (n(v[0]), n(v[1]));
    }

    final (pMin, pMax) = pair('pan');
    final (tMin, tMax) = pair('tilt');
    return PanTiltLimits(
      panMin: pMin,
      panMax: pMax,
      tiltMin: tMin,
      tiltMax: tMax,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PanTiltLimits &&
      other.panMin == panMin &&
      other.panMax == panMax &&
      other.tiltMin == tiltMin &&
      other.tiltMax == tiltMax;

  @override
  int get hashCode => Object.hash(panMin, panMax, tiltMin, tiltMax);

  @override
  String toString() =>
      'PanTiltLimits(pan $panMin–$panMax, tilt $tiltMin–$tiltMax)';
}

({double min, double max}) _ordered(double a, double b) =>
    a <= b ? (min: a, max: b) : (min: b, max: a);
