import 'dart:math';
import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

/// A synthetic dance loop: kick on every beat, hi-hat on the off-beats,
/// a quiet pad, and a little noise. Returns the samples and kick times.
(Float64List, List<double>) synthLoop({
  required double bpm,
  required double seconds,
  double sampleRate = 48000,
  double start = 0.13,
  double amplitude = 0.8,
  int seed = 1,
}) {
  final rnd = Random(seed);
  final n = (seconds * sampleRate).round();
  final out = Float64List(n);
  final period = 60 / bpm;
  final kicks = <double>[];
  for (var t = start; t < seconds; t += period) {
    kicks.add(t);
    final i0 = (t * sampleRate).round();
    for (var i = 0; i < (0.15 * sampleRate) && i0 + i < n; i++) {
      final tt = i / sampleRate;
      final f = 50 + 90 * exp(-tt * 30);
      out[i0 + i] += amplitude * exp(-tt * 18) * sin(2 * pi * f * tt);
    }
    final h0 = ((t + period / 2) * sampleRate).round();
    for (var i = 0; i < (0.04 * sampleRate) && h0 + i < n; i++) {
      out[h0 + i] += 0.15 *
          amplitude *
          exp(-i / sampleRate * 80) *
          (rnd.nextDouble() * 2 - 1);
    }
  }
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    out[i] += 0.05 * amplitude * sin(2 * pi * 220 * t) +
        0.01 * (rnd.nextDouble() * 2 - 1);
  }
  return (out, kicks);
}

List<BeatEvent> feed(BeatTracker t, Float64List samples, {int chunk = 960}) {
  final beats = <BeatEvent>[];
  for (var i = 0; i < samples.length; i += chunk) {
    beats.addAll(t.addSamples(
        Float64List.sublistView(samples, i, min(samples.length, i + chunk))));
  }
  return beats;
}

void main() {
  for (final bpm in const [87.0, 96.0, 120.0, 128.0, 140.0, 150.0]) {
    test('locks to ${bpm.toStringAsFixed(0)} BPM and lands on the kicks', () {
      final (samples, kicks) = synthLoop(bpm: bpm, seconds: 16);
      final tracker = BeatTracker();
      final beats = feed(tracker, samples);
      final s = tracker.state;
      expect(s.bpm, closeTo(bpm, bpm * 0.015), reason: 'bpm ${s.bpm}');
      expect(s.locked, isTrue, reason: 'confidence ${s.confidence}');
      final late = beats.where((b) => b.time > 10).toList();
      expect(late.length, greaterThan(5));
      for (final b in late) {
        final nearest = kicks.map((k) => (k - b.time).abs()).reduce(min);
        expect(nearest, lessThan(0.035), reason: '$b');
      }
    });
  }

  test('noise and random hits never lock', () {
    const sr = 44100.0;
    final n = (sr * 20).round();
    final rnd = Random(7);
    final white = Float64List(n);
    for (var i = 0; i < n; i++) {
      white[i] = 0.3 * (rnd.nextDouble() * 2 - 1);
    }
    final hits = Float64List(n);
    for (var k = 0; k < 80; k++) {
      final i0 = rnd.nextInt(n);
      for (var i = 0; i < 4000 && i0 + i < n; i++) {
        hits[i0 + i] += 0.6 * exp(-i / 600) * sin(i * 0.01);
      }
    }
    for (var i = 0; i < n; i++) {
      hits[i] += 0.01 * (rnd.nextDouble() * 2 - 1);
    }
    for (final sound in [white, hits]) {
      final t = BeatTracker(sampleRate: sr);
      for (var i = 0; i < n; i += 441) {
        t.addSamples(Float64List.sublistView(sound, i, min(n, i + 441)));
        if (i > sr * 6) {
          expect(t.state.locked, isFalse,
              reason: 'confidence ${t.state.confidence}');
        }
      }
    }
  });

  test('locks on a 44.1 kHz device too', () {
    final (samples, _) = synthLoop(bpm: 117, seconds: 12, sampleRate: 44100);
    final t = BeatTracker(sampleRate: 44100);
    feed(t, samples, chunk: 882);
    expect(t.state.locked, isTrue);
    expect(t.state.bpm, closeTo(117, 117 * 0.015));
  });

  test('silence gives no beats and reports silent', () {
    final tracker = BeatTracker();
    final beats = feed(tracker, Float64List(48000 * 6));
    expect(beats, isEmpty);
    expect(tracker.state.silent, isTrue);
    expect(tracker.state.locked, isFalse);
  });

  test('keeps tempo through a short breakdown, then follows a new tempo', () {
    final tracker = BeatTracker();
    final (a, _) = synthLoop(bpm: 124, seconds: 12);
    feed(tracker, a);
    expect(tracker.state.bpm, closeTo(124, 2));
    final (b, _) = synthLoop(bpm: 100, seconds: 14, seed: 2);
    feed(tracker, b);
    expect(tracker.state.bpm, closeTo(100, 2));
  });

  test('energy rises when the music gets louder', () {
    final tracker = BeatTracker();
    final (quiet, _) = synthLoop(bpm: 120, seconds: 40, amplitude: 0.2);
    feed(tracker, quiet);
    final before = tracker.state.energy;
    final (loud, _) = synthLoop(bpm: 120, seconds: 4, amplitude: 0.8);
    feed(tracker, loud);
    expect(before, closeTo(0.5, 0.15));
    expect(tracker.state.energy, greaterThan(before + 0.2));
  });

  test('stereo interleaved input is mixed to mono', () {
    final (mono, _) = synthLoop(bpm: 120, seconds: 10);
    final stereo = Float32List(mono.length * 2);
    for (var i = 0; i < mono.length; i++) {
      stereo[2 * i] = mono[i];
      stereo[2 * i + 1] = mono[i];
    }
    final tracker = BeatTracker();
    for (var i = 0; i < stereo.length; i += 1920) {
      tracker.addInterleaved(
          Float32List.sublistView(stereo, i, min(stereo.length, i + 1920)), 2);
    }
    expect(tracker.state.bpm, closeTo(120, 2));
  });
}
