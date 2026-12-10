import 'dart:math' as math;

import 'focus_optics.dart';

/// One row of a focus calibration table: with the open beam [distance]
/// metres from the surface, the image is sharp at focus [focus] (0–1 of the
/// focus channel).
class FocusRow {
  const FocusRow({required this.distance, required this.focus});

  /// Throw distance in metres, pivot to where the beam lands.
  final double distance;
  final double focus;

  FocusRow copyWith({double? distance, double? focus}) => FocusRow(
        distance: distance ?? this.distance,
        focus: focus ?? this.focus,
      );

  Map<String, dynamic> toJson() => {'distance': distance, 'focus': focus};

  factory FocusRow.fromJson(Map json) => FocusRow(
        distance: (json['distance'] as num).toDouble(),
        focus: (json['focus'] as num).toDouble().clamp(0.0, 1.0),
      );

  @override
  bool operator ==(Object other) =>
      other is FocusRow && other.distance == distance && other.focus == focus;

  @override
  int get hashCode => Object.hash(distance, focus);
}

/// Which open-beam table a row belongs to: zoom at its narrow end or its
/// wide end. A fixture without zoom only uses [narrow].
enum FocusZoom { narrow, wide }

/// A fixture's focus calibration, entered by hand as tables:
///
/// * Open beam (no gobo, no prism) at zoom narrow: any number of rows of
///   throw distance and the focus that is sharp there.
/// * The same at zoom wide, for fixtures that zoom.
/// * A simple offset per gobo wheel and per prism, added to the open-beam
///   focus whenever that element is in the beam.
///
/// Frost is not modelled: a frosted beam is soft anyway.
///
/// Between rows focus is interpolated in 1/distance (a projector lens has
/// to move by roughly f²/d to stay sharp at throw d, so focus is close to a
/// straight line in 1/d), and beyond the first or last row the end segment
/// carries on. One row is a fixed focus. Between the two zoom tables focus
/// follows the zoom channel in proportion. Because it is in metres, not in
/// pan/tilt, a table carries to every venue: the app works out the throw
/// from the venue and the aim, then reads the table.
class FocusModel {
  FocusModel({
    required this.profileKey,
    List<FocusRow> narrow = const [],
    List<FocusRow> wide = const [],
    Map<String, double> offsets = const {},
  })  : narrow = List.unmodifiable(_sorted(narrow)),
        wide = List.unmodifiable(_sorted(wide)),
        offsets = Map.unmodifiable(offsets);

  /// The fixture profile it was made for. A table never applies to another
  /// model of light.
  final String profileKey;

  /// Open beam, zoom narrow (or the only table without zoom), nearest
  /// throw first.
  final List<FocusRow> narrow;

  /// Open beam, zoom wide, nearest throw first.
  final List<FocusRow> wide;

  /// Focus offset (−1 to 1 of the channel) per optical element id, e.g.
  /// `gobo:Static Gobo Wheel` or `prism:Prism 1:1`.
  final Map<String, double> offsets;

  /// Shortest throw used; closer targets use this.
  static const minDistance = 0.3;

  bool get isEmpty => narrow.isEmpty && wide.isEmpty && offsets.isEmpty;

  /// True once there is at least one open-beam row, so auto focus can run.
  bool get isReady => narrow.isNotEmpty || wide.isNotEmpty;

  /// Every row in both tables.
  int get rowCount => narrow.length + wide.length;

  List<FocusRow> rows(FocusZoom z) => z == FocusZoom.narrow ? narrow : wide;

  /// The focus (0–1) that should be sharp at [distance] metres with
  /// [optics], or null with no rows. [narrowEnd] is the end of the zoom
  /// channel (0 or 1) that is narrow, from [FocusOptics.narrowZoom].
  double? predict(double distance, OpticalState optics,
      {double narrowEnd = 0}) {
    final a = _curve(narrow, distance);
    final b = _curve(wide, distance);
    double? base;
    if (a != null && b != null) {
      final t = narrowEnd >= 0.5 ? 1 - optics.zoom : optics.zoom;
      base = a + (b - a) * t.clamp(0.0, 1.0);
    } else {
      base = a ?? b;
    }
    if (base == null) return null;
    var out = base;
    for (final e in optics.elements.entries) {
      if (e.value <= 0.05) continue;
      final o = offsets[e.key];
      if (o != null) out += o * e.value.clamp(0.0, 1.0);
    }
    return out.clamp(0.0, 1.0);
  }

  /// Gobo wheels and prisms in [optics] that have no offset in the table,
  /// so the prediction may be off. Frost is never reported.
  Set<String> unmeasured(OpticalState optics) => {
        for (final e in optics.elements.entries)
          if (e.value > 0.05 &&
              (e.key.startsWith('gobo:') || e.key.startsWith('prism:')) &&
              !offsets.containsKey(e.key))
            e.key
      };

  /// The throw range the rows cover, in metres.
  ({double min, double max})? get throwRange {
    final d = [
      for (final r in [...narrow, ...wide]) r.distance
    ];
    if (d.isEmpty) return null;
    return (min: d.reduce(math.min), max: d.reduce(math.max));
  }

  /// This table with [row] added to [zoom]'s table. A row at the same throw
  /// (within 1 cm) replaces it, so measuring again refines rather than
  /// piles up.
  FocusModel withRow(FocusZoom zoom, FocusRow row) {
    final kept = [
      for (final r in rows(zoom))
        if ((r.distance - row.distance).abs() >= 0.01) r,
    ];
    return _with(zoom, [...kept, row]);
  }

  /// This table with row [index] of [zoom]'s table replaced by [row].
  FocusModel withRowAt(FocusZoom zoom, int index, FocusRow row) {
    final list = [...rows(zoom)];
    if (index < 0 || index >= list.length) return this;
    list[index] = row;
    return _with(zoom, list);
  }

  FocusModel withoutRow(FocusZoom zoom, int index) {
    final list = [...rows(zoom)];
    if (index < 0 || index >= list.length) return this;
    list.removeAt(index);
    return _with(zoom, list);
  }

  /// This table with [elementId]'s offset set, or removed with null.
  FocusModel withOffset(String elementId, double? offset) {
    final next = Map.of(offsets);
    if (offset == null) {
      next.remove(elementId);
    } else {
      next[elementId] = offset.clamp(-1.0, 1.0);
    }
    return FocusModel(
        profileKey: profileKey, narrow: narrow, wide: wide, offsets: next);
  }

  FocusModel _with(FocusZoom zoom, List<FocusRow> list) => FocusModel(
        profileKey: profileKey,
        narrow: zoom == FocusZoom.narrow ? list : narrow,
        wide: zoom == FocusZoom.wide ? list : wide,
        offsets: offsets,
      );

  Map<String, dynamic> toJson() => {
        'profile': profileKey,
        'narrow': [for (final r in narrow) r.toJson()],
        if (wide.isNotEmpty) 'wide': [for (final r in wide) r.toJson()],
        if (offsets.isNotEmpty) 'offsets': offsets,
      };

  /// Reads a table. Calibrations saved before tables (a list of measured
  /// `points`) are converted: open-beam points become rows, in the narrow
  /// table when their zoom was in the lower half of the channel and the
  /// wide table otherwise; points with a gobo or prism are dropped.
  factory FocusModel.fromJson(Map json) {
    List<FocusRow> rowsOf(Object? v) => [
          for (final r in (v as List? ?? const [])) FocusRow.fromJson(r as Map),
        ];
    final narrow = rowsOf(json['narrow']);
    final wide = rowsOf(json['wide']);
    final legacy = json['points'];
    if (legacy is List) {
      for (final p in legacy) {
        if (p is! Map) continue;
        final optics = OpticalState.fromJson(p);
        if (optics.elements.values.any((v) => v > 0.05)) continue;
        final row = FocusRow.fromJson(p);
        (optics.zoom < 0.5 ? narrow : wide).add(row);
      }
    }
    return FocusModel(
      profileKey: json['profile'] as String,
      narrow: narrow,
      wide: wide,
      offsets: {
        for (final e in ((json['offsets'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toDouble().clamp(-1.0, 1.0),
      },
    );
  }
}

List<FocusRow> _sorted(List<FocusRow> rows) =>
    [...rows]..sort((a, b) => a.distance.compareTo(b.distance));

/// Focus at [distance] from [rows] (sorted by distance), linear in 1/d
/// between rows and carried on along the end segment beyond them.
double? _curve(List<FocusRow> rows, double distance) {
  if (rows.isEmpty) return null;
  if (rows.length == 1) return rows.first.focus;
  double u(double d) => 1 / math.max(d, FocusModel.minDistance);
  final x = u(distance);
  // Sorted by distance means sorted by u descending; walk the segments.
  var i = 0;
  while (i < rows.length - 2 && distance > rows[i + 1].distance) {
    i++;
  }
  final a = rows[i], b = rows[i + 1];
  final ua = u(a.distance), ub = u(b.distance);
  if ((ua - ub).abs() < 1e-9) return (a.focus + b.focus) / 2;
  final t = (x - ua) / (ub - ua);
  return a.focus + (b.focus - a.focus) * t;
}
