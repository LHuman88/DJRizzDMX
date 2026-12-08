import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:djrizzdmx/ai/ai_busk_controller.dart';
import 'package:djrizzdmx/music/music_controller.dart';
import 'package:djrizzdmx/music/song_library.dart';
import 'package:djrizzdmx/music/song_prep.dart';
import 'package:djrizzdmx/music/song_prep_card.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:djrizzdmx/settings/app_settings.dart';
import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'music_test.dart' show FakeAudio, NoSong, designReply, kicks;
import 'widget_test.dart' show FakeConnection;

/// Timed lyrics with a repeated chorus.
String lrc() {
  final b = StringBuffer();
  var t = 8.0;
  void block(List<String> lines) {
    for (final l in lines) {
      final m = t ~/ 60;
      final s = (t - m * 60).toStringAsFixed(2).padLeft(5, '0');
      b.writeln('[0$m:$s] $l');
      t += 3;
    }
  }

  const chorus = ['Oh we light it up', 'Never give it up', 'Hands in the air'];
  block(['First line here', 'Second line here', 'Third one']);
  block(chorus);
  block(['Verse two starts', 'More words now', 'And then']);
  block(chorus);
  return b.toString();
}

LyricsClient fakeLyrics({List<Uri>? calls}) => LyricsClient(
  transport:
      (m, url, {headers = const {}, body, timeout = Duration.zero}) async {
        calls?.add(url);
        return HttpResult(
          200,
          jsonEncode({'duration': 60, 'syncedLyrics': lrc()}),
        );
      },
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('djsongs'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a song is learned while it plays and saved in its own file', () async {
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final songs = SongLibrary(
      store: SongStore(dir),
      lyrics: fakeLyrics(),
      learnSongs: () => settings.learnSongs,
    );
    await songs.load();
    songs.attach(music);
    final learned = <SongRecord>[];
    songs.onLearned.listen(learned.add);
    await music.listen(AudioSourceKind.loopback);

    const song = NowPlaying(
      title: 'Kick Song',
      artist: 'Test Artist',
      duration: Duration(seconds: 40),
      position: Duration.zero,
    );
    music.setNowPlaying(song);
    expect(songs.whyNotLearning(), isNull);
    expect(songs.learningTrack?.key, song.key);
    // Play it: half a second of audio at a time, with the player's
    // position as Spotify or Windows would report it.
    final samples = kicks(124, 40);
    const step = 9600; // 0.2 s
    for (var i = 0; i < samples.length; i += step) {
      music.setNowPlaying(
        NowPlaying(
          title: song.title,
          artist: song.artist,
          duration: song.duration,
          position: Duration(milliseconds: i * 1000 ~/ 48000),
        ),
      );
      music.feed(
        Float64List.sublistView(samples, i, min(samples.length, i + step)),
      );
      // Beat events arrive a moment after the audio read.
      await Future<void>.delayed(Duration.zero);
    }
    expect(songs.learningCoverage, greaterThan(0.8));
    expect(songs.stateOf(song.key), isNot(SongState.learned));

    // The next song starts: the first is saved, learned.
    music.setNowPlaying(
      const NowPlaying(
        title: 'Next',
        artist: 'Other',
        duration: Duration(seconds: 100),
      ),
    );
    for (var i = 0; i < 100 && learned.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(songs.stateOf(song.key), SongState.learned);
    expect(learned.single.key, song.key);
    final map = songs.mapFor(song.key)!;
    expect(map.bpm, closeTo(124, 3));
    final file = File('${dir.path}/Test Artist - Kick Song.djsong');
    expect(file.existsSync(), isTrue);
    final j = jsonDecode(file.readAsStringSync()) as Map;
    expect(j['format'], 'djrizzdmx.song');
    expect((j['map'] as Map)['energy'], isNotEmpty);

    // A fresh library (the next show) reads it back.
    final again = SongLibrary(store: SongStore(dir));
    await again.load();
    expect(again.stateOf(song.key), SongState.learned);

    // Reset forgets it, but keeps the file.
    await songs.reset(song.key);
    expect(songs.stateOf(song.key), SongState.notLearned);
    expect(file.existsSync(), isTrue);

    // Learning off: nothing is learned.
    await settings.update((s) => s.learnSongs = false);
    music.setNowPlaying(song);
    expect(songs.whyNotLearning(), 'Learning is off');
    expect(songs.learningTrack, isNull);

    await music.stopListening(remember: false);
    songs.dispose();
    music.dispose();
  });

  test('prep looks up lyrics, sends the song map to Claude, saves the '
      'design in the song file, and a reset clears it', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings()..claudeApiKey = 'k';
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final lyricCalls = <Uri>[];
    final songs = SongLibrary(
      store: SongStore(dir),
      lyrics: fakeLyrics(calls: lyricCalls),
    );
    final bodies = <Map>[];
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
      songs: songs,
      designer: (key, effort) => BuskDesigner(
        apiKey: key,
        effort: effort,
        transport:
            (
              method,
              url, {
              headers = const {},
              body,
              timeout = const Duration(seconds: 30),
            }) async {
              bodies.add(jsonDecode(body!) as Map);
              return HttpResult(200, designReply());
            },
      ),
    );
    final prep = SongPrep(songs: songs, busk: busk, music: music);
    music.setNowPlaying(
      const NowPlaying(
        title: 'First',
        artist: 'A',
        duration: Duration(seconds: 60),
        upNext: [TrackRef('Second', 'B', duration: Duration(seconds: 60))],
      ),
    );
    prep.showUpNext();
    expect(prep.tracks.map((t) => t.title), ['First', 'Second']);
    await prep.prepareAll();
    expect(prep.failed, isEmpty);
    expect(lyricCalls, hasLength(2));
    expect(bodies, hasLength(2));
    final prompt =
        ((bodies.first['messages'] as List).first as Map)['content'] as String;
    expect(prompt, contains('songMap'));
    expect(prompt, contains('sungSections'));
    expect(prompt, contains('chorus 1'));
    final key = const TrackRef('First', 'A').key;
    expect(songs.stateOf(key), SongState.lyrics);
    final ds = busk.designState(key);
    expect(ds.ready && ds.fresh, isTrue);
    expect(ds.basis, 'lyrics');
    expect(
      File('${dir.path}/A - First.djsong').readAsStringSync(),
      contains('Warm verses'),
    );

    // Prepping again asks nobody: everything is up to date.
    await prep.prepareAll();
    expect(bodies, hasLength(2));
    expect(lyricCalls, hasLength(2));

    // AI Busk plays the saved design straight away.
    await busk.start();
    expect(busk.design!.source, 'cache');
    expect(busk.design!.basis, 'lyrics');
    busk.stop();

    // Another rig or venue (a different cache key) gets a new design that
    // keeps the song's look from the first.
    await busk.setBiases(const BuskBiases(energy: 0.9));
    expect(busk.designState(key).ready, isFalse);
    await busk.prepare(const NowPlaying(title: 'First', artist: 'A'));
    expect(bodies, hasLength(3));
    final third =
        ((bodies.last['messages'] as List).first as Map)['content'] as String;
    expect(third, contains('songIdentity'));
    expect(third, contains('Amber'));
    expect(prompt, isNot(contains('songIdentity')));

    await prep.reset(key);
    expect(songs.stateOf(key), SongState.notLearned);
    expect(busk.designState(key).ready, isFalse);

    prep.dispose();
    busk.dispose();
    songs.dispose();
    music.dispose();
    rig.dispose();
  });

  testWidgets('the song prep card shows each song\'s state', (tester) async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final songs = SongLibrary(lyrics: fakeLyrics());
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
      songs: songs,
    );
    final prep = SongPrep(songs: songs, busk: busk, music: music);
    await tester.runAsync(
      () => songs.ensureLyrics(
        title: 'Sung',
        artist: 'Singer',
        duration: const Duration(seconds: 60),
      ),
    );
    songs.recordFor(title: 'Unknown', artist: 'Nobody').map = SongMap(
      durationSeconds: 60,
      energy: List.filled(30, 0.5),
    );
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SongPrepCard(prep: prep, settings: settings, folder: '/x'),
          ),
        ),
      ),
    );
    final sung = const TrackRef('Sung', 'Singer').key;
    final partial = const TrackRef('Unknown', 'Nobody').key;
    expect(find.byKey(Key('state-$sung')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(Key('state-$sung'))).data,
      'Lyrics timing',
    );
    expect(
      tester.widget<Text>(find.byKey(Key('state-$partial'))).data,
      'Heard 50%',
    );
    expect(find.textContaining('No design yet'), findsNWidgets(2));
    expect(find.textContaining('Not learning'), findsOneWidget);

    // Reset asks first.
    await tester.tap(
      find.descendant(
        of: find.byKey(Key('song-$partial')),
        matching: find.byIcon(Icons.restart_alt),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-reset')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(Key('state-$partial'))).data,
      'Not learned',
    );
    await tester.binding.setSurfaceSize(null);
    prep.dispose();
    busk.dispose();
    songs.dispose();
    music.dispose();
    rig.dispose();
  });

  test('the song clock uses when a position was true, and holds steady '
      'between polls', () {
    final music = MusicController(
      settings: AppSettings(),
      audio: FakeAudio(),
      system: NoSong(),
    );
    NowPlaying at(double secs, DateTime when) => NowPlaying(
      title: 'T',
      artist: 'A',
      duration: const Duration(minutes: 3),
      position: Duration(milliseconds: (secs * 1000).round()),
      positionAt: when,
    );
    final now = DateTime.now();
    // Read 2 s ago (a slow request): 10 s then is 12 s now.
    music.setNowPlaying(at(10, now.subtract(const Duration(seconds: 2))));
    expect(music.songSeconds, closeTo(12, 0.05));
    // A poll a tenth of a second off doesn't move the clock...
    music.setNowPlaying(at(12.1, DateTime.now()));
    expect(music.songSeconds, closeTo(12, 0.05));
    // ...a seek does.
    music.setNowPlaying(at(40, DateTime.now()));
    expect(music.songSeconds, closeTo(40, 0.05));
    music.dispose();
  });

  test('crossfade: detected at the change, the outgoing song is cut where '
      'the next began, and the mixed start of the next is skipped', () async {
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final songs = SongLibrary(
      store: SongStore(dir),
      learnSongs: () => settings.learnSongs,
    );
    await songs.load();
    songs.attach(music);
    await music.listen(AudioSourceKind.loopback);
    const rate = 48000;
    final a = kicks(124, 60);
    final b = kicks(100, 60);
    NowPlaying song(String t, double pos) => NowPlaying(
      title: t,
      artist: 'DJ',
      duration: const Duration(seconds: 60),
      position: Duration(milliseconds: (pos * 1000).round()),
    );
    // Plays [title] from [from] to [to] s on its own clock; the room hears
    // the outgoing song A from [aAt] and the incoming B from [bAt] (null:
    // not playing), mixed.
    Future<void> play(
      String title,
      double from,
      double to, {
      double? aAt,
      double? bAt,
    }) async {
      const step = 0.2;
      for (var t = from; t < to - 1e-9; t += step) {
        music.setNowPlaying(song(title, t));
        final n = (step * rate).round();
        final mix = Float64List(n);
        void add(Float64List src, double? at) {
          if (at == null) return;
          final i0 = ((at + t - from) * rate).round();
          for (var i = 0; i < n && i0 + i < src.length; i++) {
            mix[i] += src[i0 + i];
          }
        }

        add(a, aAt);
        add(b, bAt);
        music.feed(mix);
        await Future<void>.delayed(Duration.zero);
      }
    }

    // A plays alone; the 6 s crossfade starts at 54 s; the player reports
    // B four seconds late; B carries on alone from its 6 s.
    await play('A', 0, 54, aAt: 0);
    await play('A', 54, 58, aAt: 54, bAt: 0);
    expect(settings.detectedCrossfade, 0);
    await play('B', 4, 6, aAt: 58, bAt: 4);
    expect(settings.detectedCrossfade, closeTo(6, 0.01));
    expect(music.crossfade, closeTo(6, 0.01));
    expect(music.lastChange!.cutAt, closeTo(54, 0.3));
    await play('B', 6, 60, bAt: 6);
    music.setNowPlaying(song('C', 0));
    for (
      var i = 0;
      i < 100 && songs.stateOf(song('B', 0).key) != SongState.learned;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    final mapA = songs.mapFor(song('A', 0).key)!;
    final mapB = songs.mapFor(song('B', 0).key)!;
    expect(mapA.bpm, closeTo(124, 0.5));
    expect(mapB.bpm, closeTo(100, 0.5));
    // Nothing of A learned after the crossfade began, nor of B before it
    // ended.
    final step = mapA.energyStep;
    for (var i = 0; i < mapA.energy.length; i++) {
      if (i * step >= 54) {
        expect(mapA.energy[i], isNull, reason: 'A at ${i * step}');
      }
    }
    for (var i = 0; i < mapB.energy.length; i++) {
      if ((i + 1) * step <= 6.5) {
        expect(mapB.energy[i], isNull, reason: 'B at ${i * step}');
      }
    }

    // Both saved before the folder goes.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // Set by hand, the crossfade wins over the detected one.
    await settings.update((s) => s.crossfadeSeconds = 0);
    expect(music.crossfade, 0);
    await music.stopListening(remember: false);
    songs.dispose();
    music.dispose();
  });

  test('crossfade: AI Busk starts the next song\'s design as the crossfade '
      'starts, and keeps it when the player catches up', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings()
      ..claudeApiKey = 'k'
      ..crossfadeSeconds = 6;
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final songs = SongLibrary(lyrics: fakeLyrics());
    var requests = 0;
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
      songs: songs,
      designer: (key, effort) => BuskDesigner(
        apiKey: key,
        effort: effort,
        transport:
            (
              method,
              url, {
              headers = const {},
              body,
              timeout = const Duration(seconds: 30),
            }) async {
              requests++;
              return HttpResult(200, designReply());
            },
      ),
    );
    const next = TrackRef('Next', 'DJ', duration: Duration(seconds: 90));
    NowPlaying first(double pos) => NowPlaying(
      title: 'First',
      artist: 'DJ',
      duration: const Duration(seconds: 60),
      position: Duration(milliseconds: (pos * 1000).round()),
      upNext: const [next],
    );
    music.setNowPlaying(first(40));
    await busk.prepare(first(40));
    await busk.prepare(
      const NowPlaying(
        title: 'Next',
        artist: 'DJ',
        duration: Duration(seconds: 90),
      ),
    );
    expect(requests, 2);
    await busk.start();
    expect(busk.designTrack!.title, 'First');
    expect(music.nearSongEnd, isFalse);

    // 54 s: the crossfade begins; the lights move on with it.
    music.setNowPlaying(first(54.2));
    expect(music.nearSongEnd, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(busk.designTrack!.title, 'Next');

    // The player says so a moment later: no reload, no new request.
    music.setNowPlaying(
      const NowPlaying(
        title: 'Next',
        artist: 'DJ',
        duration: Duration(seconds: 90),
        position: Duration(milliseconds: 1200),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(busk.designTrack!.title, 'Next');
    expect(requests, 2);
    busk.stop();
    busk.dispose();
    songs.dispose();
    music.dispose();
    rig.dispose();
  });
}
