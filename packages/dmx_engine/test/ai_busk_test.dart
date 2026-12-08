import 'dart:convert';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

Patch demoPatch() {
  final e = DmxEngine()..apply(demoRig);
  return e.state.patch;
}

Map<String, dynamic> sampleDesignJson() => {
      'summary': 'Blue verses, magenta drops',
      'track': {
        'recognised': true,
        'genre': 'house',
        'mood': 'euphoric',
        'bpm': 124,
      },
      'palette': [
        {'name': 'Deep blue', 'hex': '#0030ff'},
        {'name': 'Magenta', 'hex': '#ff00c8'},
        {'name': 'Bad', 'hex': 'blue'},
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
                'level': 0.8,
                'pattern': 'steady',
                'cycleBeats': 1,
                'spread': 0
              },
              'colour': {
                'mode': 'static',
                'palette': [0, 7],
                'cycleBeats': 4
              },
              'movement': {
                'shape': 'circle',
                'target': 'floor',
                'size': 0.4,
                'cycleBeats': 8,
                'spread': 0.25
              },
              'strobe': {'mode': 'off', 'rate': 0},
              'beam': {
                'gobo': 'pattern',
                'prism': false,
                'zoom': 'medium',
                'frost': false
              },
            },
          ],
        },
        {
          'name': 'drop',
          'energy': 9,
          'accent': 'strobe',
          'looks': [
            {
              'group': 'freedom-par-hex-4',
              'intensity': {
                'level': 3,
                'pattern': 'pulse',
                'cycleBeats': 0.9,
                'spread': 0.5
              },
              'colour': {
                'mode': 'chase',
                'palette': [0, 1],
                'cycleBeats': 1
              },
              'movement': {
                'shape': 'still',
                'target': 'floor',
                'size': 0,
                'cycleBeats': 4,
                'spread': 0
              },
              'strobe': {'mode': 'on', 'rate': 1},
              'beam': {
                'gobo': 'open',
                'prism': false,
                'zoom': 'wide',
                'frost': false
              },
            },
            {
              'group': 'not-a-group',
              'intensity': {'level': 1},
            },
            {
              'group': 'all',
              'intensity': {'level': 1, 'pattern': 'pulse', 'cycleBeats': 1},
              'colour': {
                'mode': 'beatStep',
                'palette': [1, 0],
                'cycleBeats': 1
              },
              'movement': {
                'shape': 'fan',
                'target': 'ceiling',
                'size': 1,
                'cycleBeats': 4,
                'spread': 0
              },
              'strobe': {'mode': 'accents', 'rate': 0.5},
              'beam': {
                'gobo': 'open',
                'prism': true,
                'zoom': 'tight',
                'frost': false
              },
            },
          ],
        },
      ],
    };

void main() {
  final patch = demoPatch();
  final rig = BuskRig.byModel(patch);

  group('BuskRig', () {
    test('makes one group per model and reads capabilities', () {
      expect(rig.groupIds, {
        'focus-hybrid',
        'hydro-spot-1',
        'hydro-beam-x12',
        'freedom-par-hex-4',
      });
      final par = rig.caps['par-1']!;
      expect(par.rgb, isTrue);
      expect(par.panTilt, isFalse);
      final focus = rig.caps['focus-1']!;
      expect(focus.panTilt, isTrue);
      expect(focus.panDegrees, 540);
      expect(focus.colourWheel, isTrue);
      expect(focus.hasGobos, isTrue);
      expect(focus.goboChannel, contains('Rotating'));
      expect(focus.prismChannel, isNotNull);
      expect(focus.zoomChannel, isNotNull);
      final beam = rig.caps['beam-1']!;
      expect(beam.zoomChannel, isNull);
      expect(beam.hasGobos, isTrue);
    });

    test('describes the rig for Claude without protected channels', () {
      final d = jsonEncode(rig.describe());
      expect(d, contains('freedom-par-hex-4'));
      expect(d, contains('RGB mixing'));
      expect(d.toLowerCase(), isNot(contains('lamp on')));
    });
  });

  group('BuskDesign', () {
    test('parses, validates and clamps a reply', () {
      final d = BuskDesign.fromJson(sampleDesignJson(), groupIds: rig.groupIds);
      expect(d.palette, hasLength(2)); // 'blue' is not a hex colour
      expect(d.sections, hasLength(2));
      expect(d.sections[0].looks.single.colours, [0]); // 7 is out of range
      final drop = d.sections[1];
      expect(drop.energy, 5);
      expect(drop.looks, hasLength(2)); // unknown group dropped
      final par = drop.looks.first;
      expect(par.level, 1);
      expect(par.intensityBeats, 1); // 0.9 snapped to a musical division
      expect(par.strobe, StrobeMode.on);
    });

    test('strips strobe and movement when they are not allowed', () {
      final d = BuskDesign.fromJson(sampleDesignJson(),
          groupIds: rig.groupIds, allowStrobe: false, allowMovement: false);
      for (final s in d.sections) {
        expect(s.accent, isNot(Accent.strobe));
        for (final l in s.looks) {
          expect(l.strobe, StrobeMode.off);
          expect(l.shape, MoveShape.still);
        }
      }
    });

    test('every group gets a look in every section, so no light goes dark', () {
      final ids = rig.groupIds.toList();
      expect(ids.length, greaterThan(1));
      final j = sampleDesignJson();
      final verse = (j['sections'] as List)[0] as Map;
      final verseLook = (verse['looks'] as List).first as Map;
      // Verse names only the first group; the second section only a
      // misspelt group (dropped), so it has no looks for anyone else.
      j['sections'] = [
        {
          ...verse,
          'looks': [
            {...verseLook, 'group': ids.first},
          ],
        },
        {
          ...verse,
          'name': 'chorus',
          'energy': 4,
          'looks': [
            {...verseLook, 'group': ids.last},
            {...verseLook, 'group': 'no-such-group'},
          ],
        },
      ];
      final d = BuskDesign.fromJson(j, groupIds: rig.groupIds);
      for (final s in d.sections) {
        for (final id in ids) {
          expect(s.looks.where((l) => l.group == id), hasLength(1),
              reason: '${s.name} / $id');
        }
      }
      // Verse borrows the chorus look for the last group, and back.
      expect(d.sections[0].looks.map((l) => l.group).toSet(), ids.toSet());
      final p = BuskPlayer(rig, d)..load(d, energyLevel: 3);
      for (final si in [0, 1]) {
        p.hold(si);
        final out = p.render(beats: 0.5, seconds: 0.25);
        for (final f in rig.groups.expand((g) => g.fixtureIds)) {
          expect(out[f]!.intensity, greaterThan(0), reason: f);
        }
      }
    });

    test('round-trips through JSON (the design cache)', () {
      final d = BuskDesign.fromJson(sampleDesignJson(), groupIds: rig.groupIds);
      final again = BuskDesign.fromJson(
          jsonDecode(jsonEncode(d.toJson())) as Map,
          groupIds: rig.groupIds);
      expect(jsonEncode(again.toJson()), jsonEncode(d.toJson()));
    });

    test('rejects a reply with nothing usable', () {
      expect(
          () => BuskDesign.fromJson({'palette': [], 'sections': []},
              groupIds: rig.groupIds),
          throwsFormatException);
    });

    test('schema is closed and requires every field', () {
      void check(Map s) {
        if (s['type'] == 'object') {
          expect(s['additionalProperties'], false);
          expect((s['required'] as List).toSet(),
              (s['properties'] as Map).keys.toSet());
          for (final p in (s['properties'] as Map).values) {
            check(p as Map);
          }
        } else if (s['type'] == 'array') {
          check(s['items'] as Map);
        }
      }

      check(BuskDesign.schema());
    });

    test('the offline fallback follows the biases and is valid', () {
      const calm = BuskBiases(
          energy: 0, movement: 0, strobe: 0, palette: PaletteLean.warm);
      final d =
          BuskDesign.fallback(calm, groupIds: rig.groupIds.toList(), seed: 3);
      expect(d.sections.map((s) => s.energy).reduce((a, b) => a > b ? a : b),
          lessThanOrEqualTo(2));
      for (final s in d.sections) {
        for (final l in s.looks) {
          expect(l.shape, MoveShape.still);
          expect(l.strobe, StrobeMode.off);
        }
      }
      final hot = BuskDesign.fallback(
          const BuskBiases(energy: 1, movement: 1, strobe: 1),
          groupIds: rig.groupIds.toList());
      expect(hot.sections.last.energy, 5);
      // Valid against its own parser.
      BuskDesign.fromJson(hot.toJson(), groupIds: rig.groupIds);
    });

    test('biases round-trip', () {
      const b = BuskBiases(
        energy: 0.9,
        palette: PaletteLean.brand,
        brandColours: [Rgb(1, 0, 0)],
        style: BuskStyle.club,
        event: EventKind.wedding,
        note: 'gold and blush',
      );
      final again = BuskBiases.fromJson(b.toJson());
      expect(again.toJson(), b.toJson());
    });
  });

  group('BuskPlayer', () {
    final design =
        BuskDesign.fromJson(sampleDesignJson(), groupIds: rig.groupIds);

    test('renders every fixture, never touching protected channels', () {
      final p = BuskPlayer(rig, design)..load(design, energyLevel: 3);
      expect(p.section.name, 'verse');
      final out = p.render(beats: 2.5, seconds: 1);
      expect(out.keys.toSet(), {'focus-1', 'spot-1', 'beam-1', 'par-1'});
      for (final e in out.entries) {
        final f = patch.byId(e.key)!;
        for (final key in e.value.channels.keys) {
          expect(f.profile.channels[key]!.isProtected, isFalse, reason: key);
        }
      }
      expect(out['par-1']!.intensity, closeTo(0.8, 1e-9));
      expect(out['par-1']!.pan, isNull);
      expect(out['focus-1']!.pan, isNotNull);
    });

    test('movement follows the beat and stays still when disabled', () {
      final p = BuskPlayer(rig, design)..load(design, energyLevel: 3);
      final a = p.render(beats: 0, seconds: 0)['focus-1']!;
      final b = p.render(beats: 2, seconds: 1)['focus-1']!;
      expect(a.pan, isNot(closeTo(b.pan!, 1e-6)));
      final still = p.render(
          beats: 2, seconds: 1, live: const BuskLive(noMovement: true));
      expect(still['focus-1']!.pan, 0.5);
      // With an aim resolver, the shape centres on the target.
      final aimed = p.render(
          beats: 0,
          seconds: 0,
          live: const BuskLive(noMovement: true),
          aim: (id, t) => (pan: 0.3, tilt: 0.2));
      expect(aimed['spot-1']!.pan, 0.3);
      expect(aimed['spot-1']!.tilt, 0.2);
    });

    test('strobe never exceeds the cap and can be switched off', () {
      final p = BuskPlayer(rig, design)..load(design, energyLevel: 5);
      expect(p.section.name, 'drop');
      // Sample 2 seconds at 1 kHz and count rising edges on the par.
      int flashes(BuskLive live) {
        var count = 0;
        var last = 0.0;
        for (var ms = 0; ms < 2000; ms++) {
          final v = p
              .render(beats: 5, seconds: ms / 1000, live: live)['par-1']!
              .intensity!;
          if (v > 0.5 && last <= 0.5) count++;
          last = v;
        }
        return count;
      }

      expect(flashes(const BuskLive()), lessThanOrEqualTo(6));
      expect(flashes(const BuskLive(strobeCapHz: 10)), greaterThan(6));
      // No strobe: pulse pattern only, no hard flashes.
      final v = [
        for (var ms = 0; ms < 200; ms += 10)
          p
              .render(
                  beats: 5 + ms / 1000,
                  seconds: ms / 1000,
                  live: const BuskLive(noStrobe: true))['par-1']!
              .intensity!,
      ];
      expect(v.every((x) => x > 0.2), isTrue);
    });

    test('wheel fixtures snap colours no faster than every 2 beats', () {
      final p = BuskPlayer(rig, design)..load(design, energyLevel: 5);
      final c0 = p.render(beats: 0.1, seconds: 0)['focus-1']!.color;
      final c1 = p.render(beats: 1.1, seconds: 0)['focus-1']!.color;
      final c2 = p.render(beats: 2.1, seconds: 0)['focus-1']!.color;
      expect(c1, c0);
      expect(c2, isNot(c0));
      // The par (RGB) steps every beat.
      final p0 = p.render(beats: 0.1, seconds: 0)['par-1']!.color;
      final p1 = p.render(beats: 1.1, seconds: 0)['par-1']!.color;
      expect(p1, isNot(p0));
    });

    test('holding a section ignores the music', () {
      final p = BuskPlayer(rig, design, changeRate: 1)
        ..load(design, energyLevel: 3);
      p.hold(0);
      for (var i = 1; i <= 200; i++) {
        expect(
            p.onBeat(
                BeatEvent(
                    index: i, time: i * 0.5, bpm: 124, isDownbeat: i % 4 == 0),
                MusicState(
                    bpm: 124,
                    confidence: 1,
                    level: i > 100 ? 1 : 0.2,
                    low: i > 100 ? 1 : 0.2,
                    silent: false)),
            isFalse);
      }
      expect(p.section.name, 'verse');
    });
  });

  group('BuskPlayer song sections', () {
    BuskSection sec(String name, int energy) =>
        BuskSection(name: name, energy: energy, looks: const []);
    final sections = [
      sec('intro', 2),
      sec('verse', 3),
      sec('chorus', 4),
      sec('drop', 5),
      sec('breakdown', 1),
    ];
    final noForm =
        BuskDesign(summary: '', palette: const [], sections: sections);
    // intro 8 · verse 16 · chorus 8 · verse 16 · chorus 8 · breakdown 8
    // · drop 16 bars.
    const formParts = [
      BuskPart(0, 8),
      BuskPart(1, 16),
      BuskPart(2, 8),
      BuskPart(1, 16),
      BuskPart(2, 8),
      BuskPart(4, 8),
      BuskPart(3, 16),
    ];
    final withForm = BuskDesign(
      summary: '',
      palette: const [],
      sections: sections,
      structure: formParts,
      bpm: 120,
    );
    BeatEvent beat(int i) =>
        BeatEvent(index: i, time: i * 0.5, bpm: 120, isDownbeat: i % 4 == 0);
    MusicState feel(double f) =>
        MusicState(bpm: 120, confidence: 1, level: f, low: f, silent: false);

    /// Plays [bars] of (bars, feel) and returns each change as
    /// (beat, section name).
    List<(int, String)> play(BuskPlayer p, List<(int, double)> song) {
      final out = <(int, String)>[];
      var i = 0;
      for (final (bars, f) in song) {
        for (var b = 0; b < bars * 4; b++, i++) {
          if (p.onBeat(beat(i), feel(f))) out.add((i, p.section.name));
        }
      }
      return out;
    }

    test(
        'follows the song form, changing on the second beat of the new '
        'part', () {
      final p = BuskPlayer(rig, withForm)..load(withForm);
      expect(p.section.name, 'intro');
      final changes = play(p, [
        (8, 0.3), // intro
        (16, 0.45), // verse
        (8, 0.75), // chorus
        (16, 0.45), // verse
        (8, 0.75), // chorus
        (8, 0.15), // breakdown
        (16, 0.95), // drop
      ]);
      expect(changes, [
        (8 * 4 + 1, 'verse'),
        (24 * 4 + 1, 'chorus'),
        (32 * 4 + 1, 'verse'),
        (48 * 4 + 1, 'chorus'),
        (56 * 4 + 1, 'breakdown'),
        (64 * 4 + 1, 'drop'),
      ]);
    });

    test(
        'a small wobble is ignored; a big change counts off the 4-bar '
        'line', () {
      final p = BuskPlayer(rig, withForm)..load(withForm);
      final changes = play(p, [
        (4, 0.3),
        (1, 0.36), // a small lift on a 4-bar line: not a new part
        (1, 0.3),
        (4, 0.8), // a big change on bar 6 (not a 4-bar line)
      ]);
      expect(changes, [(6 * 4 + 1, 'verse')]);
    });

    test('when the music goes the other way, it looks ahead in the form', () {
      final p = BuskPlayer(rig, withForm)..load(withForm, atSeconds: 1);
      // The form says verse next, but the music falls: within the next 3
      // parts nothing is lower than the intro, so it still takes the verse.
      // Then the music falls again from the verse: the chorus is next in
      // the form but goes the wrong way, so it skips ahead to the
      // breakdown (3 parts on).
      final changes = play(p, [
        (8, 0.5),
        (8, 0.3),
        (8, 0.1),
      ]);
      expect(changes.map((c) => c.$2), ['verse', 'breakdown']);
      expect(p.part, same(formParts[5]));
    });

    test('starts at the part playing when the design loads mid-song', () {
      final p = BuskPlayer(rig, withForm);
      // 120 BPM: a bar is 2 s. Intro 16 s, verse to 48 s, chorus to 64 s.
      p.load(withForm, atSeconds: 50);
      expect(p.section.name, 'chorus');
      expect(p.part, same(formParts[2]));
      p.load(withForm, atSeconds: 5);
      expect(p.section.name, 'intro');
    });

    test(
        'without a form, a rise goes to a bigger section and a fall to a '
        'smaller one', () {
      final p = BuskPlayer(rig, noForm)..load(noForm, energyLevel: 3);
      expect(p.section.name, 'verse');
      final changes = play(p, [
        (8, 0.4),
        (8, 0.7),
        (8, 0.2),
      ]);
      expect(changes.map((c) => c.$2).toList(), hasLength(2));
      expect(sections.firstWhere((s) => s.name == changes[0].$2).energy,
          greaterThan(3));
      expect(sections.firstWhere((s) => s.name == changes[1].$2).energy,
          lessThan(sections.firstWhere((s) => s.name == changes[0].$2).energy));
    });

    test('steady music with no form still changes look each phrase', () {
      final p = BuskPlayer(rig, noForm, changeRate: 1)
        ..load(noForm, energyLevel: 3);
      final changes = play(p, [(40, 0.5)]);
      expect(changes, isNotEmpty);
      for (final (i, _) in changes) {
        expect(i % 16, 0); // On a 4-bar line.
      }
      expect(changes.first.$1, 32);
    });

    test('with no audio the free clock follows the form by its lengths', () {
      final p = BuskPlayer(rig, withForm)..load(withForm);
      final seen = <(int, String)>[];
      for (var i = 1; i <= 4 * 40; i++) {
        if (p.onFreeBeat(i)) seen.add((i, p.section.name));
      }
      expect(seen, [(32, 'verse'), (96, 'chorus'), (128, 'verse')]);
    });

    test('with no audio and no form, steps through every section', () {
      final p = BuskPlayer(rig, noForm, changeRate: 0.5)
        ..load(noForm, energyLevel: 3);
      final seen = [p.section.name];
      for (var i = 1; i <= 64 * 5; i++) {
        if (p.onFreeBeat(i)) seen.add(p.section.name);
      }
      expect(seen, ['verse', 'chorus', 'drop', 'breakdown', 'intro', 'verse']);
    });

    test('a beat count from another clock does not block changes', () {
      final p = BuskPlayer(rig, noForm, changeRate: 1)
        ..load(noForm, energyLevel: 3, beat: 5000);
      var changed = false;
      for (var i = 1; i <= 64 && !changed; i++) {
        changed = p.onFreeBeat(i);
      }
      expect(changed, isTrue);
    });

    test('the form parses, survives dropped sections and round-trips', () {
      final j = sampleDesignJson();
      final verse = (j['sections'] as List)[0] as Map;
      j['sections'] = [
        {...verse, 'name': 'intro'},
        {...verse, 'name': 'junk', 'looks': <Object>[]}, // dropped
        {...verse, 'name': 'chorus'},
      ];
      j['structure'] = [
        {'section': 0, 'bars': 8},
        {'section': 2, 'bars': 16},
        {'section': 1, 'bars': 4}, // points at the dropped section
        {'section': 9, 'bars': 4}, // out of range
      ];
      final d = BuskDesign.fromJson(j, groupIds: rig.groupIds);
      expect([for (final p in d.structure) d.sections[p.section].name],
          ['intro', 'chorus']);
      expect(d.structure[1].bars, 16);
      final again = BuskDesign.fromJson(d.toJson(), groupIds: rig.groupIds);
      expect(again.structure.map((p) => p.toJson()),
          d.structure.map((p) => p.toJson()));
      expect((BuskDesign.schema()['required'] as List), contains('structure'));
    });
  });

  group('BuskDesigner', () {
    test('sends a structured-output request and parses the reply', () async {
      late Map<String, dynamic> sent;
      late Map<String, String> headers;
      Future<HttpResult> fake(String method, Uri url,
          {Map<String, String> headers = const {},
          String? body,
          Duration timeout = const Duration(seconds: 30)}) async {
        sent = jsonDecode(body!) as Map<String, dynamic>;
        _headers = headers;
        return HttpResult(
            200,
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'text', 'text': jsonEncode(sampleDesignJson())},
              ],
            }));
      }

      final designer = BuskDesigner(apiKey: 'test-key', transport: fake);
      final d = await designer.design(BuskRequest(
        track: const NowPlaying(
            title: 'One More Time', artist: 'Daft Punk', playlist: 'Party'),
        rig: rig,
        biases: const BuskBiases(strobe: 0),
        music: const MusicState(bpm: 122.6, confidence: 0.8, silent: false),
      ));
      headers = _headers;
      expect(sent['model'], 'claude-opus-5-5');
      expect(sent['output_config']['format']['type'], 'json_schema');
      expect(sent.containsKey('thinking'), isFalse);
      expect(headers['x-api-key'], 'test-key');
      final msg = sent['messages'][0]['content'] as String;
      expect(msg, contains('Daft Punk'));
      expect(msg, contains('122.6'));
      expect(msg, contains('do not use strobe'));
      // Strobe bias 0 strips strobe from the reply.
      expect(
          d.sections
              .expand((s) => s.looks)
              .every((l) => l.strobe == StrobeMode.off),
          isTrue);
    });

    test('turns API errors into readable messages', () async {
      Future<HttpResult> fake(String method, Uri url,
              {Map<String, String> headers = const {},
              String? body,
              Duration timeout = const Duration(seconds: 30)}) async =>
          const HttpResult(401, '{"error":{"message":"invalid x-api-key"}}');
      final designer = BuskDesigner(apiKey: 'bad', transport: fake);
      expect(
          () => designer.design(BuskRequest(
              track: const NowPlaying(title: 'x', artist: 'y'),
              rig: rig,
              biases: const BuskBiases())),
          throwsA(isA<BuskDesignException>().having(
              (e) => e.message, 'message', contains('key was rejected'))));
    });
  });

  test('design cache keys by track, biases and rig', () {
    final cache = BuskDesignCache(maxEntries: 2);
    final d = BuskDesign.fromJson(sampleDesignJson(), groupIds: rig.groupIds);
    final k1 = BuskDesignCache.keyFor('a|b', const BuskBiases(), rig);
    final k2 = BuskDesignCache.keyFor('a|b', const BuskBiases(energy: 1), rig);
    expect(k1, isNot(k2));
    cache.put(k1, d);
    expect(cache.get(k1, rig)!.source, 'cache');
    cache.put('x', d);
    cache.put('y', d);
    expect(cache.length, 2);
    final again = BuskDesignCache()
      ..loadJson(jsonDecode(jsonEncode(cache.toJson())) as Map);
    expect(again.length, 2);
  });
}

Map<String, String> _headers = {};
