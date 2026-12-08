import 'dart:math';

import 'beat_tracker.dart';

/// One part of a song on its own clock: seconds from the start of the
/// track.
class SongPart {
  const SongPart({
    required this.start,
    required this.end,
    required this.kind,
    this.label = '',
    this.energy = 0,
  });

  final double start;
  final double end;

  /// intro, verse, chorus, instrumental, outro (from lyrics) or intro,
  /// low, mid, high, build, breakdown, outro (from a listen).
  final String kind;

  /// e.g. "chorus 2".
  final String label;

  /// 1–5 within this song, from a listen; 0 when not heard.
  final int energy;

  double get length => end - start;

  SongPart copyWith({int? energy}) => SongPart(
        start: start,
        end: end,
        kind: kind,
        label: label,
        energy: energy ?? this.energy,
      );

  Map<String, dynamic> toJson() => {
        'start': _r(start),
        'end': _r(end),
        'kind': kind,
        if (label.isNotEmpty) 'label': label,
        if (energy > 0) 'energy': energy,
      };

  factory SongPart.fromJson(Map j) => SongPart(
        start: (j['start'] as num?)?.toDouble() ?? 0,
        end: (j['end'] as num?)?.toDouble() ?? 0,
        kind: (j['kind'] as String?) ?? 'part',
        label: (j['label'] as String?) ?? '',
        energy: (j['energy'] as num?)?.toInt() ?? 0,
      );

  @override
  String toString() =>
      '${label.isEmpty ? kind : label} ${start.toStringAsFixed(1)}–${end.toStringAsFixed(1)}s';
}

/// What the lyrics lookup found for a song.
enum LyricsStatus {
  /// Not looked up yet.
  unknown,

  /// Synced (timed) lyrics found; [SongMap.lyricParts] holds the form.
  found,

  /// No synced lyrics anywhere.
  notFound,

  /// The lyrics database says the track has no vocals.
  instrumental,
}

/// One play's estimate of the beat grid.
class TempoVote {
  const TempoVote(this.bpm, this.firstDownbeat, this.beats, {this.method = 1});
  final double bpm;

  /// How it was measured: 1 = downbeats placed by when the app saw them
  /// (early versions); 2 = a fit through every beat on the audio clock,
  /// with the bar's first beat found from where the song's energy changes.
  /// Votes of the newest method win.
  final int method;

  /// Seconds into the song of the first downbeat (0 to one bar).
  final double firstDownbeat;

  /// Confident downbeats the estimate rests on.
  final int beats;

  Map<String, dynamic> toJson() => {
        'bpm': _r(bpm, 3),
        'firstDownbeat': _r(firstDownbeat, 3),
        'beats': beats,
        'method': method,
      };

  factory TempoVote.fromJson(Map j) => TempoVote(
        (j['bpm'] as num?)?.toDouble() ?? 0,
        (j['firstDownbeat'] as num?)?.toDouble() ?? 0,
        (j['beats'] as num?)?.toInt() ?? 0,
        method: (j['method'] as num?)?.toInt() ?? 1,
      );
}

/// Everything the app knows about a song's real form, measured rather
/// than remembered: the timing of its sung sections (from synced lyrics)
/// and its tempo, beat grid and energy second by second (learned by
/// listening while it plays). AI Busk sends it to Claude so the design's
/// timeline lands on the song's real changes.
///
/// No audio and no lyric text are kept: only times, counts and levels.
class SongMap {
  SongMap({
    this.durationSeconds,
    this.lyrics = LyricsStatus.unknown,
    this.lyricsCheckedAt,
    List<SongPart>? lyricParts,
    List<double?>? energy,
    this.energyStep = 1,
    List<TempoVote>? votes,
    this.plays = 0,
    this.learnedAt,
  })  : lyricParts = lyricParts ?? const [],
        energy = energy ?? const [],
        votes = votes ?? const [];

  /// Fraction of the song that must have been heard to count as learned.
  /// Quiet passages and the odd dropped second stay under the rest.
  static const learnedCoverage = 0.8;

  final double? durationSeconds;
  final LyricsStatus lyrics;
  final DateTime? lyricsCheckedAt;

  /// Sung sections, from synced lyrics.
  final List<SongPart> lyricParts;

  /// 0–1 loudness and bass, one value per [energyStep] seconds of the
  /// song; null where nothing was heard yet.
  final List<double?> energy;

  /// Seconds per [energy] value: 0.25 when learned by this version, 1 in
  /// older files.
  final double energyStep;

  /// What [SongLearner] records now.
  static const learnStep = 0.25;

  /// Beat-grid estimates, one per play that locked to the beat.
  final List<TempoVote> votes;

  /// Plays heard (whole or partial).
  final int plays;
  final DateTime? learnedAt;

  bool get isEmpty =>
      lyrics == LyricsStatus.unknown && energy.isEmpty && votes.isEmpty;

  /// Seconds heard as a fraction of the song (0–1).
  double get coverage {
    final n = _seconds;
    if (n <= 0) return 0;
    var heard = 0;
    for (var i = 0; i < energy.length && i < n; i++) {
      if (energy[i] != null) heard++;
    }
    return min(1, heard / n);
  }

  int get _seconds => durationSeconds != null && durationSeconds! > 0
      ? (durationSeconds! / energyStep).ceil()
      : energy.length;

  bool get learned => coverage >= learnedCoverage;
  bool get hasLyricForm => lyricParts.isNotEmpty;

  /// The tempo vote with the median BPM, or null.
  TempoVote? get tempo {
    final best = votes.fold(0, (m, v) => max(m, v.method));
    final v = [
      for (final t in votes)
        if (t.bpm > 0 && t.beats >= 8 && t.method == best) t,
    ]..sort((a, b) => a.bpm.compareTo(b.bpm));
    if (v.isEmpty) return null;
    return v[v.length ~/ 2];
  }

  double get bpm => tempo?.bpm ?? 0;

  /// Where bar 1 starts, in seconds into the song (0 when unknown).
  double get firstDownbeat => tempo?.firstDownbeat ?? 0;

  /// What this map rests on, for labels and to know when a design made
  /// from less is out of date: `none`, `lyrics`, `heard` (partly learned),
  /// `learned`, or `lyrics+learned` etc.
  String get basis {
    final a = [
      if (hasLyricForm) 'lyrics',
      if (learned) 'learned' else if (coverage > 0.25) 'heard',
    ];
    return a.isEmpty ? 'none' : a.join('+');
  }

  /// Parts from the learned energy, aligned to 4-bar phrases on the
  /// learned beat grid.
  List<SongPart> get energyParts => energySections(
        energy,
        step: energyStep,
        bpm: bpm,
        firstDownbeat: firstDownbeat,
        durationSeconds: durationSeconds,
      );

  SongMap copyWith({
    double? durationSeconds,
    LyricsStatus? lyrics,
    DateTime? lyricsCheckedAt,
    List<SongPart>? lyricParts,
    List<double?>? energy,
    double? energyStep,
    List<TempoVote>? votes,
    int? plays,
    DateTime? learnedAt,
  }) =>
      SongMap(
        durationSeconds: durationSeconds ?? this.durationSeconds,
        lyrics: lyrics ?? this.lyrics,
        lyricsCheckedAt: lyricsCheckedAt ?? this.lyricsCheckedAt,
        lyricParts: lyricParts ?? this.lyricParts,
        energy: energy ?? this.energy,
        energyStep: energyStep ?? this.energyStep,
        votes: votes ?? this.votes,
        plays: plays ?? this.plays,
        learnedAt: learnedAt ?? this.learnedAt,
      );

  /// The map without anything learned by listening (lyrics kept).
  SongMap withoutListening() => SongMap(
        durationSeconds: durationSeconds,
        lyrics: lyrics,
        lyricsCheckedAt: lyricsCheckedAt,
        lyricParts: lyricParts,
      );

  Map<String, dynamic> toJson() => {
        if (durationSeconds != null) 'durationSeconds': _r(durationSeconds!),
        'lyrics': lyrics.name,
        if (lyricsCheckedAt != null)
          'lyricsCheckedAt': lyricsCheckedAt!.toUtc().toIso8601String(),
        if (lyricParts.isNotEmpty)
          'lyricParts': [for (final p in lyricParts) p.toJson()],
        if (energy.isNotEmpty)
          'energy': [for (final e in energy) e == null ? null : _r(e, 3)],
        if (energyStep != 1) 'energyStep': energyStep,
        if (votes.isNotEmpty) 'tempoVotes': [for (final v in votes) v.toJson()],
        'plays': plays,
        if (learnedAt != null)
          'learnedAt': learnedAt!.toUtc().toIso8601String(),
      };

  factory SongMap.fromJson(Map j) {
    DateTime? time(Object? v) => v is String ? DateTime.tryParse(v) : null;
    return SongMap(
      durationSeconds: (j['durationSeconds'] as num?)?.toDouble(),
      lyrics: LyricsStatus.values.firstWhere(
        (s) => s.name == j['lyrics'],
        orElse: () => LyricsStatus.unknown,
      ),
      lyricsCheckedAt: time(j['lyricsCheckedAt']),
      lyricParts: [
        for (final p in (j['lyricParts'] as List? ?? const []))
          if (p is Map) SongPart.fromJson(p),
      ],
      energy: [
        for (final e in (j['energy'] as List? ?? const []))
          (e as num?)?.toDouble(),
      ],
      energyStep: (j['energyStep'] as num?)?.toDouble() ?? 1,
      votes: [
        for (final v in (j['tempoVotes'] as List? ?? const []))
          if (v is Map) TempoVote.fromJson(v),
      ],
      plays: (j['plays'] as num?)?.toInt() ?? 0,
      learnedAt: time(j['learnedAt']),
    );
  }

  /// What Claude gets: the measured form, in seconds and (with a tempo)
  /// bars from the first downbeat. Null when there's nothing to say.
  Map<String, dynamic>? describe() {
    final energyP = coverage > 0.25 ? energyParts : const <SongPart>[];
    if (lyricParts.isEmpty && energyP.isEmpty && bpm <= 0) return null;
    final spb = bpm > 0 ? 240 / bpm : 0.0;
    Map<String, dynamic> part(SongPart p, {bool withEnergy = true}) => {
          'part': p.label.isEmpty ? p.kind : p.label,
          'fromSeconds': _r(p.start),
          'toSeconds': _r(p.end),
          if (spb > 0) 'fromBar': ((p.start - firstDownbeat) / spb).round(),
          if (withEnergy && p.energy > 0) 'energy': p.energy,
        };
    // Lyric sections with the loudness heard during each, when known.
    final sung = [
      for (final p in lyricParts)
        p.copyWith(energy: energyP.isEmpty ? 0 : _energyOver(p, energyP)),
    ];
    return {
      'source': [
        if (lyricParts.isNotEmpty) 'synced lyrics (sung sections)',
        if (learned)
          'a full listen to this track'
        else if (energyP.isNotEmpty)
          'a partial listen (${(coverage * 100).round()}% heard)',
      ].join(' and '),
      if (durationSeconds != null) 'durationSeconds': _r(durationSeconds!),
      if (bpm > 0) 'bpm': _r(bpm, 1),
      if (bpm > 0) 'firstDownbeatSeconds': _r(firstDownbeat, 2),
      if (sung.isNotEmpty) 'sungSections': [for (final p in sung) part(p)],
      if (energyP.isNotEmpty)
        'energySections': [for (final p in energyP) part(p)],
    };
  }

  static int _energyOver(SongPart p, List<SongPart> parts) {
    var sum = 0.0, w = 0.0;
    for (final e in parts) {
      final o = min(p.end, e.end) - max(p.start, e.start);
      if (o > 0) {
        sum += o * e.energy;
        w += o;
      }
    }
    return w <= 0 ? 0 : (sum / w).round();
  }
}

double _r(double v, [int places = 1]) {
  final f = pow(10, places);
  return (v * f).round() / f;
}

// ---- Lyrics ----

/// A timed line of lyrics.
class LyricLine {
  const LyricLine(this.time, this.text);
  final double time;
  final String text;
}

/// Parses LRC text (`[mm:ss.xx] words`). Lines with several time tags are
/// repeated at each time. Metadata tags (`[ar:…]`) are skipped.
List<LyricLine> parseLrc(String lrc) {
  final out = <LyricLine>[];
  final tag = RegExp(r'\[(\d+):(\d+(?:[.:]\d+)?)\]');
  for (final raw in lrc.split(RegExp(r'\r?\n'))) {
    final tags = tag.allMatches(raw).toList();
    if (tags.isEmpty) continue;
    final text = raw.substring(tags.last.end).trim();
    for (final m in tags) {
      final s = double.tryParse(m.group(2)!.replaceAll(':', '.'));
      if (s == null) continue;
      out.add(LyricLine(int.parse(m.group(1)!) * 60 + s, text));
    }
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  return out;
}

/// The song's sung form from timed lyrics: blocks of lines split at gaps,
/// the most repeated block is the chorus, other blocks verses, and long
/// gaps without singing are intro, instrumental breaks and outro.
List<SongPart> lyricSections(List<LyricLine> lines, {double? durationSeconds}) {
  final sung = [
    for (final l in lines)
      if (_norm(l.text).isNotEmpty) l,
  ];
  if (sung.length < 4) return const [];
  // An empty line in LRC marks the end of singing until the next line.
  final silentAt = <double>[
    for (final l in lines)
      if (_norm(l.text).isEmpty) l.time,
  ];
  final gaps = <double>[
    for (var i = 1; i < sung.length; i++) sung[i].time - sung[i - 1].time,
  ]..sort();
  final typical = gaps[gaps.length ~/ 2].clamp(1.5, 6.0);
  final splitGap = max(7.0, typical * 2.2);
  double lineEnd(int i) {
    final next = i + 1 < sung.length ? sung[i + 1].time : double.infinity;
    var end = min(next, sung[i].time + typical * 1.3);
    for (final s in silentAt) {
      if (s > sung[i].time && s < end) end = s;
    }
    return end;
  }

  // Lines sung more than once are the chorus (or a hook); a lone repeat
  // inside a verse, or a lone new line inside a chorus (an ad lib), goes
  // with its neighbours.
  final counts0 = <String, int>{};
  for (final l in sung) {
    counts0[_norm(l.text)] = (counts0[_norm(l.text)] ?? 0) + 1;
  }
  final rep = [for (final l in sung) counts0[_norm(l.text)]! >= 2];
  for (var pass = 0; pass < 2; pass++) {
    for (var i = 0; i < rep.length; i++) {
      final prev = i > 0 ? rep[i - 1] : !rep[i];
      final next = i + 1 < rep.length ? rep[i + 1] : !rep[i];
      if (prev == next && prev != rep[i]) rep[i] = prev;
    }
  }

  // Blocks of consecutive lines: split at gaps, at silence marks and
  // where singing moves between new lines and repeated ones.
  final blocks = <List<int>>[];
  for (var i = 0; i < sung.length; i++) {
    final newBlock = i == 0 ||
        sung[i].time - sung[i - 1].time >= splitGap ||
        silentAt.any((s) => s > sung[i - 1].time && s < sung[i].time) ||
        rep[i] != rep[i - 1] ||
        blocks.last.length >= 16;
    if (newBlock) {
      blocks.add([i]);
    } else {
      blocks.last.add(i);
    }
  }
  bool isChorus(int b) => rep[blocks[b].first];

  final parts = <SongPart>[];
  final counts = <String, int>{};
  void add(double start, double end, String kind) {
    if (end - start < 1) return;
    final n = counts[kind] = (counts[kind] ?? 0) + 1;
    final numbered =
        kind == 'verse' || kind == 'chorus' || kind == 'instrumental';
    parts.add(SongPart(
      start: start,
      end: end,
      kind: kind,
      label: numbered ? '$kind $n' : kind,
    ));
  }

  final firstSung = sung[blocks.first.first].time;
  if (firstSung >= 3) add(0, firstSung, 'intro');
  var cursor = firstSung < 3 ? 0.0 : firstSung;
  for (var b = 0; b < blocks.length; b++) {
    final start = sung[blocks[b].first].time;
    if (start - cursor >= 8) {
      add(cursor, start, 'instrumental');
    } else {
      // Close small gaps: the part runs on to the next one.
      if (parts.isNotEmpty) {
        final last = parts.removeLast();
        parts.add(SongPart(
          start: last.start,
          end: start,
          kind: last.kind,
          label: last.label,
        ));
      }
    }
    final end = lineEnd(blocks[b].last);
    add(parts.isEmpty || start - cursor >= 8 ? start : max(cursor, start), end,
        isChorus(b) ? 'chorus' : 'verse');
    cursor = end;
  }
  final dur = durationSeconds;
  if (dur != null && dur - cursor >= 6) {
    add(cursor, dur, 'outro');
  } else if (dur != null && parts.isNotEmpty) {
    final last = parts.removeLast();
    parts.add(SongPart(
      start: last.start,
      end: max(last.end, dur),
      kind: last.kind,
      label: last.label,
    ));
  }
  return parts;
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r"[^a-z0-9À-ɏ' ]+"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

// ---- Learning by listening ----

/// Parts from a learned energy curve: bars on the beat grid, grouped in
/// 4-bar phrases, a new part wherever a phrase's level moves clearly away
/// from the part it is in. Levels are 1–5 within the song's own range.
List<SongPart> energySections(
  List<double?> energy, {
  double step = 1,
  double bpm = 0,
  double firstDownbeat = 0,
  double? durationSeconds,
}) {
  final dur = durationSeconds ?? energy.length * step;
  if (energy.isEmpty || dur <= 0) return const [];
  final spb = bpm > 0 ? 240 / bpm : 2.0;
  final phrase = spb * 4;
  // One value per phrase: the mean of the seconds heard in it.
  final starts = <double>[];
  final values = <double?>[];
  for (var t = firstDownbeat - (firstDownbeat ~/ phrase) * phrase - phrase;
      t < dur;
      t += phrase) {
    final from = max(0.0, t), to = min(dur, t + phrase);
    if (to - from < 0.5) continue;
    var sum = 0.0, n = 0;
    for (var s = (from / step).floor();
        s < (to / step).ceil() && s < energy.length;
        s++) {
      final e = energy[s];
      if (e != null) {
        sum += e;
        n++;
      }
    }
    starts.add(from);
    values.add(n == 0 ? null : sum / n);
  }
  final heard = [
    for (final v in values)
      if (v != null) v
  ]..sort();
  if (heard.length < 2) return const [];
  final lo = heard[(heard.length * 0.1).floor()];
  final hi = heard[min(heard.length - 1, (heard.length * 0.9).floor())];
  final range = max(hi - lo, 0.05);
  double? norm(double? v) => v == null ? null : ((v - lo) / range).clamp(0, 1);

  // Group phrases into parts.
  final groups = <({int from, int to, double sum, int n})>[];
  for (var i = 0; i < values.length; i++) {
    final v = norm(values[i]);
    if (groups.isEmpty) {
      groups.add((from: i, to: i, sum: v ?? 0, n: v == null ? 0 : 1));
      continue;
    }
    final g = groups.last;
    final mean = g.n == 0 ? null : g.sum / g.n;
    final split = v != null && mean != null && (v - mean).abs() >= 0.22;
    if (split || (v != null && mean == null && g.to - g.from >= 1)) {
      groups.add((from: i, to: i, sum: v, n: 1));
    } else {
      groups[groups.length - 1] = (
        from: g.from,
        to: i,
        sum: g.sum + (v ?? 0),
        n: g.n + (v == null ? 0 : 1),
      );
    }
  }
  int level(({int from, int to, double sum, int n}) g) =>
      g.n == 0 ? 0 : (1 + 4 * (g.sum / g.n)).round().clamp(1, 5);
  final levels = [for (final g in groups) level(g)];
  final parts = <SongPart>[];
  for (var k = 0; k < groups.length; k++) {
    final g = groups[k];
    final lv = levels[k];
    final prev = k > 0 ? levels[k - 1] : 0;
    final next = k + 1 < groups.length ? levels[k + 1] : 0;
    final phrases = g.to - g.from + 1;
    final kind = lv == 0
        ? 'unheard'
        : k == 0 && lv <= 3 && next > lv
            ? 'intro'
            : k == groups.length - 1 && lv <= 3 && prev > lv
                ? 'outro'
                : lv <= 2 && prev >= 4 && next >= 4
                    ? 'breakdown'
                    : lv <= 4 && next >= 4 && next > lv && phrases <= 2
                        ? 'build'
                        : lv >= 4
                            ? 'high'
                            : lv <= 2
                                ? 'low'
                                : 'mid';
    final end = k + 1 < groups.length ? starts[groups[k + 1].from] : dur;
    parts.add(SongPart(
      start: k == 0 ? 0 : starts[g.from],
      end: end,
      kind: kind,
      energy: lv,
    ));
  }
  return parts;
}

/// Learns a song while it plays: loudness and bass every quarter second
/// of the song, and the beat grid. Feed it from the audio reads with the
/// song's position, and every confident beat with its song time;
/// [mergeInto] adds what it heard to the song's map.
///
/// The grid is a straight-line fit through every beat (one tempo for the
/// whole song, precise to a few hundredths of a BPM, so it doesn't drift
/// over four minutes). Which beat starts the bar comes from where the
/// song's energy changes: parts begin on a bar's first beat, and that
/// outweighs the tracker's bass guess, which slips on rhythms like
/// reggaeton's.
class SongLearner {
  SongLearner({this.durationSeconds});

  static const step = SongMap.learnStep;

  final double? durationSeconds;
  final Map<int, ({double sum, int n})> _bins = {};
  final List<({double t, double bpm, bool down})> _beats = [];

  /// Seconds of the song heard so far in this play.
  double get secondsHeard => _bins.length * step;

  /// Fraction of the song heard in this play (0–1), or 0 without a
  /// duration.
  double get coverage {
    final d = durationSeconds;
    if (d == null || d <= 0) return 0;
    return min(1, _bins.length / (d / step).ceil());
  }

  /// Nothing before this many seconds into the song is learned: with a
  /// crossfade, the start of a song plays over the end of the last one.
  double ignoreBefore = 0;

  /// Beats a little longer, while the tracker lets go of the last song's
  /// tempo.
  static const beatSettle = 3.0;

  /// Forgets everything heard from [seconds] into the song on: the next
  /// song began there (a crossfade, or the app learning of the change a
  /// poll late), so what followed was not this song alone.
  void trimFrom(double seconds) {
    _bins.removeWhere((i, _) => (i + 1) * step > seconds);
    _beats.removeWhere((b) => b.t >= seconds);
  }

  /// One audio read at [songSeconds] into the song.
  void addAudio(double songSeconds, MusicState s) {
    if (s.silent || songSeconds < ignoreBefore) return;
    final d = durationSeconds;
    if (d != null && songSeconds > d + 1) return;
    final i = (songSeconds / step).floor();
    final feel = (s.level.clamp(0.0, 1.0) + s.low.clamp(0.0, 1.0)) / 2;
    final b = _bins[i];
    _bins[i] = (sum: (b?.sum ?? 0) + feel, n: (b?.n ?? 0) + 1);
  }

  /// A beat that fell at [songSeconds] into the song (place it by the
  /// beat's own audio time, not when the app got it), with the tempo then.
  /// Only beats while the tracker is locked count.
  void addBeat(double songSeconds, BeatEvent beat,
      {required bool locked, double bpm = 0}) {
    if (!locked || songSeconds < ignoreBefore + beatSettle) return;
    final t = bpm > 0 ? bpm : beat.bpm;
    if (t <= 40 || t > 250) return;
    _beats.add((t: songSeconds, bpm: t, down: beat.isDownbeat));
  }

  double? _meanEnergy(double from, double to) {
    var sum = 0.0, n = 0;
    for (var i = (from / step).floor(); i < (to / step).ceil(); i++) {
      final b = _bins[i];
      if (b != null) {
        sum += b.sum / b.n;
        n++;
      }
    }
    return n == 0 ? null : sum / n;
  }

  /// This play's beat grid, or null with too few confident beats.
  TempoVote? get vote {
    if (_beats.length < 16) return null;
    final bpms = [for (final b in _beats) b.bpm]..sort();
    final beats = List.of(_beats)..sort((a, b) => a.t.compareTo(b.t));
    // Number the beats from gap to gap (robust to the tracker's tempo
    // being a little off), then fit a straight line through them; again
    // with the fitted tempo, which numbers long gaps right too.
    var period = 60 / bpms[bpms.length ~/ 2];
    var origin = beats.first.t;
    var ns = <int>[];
    var downs = <bool>[];
    for (var pass = 0; pass < 3; pass++) {
      final n = <int>[0];
      for (var i = 1; i < beats.length; i++) {
        n.add(n.last + ((beats[i].t - beats[i - 1].t) / period).round());
      }
      // Least squares, then again without beats far off the line.
      ({double a, double b})? fit(bool Function(int i) use) {
        var c = 0, sn = 0.0, st = 0.0;
        for (var i = 0; i < n.length; i++) {
          if (!use(i)) continue;
          c++;
          sn += n[i];
          st += beats[i].t;
        }
        if (c < 16) return null;
        final mn = sn / c, mt = st / c;
        var sxy = 0.0, sxx = 0.0;
        for (var i = 0; i < n.length; i++) {
          if (!use(i)) continue;
          sxy += (n[i] - mn) * (beats[i].t - mt);
          sxx += (n[i] - mn) * (n[i] - mn);
        }
        if (sxx <= 0 || sxy <= 0) return null;
        final b = sxy / sxx;
        return (a: mt - b * mn, b: b);
      }

      final rough = fit((_) => true);
      if (rough == null) return null;
      bool near(int i) =>
          (beats[i].t - (rough.a + n[i] * rough.b)).abs() < 0.2 * rough.b;
      final good = fit(near) ?? rough;
      period = good.b;
      origin = good.a;
      ns = [
        for (var i = 0; i < n.length; i++)
          if (near(i)) n[i],
      ];
      downs = [
        for (var i = 0; i < n.length; i++)
          if (near(i)) beats[i].down,
      ];
    }
    if (ns.length < 16) return null;

    // Which of the 4 beats starts the bar: the one where the energy of
    // the half bar after differs most from the half bar before (squared,
    // so the big changes between parts count most). The tracker's own
    // downbeats only break ties: its guess from the bass slips on some
    // rhythms.
    final bar = 4 * period;
    final half = 2 * period;
    final change = List<double>.filled(4, 0);
    final first = ns.reduce(min), last = ns.reduce(max);
    for (var n = first; n <= last; n++) {
      final t = origin + n * period;
      final before = _meanEnergy(t - half, t);
      final after = _meanEnergy(t, t + half);
      if (before == null || after == null) continue;
      final d = after - before;
      change[n % 4] += d * d;
    }
    final said = List<double>.filled(4, 0);
    for (var i = 0; i < ns.length; i++) {
      if (downs[i]) said[ns[i] % 4]++;
    }
    final changeSum = change.reduce((a, b) => a + b);
    final saidSum = said.reduce((a, b) => a + b);
    var best = 0;
    var bestScore = double.negativeInfinity;
    for (var j = 0; j < 4; j++) {
      final score = (changeSum > 0 ? change[j] / changeSum : 0) +
          0.15 * (saidSum > 0 ? said[j] / saidSum : 0);
      if (score > bestScore) {
        bestScore = score;
        best = j;
      }
    }
    var firstDownbeat = (origin + best * period) % bar;
    if (firstDownbeat < 0) firstDownbeat += bar;
    return TempoVote(60 / period, firstDownbeat, ns.length, method: 2);
  }

  /// [map] with this play added: unheard moments filled, heard ones
  /// averaged with before, the beat grid vote added. Listening saved by
  /// an older version (placed on a less exact clock) is replaced, not
  /// mixed in.
  SongMap mergeInto(SongMap map) {
    final base = map.energyStep != step && map.energy.isNotEmpty
        ? map.copyWith(energy: const [], votes: const [], energyStep: step)
        : map;
    final dur = base.durationSeconds ?? durationSeconds;
    final maxBin = _bins.isEmpty ? -1 : _bins.keys.reduce(max);
    final len = max(
      base.energy.length,
      dur != null ? (dur / step).ceil() : maxBin + 1,
    );
    final energy = List<double?>.generate(
      len,
      (i) => i < base.energy.length ? base.energy[i] : null,
    );
    for (final e in _bins.entries) {
      if (e.key < 0 || e.key >= len) continue;
      final v = e.value.sum / e.value.n;
      final old = energy[e.key];
      energy[e.key] = old == null ? v : (old + v) / 2;
    }
    final v = vote;
    final votes = [
      for (final o in base.votes)
        if (o.method >= 2) o,
      if (v != null) v,
    ];
    // Keep the last few plays' votes.
    final kept = votes.length > 8 ? votes.sublist(votes.length - 8) : votes;
    final out = base.copyWith(
      durationSeconds: dur,
      energy: energy,
      energyStep: step,
      votes: kept,
      plays: map.plays + (_bins.isEmpty ? 0 : 1),
    );
    return out.learned && !map.learned
        ? out.copyWith(learnedAt: DateTime.now())
        : out;
  }
}
