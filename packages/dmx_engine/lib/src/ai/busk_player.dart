import 'dart:math';

import '../engine/commands.dart';
import '../fixtures/render.dart';
import '../music/beat_tracker.dart';
import 'busk_design.dart';
import 'busk_rig.dart';

/// Live controls that sit on top of a design: what the operator can change
/// mid-song without asking Claude again.
class BuskLive {
  const BuskLive({
    this.master = 1,
    this.noStrobe = false,
    this.noMovement = false,
    this.strobeCapHz = 3,
    this.movementScale = 1,
  });

  /// Scales every intensity (an energy ceiling).
  final double master;
  final bool noStrobe;
  final bool noMovement;

  /// Flashes per second never exceed this. 3 Hz follows photosensitive
  /// epilepsy guidance; higher needs an explicit per-show override.
  final double strobeCapHz;

  /// From the Movement bias: 0.4 (calm) to 1.6 (busy).
  final double movementScale;
}

/// Where a fixture should point for an [AimTarget]: pan and tilt 0–1, or
/// null if the app doesn't know (the fixture then stays at its home).
typedef AimResolver = ({double pan, double tilt})? Function(
    String fixtureId, AimTarget target);

/// Plays a [BuskDesign]: picks the section from the live energy on phrase
/// boundaries, and renders every fixture's look on the beat grid.
///
/// Pure and deterministic: give it the music state and a time, get back a
/// [FixtureUpdate] per fixture. The app sends those to the engine about 40
/// times a second. Movement is always beat-locked; strobe is done with the
/// dimmer at no more than [BuskLive.strobeCapHz], never with a fixture's
/// own strobe channel (whose real rate isn't published).
class BuskPlayer {
  BuskPlayer(this.rig, this.design, {this.changeRate = 0.5});

  final BuskRig rig;
  BuskDesign design;

  /// From the Change rate bias: 0 = new look every 4 phrases, 1 = every
  /// phrase.
  double changeRate;

  int _section = 0;
  int? _held;
  int _sectionStartBeat = 0;
  int _lastSwitchBeat = -1 << 30;

  /// Where we are in the design's song form, or -1.
  int _part = -1;

  // How the music feels (loudness and bass, 0–1) bar by bar, to hear the
  // song move from one part to the next.
  final List<double> _barFeel = [];
  int _bar = -1 << 30;
  double _barSum = 0;
  int _barBeats = 0;
  double _songLow = double.infinity, _songHigh = double.negativeInfinity;

  int get sectionIndex => _held ?? _section;
  BuskSection get section => design.sections[sectionIndex];
  bool get held => _held != null;

  /// The part of the song's form playing now, or null without a form.
  BuskPart? get part => _part >= 0 && _part < design.structure.length
      ? design.structure[_part]
      : null;

  /// Phrase length in beats used for timed changes when there is no song
  /// form to follow.
  int get phraseBeats => changeRate >= 0.75
      ? 32
      : changeRate >= 0.4
          ? 64
          : 128;

  /// Smallest change in feel (0–1) on a 4-bar line that counts as the
  /// song moving to a new part; twice this counts on any bar.
  static const changeThreshold = 0.12;

  /// Loads a new design. With a song form it starts at the part playing
  /// [atSeconds] into the song (the start if unknown); without one, at the
  /// section nearest [energyLevel].
  void load(
    BuskDesign d, {
    int energyLevel = 3,
    int beat = 0,
    double? atSeconds,
    double bpm = 0,
  }) {
    design = d;
    _held = null;
    _barFeel.clear();
    _bar = -1 << 30;
    _barSum = 0;
    _barBeats = 0;
    _songLow = double.infinity;
    _songHigh = double.negativeInfinity;
    final st = d.structure;
    if (st.isNotEmpty) {
      _part = 0;
      final tempo = bpm > 0 ? bpm : (d.bpm > 0 ? d.bpm : 0);
      if (atSeconds != null && atSeconds > 0 && tempo > 0) {
        var t = 0.0;
        for (var j = 0; j < st.length; j++) {
          t += (st[j].bars > 0 ? st[j].bars : 16) * 4 * 60 / tempo;
          _part = j;
          if (atSeconds < t) break;
        }
      }
      _section = st[_part].section;
    } else {
      _part = -1;
      _section = d.sections.indexOf(d.sectionFor(energyLevel));
    }
    _sectionStartBeat = beat;
    _lastSwitchBeat = beat;
  }

  /// Holds section [index] until [release] (operator override).
  void hold(int index, {int beat = 0}) {
    if (index < 0 || index >= design.sections.length) return;
    _held = index;
    _sectionStartBeat = beat;
  }

  void release() => _held = null;

  /// Moves to the next section now (the operator's Next button): the next
  /// part of the song's form, or the next section.
  void next({int beat = 0}) {
    _held = null;
    _switch(_choose(0, null), beat, beat);
  }

  /// Call on every beat. Listens for the song moving to a new part (a
  /// clear change in loudness and bass, which lands on a bar line) and
  /// switches right then, early in the new part's first bar: to the next
  /// part of the song's form when the design has one, else to the section
  /// that suits the new energy. If no change is heard, it moves on when
  /// the part has run its length. Returns true if it changed.
  bool onBeat(BeatEvent beat, MusicState music) {
    if (music.silent) return false;
    return _step(
      beat.index,
      beat.index - music.downbeatOffset,
      (music.level.clamp(0.0, 1.0) + music.low.clamp(0.0, 1.0)) / 2,
    );
  }

  /// Call on every beat of the free-running clock when there is no audio
  /// (or it has gone quiet): follows the song's form by its bar lengths,
  /// or steps through the sections one phrase each. Returns true if it
  /// changed.
  bool onFreeBeat(int index) => _step(index, index, null);

  bool _step(int raw, int i, double? feel) {
    if (_held != null) return false;
    final bar = i >= 0 ? i ~/ 4 : -((-i + 3) ~/ 4);
    final inBar = i - bar * 4;
    if (feel != null) {
      if (bar != _bar) {
        if (_barBeats > 0) _pushBar(_barSum / _barBeats);
        _bar = bar;
        _barSum = 0;
        _barBeats = 0;
      }
      _barSum += feel;
      _barBeats++;
    }
    if (design.sections.length < 2) return false;
    // Audio and the free clock count beats separately: re-base when the
    // count goes backwards, so a switch is never blocked for good.
    if (raw < _lastSwitchBeat) _lastSwitchBeat = raw;
    final sinceLast = raw - _lastSwitchBeat;
    final downbeat = raw - inBar;

    // 1. Heard: on the second beat of a bar, compare this bar so far with
    // the four bars before it. Parts change on 4-bar lines; a very big
    // change (a drop) counts on any bar.
    if (feel != null && inBar == 1 && _barFeel.length >= 4 && sinceLast >= 8) {
      final before = _barFeel.sublist(_barFeel.length - 4);
      final ref = before.reduce((a, b) => a + b) / 4;
      final now = _barSum / _barBeats;
      final change = now - ref;
      final onLine = bar % 4 == 0;
      if (change.abs() >= changeThreshold * (onLine ? 1 : 2)) {
        // The old part's bars shouldn't pull the new part's average.
        _barFeel.clear();
        return _switch(
            _choose(change > 0 ? 1 : -1, _levelOf(now)), downbeat, raw);
      }
    }

    // 2. Timed: the part has run its length (plus 4 bars' grace when
    // listening, as the audio should have said so), on a 4-bar line.
    if (inBar == 0 && bar % 4 == 0) {
      final p = part;
      final beats = p != null && p.bars > 0 ? p.bars * 4 : phraseBeats;
      final due = beats + (feel != null && p != null ? 16 : 0);
      if (sinceLast >= due) {
        final level =
            feel == null || _barFeel.isEmpty ? null : _levelOf(_barFeel.last);
        return _switch(_choose(0, level), raw, raw);
      }
    }
    return false;
  }

  void _pushBar(double f) {
    _barFeel.add(f);
    if (_barFeel.length > 16) _barFeel.removeAt(0);
    if (f < _songLow) _songLow = f;
    if (f > _songHigh) _songHigh = f;
  }

  /// [feel] as a 1–5 level within this song's own range so far, or null
  /// until the song has shown some range.
  int? _levelOf(double feel) {
    final range = _songHigh - _songLow;
    if (!range.isFinite || range < changeThreshold) return null;
    return (1 + 4 * ((feel - _songLow) / range).clamp(0.0, 1.0)).round();
  }

  bool _switch(int target, int startBeat, int raw) {
    final changed = target != _section;
    _section = target;
    _sectionStartBeat = startBeat;
    _lastSwitchBeat = raw;
    return changed;
  }

  /// The section to move to. [dir] is how the music moved: 1 up, -1 down,
  /// 0 unknown (timed). [level] is the new energy within this song, if
  /// known.
  int _choose(int dir, int? level) {
    final sections = design.sections;
    final st = design.structure;
    final cur = sections[_section].energy;
    if (st.isNotEmpty) {
      // Next part of the song's form. If the music clearly went the other
      // way (Claude's lengths or order are off), look a few parts ahead for
      // one that matches.
      var next = (_part + 1) % st.length;
      if (dir != 0 &&
          !_movesWith(sections[st[next].section].energy, cur, dir)) {
        for (var k = 1; k <= 3; k++) {
          final j = (_part + 1 + k) % st.length;
          if (_movesWith(sections[st[j].section].energy, cur, dir)) {
            next = j;
            break;
          }
        }
      }
      _part = next;
      return st[next].section;
    }
    if (dir != 0) {
      // No form: the section in that direction nearest the new level.
      int? best;
      for (var j = 0; j < sections.length; j++) {
        if (!_movesWith(sections[j].energy, cur, dir)) continue;
        final want = level ?? cur + dir;
        if (best == null ||
            (sections[j].energy - want).abs() <
                (sections[best].energy - want).abs()) {
          best = j;
        }
      }
      if (best != null) return best;
    }
    // Timed, or nothing in that direction: the next section in order
    // that suits the energy (within a level).
    for (var k = 1; k < sections.length; k++) {
      final j = (_section + k) % sections.length;
      if (level == null || (sections[j].energy - level).abs() <= 1) return j;
    }
    return _section;
  }

  static bool _movesWith(int energy, int cur, int dir) =>
      dir > 0 ? energy > cur : energy < cur;

  /// Renders every fixture in the rig's groups. [beats] is the continuous
  /// beat position (music.beatPosition, or a free-running clock when there
  /// is no tempo); [seconds] is wall time, used for strobe.
  Map<String, FixtureUpdate> render({
    required double beats,
    required double seconds,
    BuskLive live = const BuskLive(),
    AimResolver? aim,
  }) {
    final out = <String, FixtureUpdate>{};
    final s = section;
    final inAccent = s.accent != Accent.none &&
        beats - _sectionStartBeat < 1 &&
        beats >= _sectionStartBeat;
    // A section's look for a group: its own, else the `all` look.
    GroupLook? lookFor(String groupId) {
      GroupLook? all;
      for (final l in s.looks) {
        if (l.group == groupId) return l;
        if (l.group == 'all') all = l;
      }
      return all;
    }

    for (final g in rig.groups) {
      final look = lookFor(g.id);
      final members = [
        for (final id in g.fixtureIds)
          if (rig.caps[id] != null) rig.caps[id]!,
      ];
      for (var i = 0; i < members.length; i++) {
        final caps = members[i];
        if (out.containsKey(caps.fixture.id)) continue; // In two groups.
        out[caps.fixture.id] = look == null
            ? const FixtureUpdate(
                intensity: 0, clear: {...FixtureAttribute.values})
            : _renderFixture(
                caps,
                look,
                i,
                members.length,
                beats,
                seconds,
                live,
                aim,
                accent: inAccent ? s.accent : Accent.none,
              );
      }
    }
    return out;
  }

  FixtureUpdate _renderFixture(
    FixtureCaps caps,
    GroupLook look,
    int i,
    int n,
    double beats,
    double seconds,
    BuskLive live,
    AimResolver? aim, {
    required Accent accent,
  }) {
    double frac(double x) => x - x.floorToDouble();
    final phase = n <= 1 ? 0.0 : i / n;

    // Intensity.
    final ib = look.intensityBeats;
    final step = (beats / ib).floor();
    final x = frac(beats / ib + look.spread * phase);
    var level = look.level *
        switch (look.pattern) {
          IntensityPattern.steady => 1.0,
          IntensityPattern.pulse => 0.25 + 0.75 * pow(1 - x, 2),
          IntensityPattern.chase =>
            ((step + i) % max(1, n) == 0 || n == 1) ? 1.0 : 0.15,
          IntensityPattern.alternate => (step + i).isEven ? 1.0 : 0.1,
          IntensityPattern.breathe => 0.55 + 0.45 * sin(2 * pi * x),
          IntensityPattern.sparkle =>
            _hash(step, i, caps.fixture.id.hashCode) > 0.55 ? 1.0 : 0.2,
          IntensityPattern.off => 0.0,
        };

    // Strobe: a short flash at no more than the cap, on the dimmer.
    final barPos = beats - 16 * (beats / 16).floorToDouble();
    final strobing = !live.noStrobe &&
        (look.strobe == StrobeMode.on ||
            (look.strobe == StrobeMode.accents && barPos >= 14) ||
            accent == Accent.strobe);
    if (strobing) {
      final cap = live.strobeCapHz.clamp(0.5, 25.0);
      final hz =
          accent == Accent.strobe ? cap : 1 + look.strobeRate * (cap - 1);
      level = frac(seconds * hz) < 0.3 ? 1.0 : 0.0;
    } else if (accent == Accent.flash) {
      level = 1;
    }
    level = (level * live.master).clamp(0.0, 1.0);

    // Colour.
    final pal = [
      for (final c in look.colours)
        if (c < design.palette.length) design.palette[c],
    ];
    if (pal.isEmpty) pal.add(design.palette.first);
    // Wheels can't crossfade and need travel time: snap, at most every 2
    // beats.
    final wheelOnly = caps.colourWheel && !caps.rgb;
    final cb = wheelOnly ? max(2.0, look.colourBeats) : look.colourBeats;
    final cstep = (beats / cb).floor();
    final mode = wheelOnly && look.colourMode == ColourMode.fade
        ? ColourMode.beatStep
        : look.colourMode;
    final Rgb colour = switch (mode) {
      ColourMode.static => pal[i % pal.length],
      ColourMode.chase => pal[(cstep + i) % pal.length],
      ColourMode.alternate => pal[(cstep + i) % min(2, pal.length)],
      ColourMode.beatStep => pal[cstep % pal.length],
      ColourMode.fade => () {
          final p = beats / cb + look.spread * phase;
          final k = p.floor();
          final t = frac(p);
          return _lerp(pal[k % pal.length], pal[(k + 1) % pal.length], t);
        }(),
    };

    // Position.
    double? pan, tilt;
    if (caps.panTilt) {
      final home = aim?.call(caps.fixture.id, look.target);
      pan = home?.pan ?? 0.5;
      tilt = home?.tilt ?? 0.5;
      if (!live.noMovement && look.shape != MoveShape.still) {
        final deg = (5 + 40 * look.size) * live.movementScale.clamp(0.0, 2.0);
        final a = deg / caps.panDegrees, b = deg / caps.tiltDegrees;
        final th = 2 * pi * (beats / look.moveBeats + look.moveSpread * phase);
        final side = n <= 1 ? 1.0 : (i - (n - 1) / 2) / ((n - 1) / 2);
        switch (look.shape) {
          case MoveShape.circle:
            pan += a * cos(th);
            tilt += b * sin(th);
          case MoveShape.figure8:
            pan += a * sin(th);
            tilt += b / 2 * sin(2 * th);
          case MoveShape.panSweep:
            pan += a * sin(th);
          case MoveShape.tiltSweep:
            tilt += b * sin(th);
          case MoveShape.fan:
            pan += a * (n <= 1 ? 1 : side) * sin(th);
          case MoveShape.ballyhoo:
            pan += a * sin(th);
            tilt += 0.6 * b * sin(1.5 * th + 1);
          case MoveShape.still:
            break;
        }
      }
      pan = pan.clamp(0.0, 1.0);
      tilt = tilt.clamp(0.0, 1.0);
    }

    // Beam.
    final channels = <String, int>{};
    final seed = sectionIndex * 7 + caps.fixture.id.hashCode.abs() % 5;
    if (caps.goboChannel != null) {
      final v = switch (look.gobo) {
        GoboChoice.open => caps.goboOpen,
        GoboChoice.pattern => caps.goboPatterns.isEmpty
            ? caps.goboOpen
            : caps.goboPatterns[seed % caps.goboPatterns.length],
        GoboChoice.shake => caps.goboShakes.isNotEmpty
            ? caps.goboShakes[seed % caps.goboShakes.length]
            : caps.goboPatterns.isEmpty
                ? caps.goboOpen
                : caps.goboPatterns[seed % caps.goboPatterns.length],
      };
      if (v != null) channels[caps.goboChannel!] = v;
    }
    if (caps.prismChannel != null && look.prism) {
      channels[caps.prismChannel!] = caps.prismOn!;
    }
    if (caps.zoomChannel != null) {
      final (narrow, wide) = caps.zoomRange!;
      final t = switch (look.zoom) {
        ZoomChoice.tight => 0.05,
        ZoomChoice.medium => 0.45,
        ZoomChoice.wide => 0.9,
      };
      channels[caps.zoomChannel!] = (narrow + (wide - narrow) * t).round();
    }
    if (caps.frostChannel != null && look.frost) {
      channels[caps.frostChannel!] = caps.frostOn!;
    }

    return FixtureUpdate(
      clear: {...FixtureAttribute.values},
      intensity: level,
      color: colour,
      pan: pan,
      tilt: tilt,
      channels: channels,
    );
  }

  static double _hash(int a, int b, int c) {
    var h = a * 73856093 ^ b * 19349663 ^ c * 83492791;
    h = (h ^ (h >> 13)) * 1274126177;
    return ((h ^ (h >> 16)) & 0xffff) / 0xffff;
  }

  static Rgb _lerp(Rgb a, Rgb b, double t) => Rgb(
        a.r + (b.r - a.r) * t,
        a.g + (b.g - a.g) * t,
        a.b + (b.b - a.b) * t,
      );
}
