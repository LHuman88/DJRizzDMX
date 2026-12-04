import 'dart:async';

/// Fires [onTick] at a fixed rate, scheduling each tick against an absolute
/// deadline so timing errors never accumulate into drift.
///
/// If a tick runs late by more than one period (e.g. the process was paused)
/// the clock skips the missed ticks rather than bursting to catch up.
class FrameClock {
  FrameClock({required this.hz, required this.onTick})
      : period = Duration(microseconds: (1000000 / hz).round());

  final double hz;
  final Duration period;
  final void Function(Duration elapsed) onTick;

  final Stopwatch _stopwatch = Stopwatch();
  Timer? _timer;
  int _tick = 0;

  final JitterStats stats = JitterStats();

  bool get isRunning => _timer != null;

  void start() {
    if (isRunning) return;
    _tick = 0;
    stats.reset();
    _stopwatch
      ..reset()
      ..start();
    _schedule();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _stopwatch.stop();
  }

  void _schedule() {
    final next = period * (_tick + 1);
    final wait = next - _stopwatch.elapsed;
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _fire);
  }

  void _fire() {
    if (_timer == null) return;
    final now = _stopwatch.elapsed;
    _tick++;
    final deadline = period * _tick;
    stats.record(now - deadline);
    // Skip ticks we are already more than a period behind on.
    final behind = (now - deadline).inMicroseconds ~/ period.inMicroseconds;
    if (behind > 0) {
      _tick += behind;
      stats.skipped += behind;
    }
    onTick(now);
    if (_timer != null) _schedule();
  }
}

/// Lateness of each tick versus its deadline.
class JitterStats {
  int ticks = 0;
  int skipped = 0;
  Duration max = Duration.zero;
  int _totalMicros = 0;

  Duration get mean => ticks == 0
      ? Duration.zero
      : Duration(microseconds: _totalMicros ~/ ticks);

  void record(Duration lateness) {
    final l = lateness.isNegative ? Duration.zero : lateness;
    ticks++;
    _totalMicros += l.inMicroseconds;
    if (l > max) max = l;
  }

  void reset() {
    ticks = 0;
    skipped = 0;
    max = Duration.zero;
    _totalMicros = 0;
  }

  @override
  String toString() => 'ticks $ticks, skipped $skipped, '
      'mean late ${mean.inMicroseconds} µs, max late ${max.inMicroseconds} µs';
}
