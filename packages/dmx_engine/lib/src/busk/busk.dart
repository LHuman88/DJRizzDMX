import '../fixtures/patch.dart';
import '../fixtures/render.dart';

/// The busker screen's momentary layer: flash and strobe. It sits on top of
/// the programmer and group effects (see `EffectLayer`), so a flash or
/// strobe always wins over whatever an effect is doing; grand master and
/// blackout still apply after it.
class BuskState {
  const BuskState({
    this.flash = const {},
    this.strobe = const {},
    this.strobeHz = 3,
    this.strobeUnlocked = false,
  });

  /// Fixtures held at full while a flash button is down.
  final Set<String> flash;

  /// Fixtures strobing.
  final Set<String> strobe;

  /// Strobe rate. Capped at [strobeSafeHz] unless [strobeUnlocked].
  final double strobeHz;

  /// Lifts the photosensitive-safety cap to [strobeMaxHz].
  final bool strobeUnlocked;

  /// Flashes per second allowed without an explicit unlock (common
  /// photosensitive epilepsy guidance is 3 or fewer).
  static const strobeSafeHz = 3.0;

  /// The fastest strobe a 40 Hz frame rate can render cleanly.
  static const strobeMaxHz = 12.0;

  double get effectiveStrobeHz =>
      strobeHz.clamp(0.5, strobeUnlocked ? strobeMaxHz : strobeSafeHz);

  bool get isIdle => flash.isEmpty && strobe.isEmpty;
}

/// Runs the busk layer inside the engine: keeps the strobe clock and
/// applies flash and strobe to a fixture's state.
class BuskRunner {
  BuskState state = const BuskState();

  double _strobePhase = 0;

  void setState(BuskState s) => state = s;

  /// Moves time on by [seconds].
  void advance(double seconds) {
    if (seconds <= 0) return;
    _strobePhase = (_strobePhase + seconds * state.effectiveStrobeHz) % 1;
  }

  /// Whether a strobing fixture is lit this frame.
  bool get strobeOn => _strobePhase < 0.3;

  /// [base] with flash and strobe applied for fixture [f]. Returns [base]
  /// itself when neither touches the fixture.
  FixtureState apply(PatchedFixture f, FixtureState base) {
    final flash = state.flash.contains(f.id);
    final strobe = state.strobe.contains(f.id);
    if (!flash && !strobe) return base;
    final s = base.copy();
    if (flash) s.intensity = 1;
    if (strobe) {
      if (!strobeOn) {
        s.intensity = 0;
      } else if ((s.intensity ?? 0) == 0) {
        s.intensity = 1;
      }
    }
    return s;
  }
}
