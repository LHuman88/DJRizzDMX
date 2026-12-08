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
  int _lastSwitchBeat = -1 << 30;

  // ---- Timeline (a design that plans the whole song) ----

  /// Index of the cue playing, or -1 without a timeline.
  int _cue = -1;

  /// Where we are in the timeline, in bars from its start.
  double _barPos = 0;

  /// Correction in bars from changes heard in the audio, so the timeline
  /// lines up with the song even when Claude's lengths are a little off.
  double _barOffset = 0;

  /// Seconds per bar for the song clock.
  double _secPerBar = 2;

  /// Seconds into the song where the timeline's bar 0 starts (the first
  /// downbeat, when the song has been learned).
  double _songStart = 0;

  /// True while the app is feeding the song's position ([syncSong]); the
  /// beats then don't move the timeline themselves.
  bool _songClock = false;

  late List<double> _cueStarts = const [];

  /// Song seconds where each cue starts, when the timeline was fitted to
  /// the song's measured form ([fitTimeline]); null to count bars at the
  /// tempo instead.
  List<double>? _cueTimes;

  /// The fitted cue start times (for the UI), or null.
  List<double>? get cueTimes =>
      _cueTimes == null ? null : List.unmodifiable(_cueTimes!);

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
  bool get hasTimeline => design.timeline.isNotEmpty;

  /// The timeline cue playing now, or null without a timeline.
  BuskPart? get part =>
      _cue >= 0 && _cue < design.timeline.length ? design.timeline[_cue] : null;

  /// The cue after this one, or null.
  BuskPart? get nextPart => _cue >= 0 && _cue + 1 < design.timeline.length
      ? design.timeline[_cue + 1]
      : null;

  /// Bars into the timeline (for the UI).
  double get barPosition => _barPos;

  /// Index of the cue playing, or -1 without a timeline (for the UI).
  int get cueIndex => _cue;

  /// The bar each cue starts on (for the UI).
  List<double> get cueStarts => List.unmodifiable(_cueStarts);

  /// Seconds per bar on the song clock (for the UI's countdowns).
  double get secondsPerBar => _secPerBar;

  /// The bar the current cue starts on (for the UI).
  int get partStartBar => _cue >= 0 ? _cueStarts[_cue].round() : 0;

  /// Phrase length in beats used for timed changes when there is no
  /// timeline to follow.
  int get phraseBeats => changeRate >= 0.75
      ? 32
      : changeRate >= 0.4
          ? 64
          : 128;

  /// Smallest change in feel (0–1) on a 4-bar line that counts as the
  /// song moving to a new part; twice this counts on any bar.
  static const changeThreshold = 0.12;

  /// How far (bars) a change heard in the audio may pull the timeline.
  static const snapBars = 4.0;

  /// Loads a new design. With a timeline it starts at [atSeconds] into the
  /// song (the start if unknown); without one, at the section nearest
  /// [energyLevel]. [bpm] is the live tempo if known (else the design's);
  /// [durationSeconds] fits the timeline to the song when there's no tempo.
  /// A learned song gives [songBpm] (measured, so it wins over the
  /// design's) and [songStart], where bar 0 falls in the song.
  void load(
    BuskDesign d, {
    int energyLevel = 3,
    int beat = 0,
    double? atSeconds,
    double bpm = 0,
    double? durationSeconds,
    double songBpm = 0,
    double songStart = 0,
    List<double>? cueTimes,
  }) {
    design = d;
    _held = null;
    _barFeel.clear();
    _bar = -1 << 30;
    _barSum = 0;
    _barBeats = 0;
    _songLow = double.infinity;
    _songHigh = double.negativeInfinity;
    _barOffset = 0;
    _songClock = false;
    _cueTimes = null;
    final tl = d.timeline;
    var at = 0;
    _cueStarts = [
      for (final p in tl) (at += p.bars) - p.bars.toDouble(),
    ];
    if (tl.isNotEmpty) {
      final tempo = songBpm > 0 ? songBpm : (d.bpm > 0 ? d.bpm : bpm);
      _songStart = songStart;
      _cueTimes = cueTimes != null && cueTimes.length == tl.length
          ? List.of(cueTimes)
          : null;
      final total = d.timelineBars;
      _secPerBar = tempo > 0
          ? 240 / tempo
          : (durationSeconds != null && durationSeconds > 0 && total > 0
              ? durationSeconds / total
              : 2);
      _barPos = atSeconds != null && atSeconds > 0 ? _barAt(atSeconds) : 0;
      _cue = -1;
      _updateCue();
    } else {
      _cue = -1;
      _section = d.sections.indexOf(d.sectionFor(energyLevel));
    }
    _lastSwitchBeat = beat;
  }

  /// The song's position now, from Spotify or Windows (null when unknown
  /// or stale: the beats then carry the timeline). Returns true if the cue
  /// changed.
  bool syncSong(double? seconds) {
    if (seconds == null) {
      _songClock = false;
      return false;
    }
    _songClock = true;
    if (!hasTimeline) return false;
    // (The offset is the operator's Next, and with no fitted times, also
    // changes heard in the audio.)
    _barPos = _barAt(seconds) + _barOffset;
    return _updateCue();
  }

  /// The timeline bar at [seconds] into the song.
  double _barAt(double seconds) {
    final times = _cueTimes;
    if (times == null) return (seconds - _songStart) / _secPerBar;
    var k = 0;
    while (k + 1 < times.length && times[k + 1] <= seconds) {
      k++;
    }
    final bars = design.timeline[k].bars;
    final len =
        k + 1 < times.length ? times[k + 1] - times[k] : bars * _secPerBar;
    final into = len > 0 ? (seconds - times[k]) / len * bars : 0.0;
    return _cueStarts[k] + max(0.0, into);
  }

  /// Holds section [index] until [release] (operator override).
  void hold(int index, {int beat = 0}) {
    if (index < 0 || index >= design.sections.length) return;
    _held = index;
  }

  void release() => _held = null;

  /// Moves on now (the operator's Next button): to the next cue of the
  /// timeline, or the next section.
  void next({int beat = 0}) {
    _held = null;
    if (hasTimeline) {
      if (_cue + 1 < _cueStarts.length) {
        _moveTo(_cueStarts[_cue + 1]);
      }
      return;
    }
    _switch(_choose(0, null), beat);
  }

  /// Call on every beat. With a timeline, the beats carry it when there
  /// is no song position, and a clear change in loudness and bass (a new
  /// part starting) pulls the timeline onto the nearest cue start. Without
  /// one, the same changes pick the section that suits the new energy,
  /// and the look moves on each phrase when nothing changes. Returns true
  /// if the look changed.
  bool onBeat(BeatEvent beat, MusicState music) {
    if (music.silent) return false;
    return _step(
      beat.index,
      beat.index - music.downbeatOffset,
      (music.level.clamp(0.0, 1.0) + music.low.clamp(0.0, 1.0)) / 2,
    );
  }

  /// Call on every beat of the free-running clock when there is no audio
  /// (or it has gone quiet). Returns true if the look changed.
  bool onFreeBeat(int index) => _step(index, index, null);

  bool _step(int raw, int i, double? feel) {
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
    // Audio and the free clock count beats separately: re-base when the
    // count goes backwards, so a switch is never blocked for good.
    if (raw < _lastSwitchBeat) _lastSwitchBeat = raw;
    final sinceLast = raw - _lastSwitchBeat;

    // Heard: on the second beat of a bar, compare this bar so far with the
    // four bars before it. Parts change on 4-bar lines; a very big change
    // (a drop) counts on any bar.
    var heard = 0;
    double now = 0;
    if (feel != null && inBar == 1 && _barFeel.length >= 4 && sinceLast >= 8) {
      final before = _barFeel.sublist(_barFeel.length - 4);
      final ref = before.reduce((a, b) => a + b) / 4;
      now = _barSum / _barBeats;
      final change = now - ref;
      if (change.abs() >= changeThreshold * (bar % 4 == 0 ? 1 : 2)) {
        heard = change > 0 ? 1 : -1;
        // The old part's bars shouldn't pull the new part's average.
        _barFeel.clear();
      }
    }

    if (hasTimeline) {
      if (!_songClock) _barPos += 0.25;
      if (_held != null) return false;
      // A timeline fitted to the song's measured form already changes on
      // its real part starts: don't let a guess from the audio pull it.
      if (heard != 0 && !(_cueTimes != null && _songClock)) {
        // The new part started on this bar's downbeat, a beat ago.
        final at = _barPos - 0.25;
        // The nearest cue start where the energy moves the way we heard.
        // (Any nearby start if none does.)
        int energyOf(int k) =>
            design.sections[design.timeline[k].section].energy;
        int pick(bool matchDirection) {
          var best = -1;
          for (var k = 0; k < _cueStarts.length; k++) {
            final d = (_cueStarts[k] - at).abs();
            if (d > snapBars) continue;
            if (matchDirection) {
              if (k == 0) continue;
              final move = energyOf(k) - energyOf(k - 1);
              if (move == 0 || (move > 0) != (heard > 0)) continue;
            }
            if (best < 0 || d < (_cueStarts[best] - at).abs()) best = k;
          }
          return best;
        }

        var best = pick(true);
        if (best < 0) best = pick(false);
        _lastSwitchBeat = raw;
        if (best >= 0) {
          // Already on it (within a bar): nothing to fix.
          if ((_cueStarts[best] - at).abs() >= 1) {
            return _moveTo(_cueStarts[best] + 0.25);
          }
        }
      }
      return _updateCue();
    }

    if (_held != null || design.sections.length < 2) return false;
    if (heard != 0) {
      return _switch(_choose(heard, _levelOf(now)), raw);
    }
    // Timed: nothing heard for a phrase, on a 4-bar line.
    if (inBar == 0 && bar % 4 == 0 && sinceLast >= phraseBeats) {
      final level =
          feel == null || _barFeel.isEmpty ? null : _levelOf(_barFeel.last);
      return _switch(_choose(0, level), raw);
    }
    return false;
  }

  /// Moves the timeline to [bar], keeping the correction for the song
  /// clock.
  bool _moveTo(double bar) {
    _barOffset += bar - _barPos;
    _barPos = bar;
    return _updateCue();
  }

  bool _updateCue() {
    var k = 0;
    while (k + 1 < _cueStarts.length && _cueStarts[k + 1] <= _barPos) {
      k++;
    }
    // Changes land on the planned bar. A change heard in the audio only
    // nudges the timeline (see [_step]), never holds it back.
    if (k == _cue) return false;
    _cue = k;
    _section = design.timeline[k].section;
    return true;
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

  bool _switch(int target, int raw) {
    final changed = target != _section;
    _section = target;
    _lastSwitchBeat = raw;
    return changed;
  }

  /// Without a timeline: the section to move to. [dir] is how the music
  /// moved (1 up, -1 down, 0 unknown); [level] the new energy within this
  /// song, if known.
  int _choose(int dir, int? level) {
    final sections = design.sections;
    final cur = sections[_section].energy;
    if (dir != 0) {
      int? best;
      for (var j = 0; j < sections.length; j++) {
        final e = sections[j].energy;
        if (dir > 0 ? e <= cur : e >= cur) continue;
        final want = level ?? cur + dir;
        if (best == null ||
            (e - want).abs() < (sections[best].energy - want).abs()) {
          best = j;
        }
      }
      if (best != null) return best;
    }
    for (var k = 1; k < sections.length; k++) {
      final j = (_section + k) % sections.length;
      if (level == null || (sections[j].energy - level).abs() <= 1) return j;
    }
    return _section;
  }

  int _renderedMarker = 1 << 30;
  double _accentFrom = double.negativeInfinity;
  double _cueLevel = 1;
  int _colourShift = 0;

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
    final cue = _held == null ? part : null;
    // A cue (or section) starts with its accent: one beat from when it
    // first rendered.
    final marker = cue != null ? _cue : -1 - sectionIndex;
    if (marker != _renderedMarker) {
      _renderedMarker = marker;
      _accentFrom = beats;
    }
    final accentKind =
        cue != null && cue.accent != Accent.none ? cue.accent : s.accent;
    final inAccent = accentKind != Accent.none &&
        beats - _accentFrom < 1 &&
        beats >= _accentFrom;
    _cueLevel =
        cue == null ? 1 : cue.levelAt((_barPos - _cueStarts[_cue]) / cue.bars);
    _colourShift = cue?.colourShift ?? 0;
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
                accent: inAccent ? accentKind : Accent.none,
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
    level = (level * live.master * (strobing ? 1 : _cueLevel)).clamp(0.0, 1.0);

    // Colour.
    final pal = [
      for (final c in look.colours)
        if (c < design.palette.length)
          design.palette[(c + _colourShift) % design.palette.length],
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
