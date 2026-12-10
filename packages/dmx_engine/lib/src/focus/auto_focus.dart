import '../fixtures/patch.dart';
import '../fixtures/render.dart';
import '../venue/venue.dart';
import 'focus_model.dart';
import 'focus_optics.dart';

/// What auto focus needs for one fixture: where it sits and its focus
/// model. Plain data, so it can be sent to the engine isolate.
class AutoFocusFixture {
  const AutoFocusFixture({
    required this.placement,
    required this.model,
    this.enabled = true,
    this.trim = 0,
  });

  final FixturePlacement placement;

  /// The fixture's focus calibration table.
  final FocusModel model;

  /// Off while the user is focusing by hand (calibration), or when they
  /// turn auto focus off for this fixture.
  final bool enabled;

  /// Added to the model's focus, 0–1 of the channel, for a quick fix on
  /// the night without recalibrating.
  final double trim;
}

/// What auto focus did for one fixture on the last frame.
class AutoFocusReading {
  const AutoFocusReading({
    required this.distance,
    required this.surface,
    required this.focus,
    this.unmeasured = const {},
  });

  /// Throw distance, metres.
  final double distance;

  /// The id of the surface the beam lands on, or `point:<id>` for a room
  /// object in its way (the mirror ball).
  final String surface;

  /// Focus sent, 0–1.
  final double focus;

  /// Elements in the beam the calibration never measured.
  final Set<String> unmeasured;
}

/// Auto focus for the whole rig: every frame, for each fixture with a
/// focus model and a placement, works out where its beam lands (after
/// effects, AI Busk and limits have moved it), how far that is, and sets
/// its focus channel from the model for that throw, zoom and whatever
/// gobo, prism or frost is in.
class AutoFocusRig {
  Venue venue = const Venue();
  Map<String, AutoFocusFixture> fixtures = const {};

  /// The last frame's result per fixture id.
  final Map<String, AutoFocusReading> readings = {};

  final Expando<_Optics> _optics = Expando();

  bool get isIdle => fixtures.isEmpty;

  void set(Venue venue, Map<String, AutoFocusFixture> fixtures) {
    this.venue = venue;
    this.fixtures = Map.of(fixtures);
    readings.removeWhere((id, _) => !fixtures.containsKey(id));
  }

  /// [s] with its focus channel set for where the beam lands, or [s]
  /// unchanged if [fixture] has no auto focus or the beam leaves the room.
  FixtureState apply(PatchedFixture fixture, FixtureState s) {
    final setup = fixtures[fixture.id];
    if (setup == null ||
        !setup.enabled ||
        !setup.model.isReady ||
        setup.model.profileKey != fixture.profile.key) {
      readings.remove(fixture.id);
      return s;
    }
    final optics = (_optics[fixture] ??= _Optics(FocusOptics.of(fixture))).of;
    final head = Renderer.headPosition(fixture, s);
    if (optics == null || head == null) {
      readings.remove(fixture.id);
      return s;
    }
    final hit = venue.throwTo(
      setup.placement.position,
      setup.placement.beamDirection(head.pan, head.tilt),
    );
    if (hit == null) {
      // Pointing out of the modelled room: hold the last focus so a beam
      // sweeping through a doorway doesn't snap.
      final last = readings[fixture.id];
      return last == null ? s : _withFocus(s, optics, last.focus);
    }
    final state = optics.read(s);
    final f =
        setup.model.predict(hit.distance, state, narrowEnd: optics.narrowZoom);
    if (f == null) return s;
    final focus = (f + setup.trim).clamp(0.0, 1.0);
    readings[fixture.id] = AutoFocusReading(
      distance: hit.distance,
      surface: hit.id,
      focus: focus,
      unmeasured: setup.model.unmeasured(state),
    );
    return _withFocus(s, optics, focus);
  }

  FixtureState _withFocus(FixtureState s, FocusOptics optics, double focus) {
    final b = optics.focusBytes(focus);
    return s.copy()
      ..channels[optics.focusChannel] = b.coarse
      ..fine[optics.focusChannel] = b.fine;
  }
}

class _Optics {
  _Optics(this.of);
  final FocusOptics? of;
}
