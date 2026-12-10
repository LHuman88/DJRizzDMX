import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:djrizzdmx/ai/ai_busk_controller.dart';
import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/music/audio_input.dart';
import 'package:djrizzdmx/music/music_controller.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:djrizzdmx/settings/app_settings.dart';
import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_test.dart' show FakeConnection, pumpApp;

/// Kick drum loop at [bpm], mono.
Float64List kicks(double bpm, double seconds, {double rate = 48000}) {
  final n = (seconds * rate).round();
  final out = Float64List(n);
  for (var t = 0.1; t < seconds; t += 60 / bpm) {
    final i0 = (t * rate).round();
    for (var i = 0; i < 0.12 * rate && i0 + i < n; i++) {
      final tt = i / rate;
      out[i0 + i] +=
          0.8 * exp(-tt * 18) * sin(2 * pi * (50 + 90 * exp(-tt * 30)) * tt);
    }
  }
  for (var i = 0; i < n; i++) {
    out[i] += 0.04 * sin(2 * pi * 220 * i / rate);
  }
  return out;
}

class FakeAudio implements AudioInput {
  bool started = false;

  @override
  Future<List<AudioDeviceInfo>> devices() async => const [
    AudioDeviceInfo(id: 'mic', name: 'USB line-in', loopback: false),
  ];

  @override
  Future<AudioChunk> read() async => AudioChunk(Float32List(0), 48000);

  @override
  Future<int> start({String id = '', bool loopback = false}) async {
    started = true;
    return 48000;
  }

  @override
  Future<void> stop() async => started = false;
}

/// Plays back queued reads: an error, then audio at the device's own rate.
class QueueAudio extends FakeAudio {
  QueueAudio(this.reads);
  final List<Object> reads;

  @override
  Future<AudioChunk> read() async {
    if (reads.isEmpty) return AudioChunk(Float32List(0), 44100);
    final r = reads.removeAt(0);
    if (r is Error) throw r;
    return r as AudioChunk;
  }
}

class FixedSong implements SystemNowPlaying {
  FixedSong(this.song);
  final NowPlaying song;
  @override
  Future<NowPlaying?> get() async => song;
}

class NoSong implements SystemNowPlaying {
  @override
  Future<NowPlaying?> get() async => null;
}

String designReply({bool timeline = true}) => jsonEncode({
  'stop_reason': 'end_turn',
  'content': [
    {
      'type': 'text',
      'text': jsonEncode({
        'summary': 'Warm verses, white hits on the chorus',
        'track': {
          'recognised': true,
          'genre': 'disco house',
          'mood': 'joyful',
          'bpm': 123,
        },
        'palette': [
          {'name': 'Amber', 'hex': '#ff9900'},
          {'name': 'White', 'hex': '#ffffff'},
        ],
        'sections': [
          {
            'name': 'verse',
            'energy': 3,
            'accent': 'none',
            'looks': [
              {
                'group': 'all',
                'intensity': {
                  'level': 0.7,
                  'pattern': 'steady',
                  'cycleBeats': 1,
                  'spread': 0,
                },
                'colour': {
                  'mode': 'static',
                  'palette': [0],
                  'cycleBeats': 4,
                },
                'movement': {
                  'shape': 'circle',
                  'target': 'floor',
                  'size': 0.3,
                  'cycleBeats': 8,
                  'spread': 0,
                },
                'strobe': {'mode': 'off', 'rate': 0},
                'beam': {
                  'gobo': 'open',
                  'prism': false,
                  'zoom': 'medium',
                  'frost': false,
                },
              },
            ],
          },
        ],
        if (timeline)
          'timeline': [
            {'section': 0, 'bars': 64, 'label': 'verse'},
          ],
      }),
    },
  ],
});

void main() {
  test('music controller finds the beat and emits beat events', () async {
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final beats = <BeatEvent>[];
    final sub = music.beats.listen(beats.add);
    final samples = kicks(124, 12);
    for (var i = 0; i < samples.length; i += 960) {
      music.feed(
        Float64List.sublistView(samples, i, min(samples.length, i + 960)),
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(music.state.bpm, closeTo(124, 2));
    expect(beats.length, greaterThan(8));
    music.setHalfDouble(2);
    expect(music.bpm, closeTo(248, 4));
    await sub.cancel();
    music.dispose();
  });

  test('a failed read clears, and the device rate is used', () async {
    final samples = kicks(117, 12, rate: 44100);
    final reads = <Object>[RangeError.value(44)];
    for (var i = 0; i < samples.length; i += 22050) {
      reads.add(
        AudioChunk(
          Float32List.fromList(
            samples.sublist(i, min(samples.length, i + 22050)),
          ),
          44100,
        ),
      );
    }
    final music = MusicController(
      settings: AppSettings(),
      audio: QueueAudio(reads),
      system: NoSong(),
    );
    await music.listen(AudioSourceKind.loopback);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(music.audioError, isNull);
    while (reads.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    // The fake starts at 48 kHz; the chunks say 44.1 kHz.
    expect(music.state.bpm, closeTo(117, 2));
    expect(music.isLocked, isTrue);
    await music.stopListening(remember: false);
    music.dispose();
  });

  test('AI Busk plays the fallback at once, then Claude\'s design', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings()..claudeApiKey = 'k';
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final requests = <Map>[];
    final reply = Completer<void>();
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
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
              requests.add(jsonDecode(body!) as Map);
              await reply.future;
              return HttpResult(200, designReply());
            },
      ),
    );
    music.setNowPlaying(
      const NowPlaying(
        title: 'Music Sounds Better With You',
        artist: 'Stardust',
      ),
    );
    await busk.start();
    expect(busk.running, isTrue);
    // The Control page names AI Busk on the fixtures it drives.
    expect(rig.liveDrivers, ['AI Busk']);
    expect(rig.driversOf(rig.patch.first.id), ['AI Busk']);
    expect(busk.design!.source, 'fallback');
    expect(busk.designing, isTrue);
    fake.sent.clear();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(fake.sent.whereType<SetFixtureState>(), isNotEmpty);

    reply.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(busk.design!.source, 'claude');
    expect(busk.design!.summary, contains('Warm verses'));
    expect(requests.single['model'], 'claude-opus-5-5');
    expect(busk.cache.length, 1);

    // The same song again comes from the cache, with no new request.
    busk.stop();
    await busk.start();
    expect(busk.design!.source, 'cache');
    expect(requests, hasLength(1));

    busk.stop();
    expect(busk.running, isFalse);
    expect(rig.liveDrivers, isEmpty);
    busk.dispose();
    music.dispose();
    rig.dispose();
  });

  test('AI Busk designs the up-next song ahead, even when the queue '
      'changes mid-song, and uses it when the song starts', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings()..claudeApiKey = 'k';
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final prompts = <String>[];
    final replies = <Completer<void>>[];
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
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
              final j = jsonDecode(body!) as Map;
              prompts.add(jsonEncode(j['messages']));
              final done = Completer<void>();
              replies.add(done);
              await done.future;
              return HttpResult(200, designReply());
            },
      ),
    );
    const a = NowPlaying(title: 'One', artist: 'A', playlist: 'Party');
    music.setNowPlaying(a);
    await busk.start();
    expect(prompts, hasLength(1)); // Song A; nothing queued yet.
    replies[0].complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // The DJ queues B halfway through A: same song, new up next.
    music.setNowPlaying(
      const NowPlaying(
        title: 'One',
        artist: 'A',
        playlist: 'Party',
        upNext: [TrackRef('Two', 'B')],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(2));
    expect(prompts[1], contains('Two'));
    expect(prompts[1], isNot(contains('liveAudio')));
    // Polls with the same up next do not ask again.
    music.setNowPlaying(
      const NowPlaying(
        title: 'One',
        artist: 'A',
        upNext: [TrackRef('Two', 'B')],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(2));

    // B starts before its design is back: it waits for that request
    // instead of staying on the fallback.
    music.setNowPlaying(const NowPlaying(title: 'Two', artist: 'B'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(busk.designTrack!.title, 'Two');
    expect(busk.design!.source, 'fallback');
    expect(prompts, hasLength(2));
    replies[1].complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(busk.design!.source, 'claude');
    expect(busk.designTrack!.title, 'Two');

    // A later queued song that is already cached plays from the cache.
    music.setNowPlaying(const NowPlaying(title: 'One', artist: 'A'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(busk.design!.source, 'cache');
    expect(prompts, hasLength(2));

    busk.stop();
    busk.dispose();
    music.dispose();
    rig.dispose();
  });

  test('Spotify already playing at start: up next shows even when Windows '
      'names the artists differently, and a missed queue keeps it', () async {
    var queueOk = true;
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: FixedSong(
        const NowPlaying(
          title: 'Titanium',
          artist: 'David Guetta', // Windows: first artist only.
          source: 'Spotify',
        ),
      ),
    );
    Map track(String name, String uri) => {
      'type': 'track',
      'name': name,
      'uri': uri,
      'artists': [
        {'name': 'David Guetta'},
        {'name': 'Sia'},
      ],
    };
    music.spotify = SpotifyClient(
      clientId: 'abc',
      tokens: SpotifyTokens(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
      transport:
          (
            method,
            url, {
            headers = const {},
            body,
            timeout = const Duration(seconds: 30),
          }) async {
            switch (url.path) {
              case '/v1/me/player/currently-playing':
                return HttpResult(
                  200,
                  jsonEncode({'item': track('Titanium', 'u:1')}),
                );
              case '/v1/me/player/queue':
                if (!queueOk) return const HttpResult(500, '');
                return HttpResult(
                  200,
                  jsonEncode({
                    'currently_playing': track('Titanium', 'u:1'),
                    'queue': [track('She Wolf', 'u:2')],
                  }),
                );
            }
            return const HttpResult(404, '');
          },
    );
    await music.start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(music.nowPlaying!.title, 'Titanium');
    expect(music.nowPlaying!.upNext.single.title, 'She Wolf');

    // The queue call fails on a later poll: up next stays.
    queueOk = false;
    await music.pollSongForTest();
    expect(music.nowPlaying!.upNext.single.title, 'She Wolf');
    music.dispose();
  });

  test('Spotify rate limit: the song comes from Windows and Spotify is '
      'not asked again until Retry-After has passed', () async {
    final calls = <String>[];
    final music = MusicController(
      settings: AppSettings(),
      audio: FakeAudio(),
      system: FixedSong(
        const NowPlaying(title: 'Titanium', artist: 'David Guetta'),
      ),
    );
    music.spotify = SpotifyClient(
      clientId: 'abc',
      tokens: SpotifyTokens(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
      transport:
          (
            method,
            url, {
            headers = const {},
            body,
            timeout = const Duration(seconds: 30),
          }) async {
            calls.add(url.path);
            return const HttpResult(429, '', {'retry-after': '60'});
          },
    );
    await music.pollSongForTest();
    expect(music.nowPlaying!.title, 'Titanium');
    expect(music.songError, contains('limiting requests'));
    expect(music.songError, contains('Windows'));
    expect(calls, hasLength(1));

    await music.pollSongForTest();
    await music.pollSongForTest();
    expect(calls, hasLength(1));
    expect(music.nowPlaying!.title, 'Titanium');
    music.dispose();
  });

  test(
    'AI Busk plays Claude\'s whole-song timeline from the song position',
    () async {
      final fake = FakeConnection();
      final rig = RigController(fake);
      final settings = AppSettings()..claudeApiKey = 'k';
      final music = MusicController(
        settings: settings,
        audio: FakeAudio(),
        system: NoSong(),
      );
      final reply = jsonDecode(designReply()) as Map;
      final design =
          jsonDecode((reply['content'] as List).first['text'] as String) as Map;
      design['timeline'] = [
        {'section': 0, 'bars': 8, 'label': 'intro'},
        {'section': 0, 'bars': 16, 'label': 'verse 1'},
        {'section': 0, 'bars': 8, 'label': 'chorus 1'},
      ];
      (reply['content'] as List).first['text'] = jsonEncode(design);
      final busk = AiBuskController(
        rig: rig,
        music: music,
        settings: settings,
        designer: (key, effort) => BuskDesigner(
          apiKey: key,
          effort: effort,
          transport: (
            method,
            url, {
            headers = const {},
            body,
            timeout = const Duration(seconds: 30),
          }) async => HttpResult(200, jsonEncode(reply)),
        ),
      );
      // 123 BPM (the design's): a bar is about 1.95 s; 20 s in is bar 10.
      music.setNowPlaying(
        const NowPlaying(
          title: 'Song',
          artist: 'Artist',
          position: Duration(seconds: 20),
          duration: Duration(seconds: 65),
        ),
      );
      await busk.start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(busk.error, isNull);
      expect(busk.design!.source, "claude");
      expect(busk.design!.timeline, hasLength(3));
      expect(busk.player!.part!.label, 'verse 1');
      // Later in the song: the song clock moves the timeline on.
      music.setNowPlaying(
        const NowPlaying(
          title: 'Song',
          artist: 'Artist',
          position: Duration(seconds: 50),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(busk.player!.part!.label, 'chorus 1');
      busk.stop();
      busk.dispose();
      music.dispose();
      rig.dispose();
    },
  );

  test('a saved design from before song timelines is planned again', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings()..claudeApiKey = 'k';
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    var withTimeline = false;
    var requests = 0;
    final busk = AiBuskController(
      rig: rig,
      music: music,
      settings: settings,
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
              return HttpResult(200, designReply(timeline: withTimeline));
            },
      ),
    );
    music.setNowPlaying(const NowPlaying(title: 'Old', artist: 'Song'));
    await busk.start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(busk.design!.timeline, isEmpty);
    busk.stop();

    // Next time it plays: the old design plays at once, and Claude is
    // asked for a whole-song plan.
    withTimeline = true;
    await busk.start();
    expect(requests, 2);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(busk.design!.timeline, isNotEmpty);
    expect(busk.player!.part, isNotNull);
    busk.stop();
    busk.dispose();
    music.dispose();
    rig.dispose();
  });

  test('without a key AI Busk still runs on the built-in looks', () async {
    final fake = FakeConnection();
    final rig = RigController(fake);
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final busk = AiBuskController(rig: rig, music: music, settings: settings);
    music.setNowPlaying(const NowPlaying(title: 'x', artist: 'y'));
    await busk.start();
    expect(busk.design!.source, 'fallback');
    expect(busk.error, contains('API key'));
    busk.stop();
    busk.dispose();
    music.dispose();
    rig.dispose();
  });

  for (final size in const [Size(1400, 1000), Size(820, 1180)]) {
    testWidgets(
      'busk page shows beat input, song and AI Busk at ${size.width}',
      (tester) async {
        await pumpApp(tester, size: size);
        await tester.tap(find.byKey(const Key('nav:Busk')));
        await tester.pump();
        // Wide: the music cards scroll in their own column beside the
        // masters. Narrow: they follow the masters further down the page.
        final scroll = find
            .descendant(
              of: find.byKey(
                Key(size.width < 1000 ? 'busk-scroll' : 'music-panel'),
              ),
              matching: find.byType(Scrollable),
            )
            .first;
        Future<void> reveal(Finder f) =>
            tester.scrollUntilVisible(f, 200, scrollable: scroll);
        // The beat input is in the top bar.
        expect(find.byKey(const Key('audio-source')), findsOneWidget);
        expect(find.text('Not listening'), findsOneWidget);
        await reveal(find.byKey(const Key('busk-start')));
        expect(find.text('AI Busk'), findsOneWidget);
        await reveal(find.text('Now playing'));
        await tester.scrollUntilVisible(
          find.byKey(const Key('busk-start')),
          -200,
          scrollable: scroll,
        );
        await tester.ensureVisible(find.byKey(const Key('busk-start')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('busk-start')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Stop'), findsOneWidget);
        expect(find.text('Built-in looks'), findsOneWidget);
        await tester.tap(find.byKey(const Key('busk-start')));
        await tester.pump();
        expect(find.text('Start'), findsOneWidget);
      },
    );
  }

  testWidgets('live beats drive the busk tempo bar', (tester) async {
    final fake = await pumpApp(tester);
    final dynamic home = tester.state(find.byType(HomePage));
    final music = home.music as MusicController;
    final samples = kicks(126, 12);
    for (var i = 0; i < samples.length; i += 960) {
      music.feed(
        Float64List.sublistView(samples, i, min(samples.length, i + 960)),
      );
    }
    await tester.pump();
    expect(music.isLocked, isFalse); // Not listening to a real source.
    // Pretend the source is on: the tracker is locked, so beats now set
    // the engine tempo.
    music.source = AudioSourceKind.input;
    final more = kicks(126, 3);
    for (var i = 0; i < more.length; i += 960) {
      music.feed(Float64List.sublistView(more, i, min(more.length, i + 960)));
    }
    await tester.pump();
    expect(music.isLocked, isTrue);
    expect((home.rig as RigController).bpm, closeTo(126, 2));
    expect(fake.sent.whereType<SetTempo>(), isNotEmpty);
    expect(home.busk.audioTempo, isTrue);
    await tester.tap(find.byKey(const Key('nav:Busk')));
    await tester.pump();
    expect(find.text('BPM · audio'), findsOneWidget);
    music.source = AudioSourceKind.off;
  });
}
