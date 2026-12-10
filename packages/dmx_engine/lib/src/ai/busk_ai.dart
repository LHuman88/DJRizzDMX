import 'dart:convert';

import '../music/beat_tracker.dart';
import '../music/now_playing.dart';
import '../net/http_transport.dart';
import 'busk_design.dart';
import 'busk_rig.dart';

/// What AI Busk tells Claude about the moment.
class BuskRequest {
  const BuskRequest({
    required this.track,
    required this.rig,
    required this.biases,
    this.music,
    this.allowStrobe = true,
    this.allowMovement = true,
    this.strobeCapHz = 3,
    this.targets = const [
      AimTarget.floor,
      AimTarget.walls,
      AimTarget.ceiling,
      AimTarget.corners,
    ],
    this.recent = const [],
    this.venue,
    this.songMap,
    this.songIdentity,
  });

  /// This song's look from a design made for another rig or venue
  /// (summary, palette, sections and timeline shape), so it keeps its
  /// identity wherever it plays. Null when there is none.
  final Map<String, dynamic>? songIdentity;

  /// The song's measured form ([SongMap.describe]): sung sections from
  /// synced lyrics and/or tempo, beat grid and energy from a past listen.
  /// Null when nothing is known beyond the title.
  final Map<String, dynamic>? songMap;

  final NowPlaying track;
  final BuskRig rig;
  final BuskBiases biases;

  /// Live analysis (BPM, energy) if audio is running.
  final MusicState? music;
  final bool allowStrobe;
  final bool allowMovement;
  final double strobeCapHz;

  /// Aim targets the venue has, so Claude only picks real ones.
  final List<AimTarget> targets;

  /// Summaries of the last few designs, so back-to-back songs differ.
  final List<String> recent;

  /// The room and where each fixture sits, from [VenueBrief.describe], or
  /// null if the venue isn't set up.
  final Map<String, dynamic>? venue;
}

/// Asks Claude to design the lights for a song.
///
/// Uses the Messages API over plain HTTPS (there is no official Anthropic
/// SDK for Dart) with structured outputs, so the reply is JSON in
/// [BuskDesign.schema]; [BuskDesign.fromJson] then validates and clamps it.
/// Claude never writes DMX: it picks from the rig's vocabulary and the app
/// turns that into output, applying every safety rule.
class BuskDesigner {
  BuskDesigner({
    required this.apiKey,
    this.model = defaultModel,
    this.effort = 'low',
    HttpTransport? transport,
  }) : _http = transport ?? ioTransport;

  /// Claude Opus 5.5, the current default Claude model.
  static const defaultModel = 'claude-opus-5-5';

  final String apiKey;
  final String model;

  /// `low` keeps a design to a few seconds; `medium` thinks harder.
  final String effort;
  final HttpTransport _http;

  static const system = '''
You are the lighting designer for a mobile DJ rig, busking live. For each song you get the track, the rig, live audio analysis and the operator's biases, and you return a lighting plan as JSON in the given schema. The app plays the plan on the beat grid; it never runs raw DMX from you.

How to design:
- Design the whole song, start to finish, as a timeline. Nothing loops: the app plays your timeline against the song's position, so the lights follow the song's real form, timing and energy.
- sections are the looks you will use: 3 to 8, one per kind of part (intro, verse, pre-chorus, chorus, build, drop, breakdown, bridge, outro), each styled for that part: verses sustainable and restrained, choruses and drops the biggest, builds rising, breakdowns and bridges sparse, intro and outro simple. Each section's "energy" (1-5) is how intense that part is in this song.
- timeline: every part of the song in playing order from the first downbeat to the end, as cues. Each cue names a section by index (from 0), its length in bars (4 beats), a short label ("verse 2", "final chorus"), a level 0.2-1 (how hard the look plays here), a ramp (up through a build, down into a breakdown or the outro), an accent on its first beat (flash or strobe on drops and big entries, none otherwise) and a colourShift 0-7 (to change colours when a section repeats). Split long parts into cues of 4 to 16 bars when the song develops inside them (the second half of a chorus, the last 4 bars of a build). Repeats should grow: the last chorus bigger than the first.
- If songMap is given, it was measured from this very recording, so it beats your memory of the song: use its bpm, start bar 0 at firstDownbeatSeconds, and make cue boundaries land on its parts (fromBar, or fromSeconds × bpm / 240 without a beat grid). sungSections come from timed lyrics (chorus = the repeated lyrics; instrumental = no singing, often a drop, solo or break); energySections are how loud and full each part sounded, 1-5 within this song. Use the energies to size each cue. Where the two disagree on timing, trust energySections for drops and builds and sungSections for verses and choruses.
- If songIdentity is given, this song was designed before for a different rig or venue. Keep its identity: the same palette, the same parts and how big each one is. Re-cast the looks for this rig's groups, fixtures and room (what each fixture type can do, where it hangs); don't copy looks for groups that aren't here.
- Get the timing right: use the song's real form and tempo as you know them. The bars must add up to the song's length: about duration in seconds × bpm / 240. Put your tempo in track.bpm. If you don't know the song, use a typical form for its genre and the song's length.
- Change looks on phrases, colours on bars, intensity on beats. Most of a song should sit in sustainable groove looks (70%), some builds and accents (20%), and only peaks get the biggest moves (10%).
- Use what you know about the song: genre, mood, era, structure, the artist's visual identity. Say in track.recognised whether you know it; if not, design from the title, artist and the live analysis.
- Palette: 2 to 6 colours as #rrggbb with short names. One dominant colour and one or two accents usually beat a rainbow. Follow the palette lean and colour variety bias. Colour indexes in looks refer to this palette.
- Give every group a look in every section, by its id from the rig (or "all"). Use each fixture model for what it is good at (see the notes in the rig). Pars cannot move; wheel fixtures snap colours, so keep their colour changes on bars or slower.
- Movement is seasoning: mostly still or slow, bigger and faster only at peaks. cycleBeats is the length of one cycle in beats (0.25 to 32); size is 0 to 1. Aim at real surfaces from the venue targets.
- If a venue is given, use it: room size (metres), where each fixture hangs, which aim points each mover can reach and its throw to each surface. Low ceilings and short throws suit tight gobos and floor texture; tall rooms and long throws suit aerial beams and fans. Never aim into an audience zone at eye level.
- Strobe sparingly, only at peaks or accents, and never if the rig says strobe is not allowed. The app caps strobe and fast flashes at the safe rate whatever you ask.
- Vary between songs: avoid repeating the colour pair and movement of the recent designs.
- summary: one short line the DJ reads on a touch screen, e.g. "Deep blue verses, magenta and white fans on the drops".
''';

  /// The user message for [r].
  static String prompt(BuskRequest r) {
    final m = r.music;
    final context = {
      'song': r.track.toJson(),
      'rig': r.rig.describe(),
      'venueTargets': [for (final t in r.targets) t.name],
      if (r.venue != null) 'venue': r.venue,
      'safety': {
        'strobeAllowed': r.allowStrobe,
        'maxFlashesPerSecond': r.strobeCapHz,
        'movementAllowed': r.allowMovement,
      },
      if (m != null && !m.silent)
        'liveAudio': {
          if (m.bpm > 0) 'bpm': double.parse(m.bpm.toStringAsFixed(1)),
          'tempoConfidence': double.parse(m.confidence.toStringAsFixed(2)),
          'energyNow': m.energyLevel,
        },
      if (r.songMap != null) 'songMap': r.songMap,
      if (r.songIdentity != null) 'songIdentity': r.songIdentity,
      'biases': _describeBiases(r.biases),
      if (r.recent.isNotEmpty) 'recentDesigns': r.recent,
    };
    return 'Design the lights for this song.\n\n'
        '${const JsonEncoder.withIndent('  ').convert(context)}';
  }

  static Map<String, dynamic> _describeBiases(BuskBiases b) {
    String scale(double v, String lo, String hi) {
      final pct = (v * 100).round();
      return '$pct% ($lo 0% … $hi 100%)';
    }

    return {
      'energy': scale(b.energy, 'chill', 'intense'),
      'movement': b.movement < 0.05
          ? 'none: keep movers still'
          : scale(b.movement, 'static', 'busy'),
      'colourVariety': scale(b.colourVariety, 'one colour', 'rainbow'),
      'strobe': b.strobe < 0.05
          ? 'none: do not use strobe at all'
          : scale(b.strobe, 'none', 'lots'),
      'changeRate':
          scale(b.changeRate, 'new look every 4 phrases', 'every phrase'),
      'beamsVsTexture': scale(b.beams, 'soft texture and wash', 'tight beams'),
      'paletteLean': b.palette == PaletteLean.brand
          ? 'brand colours: ${b.toJson()['brandColours']}'
          : b.palette.name,
      'style': b.style.name,
      'event': b.event.name,
      if (b.note.isNotEmpty) 'operatorNote': b.note,
    };
  }

  /// The request body for [r]. Public for tests.
  Map<String, dynamic> body(BuskRequest r) => {
        'model': model,
        'max_tokens': 16000,
        'system': system,
        'output_config': {
          'effort': effort,
          'format': {'type': 'json_schema', 'schema': BuskDesign.schema()},
        },
        // If a safety classifier declines, retry on the right fallback
        // model inside the same call.
        'fallbacks': 'default',
        'messages': [
          {'role': 'user', 'content': prompt(r)},
        ],
      };

  /// Asks Claude for a design. Throws [BuskDesignException] with a
  /// readable message on failure; the caller keeps the fallback look.
  Future<BuskDesign> design(BuskRequest r) async {
    final HttpResult res;
    try {
      res = await _http(
        'POST',
        Uri.https('api.anthropic.com', '/v1/messages'),
        headers: {
          'content-type': 'application/json',
          'x-api-key': apiKey,
          'anthropic-version': '2026-10-21',
          'anthropic-beta': 'server-side-fallback-2026-07-01',
        },
        body: jsonEncode(body(r)),
        timeout: const Duration(seconds: 120),
      );
    } catch (e) {
      throw BuskDesignException('Could not reach Claude: $e');
    }
    if (!res.ok) {
      var msg = 'Claude returned ${res.status}';
      try {
        final err = ((res.json as Map)['error'] as Map?)?['message'];
        if (err != null) msg += ': $err';
      } catch (_) {}
      if (res.status == 401) msg = 'Claude API key was rejected';
      if (res.status == 429) {
        msg = 'Claude rate limit reached; try again shortly';
      }
      throw BuskDesignException(msg, status: res.status);
    }
    final j = res.json as Map;
    final stop = j['stop_reason'];
    if (stop == 'refusal') {
      throw const BuskDesignException('Claude declined this request');
    }
    if (stop == 'max_tokens') {
      throw const BuskDesignException('Claude ran out of room for the design');
    }
    final text = [
      for (final c in (j['content'] as List? ?? const []))
        if (c is Map && c['type'] == 'text') c['text'] as String,
    ].join();
    final Object? parsed;
    try {
      parsed = jsonDecode(text);
    } on FormatException {
      throw const BuskDesignException('Claude sent a design that is not JSON');
    }
    if (parsed is! Map) {
      throw const BuskDesignException('Claude sent an empty design');
    }
    try {
      return BuskDesign.fromJson(
        parsed,
        groupIds: r.rig.groupIds,
        allowStrobe: r.allowStrobe && r.biases.strobe >= 0.05,
        allowMovement: r.allowMovement && r.biases.movement >= 0.05,
      );
    } on FormatException catch (e) {
      throw BuskDesignException('Claude\'s design was unusable: ${e.message}');
    }
  }
}

class BuskDesignException implements Exception {
  const BuskDesignException(this.message, {this.status});
  final String message;
  final int? status;

  @override
  String toString() => message;
}

/// Designs remembered by song, so a track played again (or offline) gets
/// its tested design instantly. Keyed by track, biases and rig, so
/// changing a bias or the patch asks again.
class BuskDesignCache {
  BuskDesignCache({this.maxEntries = 300});

  final int maxEntries;
  final Map<String, Map<String, dynamic>> _entries = {};

  /// The key a design is saved under. [setup] describes everything else
  /// the design depends on (the patch with its limits, placements, the
  /// venue and group membership; see `RigController.designSetup`), so any
  /// change there makes saved designs out of date.
  ///
  /// [setupHash], when given, is `stableHash(setup)` worked out once by
  /// the caller, so a long list of songs doesn't hash the setup per song.
  static String keyFor(String trackKey, BuskBiases b, BuskRig rig,
          {String setup = '', String? setupHash}) =>
      '${staleKeyPrefix(trackKey, b, rig)}${setupHash ?? stableHash(setup)}';

  /// The part of [keyFor] shared by every design for this song, biases and
  /// group ids, whatever the setup. A saved design with this prefix but
  /// another setup is out of date: it can still play while a new one is
  /// made.
  static String staleKeyPrefix(String trackKey, BuskBiases b, BuskRig rig) =>
      '$trackKey#${b.signature.hashCode}#${rig.groupIds.join(',').hashCode}#';

  /// A 32-bit FNV-1a hash of [s] in hex, the same on every run and device.
  static String stableHash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  BuskDesign? get(String key, BuskRig rig) {
    final j = _entries.remove(key);
    if (j == null) return null;
    _entries[key] = j; // Most recently used last.
    try {
      return BuskDesign.fromJson(j, groupIds: rig.groupIds).withSource('cache');
    } on FormatException {
      _entries.remove(key);
      return null;
    }
  }

  void put(String key, BuskDesign d) {
    _entries.remove(key);
    _entries[key] = d.toJson();
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  int get length => _entries.length;

  bool contains(String key) => _entries.containsKey(key);

  /// The newest design whose key starts with [prefix] (an out-of-date one,
  /// see [staleKeyPrefix]), or null.
  BuskDesign? like(String prefix, BuskRig rig) {
    for (final k in _entries.keys.toList().reversed) {
      if (k.startsWith(prefix)) return get(k, rig);
    }
    return null;
  }

  /// Forgets every design for [trackKey].
  void removeTrack(String trackKey) =>
      _entries.removeWhere((k, _) => k.startsWith('$trackKey#'));

  Map<String, dynamic> toJson() => {'designs': _entries};

  void loadJson(Map json) {
    final d = json['designs'];
    if (d is! Map) return;
    for (final e in d.entries) {
      if (e.value is Map) {
        _entries[e.key as String] = (e.value as Map).cast<String, dynamic>();
      }
    }
  }
}
