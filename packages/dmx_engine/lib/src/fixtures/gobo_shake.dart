import 'profile.dart';

/// The simple gobo control for a wheel that can shake its gobos: pick a
/// gobo, tick "shake", set the shake speed, and spin with one CW / stop /
/// CCW slider. This class turns those settings into DMX values (and back)
/// from the profile's ranges, so nothing here is fixture-specific.
///
/// On most fixtures shaking gobo 4 is its own DMX range on the wheel
/// channel (e.g. Focus Hybrid rotating wheel 106–119 = shake gobo 4,
/// slow → fast). The value sent depends on the selected gobo, so the user
/// never has to look the range up.
///
/// The rotate slider drives the fixture's gobo rotation channel
/// ([rotation]) when the wheel has one (the gobo spins in place). A wheel
/// without one, such as a static gobo wheel, can only scroll the whole
/// wheel; the slider then drives the wheel's own rotation ranges and
/// replaces the gobo choice while it is off zero ([spinsWheel]).
class GoboShake {
  GoboShake._({
    required this.wheel,
    required this.rotation,
    required this.slots,
    required this.shakes,
    required this.spinRanges,
  });

  /// The gobo wheel channel.
  final ChannelDef wheel;

  /// The gobo rotation channel paired with [wheel], if the mode has one.
  final ChannelDef? rotation;

  /// Whole-slot ranges by slot number (first range for each slot).
  final Map<int, Capability> slots;

  /// Shake ranges by slot number.
  final Map<int, Capability> shakes;

  /// The CW, stop and CCW ranges the rotate slider uses: on [rotation]
  /// when there is one, else on [wheel].
  final List<Capability> spinRanges;

  /// True when the rotate slider scrolls the whole wheel (no rotation
  /// channel), which replaces the gobo choice while it is off zero.
  bool get spinsWheel => rotation == null;

  /// The channel the rotate slider writes.
  ChannelDef get spinChannel => rotation ?? wheel;

  /// Slot numbers that have a shake range.
  bool canShake(int slot) => shakes.containsKey(slot);

  /// True for a wheel channel with at least one shake range.
  static bool hasShake(ChannelDef c) =>
      c.capabilities.any((x) => x.type == 'WheelShake');

  /// Builds the model for [wheel], paired with [rotation] (a channel of
  /// `WheelSlotRotation` speed ranges), or returns null when [wheel] has no
  /// shake ranges.
  static GoboShake? of(ChannelDef wheel, {ChannelDef? rotation}) {
    if (!hasShake(wheel)) return null;
    final slots = <int, Capability>{};
    final shakes = <int, Capability>{};
    for (final c in wheel.capabilities) {
      final n = c.slotNumber;
      if (n == null || n != n.roundToDouble()) continue;
      if (c.type == 'WheelSlot') slots.putIfAbsent(n.toInt(), () => c);
      if (c.type == 'WheelShake') shakes.putIfAbsent(n.toInt(), () => c);
    }
    List<Capability> spins(ChannelDef c, String type) => [
          for (final x in c.capabilities)
            if (x.type == type && _spinDirection(x) != null) x,
        ];
    var spinRanges = rotation == null
        ? const <Capability>[]
        : spins(rotation, 'WheelSlotRotation');
    if (spinRanges.isEmpty) {
      rotation = null;
      spinRanges = spins(wheel, 'WheelRotation');
    }
    return GoboShake._(
      wheel: wheel,
      rotation: rotation,
      slots: slots,
      shakes: shakes,
      spinRanges: spinRanges,
    );
  }

  /// Picks the rotation channel that goes with [wheel] from [candidates]:
  /// one whose `WheelSlotRotation` ranges name the wheel, else (when the
  /// ranges name no wheel) the only candidate, preferring a wheel whose
  /// name says it rotates.
  static ChannelDef? pairRotation(
      ChannelDef wheel, List<ChannelDef> candidates, List<ChannelDef> wheels) {
    final wheelName = _wheelName(wheel);
    for (final r in candidates) {
      final named =
          r.capabilities.map((c) => c.wheel).whereType<String>().toSet();
      if (named.contains(wheelName)) return r;
    }
    final unnamed = [
      for (final r in candidates)
        if (r.capabilities.every((c) => c.wheel == null)) r,
    ];
    if (unnamed.length != 1) return null;
    if (wheels.length == 1) return unnamed.single;
    final rotating = [
      for (final w in wheels)
        if (_wheelName(w)?.toLowerCase().contains('rotat') ?? false) w,
    ];
    return rotating.length == 1 && identical(rotating.single, wheel)
        ? unnamed.single
        : null;
  }

  static String? _wheelName(ChannelDef c) => c.capabilities
      .map((x) => x.wheel)
      .firstWhere((w) => w != null, orElse: () => null);

  // ---------------------------------------------------------------------
  // Gobo and shake.

  /// The wheel-channel value for [slot], shaking at [shakeSpeed] (0 slow
  /// to 1 fast) when [shake] is true and the slot can shake.
  int wheelValue(int slot, {bool shake = false, double shakeSpeed = 0.5}) {
    final s = shake ? shakes[slot] : null;
    if (s != null) {
      final slow = _isFast(s.props['shakeSpeedStart']) ? s.end : s.start;
      final fast = slow == s.start ? s.end : s.start;
      return _lerp(slow, fast, shakeSpeed.clamp(0.0, 1.0));
    }
    final c = slots[slot];
    if (c == null) throw ArgumentError.value(slot, 'slot', 'not on wheel');
    return c.midpoint;
  }

  /// Reads a wheel-channel value back: which gobo, whether it shakes and
  /// how fast. Null when the value is outside the slot and shake ranges
  /// (e.g. the wheel is scrolling, or a split position).
  GoboShakeState? readWheel(int value) {
    final c = wheel.capabilityAt(value);
    final n = c?.slotNumber;
    if (c == null || n == null || n != n.roundToDouble()) return null;
    if (c.type == 'WheelSlot') return GoboShakeState(n.toInt());
    if (c.type == 'WheelShake') {
      final span = c.end - c.start;
      var t = span == 0 ? 0.5 : (value - c.start) / span;
      if (_isFast(c.props['shakeSpeedStart'])) t = 1 - t;
      return GoboShakeState(n.toInt(), shake: true, shakeSpeed: t);
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Rotation.

  /// The [spinChannel] value for rotate speed [speed]: -1 fastest CW, 0
  /// stop, 1 fastest CCW. Values within [deadband] of 0 stop.
  int spinValue(double speed, {double deadband = 0.02}) {
    final dir = speed < -deadband
        ? _Spin.cw
        : speed > deadband
            ? _Spin.ccw
            : _Spin.stop;
    final r = _rangeFor(dir);
    if (r == null) {
      throw StateError('No ${dir.name} range on ${spinChannel.name}');
    }
    if (dir == _Spin.stop) return r.midpoint;
    final slow = _isFast(r.props['speedStart']) ? r.end : r.start;
    final fast = slow == r.start ? r.end : r.start;
    // Map the slider's (deadband, 1] onto the range's slow → fast.
    final t = ((speed.abs() - deadband) / (1 - deadband)).clamp(0.0, 1.0);
    return _lerp(slow, fast, t);
  }

  /// Reads a [spinChannel] value back as a rotate speed (-1 CW to 1 CCW),
  /// or null when the value is not a spin range (e.g. an index angle or a
  /// gobo slot).
  double? readSpin(int value) {
    for (final r in spinRanges) {
      if (value < r.start || value > r.end) continue;
      final dir = _spinDirection(r)!;
      if (dir == _Spin.stop) return 0;
      final span = r.end - r.start;
      var t = span == 0 ? 1.0 : (value - r.start) / span;
      if (_isFast(r.props['speedStart'])) t = 1 - t;
      const deadband = 0.02;
      final mag = deadband + t * (1 - deadband);
      return dir == _Spin.cw ? -mag : mag;
    }
    return null;
  }

  /// True when the rotate slider has CW, stop and CCW ranges to drive.
  bool get canSpin =>
      _rangeFor(_Spin.cw) != null &&
      _rangeFor(_Spin.stop) != null &&
      _rangeFor(_Spin.ccw) != null;

  Capability? _rangeFor(_Spin dir) {
    for (final r in spinRanges) {
      if (_spinDirection(r) == dir) return r;
    }
    return null;
  }

  static _Spin? _spinDirection(Capability c) {
    final words = [c.props['speed'], c.props['speedStart'], c.props['speedEnd']]
        .whereType<String>()
        .join(' ')
        .toLowerCase();
    if (words.contains('stop')) return _Spin.stop;
    if (words.contains('ccw')) return _Spin.ccw;
    if (words.contains('cw')) return _Spin.cw;
    return null;
  }

  static bool _isFast(Object? word) => '$word'.toLowerCase().contains('fast');

  static int _lerp(int a, int b, double t) => (a + (b - a) * t).round();
}

enum _Spin { cw, stop, ccw }

/// What a gobo wheel value means: gobo [slot] (1-based), and whether it
/// shakes and how fast (0 slow to 1 fast).
class GoboShakeState {
  const GoboShakeState(this.slot, {this.shake = false, this.shakeSpeed = 0.5});

  final int slot;
  final bool shake;
  final double shakeSpeed;

  @override
  String toString() =>
      'gobo $slot${shake ? ' shake ${shakeSpeed.toStringAsFixed(2)}' : ''}';
}
