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
/// 1. Open beam (no gobo, no prism), zoom narrow, nearest throw.
/// 2. The same at the farthest throw (focus against distance).
/// 3. and 4. Open beam, zoom wide, far then near (focus against zoom).
/// 5. Each gobo wheel, far throw (its correction), then near (optional).
/// 6. Each prism with a gobo in, far throw, then near (optional).
/// 7. Frost, far throw (optional).
///
/// Targets are the nearest and farthest of [focusTargets] the fixture
/// can reach; the back wall is never used.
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
    // Reachable focus targets and their throws.
    ({AimPoint point, double distance})? near, far;
    if (placement != null && venue != null) {
      for (final p in focusTargets(venue)) {
        final aim = placement.aimAt(p.point, limits: limits);
        if (aim == null) continue;
        final hit = venue.throwTo(
          placement.position,
          placement.beamDirection(aim.pan, aim.tilt),
        );
        if (hit == null) continue;
        final d = hit.distance;
        if (near == null || d < near.distance) near = (point: p, distance: d);
        if (far == null || d > far.distance) far = (point: p, distance: d);
      }
    }
    final gobos = optics.elements
        .where((e) => e.kind == OpticalElementKind.gobo)
        .toList();
    final firstGobo = gobos.firstOrNull;
    final narrow = optics.narrowZoom;
    final wide = 1 - narrow;
    final zooms = optics.zoomChannel != null;
    FocusCalibrationStep open(
      String id,
      String title,
      String why,
      double zoom,
      int rank,
      AimPoint? target,
    ) =>
        FocusCalibrationStep(
          id: id,
          title: title,
          why: why,
          zoom: zoom,
          inBeam: const [],
          throwRank: rank,
          target: target,
        );
    final steps = <FocusCalibrationStep>[
      // 1. The open beam (no gobo, no prism): near and far, narrow and
      // wide. This is the base line everything else corrects.
      open(
        'open-near-narrow',
        zooms ? 'Open beam, near, zoom narrow' : 'Open beam, near',
        'Sets the focus of the beam edge at a short throw.',
        narrow,
        0,
        near?.point,
      ),
      open(
        'open-far-narrow',
        zooms ? 'Open beam, far, zoom narrow' : 'Open beam, far',
        'Teaches how focus changes with distance.',
        narrow,
        1,
        far?.point,
      ),
      if (zooms) ...[
        open(
          'open-far-wide',
          'Open beam, far, zoom wide',
          'Teaches how zoom moves the focus.',
          wide,
          0,
          far?.point,
        ),
        open(
          'open-near-wide',
          'Open beam, near, zoom wide',
          'Teaches how zoom and distance work together.',
          wide,
          1,
          near?.point,
        ),
      ],
      // 2. Each gobo wheel: its own place in the optics.
      for (final g in gobos) ...[
        FocusCalibrationStep(
          id: 'gobo-far-${g.id}',
          title: 'Far throw, ${g.label.toLowerCase()}',
          why: 'A gobo sits at its own place in the optics; this measures '
              'how far it moves the sharp point.',
          zoom: narrow,
          inBeam: [g.id],
          throwRank: 0,
          target: far?.point,
        ),
        FocusCalibrationStep(
          id: 'gobo-near-${g.id}',
          title: 'Near throw, ${g.label.toLowerCase()}',
          why: 'Refines the gobo correction for close surfaces.',
          zoom: narrow,
          inBeam: [g.id],
          throwRank: 1,
          target: near?.point,
          optional: true,
        ),
      ],
      // 3. Prisms, with a gobo in (how they are used).
      for (final p in optics.elements
          .where((e) => e.kind == OpticalElementKind.prism)) ...[
        FocusCalibrationStep(
          id: 'prism-far-${p.id}',
          title: firstGobo == null
              ? 'Far throw, ${p.label}'
              : 'Far throw, ${p.label} with gobo',
          why: 'A prism shifts the sharp point; this measures by how much.',
          zoom: narrow,
          inBeam: [if (firstGobo != null) firstGobo.id, p.id],
          throwRank: 0,
          target: far?.point,
        ),
        FocusCalibrationStep(
          id: 'prism-near-${p.id}',
          title: firstGobo == null
              ? 'Near throw, ${p.label}'
              : 'Near throw, ${p.label} with gobo',
          why: 'Refines the prism correction for close surfaces.',
          zoom: narrow,
          inBeam: [if (firstGobo != null) firstGobo.id, p.id],
          throwRank: 1,
          target: near?.point,
          optional: true,
        ),
      ],
      // 4. Frost.
      for (final f
          in optics.elements.where((e) => e.kind == OpticalElementKind.frost))
        FocusCalibrationStep(
          id: 'frost-${f.id}',
          title: firstGobo == null
              ? 'Far throw, ${f.label.toLowerCase()}'
              : 'Far throw, ${f.label.toLowerCase()} with gobo',
          why: 'Frost softens the image; set the focus you like with it in.',
          zoom: narrow,
          inBeam: [if (firstGobo != null) firstGobo.id, f.id],
          throwRank: 0,
          target: far?.point,
          optional: true,
        ),
    ];
    return FocusCalibrationPlan._(steps, near, far);
  }

  /// Aim points that make good focus targets: the floor, ceiling, front
  /// and side wall centres and the room points on a surface (dance floor,
  /// stage). Never the back wall behind the DJ (or its corners): a beam
  /// there points back at the booth. Objects in the air (mirror ball,
  /// presenter) are left out of the plan; they can still be focused on
  /// from their own target.
  static List<AimPoint> focusTargets(Venue venue) => [
        for (final a in venue.aimTestPoints)
          if (isFocusTarget(venue, a.id)) a,
      ];

  /// See [focusTargets].
  static bool isFocusTarget(Venue venue, String aimPointId) {
    if (aimPointId.startsWith('point:')) {
      final p = venue.point(aimPointId.substring(6));
      return p != null && p.radius <= 0;
    }
    return const {
      'floor',
      'ceiling',
      'wall-front',
      'wall-left',
      'wall-right',
    }.contains(aimPointId);
  }

  /// True for targets on or near the back wall, which focus never uses.
  static bool isBackWall(String aimPointId) =>
      aimPointId == 'wall-back' ||
      aimPointId == 'corner-bl' ||
      aimPointId == 'corner-br';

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
