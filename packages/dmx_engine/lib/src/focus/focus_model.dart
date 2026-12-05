import 'dart:math' as math;

import 'focus_optics.dart';

/// One calibration measurement: with the beam [distance] metres to the
/// surface, zoom and optical elements as in [optics], the image was sharp at
/// focus [focus] (0–1 of the focus channel).
class FocusPoint {
  const FocusPoint({
    required this.distance,
    required this.optics,
    required this.focus,
    this.label = '',
    this.at,
  });

  /// Throw distance in metres, pivot to where the beam lands.
  final double distance;
  final OpticalState optics;
  final double focus;

  /// Where it was taken, e.g. `Floor center` (for the user only).
  final String label;
  final DateTime? at;

  Map<String, dynamic> toJson() => {
        'distance': distance,
        ...optics.toJson(),
        'focus': focus,
        if (label.isNotEmpty) 'label': label,
        if (at != null) 'at': at!.toUtc().toIso8601String(),
      };

  factory FocusPoint.fromJson(Map json) => FocusPoint(
        distance: (json['distance'] as num).toDouble(),
        optics: OpticalState.fromJson(json),
        focus: (json['focus'] as num).toDouble(),
        label: json['label'] as String? ?? '',
        at: json['at'] == null ? null : DateTime.parse(json['at'] as String),
      );
}

/// A fixture's focus as a function of throw distance, zoom and what is in
/// the beam, fitted from [FocusPoint]s.
///
/// The lens of a projector has to move by roughly f²/d to stay sharp at
/// throw distance d, so focus is modelled as a straight line in 1/d. Zoom
/// moves the sharp point too, so the line can tilt and shift with zoom. Each
/// gobo wheel, prism and frost sits at its own place in the optics, so each
/// adds its own correction (an offset, and a slope once it has been
/// measured at two distances).
///
/// The model only uses what the points can support: one point gives a
/// fixed focus, two at different throws give the distance line, two at
/// different zooms add zoom, and so on. Because it is in metres, not in
/// pan/tilt, a calibration carries to every venue: the app works out the
/// throw from the venue and the aim, then asks the model.
class FocusModel {
  FocusModel({required this.profileKey, List<FocusPoint> points = const []})
      : points = List.unmodifiable(points);

  /// The fixture profile it was measured on. A model never applies to
  /// another model of light.
  final String profileKey;
  final List<FocusPoint> points;

  bool get isEmpty => points.isEmpty;

  /// Points needed before auto focus uses the model.
  static const minPoints = 2;

  /// True once the model has [minPoints] points.
  bool get isReady => points.length >= minPoints;

  /// Shortest throw the model takes; closer targets use this.
  static const minDistance = 0.5;

  /// Two points closer than this in 1/d (1/m) count as the same throw.
  static const _sameThrow = 0.01;

  late final _Fit? _fit = _Fit.of(points);

  /// The focus (0–1) that should be sharp at [distance] metres with
  /// [optics], or null with no points.
  double? predict(double distance, OpticalState optics) {
    final fit = _fit;
    if (fit == null) return null;
    return fit
        .predict(1 / math.max(distance, minDistance), optics)
        .clamp(0.0, 1.0);
  }

  /// Elements in [optics] the points never had, so their correction is
  /// unknown and the prediction may be off.
  Set<String> unmeasured(OpticalState optics) {
    final seen = {
      for (final p in points)
        for (final e in p.optics.elements.entries)
          if (e.value > 0.05) e.key
    };
    return {
      for (final e in optics.elements.entries)
        if (e.value > 0.05 && !seen.contains(e.key)) e.key
    };
  }

  /// Root-mean-square error of the fit over its own points, 0–1 of the
  /// focus channel (×255 for DMX steps). Zero with too few points to tell.
  double get rmsError {
    final fit = _fit;
    if (fit == null || points.length < 2) return 0;
    var sum = 0.0;
    for (final p in points) {
      final e = fit.predict(1 / math.max(p.distance, minDistance), p.optics) -
          p.focus;
      sum += e * e;
    }
    return math.sqrt(sum / points.length);
  }

  /// What the model can do so far, in words.
  List<String> get coverage {
    final fit = _fit;
    if (fit == null) return const [];
    return [
      if (fit.slope != null) 'throw distance',
      if (fit.zoom != null) 'zoom',
      if (fit.zoomSlope != null) 'zoom × distance',
      ...fit.offsets.keys,
    ];
  }

  /// The throw range the points cover, in metres.
  ({double min, double max})? get throwRange {
    if (points.isEmpty) return null;
    final d = points.map((p) => p.distance);
    return (min: d.reduce(math.min), max: d.reduce(math.max));
  }

  /// The correction an element adds at the middle of the measured throws,
  /// 0–1 of the focus channel, or null if it was never measured.
  double? correction(String elementId) => _fit?.offsets[elementId];

  /// This model with [p] added. A point with the same setup and throw as
  /// an existing one replaces it, so measuring again refines rather than
  /// piles up.
  FocusModel withPoint(FocusPoint p) {
    final u = 1 / math.max(p.distance, minDistance);
    final kept = [
      for (final q in points)
        if (!(q.optics.sameSetup(p.optics) &&
            (1 / math.max(q.distance, minDistance) - u).abs() < _sameThrow))
          q,
    ];
    return FocusModel(profileKey: profileKey, points: [...kept, p]);
  }

  FocusModel withoutPoint(int index) => FocusModel(
        profileKey: profileKey,
        points: [...points]..removeAt(index),
      );

  Map<String, dynamic> toJson() => {
        'profile': profileKey,
        'points': [for (final p in points) p.toJson()],
      };

  factory FocusModel.fromJson(Map json) => FocusModel(
        profileKey: json['profile'] as String,
        points: [
          for (final p in (json['points'] as List? ?? const []))
            FocusPoint.fromJson(p as Map),
        ],
      );
}

/// A least-squares fit of focus against 1/d, zoom and elements, using
/// only the terms the points can pin down.
class _Fit {
  _Fit._(this.uMean, this.zMean, this.coef, this.terms);

  final double uMean;
  final double zMean;
  final List<double> coef;
  final List<_Term> terms;

  double? _coefOf(_TermKind k, [String? element]) {
    for (final (i, t) in terms.indexed) {
      if (t.kind == k && t.element == element) return coef[i];
    }
    return null;
  }

  double? get slope => _coefOf(_TermKind.u);
  double? get zoom => _coefOf(_TermKind.z);
  double? get zoomSlope => _coefOf(_TermKind.uz);
  Map<String, double> get offsets => {
        for (final (i, t) in terms.indexed)
          if (t.kind == _TermKind.offset) t.element!: coef[i],
      };

  static _Fit? of(List<FocusPoint> points) {
    if (points.isEmpty) return null;
    final us = [for (final p in points) 1 / math.max(p.distance, 0.5)];
    final zs = [for (final p in points) p.optics.zoom];
    final uMean = us.reduce((a, b) => a + b) / us.length;
    final zMean = zs.reduce((a, b) => a + b) / zs.length;
    double spread(Iterable<double> v) =>
        v.isEmpty ? 0 : v.reduce(math.max) - v.reduce(math.min);

    final terms = <_Term>[const _Term(_TermKind.one)];
    final uVaries = spread(us) > FocusModel._sameThrow;
    final zVaries = spread(zs) > 0.05;
    if (uVaries) terms.add(const _Term(_TermKind.u));
    if (zVaries) terms.add(const _Term(_TermKind.z));
    if (uVaries && zVaries && points.length >= 4) {
      terms.add(const _Term(_TermKind.uz));
    }
    final count = <String, int>{};
    for (final p in points) {
      for (final e in p.optics.elements.entries) {
        if (e.value > 0.05) count[e.key] = (count[e.key] ?? 0) + 1;
      }
    }
    // An element in every point can't be told apart from the base line,
    // so it is part of it.
    final gobos = count.keys.where((k) => k.startsWith('gobo:')).toList()
      ..sort((a, b) => count[b]! - count[a]!);
    // With open-beam points the open beam is the base line and every gobo
    // wheel gets its own correction; without them the most measured wheel
    // is the reference.
    final hasOpen = points.any((p) => !p.optics.elements.entries
        .any((e) => e.key.startsWith('gobo:') && e.value > 0.05));
    final reference = hasOpen ? null : gobos.firstOrNull;
    final elements = [
      for (final e in count.keys)
        if (e != reference && count[e]! < points.length) e
    ]..sort();
    for (final e in elements) {
      terms.add(_Term(_TermKind.offset, e));
      final withIt = [
        for (final (i, p) in points.indexed)
          if ((p.optics.elements[e] ?? 0) > 0.05) us[i]
      ];
      // A slope of its own once it has been measured at two throws and
      // the base line is known too.
      if (uVaries && spread(withIt) > FocusModel._sameThrow) {
        terms.add(_Term(_TermKind.slope, e));
      }
    }

    final rows = [
      for (final (i, p) in points.indexed)
        [for (final t in terms) t.value(us[i] - uMean, p.optics, zMean)],
    ];
    final y = [for (final p in points) p.focus];
    final coef = _ridge(rows, y);
    return _Fit._(uMean, zMean, coef, terms);
  }

  double predict(double u, OpticalState optics) {
    var out = 0.0;
    for (final (i, t) in terms.indexed) {
      out += coef[i] * t.value(u - uMean, optics, zMean);
    }
    return out;
  }
}

enum _TermKind { one, u, z, uz, offset, slope }

class _Term {
  const _Term(this.kind, [this.element]);
  final _TermKind kind;
  final String? element;

  double value(double du, OpticalState o, double zMean) {
    final dz = o.zoom - zMean;
    final amount = element == null ? 0.0 : (o.elements[element] ?? 0);
    return switch (kind) {
      _TermKind.one => 1,
      _TermKind.u => du,
      _TermKind.z => dz,
      _TermKind.uz => du * dz,
      _TermKind.offset => amount,
      _TermKind.slope => amount * du,
    };
  }
}

/// Least squares with a tiny ridge on every term but the first, so terms
/// the points can't tell apart share out evenly instead of blowing up.
List<double> _ridge(List<List<double>> x, List<double> y) {
  final n = x.first.length;
  final a = List.generate(n, (_) => List.filled(n + 1, 0.0));
  for (var r = 0; r < x.length; r++) {
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        a[i][j] += x[r][i] * x[r][j];
      }
      a[i][n] += x[r][i] * y[r];
    }
  }
  for (var i = 1; i < n; i++) {
    a[i][i] += 1e-8;
  }
  // Gaussian elimination with partial pivoting.
  for (var c = 0; c < n; c++) {
    var pivot = c;
    for (var r = c + 1; r < n; r++) {
      if (a[r][c].abs() > a[pivot][c].abs()) pivot = r;
    }
    final tmp = a[c];
    a[c] = a[pivot];
    a[pivot] = tmp;
    final d = a[c][c];
    if (d.abs() < 1e-15) continue;
    for (var r = 0; r < n; r++) {
      if (r == c) continue;
      final k = a[r][c] / d;
      if (k == 0) continue;
      for (var j = c; j <= n; j++) {
        a[r][j] -= k * a[c][j];
      }
    }
  }
  return [
    for (var i = 0; i < n; i++) a[i][i].abs() < 1e-15 ? 0.0 : a[i][n] / a[i][i]
  ];
}
