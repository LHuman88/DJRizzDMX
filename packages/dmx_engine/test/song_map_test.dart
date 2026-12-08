import 'dart:convert';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

/// A pop song's timed lyrics: intro, verse, chorus, verse, chorus,
/// instrumental break, chorus, outro. 4 s per line.
String popLrc() {
  final b = StringBuffer();
  String ts(double t) {
    final m = t ~/ 60;
    final s = t - m * 60;
    return '[${m.toString().padLeft(2, '0')}:${s.toStringAsFixed(2).padLeft(5, '0')}]';
  }

  var t = 10.0;
  void block(List<String> lines) {
    for (final l in lines) {
      b.writeln('${ts(t)} $l');
      t += 4;
    }
  }

  const chorus = [
    'Light it up tonight',
    'We are burning bright',
    'Hands up to the sky',
    'Never say goodbye',
  ];
  b.writeln('[ar:Test]');
  block([
    'Walking down the street',
    'Feet on the beat',
    'City lights',
    'Feel the heat'
  ]);
  block(chorus);
  t += 2;
  block([
    'Second verse begins',
    'Wind in the trees',
    'Talking to me',
    'Set me free'
  ]);
  block(chorus);
  b.writeln('${ts(t)} ');
  t += 20; // instrumental
  block(chorus);
  return b.toString();
}

void main() {
  group('lyrics', () {
    test('parses LRC with several tags and metadata', () {
      final lines =
          parseLrc('[ar:Someone]\n[00:12.50][01:02.00] Hello\n[00:05.1] First');
      expect(lines.map((l) => l.time), [5.1, 12.5, 62.0]);
      expect(lines.first.text, 'First');
    });

    test('finds the chorus, verses, intro, break and outro', () {
      final parts = lyricSections(parseLrc(popLrc()), durationSeconds: 160);
      final kinds = parts.map((p) => p.kind).toList();
      expect(kinds, [
        'intro',
        'verse',
        'chorus',
        'verse',
        'chorus',
        'instrumental',
        'chorus',
        'outro',
      ]);
      expect(parts.first.start, 0);
      expect(parts.first.end, closeTo(10, 0.01));
      expect(parts.last.end, 160);
      expect(parts[2].label, 'chorus 1');
      expect(parts[6].label, 'chorus 3');
      // Parts follow each other with no gaps.
      for (var i = 1; i < parts.length; i++) {
        expect(parts[i].start, closeTo(parts[i - 1].end, 0.01));
      }
    });

    test('too few lines give no form', () {
      expect(
          lyricSections(parseLrc('[00:01.00] one\n[00:02.00] two')), isEmpty);
    });

    test('LRCLIB lookup: exact match, then search by length', () async {
      final calls = <Uri>[];
      final client = LyricsClient(
        transport: (m, url,
            {headers = const {}, body, timeout = Duration.zero}) async {
          calls.add(url);
          expect(headers['user-agent'], contains('DJRizzDMX'));
          if (url.path == '/api/get') return const HttpResult(404, '{}');
          return HttpResult(
            200,
            jsonEncode([
              {'duration': 300, 'syncedLyrics': '[00:01.00] wrong length'},
              {'duration': 181, 'syncedLyrics': popLrc()},
            ]),
          );
        },
      );
      final r = await client.find(
        title: 'Song (Radio Edit)',
        artist: 'Artist, Other',
        duration: const Duration(seconds: 180),
      );
      expect(r.status, LyricsStatus.found);
      expect(r.lines, isNotEmpty);
      expect(calls.first.queryParameters['track_name'], 'Song');
      expect(calls.first.queryParameters['artist_name'], 'Artist');
      expect(calls.first.queryParameters['duration'], '180');
    });

    test('instrumental and unreachable', () async {
      final inst = LyricsClient(
        transport: (m, url,
                {headers = const {}, body, timeout = Duration.zero}) async =>
            HttpResult(
                200, jsonEncode({'instrumental': true, 'duration': 200})),
      );
      expect((await inst.find(title: 'a', artist: 'b')).status,
          LyricsStatus.instrumental);
      final down = LyricsClient(
        transport: (m, url,
                {headers = const {}, body, timeout = Duration.zero}) async =>
            throw const SocketException('offline'),
      );
      expect(
          down.find(title: 'a', artist: 'b'), throwsA(isA<LyricsException>()));
    });
  });

  group('learning', () {
    /// A 128 BPM song (1.875 s a bar) of [secs] seconds whose loudness
    /// follows [feel], with the first downbeat at 0.5 s.
    SongLearner listen(double secs, double Function(double t) feel,
        {double from = 0, double to = double.infinity}) {
      final l = SongLearner(durationSeconds: secs);
      const bpm = 128.0;
      const spb = 240 / bpm;
      var beat = 0;
      for (var t = from; t < secs && t < to; t += 0.05) {
        final f = feel(t);
        l.addAudio(t, MusicState(level: f, low: f, silent: false, bpm: bpm));
        final beatT = 0.5 + beat * spb / 4;
        if (t >= beatT) {
          l.addBeat(
            t,
            BeatEvent(
                index: beat, time: t, bpm: bpm, isDownbeat: beat % 4 == 0),
            locked: true,
          );
          beat++;
        }
      }
      return l;
    }

    // Intro quiet, verse mid, drop loud, breakdown quiet, drop loud, outro.
    double shape(double t) => t < 30
        ? 0.15
        : t < 60
            ? 0.45
            : t < 90
                ? 0.9
                : t < 105
                    ? 0.2
                    : t < 135
                        ? 0.9
                        : 0.2;

    test('a full listen learns tempo, downbeat and energy parts', () {
      final l = listen(150, shape);
      final map = l.mergeInto(SongMap(durationSeconds: 150));
      expect(map.learned, isTrue);
      expect(map.learnedAt, isNotNull);
      expect(map.bpm, closeTo(128, 0.01));
      expect(map.firstDownbeat, closeTo(0.5, 0.1));
      final parts = map.energyParts;
      expect(parts.first.kind, 'intro');
      expect(parts.last.kind, 'outro');
      expect(parts.where((p) => p.energy == 5).length, greaterThanOrEqualTo(2));
      expect(parts.any((p) => p.kind == 'breakdown'), isTrue);
      expect(map.basis, 'learned');
    });

    test('partial listens add up across plays', () {
      var map = SongMap(durationSeconds: 150);
      map = listen(150, shape, to: 70).mergeInto(map);
      expect(map.learned, isFalse);
      expect(map.coverage, closeTo(70 / 150, 0.02));
      expect(map.basis, 'heard');
      map = listen(150, shape, from: 65).mergeInto(map);
      expect(map.learned, isTrue);
      expect(map.plays, 2);
    });

    test('silence is not counted as heard', () {
      final l = SongLearner(durationSeconds: 100);
      for (var t = 0.0; t < 100; t += 0.1) {
        l.addAudio(t, const MusicState());
      }
      expect(l.coverage, 0);
    });

    test('describe gives Claude seconds and bars', () {
      var map = SongMap(
        durationSeconds: 160,
        lyrics: LyricsStatus.found,
        lyricParts: lyricSections(parseLrc(popLrc()), durationSeconds: 160),
      );
      expect(map.basis, 'lyrics');
      map = listen(160, shape).mergeInto(map);
      final d = map.describe()!;
      expect(d['bpm'], 128);
      expect(d['source'], contains('synced lyrics'));
      expect(d['source'], contains('full listen'));
      final sung = d['sungSections'] as List;
      expect((sung[1] as Map)['part'], 'verse 1');
      expect((sung[1] as Map)['fromBar'], isA<int>());
      expect((sung[1] as Map)['energy'], inInclusiveRange(1, 5));
      expect(d['energySections'], isNotEmpty);
      expect(map.basis, 'lyrics+learned');
      expect(SongMap().describe(), isNull);
    });

    test('round-trips through JSON and resets listening', () {
      final map = listen(150, shape).mergeInto(SongMap(
        durationSeconds: 150,
        lyrics: LyricsStatus.notFound,
      ));
      final back =
          SongMap.fromJson(jsonDecode(jsonEncode(map.toJson())) as Map);
      expect(back.coverage, closeTo(map.coverage, 1e-9));
      expect(back.bpm, closeTo(128, 0.01));
      expect(back.lyrics, LyricsStatus.notFound);
      final reset = back.withoutListening();
      expect(reset.coverage, 0);
      expect(reset.lyrics, LyricsStatus.notFound);
    });
  });

  group('song files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('songs'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('one file per song, found again after moving into a folder', () async {
      final store = SongStore(dir);
      final r = SongRecord(
        title: 'Levels / Club: Mix?',
        artist: 'Avicii',
        duration: const Duration(seconds: 200),
        map: SongMap(durationSeconds: 200, lyrics: LyricsStatus.instrumental),
        designs: {
          'k#1#2': {'summary': 'x'}
        },
      );
      await store.save(r);
      expect(r.file!.path, endsWith('Avicii - Levels Club Mix.djsong'));
      final sub = Directory('${dir.path}/Wedding set')..createSync();
      r.file!.renameSync('${sub.path}/whatever.djsong');
      File('${dir.path}/broken.djsong').writeAsStringSync('{nope');
      final loaded = await store.load();
      expect(loaded.keys, [r.key]);
      final back = loaded[r.key]!;
      expect(back.file!.path, contains('Wedding set'));
      expect(back.map.lyrics, LyricsStatus.instrumental);
      expect(back.designs['k#1#2']!['summary'], 'x');
      expect(store.errors.keys.single, endsWith('broken.djsong'));
      // Saving again keeps the file where the operator put it.
      await store.save(back);
      expect(back.file!.path, contains('Wedding set'));
      expect(
          dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.djsong'))
              .length,
          1);
    });

    test('newer file versions are refused, not misread', () {
      expect(
        () => SongRecord.fromJson({
          'format': SongRecord.format,
          'version': 99,
          'title': 'a',
        }),
        throwsFormatException,
      );
    });
  });

  test('player starts bar 0 at the learned first downbeat', () {
    final e = DmxEngine()..apply(demoRig);
    final rig = BuskRig.byModel(e.state.patch);
    final d = BuskDesign.fallback(const BuskBiases(),
        groupIds: rig.groups.map((g) => g.id).toList());
    final withTimeline = BuskDesign(
      summary: '',
      palette: d.palette,
      sections: d.sections,
      bpm: 100,
      timeline: [
        BuskPart(0, 8),
        BuskPart(0, 8),
      ],
    );
    final p = BuskPlayer(rig, withTimeline)
      ..load(withTimeline, songBpm: 120, songStart: 1.0, atSeconds: 1.0 + 16);
    // 120 BPM = 2 s a bar: 16 s after the downbeat is bar 8.
    expect(p.barPosition, closeTo(8, 1e-9));
    p.syncSong(1.0 + 4);
    expect(p.barPosition, closeTo(2, 1e-9));
  });
}
