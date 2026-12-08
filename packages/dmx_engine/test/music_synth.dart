import 'dart:math';
import 'dart:typed_data';

/// Synthetic "real-world" music for beat tracker tests: denser and messier
/// than a bare kick loop, so lock reliability can be measured.
///
/// Every style has a bassline, chords and a lead/vocal line on top of the
/// drums, small human timing errors, a room tail and background noise.
enum Style {
  /// Four-on-the-floor house/EDM, 16th hats, claps on 2 and 4.
  house,

  /// Pop/rock: kick on 1 and 3 (plus a pickup), loud snare on 2 and 4,
  /// strummed chords on 8ths.
  pop,

  /// Hip-hop: syncopated kick, hard snare on 2 and 4, swung hats.
  hiphop,

  /// Drum and bass style break at high tempo: kick on 1 and the "and" of 3,
  /// snare on 2 and 4.
  breakbeat,

  /// Latin/reggaeton dembow: kick on every beat, snare on the "3-e" and "4"
  /// pattern, lots of off-beat percussion.
  dembow,
}

class SynthTrack {
  SynthTrack(this.samples, this.beats, this.sampleRate);
  final Float64List samples;

  /// Times of the true beats (quarter notes), in seconds.
  final List<double> beats;
  final double sampleRate;
}

SynthTrack synthMusic({
  required Style style,
  required double bpm,
  required double seconds,
  double sampleRate = 48000,
  double level = 0.5,
  double noise = 0.01,
  double jitter = 0.008,
  double room = 0.3,
  double start = 0.21,
  int seed = 1,

  /// False for a breakdown: no drums or bass, only chords and the lead.
  bool drums = true,
}) {
  final rnd = Random(seed);
  final n = (seconds * sampleRate).round();
  final out = Float64List(n);
  final period = 60 / bpm;
  final beats = <double>[];

  void kick(double t, double amp) {
    final i0 = (t * sampleRate).round();
    for (var i = 0; i < 0.25 * sampleRate && i0 + i < n; i++) {
      if (i0 + i < 0) continue;
      final tt = i / sampleRate;
      final f = 48 + 110 * exp(-tt * 35);
      out[i0 + i] += amp * exp(-tt * 12) * sin(2 * pi * f * tt);
    }
  }

  void noiseHit(double t, double amp, double decay, double dur,
      {double tone = 0}) {
    final i0 = (t * sampleRate).round();
    var lp = 0.0;
    for (var i = 0; i < dur * sampleRate && i0 + i < n; i++) {
      if (i0 + i < 0) continue;
      final tt = i / sampleRate;
      final w = rnd.nextDouble() * 2 - 1;
      lp += (w - lp) * 0.5;
      var v = w - lp; // brighter
      if (tone > 0) v = 0.6 * v + 0.4 * sin(2 * pi * tone * tt);
      out[i0 + i] += amp * exp(-tt * decay) * v;
    }
  }

  void snare(double t, double amp) => noiseHit(t, amp, 22, 0.2, tone: 190);
  void hat(double t, double amp) => noiseHit(t, amp, 90, 0.05);
  void clap(double t, double amp) {
    for (var k = 0; k < 3; k++) {
      noiseHit(t + k * 0.008, amp * 0.6, 40, 0.12, tone: 1200);
    }
  }

  double human() => (rnd.nextDouble() * 2 - 1) * jitter;

  // Drums, bar by bar.
  final bars = (seconds / (4 * period)).ceil() + 1;
  for (var bar = 0; bar < bars; bar++) {
    final b0 = start + bar * 4 * period;
    for (var q = 0; q < 4; q++) {
      final t = b0 + q * period;
      if (t < seconds) beats.add(t);
    }
    double at(double beat) => b0 + beat * period + human();
    if (!drums) continue;
    switch (style) {
      case Style.house:
        for (var q = 0; q < 4; q++) {
          kick(at(q.toDouble()), 0.9);
        }
        clap(at(1), 0.35);
        clap(at(3), 0.35);
        for (var s = 0; s < 16; s++) {
          hat(at(s / 4), s.isOdd ? 0.08 : (s % 4 == 2 ? 0.2 : 0.1));
        }
      case Style.pop:
        kick(at(0), 0.8);
        kick(at(2), 0.8);
        kick(at(2.5), 0.5);
        if (bar.isOdd) kick(at(3.5), 0.4);
        snare(at(1), 0.6);
        snare(at(3), 0.6);
        for (var s = 0; s < 8; s++) {
          hat(at(s / 2), 0.12);
        }
      case Style.hiphop:
        const swing = 0.08;
        kick(at(0), 0.9);
        kick(at(0.75), 0.5);
        kick(at(1.5 + swing), 0.6);
        kick(at(2.5), 0.7);
        snare(at(1), 0.7);
        snare(at(3), 0.7);
        for (var s = 0; s < 8; s++) {
          hat(at(s / 2 + (s.isOdd ? swing : 0)), s.isOdd ? 0.07 : 0.12);
        }
      case Style.breakbeat:
        kick(at(0), 0.9);
        kick(at(2.5), 0.8);
        snare(at(1), 0.75);
        snare(at(3), 0.75);
        if (bar % 2 == 1) snare(at(3.75), 0.35);
        for (var s = 0; s < 8; s++) {
          hat(at(s / 2), 0.1);
        }
      case Style.dembow:
        for (var q = 0; q < 4; q++) {
          kick(at(q.toDouble()), 0.8);
        }
        snare(at(0.75), 0.45);
        snare(at(1.5), 0.5);
        snare(at(2.75), 0.45);
        snare(at(3.5), 0.5);
        for (var s = 0; s < 8; s++) {
          hat(at(s / 2 + 0.25), 0.06);
        }
    }
  }

  // Bassline: 8th notes following a chord root, sawtooth-ish.
  const roots = [55.0, 55.0 * 1.335, 55.0 * 1.189, 55.0 * 1.498];
  final eighth = period / 2;
  for (var k = 0; drums && start + k * eighth < seconds; k++) {
    final t0 = start + k * eighth + human();
    final f = roots[(k ~/ 8) % 4] * (k % 4 == 3 ? 2 : 1);
    final i0 = (t0 * sampleRate).round();
    final len = (eighth * 0.9 * sampleRate).round();
    for (var i = 0; i < len && i0 + i < n; i++) {
      if (i0 + i < 0) continue;
      final tt = i / sampleRate;
      final env = min(1.0, tt * 200) * exp(-tt * 3);
      final ph = (f * tt) % 1.0;
      out[i0 + i] += 0.18 * env * (2 * ph - 1);
    }
  }

  // Chords (sustained pad that changes every bar) and a wandering lead
  // "vocal" with vibrato whose notes start off the grid.
  final chord = [1.0, 1.26, 1.5];
  var leadF = 330.0, leadNext = start + 0.37 * period, leadPh = 0.0;
  var vib = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    final bar = ((t - start) / (4 * period)).floor();
    final root = 220 * roots[(bar.abs()) % 4] / 55;
    var pad = 0.0;
    for (final c in chord) {
      pad += sin(2 * pi * root * c * t);
    }
    out[i] += 0.03 * pad;
    if (t >= leadNext) {
      const scale = [1.0, 1.125, 1.26, 1.335, 1.5, 1.68, 1.89, 2.0];
      leadF = 262 * scale[rnd.nextInt(scale.length)];
      leadNext = t + period * (0.5 + rnd.nextInt(4) * 0.5) * 1.07;
    }
    vib += 2 * pi * 5.5 / sampleRate;
    leadPh += leadF * (1 + 0.01 * sin(vib)) / sampleRate;
    out[i] += 0.06 * sin(2 * pi * leadPh) + 0.02 * sin(4 * pi * leadPh);
  }

  // Room: a short feedback-delay tail, like a mic in a hall.
  if (room > 0) {
    for (final (d, g) in [(0.023, 0.5), (0.041, 0.4), (0.067, 0.3)]) {
      final di = (d * sampleRate).round();
      for (var i = di; i < n; i++) {
        out[i] += room * g * out[i - di];
      }
    }
  }

  // Normalise to [level] peak, add background noise.
  var peak = 1e-9;
  for (final v in out) {
    peak = max(peak, v.abs());
  }
  for (var i = 0; i < n; i++) {
    out[i] = out[i] / peak * level + noise * (rnd.nextDouble() * 2 - 1);
  }
  return SynthTrack(out, beats, sampleRate);
}

/// Speech-like audio: voiced syllables at an irregular 3–6 per second with
/// gliding pitch, pauses between phrases, plus consonant noise bursts.
Float64List synthSpeech({
  required double seconds,
  double sampleRate = 48000,
  int seed = 1,
}) {
  final rnd = Random(seed);
  final n = (seconds * sampleRate).round();
  final out = Float64List(n);
  var t = 0.1;
  while (t < seconds) {
    // A phrase of 4–12 syllables, then a pause.
    final syllables = 4 + rnd.nextInt(9);
    for (var s = 0; s < syllables && t < seconds; s++) {
      final len = 0.1 + rnd.nextDouble() * 0.2;
      final f0 = 110 + rnd.nextDouble() * 120;
      final i0 = (t * sampleRate).round();
      var ph = 0.0;
      for (var i = 0; i < len * sampleRate && i0 + i < n; i++) {
        final tt = i / sampleRate;
        final env = sin(pi * tt / len);
        ph += f0 * (1 - 0.2 * tt / len) / sampleRate;
        var v = 0.0;
        for (var h = 1; h <= 8; h++) {
          v += sin(2 * pi * h * ph) / h;
        }
        out[i0 + i] += 0.25 * env * v;
      }
      if (rnd.nextBool()) {
        for (var i = 0; i < 0.04 * sampleRate && i0 + i < n; i++) {
          out[i0 + i] += 0.08 * (rnd.nextDouble() * 2 - 1);
        }
      }
      t += len + 0.02 + rnd.nextDouble() * 0.12;
    }
    t += 0.3 + rnd.nextDouble() * 0.9;
  }
  for (var i = 0; i < n; i++) {
    out[i] += 0.003 * (rnd.nextDouble() * 2 - 1);
  }
  return out;
}

/// A noisy room: several overlapping speech voices, random clinks and
/// claps, and background hum.
Float64List synthCrowd({
  required double seconds,
  double sampleRate = 48000,
  int seed = 1,
}) {
  final rnd = Random(seed);
  final n = (seconds * sampleRate).round();
  final out = Float64List(n);
  for (var v = 0; v < 4; v++) {
    final s = synthSpeech(
        seconds: seconds, sampleRate: sampleRate, seed: seed * 10 + v);
    for (var i = 0; i < n; i++) {
      out[i] += 0.4 * s[i];
    }
  }
  for (var k = 0; k < seconds * 2; k++) {
    final i0 = rnd.nextInt(n);
    final f = 2000 + rnd.nextDouble() * 3000;
    for (var i = 0; i < 0.08 * sampleRate && i0 + i < n; i++) {
      final tt = i / sampleRate;
      out[i0 + i] += 0.3 * exp(-tt * 60) * sin(2 * pi * f * tt);
    }
  }
  for (var i = 0; i < n; i++) {
    out[i] += 0.02 * sin(2 * pi * 50 * i / sampleRate) +
        0.01 * (rnd.nextDouble() * 2 - 1);
  }
  return out;
}
