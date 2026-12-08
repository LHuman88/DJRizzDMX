import 'dart:math';
import 'dart:typed_data';

import 'fft.dart';

/// What the music is doing right now, from live audio.
class MusicState {
  const MusicState({
    this.bpm = 0,
    this.confidence = 0,
    this.beatPhase = 0,
    this.beatCount = 0,
    this.downbeatOffset = 0,
    this.energy = 0,
    this.level = 0,
    this.low = 0,
    this.mid = 0,
    this.high = 0,
    this.silent = true,
    this.time = 0,
    bool? locked,
  }) : _locked = locked;

  /// Tempo in beats per minute, 0 when unknown.
  final double bpm;

  /// 0–1: how sure the tracker is of [bpm] and the beat grid.
  final double confidence;

  /// 0–1 position inside the current beat (0 = on the beat).
  final double beatPhase;

  /// Beats counted since the tracker started (or since it last relocked).
  final int beatCount;

  /// Which of the 4 beats of a bar, counted from [beatCount] % 4, is the
  /// downbeat: the one with the most bass on average.
  final int downbeatOffset;

  /// 0–1 musical energy: about 0.5 for the track's normal level, higher in
  /// builds and drops, lower in breakdowns. Averaged over a few seconds.
  final double energy;

  /// 0–1 instantaneous loudness, for meters.
  final double level;

  /// 0–1 band levels (bass, mids, highs), normalised to their recent peaks.
  final double low;
  final double mid;
  final double high;

  /// True when there has been no usable audio for a couple of seconds.
  final bool silent;

  /// Audio time in seconds since the tracker started.
  final double time;

  /// Beat position as a continuous number: [beatCount] + [beatPhase].
  double get beatPosition => beatCount + beatPhase;

  /// 0–3: the beat's place in the bar, 0 = downbeat.
  int get beatInBar => (beatCount - downbeatOffset) % 4;

  /// Confidence needed before the tempo drives the lights, when no lock
  /// state is given. Steady music scores 0.3–0.9; noise, speech and random
  /// hits stay under about 0.19.
  static const lockConfidence = 0.2;

  final bool? _locked;

  /// True when the tempo is sure enough to drive the lights. The tracker
  /// sets this with hysteresis (see [BeatTracker]); a state built by hand
  /// falls back to comparing [confidence] with [lockConfidence].
  bool get locked =>
      bpm > 0 && !silent && (_locked ?? confidence >= lockConfidence);

  /// Energy as a 1–5 level, the scale AI Busk sections use.
  int get energyLevel => (1 + (energy.clamp(0.0, 1.0) * 4)).round();
}

/// One detected beat.
class BeatEvent {
  const BeatEvent({
    required this.index,
    required this.time,
    required this.bpm,
    required this.isDownbeat,
  });

  /// Beat number, same counter as [MusicState.beatCount].
  final int index;

  /// Audio time of the beat in seconds.
  final double time;
  final double bpm;
  final bool isDownbeat;

  @override
  String toString() =>
      'Beat $index at ${time.toStringAsFixed(3)}s${isDownbeat ? ' (downbeat)' : ''}';
}

/// Finds tempo, beats and energy in live audio. Pure Dart and
/// deterministic (driven by the samples, not the wall clock), so it can be
/// tested with synthetic audio and run on any platform.
///
/// Method: a spectral-flux onset envelope (bass weighted), tempo from the
/// autocorrelation of the last [historySeconds] of that envelope with a
/// gentle preference for 90–140 BPM (scored at the beat, 2 beats and a
/// bar, so syncopated grooves are not read at 2:3), beat phase from a comb
/// filter over the same window, then a phase-locked beat grid that emits
/// [BeatEvent]s and nudges itself towards the onsets. Lock is gained on
/// high confidence and a repeated tempo, and held through brief dips.
class BeatTracker {
  BeatTracker({
    this.sampleRate = 48000,
    this.minBpm = 75,
    this.maxBpm = 170,
    this.historySeconds = 8,
  })  : _frameRate = sampleRate / hop,
        _window = Float64List.fromList([
          for (var i = 0; i < frameSize; i++)
            0.5 - 0.5 * cos(2 * pi * i / (frameSize - 1)),
        ]) {
    final binHz = sampleRate / frameSize;
    _lowEnd = max(2, (150 / binHz).round());
    _midEnd = max(_lowEnd + 1, (2000 / binHz).round());
    _highEnd = min(frameSize ~/ 2, (10000 / binHz).round());
    _maxHistory = (historySeconds * _frameRate).round();
    // Onset bands: each bass bin on its own (the kick lives in 2–3 bins),
    // then quarter-octave bands up to 10 kHz. Averaging bins into bands
    // before taking the log keeps background noise from adding flux.
    final starts = <int>[for (var k = 1; k < _lowEnd; k++) k];
    var k = _lowEnd.toDouble();
    while (k < _highEnd) {
      starts.add(k.floor());
      k = max(k.floor() + 1.0, k * pow(2, 0.25));
    }
    _bandStart = Int32List.fromList([...starts, _highEnd]);
    _bassBands = _lowEnd - 1;
  }

  static const frameSize = 1024;
  static const hop = 512;

  final double sampleRate;
  final double minBpm;
  final double maxBpm;
  final double historySeconds;

  final double _frameRate;
  final Float64List _window;
  late final int _lowEnd, _midEnd, _highEnd;
  late final int _maxHistory;
  late final Int32List _bandStart;
  late final int _bassBands;

  final _samples = Float64List(frameSize);
  int _fill = 0;
  int _frames = 0;
  final _re = Float64List(frameSize);
  final _im = Float64List(frameSize);
  Float64List? _prevLog, _prevLog2;

  /// Slowly falling peak of the band magnitudes, so the onset curve has
  /// the same shape for a quiet mic as for a loud line input.
  double _bandRef = 1e-6;

  /// Onset envelope, newest last.
  final List<double> _onset = [];

  double _bpm = 0;
  double _confidence = 0;
  double _pendingBpm = 0;
  int _pendingCount = 0;

  /// Lock with hysteresis: gained when the confidence is high and the
  /// tempo has repeated for a few estimates, kept through brief dips (a
  /// fill, a vocal break, a busy chorus), lost only after a sustained low.
  bool _locked = false;

  /// Consecutive estimates whose raw tempo agreed with the running one.
  int _agree = 0;

  /// Seconds the confidence has been under the hold level while locked.
  double _lowFor = 0;

  /// Raw tempo of the previous estimate.
  double _lastRaw = 0;

  /// Audio time of the next predicted beat, or null with no grid.
  double? _nextBeat;
  int _beatCount = 0;
  final _barBass = List<double>.filled(4, 0);
  int _downbeat = 0;

  double _lowPeak = 1e-6, _midPeak = 1e-6, _highPeak = 1e-6;
  double _low = 0, _mid = 0, _high = 0, _level = 0, _levelPeak = 1e-4;
  double _shortRms = 0, _longRms = 0, _shortLow = 0, _longLow = 0;
  double _quietFor = 10;

  /// Resets to "no tempo" and clears history.
  void reset() {
    _fill = 0;
    _frames = 0;
    _prevLog = null;
    _prevLog2 = null;
    _bandRef = 1e-6;
    _onset.clear();
    _bpm = 0;
    _confidence = 0;
    _pendingCount = 0;
    _locked = false;
    _agree = 0;
    _lowFor = 0;
    _lastRaw = 0;
    _nextBeat = null;
    _beatCount = 0;
    _barBass.fillRange(0, 4, 0);
    _quietFor = 10;
  }

  double get _now => (_frames * hop + _fill) / sampleRate;

  MusicState get state {
    final period = _bpm > 0 ? 60 / _bpm : 0.0;
    var phase = 0.0;
    if (_nextBeat != null && period > 0) {
      phase = (1 - (_nextBeat! - _now) / period).clamp(0.0, 0.999);
    }
    final silent = _quietFor > 2;
    final rmsRatio = _longRms > 0 ? _shortRms / _longRms : 0.0;
    final lowRatio = _longLow > 0 ? _shortLow / _longLow : 0.0;
    return MusicState(
      bpm: _bpm,
      confidence: silent ? 0 : _confidence,
      locked: _locked && !silent,
      beatPhase: phase,
      beatCount: _beatCount,
      downbeatOffset: _downbeat,
      energy: silent ? 0 : (0.25 * (rmsRatio + lowRatio)).clamp(0.0, 1.0),
      level: _level,
      low: _low,
      mid: _mid,
      high: _high,
      silent: silent,
      time: _now,
    );
  }

  /// Feeds mono samples (−1 to 1). Returns the beats that fell inside them.
  List<BeatEvent> addSamples(List<double> mono) {
    final beats = <BeatEvent>[];
    for (final s in mono) {
      _samples[_fill++] = s;
      if (_fill == frameSize) {
        _processFrame(beats);
        // Keep the second half: frames overlap by [hop].
        _samples.setRange(0, frameSize - hop, _samples, hop);
        _fill = frameSize - hop;
      }
    }
    return beats;
  }

  /// Feeds interleaved or mono 32-bit float samples straight from an audio
  /// API. Channels are averaged.
  List<BeatEvent> addInterleaved(Float32List data, int channels) {
    if (channels <= 1) return addSamples(data);
    final mono = Float64List(data.length ~/ channels);
    for (var i = 0; i < mono.length; i++) {
      var sum = 0.0;
      for (var c = 0; c < channels; c++) {
        sum += data[i * channels + c];
      }
      mono[i] = sum / channels;
    }
    return addSamples(mono);
  }

  void _processFrame(List<BeatEvent> beats) {
    _frames++;
    final dt = hop / sampleRate;

    // Loudness of the newest hop.
    var sq = 0.0;
    for (var i = frameSize - hop; i < frameSize; i++) {
      sq += _samples[i] * _samples[i];
    }
    final rms = sqrt(sq / hop);
    final db = 20 * log(max(rms, 1e-9)) / ln10;
    _quietFor = db < -55 ? _quietFor + dt : 0;

    for (var i = 0; i < frameSize; i++) {
      _re[i] = _samples[i] * _window[i];
      _im[i] = 0;
    }
    fft(_re, _im);

    final mag = Float64List(_highEnd);
    var low = 0.0, mid = 0.0, high = 0.0;
    for (var k = 1; k < _highEnd; k++) {
      final m = sqrt(_re[k] * _re[k] + _im[k] * _im[k]);
      mag[k] = m;
      if (k < _lowEnd) {
        low += m;
      } else if (k < _midEnd) {
        mid += m;
      } else {
        high += m;
      }
    }

    final bands = _bandStart.length - 1;
    final bandMag = Float64List(bands);
    var top = 0.0;
    for (var b = 0; b < bands; b++) {
      var sum = 0.0;
      for (var k = _bandStart[b]; k < _bandStart[b + 1]; k++) {
        sum += mag[k];
      }
      bandMag[b] = sum / (_bandStart[b + 1] - _bandStart[b]);
      top = max(top, bandMag[b]);
    }
    // About 10 s to fall by half.
    _bandRef = max(top, _bandRef * pow(0.5, dt / 10));
    final logMag = Float64List(bands);
    for (var b = 0; b < bands; b++) {
      logMag[b] = log(1 + 1000 * bandMag[b] / _bandRef);
    }

    // Spectral flux, bass weighted. Bass and the rest are averaged per
    // band separately: the bass is only a few bands but carries the kick.
    // Compared with the frame two hops back, which shares no samples with
    // this one (frames overlap by half), so an attack shows in full.
    var flux = 0.0;
    final prev = _prevLog2;
    if (prev != null) {
      var lowFlux = 0.0, restFlux = 0.0;
      for (var b = 0; b < bands; b++) {
        final d = logMag[b] - prev[b];
        if (d <= 0) continue;
        if (b < _bassBands) {
          lowFlux += d;
        } else {
          restFlux += d;
        }
      }
      flux = 3 * lowFlux / _bassBands + restFlux / (bands - _bassBands);
    }
    _prevLog2 = _prevLog;
    _prevLog = logMag;
    _onset.add(_quietFor > 0.5 ? 0 : flux);
    if (_onset.length > _maxHistory) _onset.removeAt(0);

    // Meters: band levels against slowly falling peaks.
    const peakFall = 0.9995;
    _lowPeak = max(low, _lowPeak * peakFall);
    _midPeak = max(mid, _midPeak * peakFall);
    _highPeak = max(high, _highPeak * peakFall);
    _levelPeak = max(rms, _levelPeak * peakFall);
    double ease(double old, double v) => v > old ? v : old * 0.85 + v * 0.15;
    _low = ease(_low, low / _lowPeak);
    _mid = ease(_mid, mid / _midPeak);
    _high = ease(_high, high / _highPeak);
    _level = ease(_level, rms / _levelPeak);

    // Energy: short-term against long-term loudness and bass.
    if (_quietFor == 0) {
      final aShort = dt / 1.5, aLong = dt / 30;
      _shortRms += (rms - _shortRms) * aShort;
      _longRms += (rms - _longRms) * (_longRms == 0 ? 1 : aLong);
      _shortLow += (low - _shortLow) * aShort;
      _longLow += (low - _longLow) * (_longLow == 0 ? 1 : aLong);
    }

    // Re-estimate tempo and phase twice a second once there is enough.
    if (_frames % _every == 0 && _onset.length >= _frameRate * 4) {
      _estimate();
    }
    if (_quietFor > 4) {
      _confidence = 0;
      _nextBeat = null;
    }
    if (_quietFor > 2) {
      _locked = false;
      _agree = 0;
    }
    _emitBeats(beats, low);
  }

  void _emitBeats(List<BeatEvent> beats, double low) {
    final next = _nextBeat;
    if (next == null || _bpm <= 0) return;
    final period = 60 / _bpm;
    final now = _now;
    var t = next;
    while (now >= t) {
      final inBar = _beatCount % 4;
      _barBass[inBar] = _barBass[inBar] * 0.9 + low;
      var best = 0;
      for (var i = 1; i < 4; i++) {
        if (_barBass[i] > _barBass[best]) best = i;
      }
      _downbeat = best;
      if (_quietFor < 2) {
        beats.add(BeatEvent(
          index: _beatCount,
          time: t,
          bpm: _bpm,
          isDownbeat: inBar == _downbeat,
        ));
      }
      _beatCount++;
      t += period;
    }
    _nextBeat = t;
  }

  /// Confidence (and 3 repeats of the same tempo) needed to gain lock.
  static const gainConfidence = MusicState.lockConfidence;

  /// Once locked, the lock holds until the confidence has stayed under
  /// this for [holdSeconds].
  static const holdConfidence = 0.1;
  static const holdSeconds = 6.0;

  /// How long after a drum's attack its onset peak shows, in seconds:
  /// measured on synthetic kicks across 87–150 BPM.
  static const onsetLag = 0.012;

  /// Re-estimates per second.
  int get _every => (_frameRate / 2).round();

  /// True when [a] is half, double, 2:3 or 3:2 of [b] (within 4%).
  static bool _isRelated(double a, double b) {
    for (final r in const [0.5, 2.0, 2 / 3, 1.5, 0.75, 4 / 3]) {
      if ((a / b - r).abs() / r < 0.04) return true;
    }
    return false;
  }

  void _estimate() {
    final every = _every;
    final n = _onset.length;
    // Envelope minus its mean, half-wave rectified, lightly blurred.
    // Envelope minus a local average (about a quarter second), half-wave
    // rectified: keeps the attacks and drops the sustained wash that
    // reverb, pads and dense mixes add, which would otherwise flatten
    // the autocorrelation.
    final half = max(2, (_frameRate * 0.12).round());
    final prefix = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      prefix[i + 1] = prefix[i] + _onset[i];
    }
    final e = Float64List(n);
    for (var i = 0; i < n; i++) {
      final a = max(0, i - half), b = min(n, i + half + 1);
      final local = (prefix[b] - prefix[a]) / (b - a);
      e[i] = max(0, _onset[i] - local);
    }
    // Light blur so onsets a few ms early or late still line up.
    const kernel = [0.1, 0.2, 0.4, 0.2, 0.1];
    final s = Float64List(n);
    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      var v = 0.0;
      for (var k = 0; k < kernel.length; k++) {
        final j = i + k - 2;
        if (j >= 0 && j < n) v += kernel[k] * e[j];
      }
      s[i] = v;
      energy += v * v;
    }
    if (energy <= 1e-9) return;
    energy /= n;

    // Autocorrelation at fractional lags (linear interpolation), so a
    // period that falls between whole frames scores as well as its
    // multiples do.
    double ac(double lag) {
      final whole = lag.floor();
      final frac = lag - whole;
      if (whole < 1 || whole + 1 >= n) return 0;
      var sum = 0.0;
      for (var i = whole + 1; i < n; i++) {
        sum += s[i] * (s[i - whole] * (1 - frac) + s[i - whole - 1] * frac);
      }
      return sum / (n - whole - 1);
    }

    const step = 0.25;
    final minLag = _frameRate * 60 / maxBpm;
    final maxLag = _frameRate * 60 / minBpm;
    var bestLag = 0.0;
    var bestScore = double.negativeInfinity;
    var bestAc = 0.0;
    var sum = 0.0, count = 0;
    for (var lag = minLag; lag <= maxLag; lag += step) {
      final a = ac(lag);
      final bpm = 60 * _frameRate / lag;
      final prior = exp(-0.5 * pow(log(bpm / 120) / ln2 / 0.9, 2));
      // Scored on how well the envelope repeats at the beat, 2 beats and
      // a bar: a wrong tempo 2:3 or 3:2 off the true one can match one of
      // those but not all three.
      final score = (a + ac(lag * 2) + ac(lag * 4)) * (0.6 + 0.4 * prior);
      sum += a;
      count++;
      if (score > bestScore) {
        bestScore = score;
        bestLag = lag;
        bestAc = a;
      }
    }
    if (bestLag == 0) return;
    // Refine around the winner on the bar-length lag too: a 4-beat lag
    // pins the period four times as finely as a 1-beat one, and a tempo
    // a fraction of a percent off drifts the grid off the beat.
    var bestFine = double.negativeInfinity;
    final coarse = bestLag;
    for (var lag = coarse - step; lag <= coarse + step; lag += step / 20) {
      final f = ac(lag) + ac(lag * 2) + 2 * ac(lag * 4);
      if (f > bestFine) {
        bestFine = f;
        bestLag = lag;
      }
    }
    bestAc = ac(bestLag);
    final bpm = 60 * _frameRate / bestLag;
    final avg = count > 0 ? sum / count : 0;
    // Confidence: how far the envelope repeats at the beat, 2 beats and
    // a bar, above its typical self-similarity. Averaging the three
    // keeps syncopated grooves (which repeat best per bar) confident and
    // makes a chance peak in noise much less likely.
    final rep = (bestAc + ac(bestLag * 2) + ac(bestLag * 4)) / 3;
    final conf = ((rep - avg) / max(1e-12, energy - avg)).clamp(0.0, 1.0);

    // Hysteresis: small drifts blend in; a new tempo must repeat first.
    // While locked, a tempo related to the current one (half, double,
    // 2:3 or 3:2, the usual mistakes on syncopated music) must repeat for
    // longer before it takes over, so a busy bar can't flip the grid.
    final related = _bpm > 0 && _isRelated(bpm, _bpm);
    final needed = _locked && related ? 6 : 2;
    if (_bpm == 0 || (bpm - _bpm).abs() / _bpm < 0.04) {
      _bpm = _bpm == 0 ? bpm : _bpm * 0.7 + bpm * 0.3;
      _pendingCount = 0;
    } else if ((bpm - _pendingBpm).abs() / bpm < 0.04) {
      if (++_pendingCount >= needed) {
        _bpm = bpm;
        _pendingCount = 0;
        _nextBeat = null;
      }
    } else {
      _pendingBpm = bpm;
      _pendingCount = 1;
    }
    _confidence = _confidence * 0.6 + conf * 0.4;

    // Lock state.
    final steady = _lastRaw > 0 && (bpm - _lastRaw).abs() / bpm < 0.03;
    _agree = steady ? _agree + 1 : 0;
    _lastRaw = bpm;
    final dt = every / _frameRate;
    if (!_locked) {
      _lowFor = 0;
      if (_confidence >= gainConfidence && _agree >= 2) _locked = true;
    } else {
      final low = _confidence < holdConfidence && !(steady || related);
      _lowFor = _confidence < holdConfidence ? _lowFor + dt : 0;
      if (_lowFor >= holdSeconds || (low && _confidence < holdConfidence / 2)) {
        _locked = false;
        _agree = 0;
      }
    }

    _alignPhase(s);
  }

  /// Finds where the beats fall in the envelope and moves the grid there.
  void _alignPhase(Float64List e) {
    final period = _frameRate * 60 / _bpm; // in frames
    final n = e.length;
    final window = min(n, (_frameRate * 4).round());
    double at(double x) {
      final i = x.floor();
      if (i < 0 || i + 1 >= n) return i == n - 1 ? e[i] : 0;
      final f = x - i;
      return e[i] * (1 - f) + e[i + 1] * f;
    }

    // Quarter-frame steps with interpolation: whole-frame steps leave the
    // grid up to 5 ms off, and the error changes with the tempo.
    var bestOffset = 0.0;
    var best = double.negativeInfinity;
    for (var off = 0.0; off < period; off += 0.25) {
      var sum = 0.0;
      for (var k = 0;; k++) {
        final x = n - 1 - off - k * period;
        if (x < n - window || x < 0) break;
        sum += at(x);
      }
      if (sum > best) {
        best = sum;
        bestOffset = off;
      }
    }
    final periodS = 60 / _bpm;
    // The newest frame's onset value belongs to the hop that just ended;
    // the onset itself sits about half a hop earlier, and the flux (taken
    // against two hops back) peaks [onsetLag] after the attack starts.
    final lastBeat = _now -
        (bestOffset + 0.5) / _frameRate -
        (frameSize - hop) / sampleRate -
        onsetLag;
    var target = lastBeat;
    while (target <= _now) {
      target += periodS;
    }
    final current = _nextBeat;
    if (current == null) {
      _nextBeat = target;
      return;
    }
    // Nudge the running grid towards the measured one (shortest way round).
    var err = target - current;
    err -= periodS * (err / periodS).round();
    _nextBeat = current + err * 0.35;
  }
}
