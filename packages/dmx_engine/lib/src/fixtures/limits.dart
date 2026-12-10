/// Soft limits on where a moving head may point, per fixture.
///
/// Values use the same normalised 0–1 units as the programmer's pan and tilt
/// (0.5 is the middle of the travel), before any pan/tilt invert in the
/// patch. The renderer clamps every pan/tilt it outputs to these limits, and
/// aiming never picks a position outside them.
///
/// By default the allowed area is a rectangle: one pan range and one tilt
/// range. Adding [tiltCurve] points makes the allowed tilt depend on pan
/// (for example down onto the floor over the stage, but above head height
/// over the dance floor): between points the tilt range is interpolated in
/// a straight line, and beyond the first or last point it holds that
/// point's range. Everything that checks limits asks [tiltRangeAt], so the
/// renderer, controls, pad drawing and aiming all follow the curve.
class PanTiltLimits {
  const PanTiltLimits({
    this.panMin = 0,
    this.panMax = 1,
    this.tiltMin = 0,
    this.tiltMax = 1,
    this.tiltCurve = const [],
  });

  /// No limits: the full travel on both axes.
  static const none = PanTiltLimits();

  final double panMin;
  final double panMax;
  final double tiltMin;
  final double tiltMax;

  /// Tilt limits as a function of pan, sorted by pan. Empty means the flat
  /// [tiltMin]–[tiltMax] range at every pan.
  final List<TiltPoint> tiltCurve;

  bool get hasCurve => tiltCurve.isNotEmpty;

  /// True when this allows the full travel.
  bool get isNone =>
      panMin <= 0 &&
      panMax >= 1 &&
      tiltMin <= 0 &&
      tiltMax >= 1 &&
      tiltCurve.isEmpty;

  /// The allowed pan range.
  ({double min, double max}) get panRange => _ordered(panMin, panMax);

  /// The allowed tilt range at [pan]: the flat range, or the curve
  /// interpolated at [pan].
  ({double min, double max}) tiltRangeAt(double pan) {
    final c = tiltCurve;
    if (c.isEmpty) return _ordered(tiltMin, tiltMax);
    if (pan <= c.first.pan) return _ordered(c.first.min, c.first.max);
    if (pan >= c.last.pan) return _ordered(c.last.min, c.last.max);
    for (var i = 0; i < c.length - 1; i++) {
      final a = c[i], b = c[i + 1];
      if (pan > b.pan) continue;
      final span = b.pan - a.pan;
      final t = span <= 0 ? 0.0 : (pan - a.pan) / span;
      return _ordered(
        a.min + (b.min - a.min) * t,
        a.max + (b.max - a.max) * t,
      );
    }
    return _ordered(c.last.min, c.last.max);
  }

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
    List<TiltPoint>? tiltCurve,
  }) =>
      PanTiltLimits(
        panMin: panMin ?? this.panMin,
        panMax: panMax ?? this.panMax,
        tiltMin: tiltMin ?? this.tiltMin,
        tiltMax: tiltMax ?? this.tiltMax,
        tiltCurve: tiltCurve == null ? this.tiltCurve : sortCurve(tiltCurve),
      );

  /// [points] sorted by pan.
  static List<TiltPoint> sortCurve(List<TiltPoint> points) =>
      List.unmodifiable([...points]..sort((a, b) => a.pan.compareTo(b.pan)));

  /// `{"pan": [min, max], "tilt": [min, max]}`, plus
  /// `"tiltCurve": [{"pan": p, "min": a, "max": b}, …]` when there is one.
  Map<String, dynamic> toJson() => {
        'pan': [panMin, panMax],
        'tilt': [tiltMin, tiltMax],
        if (tiltCurve.isNotEmpty)
          'tiltCurve': [for (final p in tiltCurve) p.toJson()],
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
    final curve = json['tiltCurve'];
    if (curve != null && curve is! List) {
      throw FormatException('Expected tiltCurve: [...], got $curve');
    }
    return PanTiltLimits(
      panMin: pMin,
      panMax: pMax,
      tiltMin: tMin,
      tiltMax: tMax,
      tiltCurve: sortCurve([
        for (final p in (curve as List? ?? const []))
          TiltPoint.fromJson(p as Map),
      ]),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PanTiltLimits &&
      other.panMin == panMin &&
      other.panMax == panMax &&
      other.tiltMin == tiltMin &&
      other.tiltMax == tiltMax &&
      _listEq(other.tiltCurve, tiltCurve);

  @override
  int get hashCode =>
      Object.hash(panMin, panMax, tiltMin, tiltMax, Object.hashAll(tiltCurve));

  @override
  String toString() => 'PanTiltLimits(pan $panMin–$panMax, tilt '
      '$tiltMin–$tiltMax${hasCurve ? ', ${tiltCurve.length} curve points' : ''})';
}

/// One point of a pan-dependent tilt limit: at pan [pan], tilt may go from
/// [min] to [max]. All 0–1, in the same units as [PanTiltLimits].
class TiltPoint {
  const TiltPoint({required this.pan, required this.min, required this.max});

  final double pan;
  final double min;
  final double max;

  TiltPoint copyWith({double? pan, double? min, double? max}) => TiltPoint(
        pan: pan ?? this.pan,
        min: min ?? this.min,
        max: max ?? this.max,
      );

  Map<String, dynamic> toJson() => {'pan': pan, 'min': min, 'max': max};

  factory TiltPoint.fromJson(Map json) {
    double n(String k) {
      final v = json[k];
      if (v is! num || !v.isFinite || v < 0 || v > 1) {
        throw FormatException('tiltCurve $k must be 0–1, got $v');
      }
      return v.toDouble();
    }

    return TiltPoint(pan: n('pan'), min: n('min'), max: n('max'));
  }

  @override
  bool operator ==(Object other) =>
      other is TiltPoint &&
      other.pan == pan &&
      other.min == min &&
      other.max == max;

  @override
  int get hashCode => Object.hash(pan, min, max);
}

bool _listEq(List a, List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

({double min, double max}) _ordered(double a, double b) =>
    a <= b ? (min: a, max: b) : (min: b, max: a);
