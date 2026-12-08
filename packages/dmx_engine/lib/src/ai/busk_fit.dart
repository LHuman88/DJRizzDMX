import 'dart:math';

import '../music/song_map.dart';
import 'busk_design.dart';

/// When each cue of [d]'s timeline starts, in seconds into the song,
/// fitted to what was measured of the song ([m]). Null when there is
/// nothing to fit to (the player then counts Claude's bars at its tempo).
///
/// Claude lays out the song in bars, and its bars drift: a tempo a little
/// off, a part a few bars long, a section it remembered wrong. So the
/// measured form wins:
/// 1. Claude's bars become seconds from the learned first downbeat, at
///    the measured tempo (or double or half of it, if that is how Claude
///    counted).
/// 2. Each cue start moves onto the nearest measured part start (a sung
///    section from the lyrics, or a change in energy heard while
///    learning) within about two bars.
/// 3. Cues between those anchors are spread in proportion between them.
/// 4. Every start lands on a downbeat of the learned beat grid.
/// The first cue always starts at 0 s, so the intro has a look.
List<double>? fitTimeline(BuskDesign d, SongMap m) {
  final tl = d.timeline;
  if (tl.isEmpty) return null;
  final hasGrid = m.bpm > 0;
  final anchors = <double>{
    for (final p in m.lyricParts) p.start,
    if (m.coverage > 0.25)
      for (final p in m.energyParts) p.start,
  }.where((t) => t > 0.5).toList()
    ..sort();
  if (!hasGrid && anchors.isEmpty) return null;

  // Claude's tempo, made exact from the measured one when they agree
  // (or Claude counted at double or half speed).
  var tempo = d.bpm > 0 ? d.bpm : m.bpm;
  if (hasGrid && d.bpm > 0) {
    for (final r in const [1.0, 0.5, 2.0]) {
      if ((d.bpm / (m.bpm * r) - 1).abs() < 0.06) {
        tempo = m.bpm * r;
        break;
      }
    }
  }
  final total = d.timelineBars;
  final dur = m.durationSeconds;
  final double spb;
  if (tempo > 0) {
    spb = 240 / tempo;
  } else if (dur != null && dur > 0 && total > 0) {
    spb = dur / total;
  } else {
    return null;
  }
  final origin = hasGrid ? m.firstDownbeat : 0.0;
  final naive = <double>[];
  var bars = 0;
  for (final p in tl) {
    naive.add(origin + bars * spb);
    bars += p.bars;
  }

  // Snap cue starts onto measured part starts.
  final times = List<double?>.filled(tl.length, null);
  times[0] = naive[0];
  final tol = max(3.0, 2 * spb);
  var after = naive[0];
  for (var k = 1; k < tl.length; k++) {
    double? best;
    for (final a in anchors) {
      if (a <= after + 1) continue;
      if ((a - naive[k]).abs() > tol) continue;
      if (best == null || (a - naive[k]).abs() < (best - naive[k]).abs()) {
        best = a;
      }
    }
    if (best != null) {
      times[k] = best;
      after = best;
    }
  }

  // Spread the rest between their anchors.
  for (var k = 1; k < tl.length; k++) {
    if (times[k] != null) continue;
    var p = k - 1;
    while (times[p] == null) {
      p--;
    }
    var q = k + 1;
    while (q < tl.length && times[q] == null) {
      q++;
    }
    final tp = times[p]!;
    times[k] = q < tl.length && naive[q] > naive[p]
        ? tp + (naive[k] - naive[p]) * (times[q]! - tp) / (naive[q] - naive[p])
        : tp + (naive[k] - naive[p]);
  }

  // Onto the learned downbeats, always moving forward.
  final out = <double>[0];
  final bar = hasGrid ? 240 / m.bpm : 0.0;
  for (var k = 1; k < tl.length; k++) {
    var t = times[k]!;
    if (hasGrid) {
      t = m.firstDownbeat + ((t - m.firstDownbeat) / bar).round() * bar;
    }
    final earliest = out.last + (hasGrid ? bar : 1);
    out.add(t < earliest ? earliest : t);
  }
  return out;
}
