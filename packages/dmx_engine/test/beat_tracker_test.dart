import 'dart:math';
import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

import 'music_synth.dart';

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
        expect(nearest, lessThan(0.02), reason: '$b');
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

  /// Locked share of the time after the first [warmup] seconds, and the
  /// share with the right tempo.
  (double, double) lockStats(BeatTracker t, SynthTrack track,
      {double warmup = 8}) {
    var locked = 0, right = 0, total = 0;
    final s = track.samples;
    final step = (track.sampleRate / 50).round();
    final bpm = 60 / (track.beats[1] - track.beats[0]);
    for (var i = 0; i < s.length; i += step) {
      t.addSamples(Float64List.sublistView(s, i, min(s.length, i + step)));
      if (i < warmup * track.sampleRate) continue;
      total++;
      if (t.state.locked) locked++;
      if ((t.state.bpm / bpm - 1).abs() < 0.03) right++;
    }
    return (locked / total, right / total);
  }

  group('real-world music', () {
    // Each style in a clean line-in and in a "mic across a noisy, echoey
    // room" setting: quiet, background noise, sloppy timing, room tail.
    // Before the lock hysteresis and bar-level confidence, the room
    // setting locked about 60% of the time on pop and hip-hop.
    for (final style in Style.values) {
      for (final bpm in const [100.0, 128.0]) {
        for (final room in [false, true]) {
          final where = room ? 'through a room mic' : 'on line-in';
          test('${style.name} at ${bpm.round()} BPM $where stays locked', () {
            final track = synthMusic(
              style: style,
              bpm: bpm,
              seconds: 30,
              level: room ? 0.05 : 0.5,
              noise: room ? 0.008 : 0.01,
              jitter: room ? 0.015 : 0.008,
              room: room ? 0.6 : 0.3,
              seed: bpm.round() + style.index,
            );
            final (locked, right) = lockStats(BeatTracker(), track);
            expect(locked, greaterThan(0.95), reason: 'locked $locked');
            expect(right, greaterThan(0.95), reason: 'right tempo $right');
          });
        }
      }
    }

    test('syncopated hip-hop and breaks get the tempo, not 2:3 of it', () {
      for (final (style, bpm) in [
        (Style.hiphop, 124.0),
        (Style.breakbeat, 124.0),
        (Style.breakbeat, 140.0),
      ]) {
        final track = synthMusic(style: style, bpm: bpm, seconds: 24);
        final t = BeatTracker();
        lockStats(t, track);
        expect(t.state.bpm, closeTo(bpm, bpm * 0.015),
            reason: '${style.name} $bpm');
      }
    });

    test('locks within 6 seconds of the music starting', () {
      final track = synthMusic(style: Style.pop, bpm: 120, seconds: 10);
      final t = BeatTracker();
      double? lockedAt;
      final s = track.samples;
      for (var i = 0; i < s.length && lockedAt == null; i += 960) {
        t.addSamples(Float64List.sublistView(s, i, min(s.length, i + 960)));
        if (t.state.locked) lockedAt = t.state.time;
      }
      expect(lockedAt, isNotNull);
      expect(lockedAt, lessThan(6));
    });

    test('holds lock and the beat grid through a 4 second breakdown', () {
      final t = BeatTracker();
      final a = synthMusic(style: Style.house, bpm: 126, seconds: 16);
      lockStats(t, a);
      expect(t.state.locked, isTrue);
      final breakdown = synthMusic(
          style: Style.house, bpm: 126, seconds: 4, drums: false, seed: 2);
      for (var i = 0; i < breakdown.samples.length; i += 960) {
        t.addSamples(Float64List.sublistView(
            breakdown.samples, i, min(breakdown.samples.length, i + 960)));
        expect(t.state.locked, isTrue, reason: 'at ${t.state.time}');
      }
      expect(t.state.bpm, closeTo(126, 2));
    });

    test('drops lock once the music stops', () {
      final t = BeatTracker();
      lockStats(t, synthMusic(style: Style.house, bpm: 126, seconds: 12));
      expect(t.state.locked, isTrue);
      feed(t, Float64List(48000 * 3));
      expect(t.state.locked, isFalse);
    });
  });

  test('speech and a noisy crowd never lock', () {
    for (var seed = 1; seed <= 3; seed++) {
      for (final sound in [
        synthSpeech(seconds: 30, seed: seed),
        synthCrowd(seconds: 30, seed: seed),
      ]) {
        final t = BeatTracker();
        for (var i = 0; i < sound.length; i += 960) {
          t.addSamples(
              Float64List.sublistView(sound, i, min(sound.length, i + 960)));
          expect(t.state.locked, isFalse,
              reason: 'seed $seed at ${t.state.time}s, '
                  'confidence ${t.state.confidence}');
        }
      }
    }
  });

  test('a hand-built state still uses the confidence threshold', () {
    expect(const MusicState(bpm: 120, confidence: 0.3, silent: false).locked,
        isTrue);
    expect(const MusicState(bpm: 120, confidence: 0.1, silent: false).locked,
        isFalse);
    expect(
        const MusicState(bpm: 120, confidence: 0.1, silent: false, locked: true)
            .locked,
        isTrue);
  });
}
