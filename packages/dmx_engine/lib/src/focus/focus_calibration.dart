import 'dart:math' as math;

import '../fixtures/limits.dart';
import '../venue/venue.dart';
import 'focus_model.dart';
import 'focus_optics.dart';

/// One step of focus calibration: put the fixture in a known optical setup,
/// aim it at a near or far surface, turn focus until the gobo is sharp, and
/// save.
class FocusCalibrationStep {
  const FocusCalibrationStep({
    required this.id,
    required this.title,
    required this.why,
    required this.zoom,
    required this.inBeam,
    required this.throwRank,
    this.target,
    this.optional = false,
  });

  final String id;
  final String title;

  /// One line on what the step teaches the model.
  final String why;

  /// Zoom, 0–1 of the zoom channel.
  final double zoom;

  /// Element ids to put in the beam; every other element is taken out.
  final List<String> inBeam;

  /// 0: the first throw measured with this setup. 1: a second throw, at
  /// least [FocusCalibrationPlan.minThrowRatio] times nearer or farther
  /// than the first. Without a venue target the user measures the
  /// distance instead.
  final int throwRank;

  /// Where to aim, from the venue's aim test points (null without a
  /// placement, or when nothing is reachable).
  final AimPoint? target;

  /// Refines the model but isn't needed for a usable one.
  final bool optional;

  OpticalState get optics => OpticalState(
        zoom: zoom,
        elements: {for (final e in inBeam) e: 1.0},
      );

  /// True once [model] has what this step measures: a point with the same
  /// setup, and for the far step a second throw at least
  /// [FocusCalibrationPlan.minThrowRatio] times the first. A model
  /// calibrated at another venue counts, so a recalibration is never
  /// forced by a new room.
  bool isDone(FocusModel model) {
    final throws = [
      for (final p in model.points)
        if (p.optics.sameSetup(optics)) p.distance
    ]..sort();
    if (throws.isEmpty) return false;
    if (throwRank == 0) return true;
    return throws.last / throws.first >= FocusCalibrationPlan.minThrowRatio;
  }
}

/// The guided steps that calibrate one fixture's focus, built from what is
/// in its beam path and, when it is placed in a venue, the nearest and
/// farthest surfaces it can reach.
///
/// Steps, in order:
/// 1. A gobo on the first gobo wheel, zoom narrow, nearest throw.
/// 2. The same at the farthest throw (focus against distance).
/// 3. and 4. Zoom wide, far then near (focus against zoom).
/// 5. Every other gobo wheel, far throw (each wheel's own correction).
/// 6. Every prism with the gobo in, far throw, then near (optional).
/// 7. Frost, far throw (optional).
class FocusCalibrationPlan {
  FocusCalibrationPlan._(this.steps, this.near, this.far);

  /// The far throw should be at least this many times the near one for the
  /// distance line to mean much.
  static const minThrowRatio = 1.5;

  final List<FocusCalibrationStep> steps;
  final ({AimPoint point, double distance})? near;
  final ({AimPoint point, double distance})? far;

  factory FocusCalibrationPlan.build(
    FocusOptics optics, {
    FixturePlacement? placement,
    Venue? venue,
    PanTiltLimits limits = PanTiltLimits.none,
  }) {
    // Reachable aim points and their throws.
    ({AimPoint point, double distance})? near, far;
    if (placement != null && venue != null) {
      for (final p in venue.aimTestPoints) {
        final aim = placement.aimAt(p.point, limits: limits);
        if (aim == null) continue;
        final hit = placement.hit(venue, aim.pan, aim.tilt);
        if (hit == null) continue;
        final d = hit.distance;
        if (near == null || d < near.distance) near = (point: p, distance: d);
        if (far == null || d > far.distance) far = (point: p, distance: d);
      }
    }
    final gobos =
        optics.elements.where((e) => e.kind == OpticalElementKind.gobo);
    final base = gobos.firstOrNull;
    final narrow = optics.narrowZoom;
    final wide = 1 - narrow;
    final baseIn = [if (base != null) base.id];
    final what = base == null ? 'the beam edge' : 'the gobo';
    final steps = <FocusCalibrationStep>[
      FocusCalibrationStep(
        id: 'base-near',
        title: base == null
            ? 'Near throw'
            : 'Near throw, ${base.label.toLowerCase()}',
        why: 'Sets the focus for $what at a short throw.',
        zoom: narrow,
        inBeam: baseIn,
        throwRank: 0,
        target: near?.point,
      ),
      FocusCalibrationStep(
        id: 'base-far',
        title: base == null
            ? 'Far throw'
            : 'Far throw, ${base.label.toLowerCase()}',
        why: 'Teaches how focus changes with distance.',
        zoom: narrow,
        inBeam: baseIn,
        throwRank: 1,
        target: far?.point,
      ),
      if (optics.zoomChannel != null) ...[
        FocusCalibrationStep(
          id: 'zoom-far',
          title: 'Far throw, zoom wide',
          why: 'Teaches how zoom moves the focus.',
          zoom: wide,
          inBeam: baseIn,
          throwRank: 0,
          target: far?.point,
        ),
        FocusCalibrationStep(
          id: 'zoom-near',
          title: 'Near throw, zoom wide',
          why: 'Teaches how zoom and distance work together.',
          zoom: wide,
          inBeam: baseIn,
          throwRank: 1,
          target: near?.point,
          optional: true,
        ),
      ],
      for (final g in gobos.skip(1))
        FocusCalibrationStep(
          id: 'gobo-${g.id}',
          title: 'Far throw, ${g.label.toLowerCase()}',
          why: 'This wheel sits at its own place in the optics, so it '
              'focuses differently.',
          zoom: narrow,
          inBeam: [g.id],
          throwRank: 0,
          target: far?.point,
        ),
      for (final p in optics.elements
          .where((e) => e.kind == OpticalElementKind.prism)) ...[
        FocusCalibrationStep(
          id: 'prism-${p.id}',
          title: 'Far throw, ${p.label} with gobo',
          why: 'A prism shifts the sharp point; this measures by how much.',
          zoom: narrow,
          inBeam: [...baseIn, p.id],
          throwRank: 0,
          target: far?.point,
        ),
        FocusCalibrationStep(
          id: 'prism-near-${p.id}',
          title: 'Near throw, ${p.label} with gobo',
          why: 'Refines the prism correction for close surfaces.',
          zoom: narrow,
          inBeam: [...baseIn, p.id],
          throwRank: 1,
          target: near?.point,
          optional: true,
        ),
      ],
      for (final f
          in optics.elements.where((e) => e.kind == OpticalElementKind.frost))
        FocusCalibrationStep(
          id: 'frost-${f.id}',
          title: 'Far throw, ${f.label.toLowerCase()} with gobo',
          why: 'Frost softens the image; set the focus you like with it in.',
          zoom: narrow,
          inBeam: [...baseIn, f.id],
          throwRank: 0,
          target: far?.point,
          optional: true,
        ),
    ];
    return FocusCalibrationPlan._(steps, near, far);
  }

  /// Steps [model] still needs, required ones first.
  List<FocusCalibrationStep> remaining(FocusModel model) => [
        for (final s in steps)
          if (!s.optional && !s.isDone(model)) s,
        for (final s in steps)
          if (s.optional && !s.isDone(model)) s,
      ];

  /// 0–1: how much of the required calibration is done.
  double progress(FocusModel model) {
    final req = steps.where((s) => !s.optional).toList();
    if (req.isEmpty) return 1;
    return req.where((s) => s.isDone(model)).length / req.length;
  }

  /// True when [near] and [far] are far enough apart to calibrate distance
  /// in this venue.
  bool get hasThrowRange =>
      near != null &&
      far != null &&
      far!.distance / math.max(near!.distance, 0.1) >= minThrowRatio;
}
