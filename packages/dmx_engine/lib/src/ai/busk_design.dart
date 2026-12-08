import 'dart:math';

import '../fixtures/render.dart';

double _d(Object? v, double fallback, [double lo = 0, double hi = 1]) =>
    v is num && v.isFinite ? v.toDouble().clamp(lo, hi) : fallback;

T _pick<T extends Enum>(List<T> values, Object? v, T fallback) {
  for (final e in values) {
    if (e.name == v) return e;
  }
  return fallback;
}

String _hex(Rgb c) {
  String two(double v) =>
      (v.clamp(0.0, 1.0) * 255).round().toRadixString(16).padLeft(2, '0');
  return '#${two(c.r)}${two(c.g)}${two(c.b)}';
}

Rgb? _parseHex(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(v.trim());
  return m == null ? null : Rgb.hex(m[1]!);
}

enum PaletteLean { auto, warm, cool, neon, pastel, brand }

enum BuskStyle { auto, elegant, party, club, rock }

enum EventKind { party, wedding, club, corporate, birthday }

/// The operator's leanings for AI Busk. Sliders are 0–1 with 0.5 meaning
/// "no preference"; Claude reads them as a bias, not a hard rule, except
/// [strobe] = 0 (no strobe at all) and [movement] = 0 (movers stay still).
class BuskBiases {
  const BuskBiases({
    this.energy = 0.5,
    this.movement = 0.5,
    this.colourVariety = 0.5,
    this.strobe = 0.3,
    this.changeRate = 0.5,
    this.beams = 0.5,
    this.palette = PaletteLean.auto,
    this.brandColours = const [],
    this.style = BuskStyle.auto,
    this.event = EventKind.party,
    this.note = '',
  });

  /// Chill (0) to intense (1).
  final double energy;

  /// Static (0) to busy (1).
  final double movement;

  /// One colour (0) to rainbow (1).
  final double colourVariety;

  /// None (0) to lots (1). Always capped by the strobe safety limit.
  final double strobe;

  /// New look every 4 phrases (0) to every phrase (1).
  final double changeRate;

  /// Soft texture and wash (0) to tight beams (1).
  final double beams;
  final PaletteLean palette;

  /// Used when [palette] is [PaletteLean.brand].
  final List<Rgb> brandColours;
  final BuskStyle style;
  final EventKind event;

  /// Free text for Claude, e.g. "bride's colours are blush and gold".
  final String note;

  BuskBiases copyWith({
    double? energy,
    double? movement,
    double? colourVariety,
    double? strobe,
    double? changeRate,
    double? beams,
    PaletteLean? palette,
    List<Rgb>? brandColours,
    BuskStyle? style,
    EventKind? event,
    String? note,
  }) =>
      BuskBiases(
        energy: energy ?? this.energy,
        movement: movement ?? this.movement,
        colourVariety: colourVariety ?? this.colourVariety,
        strobe: strobe ?? this.strobe,
        changeRate: changeRate ?? this.changeRate,
        beams: beams ?? this.beams,
        palette: palette ?? this.palette,
        brandColours: brandColours ?? this.brandColours,
        style: style ?? this.style,
        event: event ?? this.event,
        note: note ?? this.note,
      );

  Map<String, dynamic> toJson() => {
        'energy': energy,
        'movement': movement,
        'colourVariety': colourVariety,
        'strobe': strobe,
        'changeRate': changeRate,
        'beams': beams,
        'palette': palette.name,
        if (brandColours.isNotEmpty)
          'brandColours': [for (final c in brandColours) _hex(c)],
        'style': style.name,
        'event': event.name,
        if (note.isNotEmpty) 'note': note,
      };

  factory BuskBiases.fromJson(Map json) => BuskBiases(
        energy: _d(json['energy'], 0.5),
        movement: _d(json['movement'], 0.5),
        colourVariety: _d(json['colourVariety'], 0.5),
        strobe: _d(json['strobe'], 0.3),
        changeRate: _d(json['changeRate'], 0.5),
        beams: _d(json['beams'], 0.5),
        palette: _pick(PaletteLean.values, json['palette'], PaletteLean.auto),
        brandColours: [
          for (final h in (json['brandColours'] as List? ?? const []))
            if (_parseHex(h) case final c?) c,
        ],
        style: _pick(BuskStyle.values, json['style'], BuskStyle.auto),
        event: _pick(EventKind.values, json['event'], EventKind.party),
        note: (json['note'] as String?) ?? '',
      );

  /// Changes whenever anything that should produce a different design
  /// changes. Part of the design cache key.
  String get signature => toJson().toString();
}

enum IntensityPattern { steady, pulse, chase, alternate, breathe, sparkle, off }

enum ColourMode { static, chase, alternate, beatStep, fade }

enum MoveShape { still, circle, figure8, panSweep, tiltSweep, fan, ballyhoo }

enum AimTarget { floor, walls, ceiling, corners, mirrorBall }

enum StrobeMode { off, accents, on }

enum GoboChoice { open, pattern, shake }

enum ZoomChoice { tight, medium, wide }

enum Accent { none, flash, strobe }

/// What one group does in one section. Every field is validated and
/// clamped when parsed, so a bad reply can never produce an unsafe look.
class GroupLook {
  const GroupLook({
    required this.group,
    this.level = 1,
    this.pattern = IntensityPattern.steady,
    this.intensityBeats = 1,
    this.spread = 0,
    this.colourMode = ColourMode.static,
    this.colours = const [0],
    this.colourBeats = 4,
    this.shape = MoveShape.still,
    this.target = AimTarget.floor,
    this.size = 0.3,
    this.moveBeats = 8,
    this.moveSpread = 0,
    this.strobe = StrobeMode.off,
    this.strobeRate = 0.5,
    this.gobo = GoboChoice.open,
    this.prism = false,
    this.zoom = ZoomChoice.medium,
    this.frost = false,
  });

  /// Group id from the rig description, or `all`.
  final String group;
  final double level;
  final IntensityPattern pattern;

  /// Beats per intensity cycle (pulse length, chase step).
  final double intensityBeats;

  /// 0–1 phase spread across the group (0 together, 1 a full wave).
  final double spread;
  final ColourMode colourMode;

  /// Indexes into the design palette.
  final List<int> colours;
  final double colourBeats;
  final MoveShape shape;
  final AimTarget target;
  final double size;
  final double moveBeats;
  final double moveSpread;
  final StrobeMode strobe;

  /// 0–1 of the allowed strobe range (never above the safety cap).
  final double strobeRate;
  final GoboChoice gobo;
  final bool prism;
  final ZoomChoice zoom;
  final bool frost;

  static double _beats(Object? v, double fallback) {
    const allowed = [0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0];
    if (v is! num || !v.isFinite || v <= 0) return fallback;
    // Snap to a musical division.
    return allowed
        .reduce((a, b) => (log(a / v)).abs() <= (log(b / v)).abs() ? a : b);
  }

  factory GroupLook.fromJson(Map j, {required int paletteSize}) {
    final i = (j['intensity'] as Map?) ?? const {};
    final c = (j['colour'] as Map?) ?? const {};
    final m = (j['movement'] as Map?) ?? const {};
    final s = (j['strobe'] as Map?) ?? const {};
    final b = (j['beam'] as Map?) ?? const {};
    final colours = [
      for (final x in (c['palette'] as List? ?? const []))
        if (x is num && x >= 0 && x < paletteSize) x.toInt(),
    ];
    return GroupLook(
      group: (j['group'] as String?) ?? 'all',
      level: _d(i['level'], 1),
      pattern:
          _pick(IntensityPattern.values, i['pattern'], IntensityPattern.steady),
      intensityBeats: _beats(i['cycleBeats'], 1),
      spread: _d(i['spread'], 0),
      colourMode: _pick(ColourMode.values, c['mode'], ColourMode.static),
      colours: colours.isEmpty ? const [0] : colours,
      colourBeats: _beats(c['cycleBeats'], 4),
      shape: _pick(MoveShape.values, m['shape'], MoveShape.still),
      target: _pick(AimTarget.values, m['target'], AimTarget.floor),
      size: _d(m['size'], 0.3),
      moveBeats: _beats(m['cycleBeats'], 8),
      moveSpread: _d(m['spread'], 0),
      strobe: _pick(StrobeMode.values, s['mode'], StrobeMode.off),
      strobeRate: _d(s['rate'], 0.5),
      gobo: _pick(GoboChoice.values, b['gobo'], GoboChoice.open),
      prism: b['prism'] == true,
      zoom: _pick(ZoomChoice.values, b['zoom'], ZoomChoice.medium),
      frost: b['frost'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'group': group,
        'intensity': {
          'level': level,
          'pattern': pattern.name,
          'cycleBeats': intensityBeats,
          'spread': spread,
        },
        'colour': {
          'mode': colourMode.name,
          'palette': colours,
          'cycleBeats': colourBeats,
        },
        'movement': {
          'shape': shape.name,
          'target': target.name,
          'size': size,
          'cycleBeats': moveBeats,
          'spread': moveSpread,
        },
        'strobe': {'mode': strobe.name, 'rate': strobeRate},
        'beam': {
          'gobo': gobo.name,
          'prism': prism,
          'zoom': zoom.name,
          'frost': frost,
        },
      };
}

class BuskSection {
  const BuskSection({
    required this.name,
    required this.energy,
    required this.looks,
    this.accent = Accent.none,
  });

  /// e.g. intro, verse, chorus, build, drop, breakdown, outro.
  final String name;

  /// 1–5.
  final int energy;
  final List<GroupLook> looks;

  /// A one-beat hit when the section starts.
  final Accent accent;

  Map<String, dynamic> toJson() => {
        'name': name,
        'energy': energy,
        'accent': accent.name,
        'looks': [for (final l in looks) l.toJson()],
      };
}

/// How a cue's intensity moves across its bars.
enum Ramp { none, up, down }

/// One cue of the song's timeline: which section's looks play, for how
/// many bars, and how hard. The timeline runs start to finish through the
/// whole song, so nothing loops: a second chorus can be bigger than the
/// first, a build can rise bar by bar into the drop.
class BuskPart {
  const BuskPart(
    this.section,
    this.bars, {
    this.level = 1,
    this.ramp = Ramp.none,
    this.accent = Accent.none,
    this.colourShift = 0,
    this.label = '',
  });

  /// Index into [BuskDesign.sections] (the looks).
  final int section;

  /// Length in bars of 4 beats (at least 1 once parsed).
  final int bars;

  /// 0.2–1: how hard the looks play in this cue.
  final double level;
  final Ramp ramp;

  /// A hit on the cue's first beat.
  final Accent accent;

  /// Moves every look's colours along the palette, so a repeated section
  /// can change colour.
  final int colourShift;

  /// What this part of the song is, e.g. "verse 2" or "final chorus".
  final String label;

  /// Intensity multiplier [t] (0–1) of the way through the cue.
  double levelAt(double t) =>
      level *
      switch (ramp) {
        Ramp.none => 1.0,
        Ramp.up => 0.35 + 0.65 * t.clamp(0.0, 1.0),
        Ramp.down => 1 - 0.65 * t.clamp(0.0, 1.0),
      };

  Map<String, dynamic> toJson() => {
        'section': section,
        'bars': bars,
        'level': level,
        'ramp': ramp.name,
        'accent': accent.name,
        'colourShift': colourShift,
        'label': label,
      };
}

/// A lighting plan for one song: a palette and a look per section. Made by
/// Claude (or [BuskDesign.fallback] offline); played by [BuskPlayer].
class BuskDesign {
  const BuskDesign({
    required this.summary,
    required this.palette,
    required this.sections,
    this.paletteNames = const [],
    this.genre = '',
    this.mood = '',
    this.bpm = 0,
    this.recognised = false,
    this.source = 'claude',
    this.timeline = const [],
    this.basis = 'none',
  });

  /// What Claude had besides its own knowledge of the song: the
  /// [SongMap.basis] of the song's measured form when it designed
  /// (`none`, `lyrics`, `learned`, `lyrics+learned`, …).
  final String basis;

  final String summary;

  /// The whole song as a timeline of cues in playing order, each pointing
  /// at a section's looks. Empty when unknown (fallback, older caches):
  /// the player then changes sections from the live energy instead.
  final List<BuskPart> timeline;

  /// Total length of the timeline in bars.
  int get timelineBars => timeline.fold(0, (a, p) => a + p.bars);
  final List<Rgb> palette;
  final List<String> paletteNames;
  final List<BuskSection> sections;
  final String genre;
  final String mood;
  final double bpm;

  /// True when Claude knew the song (rather than guessing from the name).
  final bool recognised;

  /// `claude`, `fallback` or `cache`.
  final String source;

  BuskDesign withSource(String s) => BuskDesign(
        summary: summary,
        palette: palette,
        paletteNames: paletteNames,
        sections: sections,
        genre: genre,
        mood: mood,
        bpm: bpm,
        recognised: recognised,
        source: s,
        timeline: timeline,
        basis: basis,
      );

  /// The same design, marked as made from [b].
  BuskDesign withBasis(String b) => BuskDesign(
        summary: summary,
        palette: palette,
        paletteNames: paletteNames,
        sections: sections,
        genre: genre,
        mood: mood,
        bpm: bpm,
        recognised: recognised,
        source: source,
        timeline: timeline,
        basis: b,
      );

  /// Section whose energy is nearest [level] (1–5); ties go to the first.
  BuskSection sectionFor(int level) {
    var best = sections.first;
    for (final s in sections) {
      if ((s.energy - level).abs() < (best.energy - level).abs()) best = s;
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'track': {
          'recognised': recognised,
          'genre': genre,
          'mood': mood,
          'bpm': bpm,
        },
        'palette': [
          for (var i = 0; i < palette.length; i++)
            {
              'name':
                  i < paletteNames.length ? paletteNames[i] : 'Colour ${i + 1}',
              'hex': _hex(palette[i]),
            },
        ],
        'sections': [for (final s in sections) s.toJson()],
        'timeline': [for (final p in timeline) p.toJson()],
        'source': source,
        'basis': basis,
      };

  /// Parses and validates a design. Looks for unknown groups are dropped,
  /// numbers are clamped, beats snapped to musical divisions, and strobe
  /// (or movement) is removed entirely when not allowed.
  /// Throws [FormatException] if there is nothing usable.
  factory BuskDesign.fromJson(
    Map json, {
    required Set<String> groupIds,
    bool allowStrobe = true,
    bool allowMovement = true,
  }) {
    final palette = <Rgb>[];
    final names = <String>[];
    for (final p in (json['palette'] as List? ?? const [])) {
      if (p is! Map) continue;
      final c = _parseHex(p['hex']);
      if (c == null) continue;
      palette.add(c);
      names.add((p['name'] as String?) ?? 'Colour ${palette.length}');
      if (palette.length == 8) break;
    }
    if (palette.isEmpty) {
      throw const FormatException('The design has no valid colours');
    }
    final sections = <BuskSection>[];
    // Claude's section index -> ours, as unusable sections are dropped.
    final indexOf = <int, int>{};
    var given = -1;
    for (final s in (json['sections'] as List? ?? const [])) {
      given++;
      if (s is! Map) continue;
      final looks = <GroupLook>[];
      for (final l in (s['looks'] as List? ?? const [])) {
        if (l is! Map) continue;
        var look = GroupLook.fromJson(l, paletteSize: palette.length);
        if (look.group != 'all' && !groupIds.contains(look.group)) continue;
        if (!allowStrobe || !allowMovement) {
          look = GroupLook.fromJson({
            ...look.toJson(),
            if (!allowStrobe) 'strobe': {'mode': 'off', 'rate': 0},
            if (!allowMovement)
              'movement': {...look.toJson()['movement'], 'shape': 'still'},
          }, paletteSize: palette.length);
        }
        looks.add(look);
      }
      if (looks.isEmpty) continue;
      var accent = _pick(Accent.values, s['accent'], Accent.none);
      if (!allowStrobe && accent == Accent.strobe) accent = Accent.flash;
      indexOf[given] = sections.length;
      sections.add(BuskSection(
        name: (s['name'] as String?) ?? 'Section ${sections.length + 1}',
        energy: (_d(s['energy'], 3, 1, 5)).round(),
        looks: looks,
        accent: accent,
      ));
      if (sections.length == 8) break;
    }
    if (sections.isEmpty) {
      throw const FormatException('The design has no usable sections');
    }
    final timeline = <BuskPart>[
      for (final p in (json['timeline'] as List? ??
          json['structure'] as List? ??
          const []))
        if (p is Map && indexOf[(p['section'] as num?)?.toInt()] != null)
          BuskPart(
            indexOf[(p['section'] as num).toInt()]!,
            max(1, _d(p['bars'], 8, 0, 128).round()),
            level: _d(p['level'], 1, 0.2, 1),
            ramp: _pick(Ramp.values, p['ramp'], Ramp.none),
            accent: () {
              final a = _pick(Accent.values, p['accent'], Accent.none);
              return !allowStrobe && a == Accent.strobe ? Accent.flash : a;
            }(),
            colourShift: _d(p['colourShift'], 0, 0, 7).round(),
            label: ((p['label'] as String?) ?? '').trim(),
          ),
    ];
    final track = (json['track'] as Map?) ?? const {};
    return BuskDesign(
      timeline: timeline.length > 120 ? timeline.sublist(0, 120) : timeline,
      summary: (json['summary'] as String?) ?? '',
      palette: palette,
      paletteNames: names,
      sections: _coverEveryGroup(sections, groupIds, palette.length),
      genre: (track['genre'] as String?) ?? '',
      mood: (track['mood'] as String?) ?? '',
      bpm: _d(track['bpm'], 0, 0, 250),
      recognised: track['recognised'] == true,
      source: (json['source'] as String?) ?? 'claude',
      basis: (json['basis'] as String?) ?? 'none',
    );
  }

  /// Gives every group a look in every section. A section with no look
  /// for a group (and no `all` look) used to leave that group dark and
  /// still for as long as the section played, which showed as some lights
  /// stopping when a new song's design loaded. The group borrows its look
  /// from the nearest section that has one, else this section's first look.
  static List<BuskSection> _coverEveryGroup(
    List<BuskSection> sections,
    Set<String> groupIds,
    int paletteSize,
  ) {
    bool covers(BuskSection s, String id) =>
        s.looks.any((l) => l.group == id || l.group == 'all');
    GroupLook? own(BuskSection s, String id) {
      for (final l in s.looks) {
        if (l.group == id) return l;
      }
      for (final l in s.looks) {
        if (l.group == 'all') return l;
      }
      return null;
    }

    return [
      for (var i = 0; i < sections.length; i++)
        () {
          final s = sections[i];
          final missing = [
            for (final id in groupIds)
              if (!covers(s, id)) id,
          ];
          if (missing.isEmpty) return s;
          final added = <GroupLook>[];
          for (final id in missing) {
            GroupLook? borrow;
            for (var d = 1; d < sections.length && borrow == null; d++) {
              for (final j in [i - d, i + d]) {
                if (j < 0 || j >= sections.length) continue;
                borrow ??= own(sections[j], id);
              }
            }
            borrow ??= s.looks.first;
            added.add(GroupLook.fromJson(
              {...borrow.toJson(), 'group': id},
              paletteSize: paletteSize,
            ));
          }
          return BuskSection(
            name: s.name,
            energy: s.energy,
            looks: [...s.looks, ...added],
            accent: s.accent,
          );
        }(),
    ];
  }

  /// JSON schema for Claude's structured output. Every object is closed
  /// and every field required, as structured outputs expect; ranges are
  /// enforced by [BuskDesign.fromJson] afterwards.
  static Map<String, dynamic> schema() {
    Map<String, dynamic> obj(Map<String, dynamic> props) => {
          'type': 'object',
          'properties': props,
          'required': props.keys.toList(),
          'additionalProperties': false,
        };
    Map<String, dynamic> en(List<Enum> v) => {
          'type': 'string',
          'enum': [for (final e in v) e.name],
        };
    const num = {'type': 'number'};
    final look = obj({
      'group': {'type': 'string'},
      'intensity': obj({
        'level': num,
        'pattern': en(IntensityPattern.values),
        'cycleBeats': num,
        'spread': num,
      }),
      'colour': obj({
        'mode': en(ColourMode.values),
        'palette': {
          'type': 'array',
          'items': {'type': 'integer'},
        },
        'cycleBeats': num,
      }),
      'movement': obj({
        'shape': en(MoveShape.values),
        'target': en(AimTarget.values),
        'size': num,
        'cycleBeats': num,
        'spread': num,
      }),
      'strobe': obj({'mode': en(StrobeMode.values), 'rate': num}),
      'beam': obj({
        'gobo': en(GoboChoice.values),
        'prism': {'type': 'boolean'},
        'zoom': en(ZoomChoice.values),
        'frost': {'type': 'boolean'},
      }),
    });
    return obj({
      'summary': {'type': 'string'},
      'track': obj({
        'recognised': {'type': 'boolean'},
        'genre': {'type': 'string'},
        'mood': {'type': 'string'},
        'bpm': num,
      }),
      'palette': {
        'type': 'array',
        'items': obj({
          'name': {'type': 'string'},
          'hex': {'type': 'string'},
        }),
      },
      'sections': {
        'type': 'array',
        'items': obj({
          'name': {'type': 'string'},
          'energy': {'type': 'integer'},
          'accent': en(Accent.values),
          'looks': {'type': 'array', 'items': look},
        }),
      },
      'timeline': {
        'type': 'array',
        'items': obj({
          'label': {'type': 'string'},
          'section': {'type': 'integer'},
          'bars': {'type': 'integer'},
          'level': num,
          'ramp': en(Ramp.values),
          'accent': en(Accent.values),
          'colourShift': {'type': 'integer'},
        }),
      },
    });
  }

  /// A design made on the device from the biases alone, for when Claude is
  /// off, offline, or still thinking. Deterministic for a given [seed]
  /// (use the track key's hash so a song always gets the same fallback).
  factory BuskDesign.fallback(
    BuskBiases b, {
    required List<String> groupIds,
    int seed = 0,
    double bpm = 0,
  }) {
    final rnd = Random(seed);
    final palettes = switch (b.palette) {
      PaletteLean.warm => ['#ff2a00', '#ff8c00', '#ffbf40', '#ff0055'],
      PaletteLean.cool => ['#0030ff', '#00c8ff', '#7a00ff', '#00ffb0'],
      PaletteLean.neon => ['#ff00c8', '#00ffea', '#7dff00', '#5a00ff'],
      PaletteLean.pastel => ['#ffb3d9', '#b3d9ff', '#d9b3ff', '#fff0b3'],
      PaletteLean.brand => b.brandColours.isEmpty
          ? ['#ffffff', '#0050ff']
          : [for (final c in b.brandColours) _hex(c)],
      PaletteLean.auto => const [
          ['#0030ff', '#ff00a0', '#00c8ff', '#7a00ff'],
          ['#ff2a00', '#ffbf40', '#ff0055', '#7a00ff'],
          ['#00c8ff', '#ff00c8', '#ffffff', '#0030ff'],
        ][rnd.nextInt(3)],
    };
    final count = max(1, (1 + b.colourVariety * (palettes.length - 1)).round());
    final palette = [for (final h in palettes.take(count)) Rgb.hex(h)];
    final strobeOk = b.strobe > 0.05;
    final move = b.movement;
    final groups = groupIds.isEmpty ? ['all'] : groupIds;

    List<GroupLook> looks(int energy) => [
          for (var gi = 0; gi < groups.length; gi++)
            GroupLook(
              group: groups[gi],
              level: (0.45 + 0.12 * energy).clamp(0.0, 1.0),
              pattern: switch (energy) {
                1 || 2 => IntensityPattern.breathe,
                3 => IntensityPattern.steady,
                4 =>
                  gi.isEven ? IntensityPattern.pulse : IntensityPattern.chase,
                _ => IntensityPattern.pulse,
              },
              intensityBeats: energy >= 4 ? 1 : 8,
              spread: energy >= 4 ? 0.5 : 0,
              colourMode: energy >= 4 && palette.length > 1
                  ? ColourMode.chase
                  : (palette.length > 1 ? ColourMode.fade : ColourMode.static),
              colours: [
                for (var i = 0; i < palette.length; i++)
                  (i + gi) % palette.length
              ],
              colourBeats: energy >= 5 ? 4 : 16,
              shape: move < 0.05
                  ? MoveShape.still
                  : switch (energy) {
                      1 || 2 => MoveShape.panSweep,
                      3 => MoveShape.circle,
                      4 => MoveShape.figure8,
                      _ => MoveShape.fan,
                    },
              target: energy >= 4 ? AimTarget.ceiling : AimTarget.floor,
              size: (0.2 + 0.6 * move) * (energy >= 4 ? 1 : 0.6),
              moveBeats: energy >= 4 ? 4 : 16,
              moveSpread: 0.25,
              strobe: strobeOk && energy == 5 && b.strobe > 0.6
                  ? StrobeMode.accents
                  : StrobeMode.off,
              strobeRate: 0.5,
              gobo: b.beams < 0.4 ? GoboChoice.pattern : GoboChoice.open,
              prism: energy == 5 && b.beams >= 0.5,
              zoom: b.beams >= 0.6 ? ZoomChoice.tight : ZoomChoice.medium,
            ),
        ];

    final top = (2 + 3 * b.energy).round().clamp(2, 5);
    final levels = {
      max(1, top - 3),
      max(1, top - 2),
      max(1, top - 1),
      top,
    }.toList()
      ..sort();
    const names = ['breakdown', 'verse', 'chorus', 'drop'];
    return BuskDesign(
      summary: 'Built-in look set from your biases',
      palette: palette,
      sections: [
        for (var i = 0; i < levels.length; i++)
          BuskSection(
            name: names[i + names.length - levels.length],
            energy: levels[i],
            looks: looks(levels[i]),
            accent: levels[i] == 5
                ? (strobeOk ? Accent.strobe : Accent.flash)
                : Accent.none,
          ),
      ],
      bpm: bpm,
      source: 'fallback',
    );
  }
}
