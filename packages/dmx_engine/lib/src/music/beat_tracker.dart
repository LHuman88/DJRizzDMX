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
  });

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

  /// Confidence needed before the tempo drives the lights. Steady music
  /// scores 0.3–0.8; noise, speech and random hits stay under about 0.12.
  static const lockConfidence = 0.2;

  /// True when the tempo is confident enough to drive the lights.
  bool get locked => bpm > 0 && confidence >= lockConfidence && !silent;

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
/// gentle preference for 90–140 BPM, beat phase from a comb filter over the
/// same window, then a phase-locked beat grid that emits [BeatEvent]s and
/// nudges itself towards the onsets.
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

  final _samples = Float64List(frameSize);
  int _fill = 0;
  int _frames = 0;
  final _re = Float64List(frameSize);
  final _im = Float64List(frameSize);
  Float64List? _prevLog;

  /// Onset envelope, newest last.
  final List<double> _onset = [];

  double _bpm = 0;
  double _confidence = 0;
  double _pendingBpm = 0;
  int _pendingCount = 0;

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
    _onset.clear();
    _bpm = 0;
    _confidence = 0;
    _pendingCount = 0;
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

    final logMag = Float64List(_highEnd);
    var low = 0.0, mid = 0.0, high = 0.0;
    for (var k = 1; k < _highEnd; k++) {
      final m = sqrt(_re[k] * _re[k] + _im[k] * _im[k]);
      logMag[k] = log(1 + 100 * m);
      if (k < _lowEnd) {
        low += m;
      } else if (k < _midEnd) {
        mid += m;
      } else {
        high += m;
      }
    }

    // Spectral flux, bass weighted.
    // Bass and the rest are averaged per bin separately: the bass band
    // is only a few bins wide but carries the kick.
    var flux = 0.0;
    final prev = _prevLog;
    if (prev != null) {
      var lowFlux = 0.0, restFlux = 0.0;
      for (var k = 1; k < _highEnd; k++) {
        final d = logMag[k] - prev[k];
        if (d <= 0) continue;
        if (k < _lowEnd) {
          lowFlux += d;
        } else {
          restFlux += d;
        }
      }
      flux = 3 * lowFlux / (_lowEnd - 1) + restFlux / (_highEnd - _lowEnd);
    }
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
    final every = (_frameRate / 2).round();
    if (_frames % every == 0 && _onset.length >= _frameRate * 4) {
      _estimate();
    }
    if (_quietFor > 4) {
      _confidence = 0;
      _nextBeat = null;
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

  void _estimate() {
    final n = _onset.length;
    // Envelope minus its mean, half-wave rectified, lightly blurred.
    var mean = 0.0;
    for (final v in _onset) {
      mean += v;
    }
    mean /= n;
    final e = Float64List(n);
    for (var i = 0; i < n; i++) {
      e[i] = max(0, _onset[i] - mean);
    }
    final s = Float64List(n);
    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      s[i] = 0.5 * e[i] +
          0.25 * (i > 0 ? e[i - 1] : 0) +
          0.25 * (i + 1 < n ? e[i + 1] : 0);
      energy += s[i] * s[i];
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
      final score = (a + 0.5 * ac(lag * 2)) * (0.6 + 0.4 * prior);
      sum += a;
      count++;
      if (score > bestScore) {
        bestScore = score;
        bestLag = lag;
        bestAc = a;
      }
    }
    if (bestLag == 0) return;
    // Refine around the winner.
    for (var lag = bestLag - step; lag <= bestLag + step; lag += step / 5) {
      final a = ac(lag);
      if (a > bestAc) {
        bestAc = a;
        bestLag = lag;
      }
    }
    final bpm = 60 * _frameRate / bestLag;
    final avg = count > 0 ? sum / count : 0;
    final conf = ((bestAc - avg) / energy).clamp(0.0, 1.0);

    // Hysteresis: small drifts blend in; a new tempo must repeat first.
    if (_bpm == 0 || (bpm - _bpm).abs() / _bpm < 0.04) {
      _bpm = _bpm == 0 ? bpm : _bpm * 0.7 + bpm * 0.3;
      _pendingCount = 0;
    } else if ((bpm - _pendingBpm).abs() / bpm < 0.04) {
      if (++_pendingCount >= 2) {
        _bpm = bpm;
        _pendingCount = 0;
        _nextBeat = null;
      }
    } else {
      _pendingBpm = bpm;
      _pendingCount = 1;
    }
    _confidence = _confidence * 0.6 + conf * 0.4;

    _alignPhase(e);
  }

  /// Finds where the beats fall in the envelope and moves the grid there.
  void _alignPhase(Float64List e) {
    final period = _frameRate * 60 / _bpm; // in frames
    final n = e.length;
    final window = min(n, (_frameRate * 4).round());
    var bestOffset = 0.0;
    var best = double.negativeInfinity;
    for (var off = 0; off < period.ceil(); off++) {
      var s = 0.0;
      for (var k = 0;; k++) {
        final idx = (n - 1 - off - k * period).round();
        if (idx < n - window || idx < 1) break;
        // Onsets are a frame wide; take the local peak.
        s += max(e[idx], max(e[idx - 1], idx + 1 < n ? e[idx + 1] : 0));
      }
      if (s > best) {
        best = s;
        bestOffset = off.toDouble();
      }
    }
    final periodS = 60 / _bpm;
    // The newest frame's onset value belongs to the hop that just ended;
    // the onset itself sits about half a hop earlier.
    final lastBeat =
        _now - (bestOffset + 0.5) / _frameRate - (frameSize - hop) / sampleRate;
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
