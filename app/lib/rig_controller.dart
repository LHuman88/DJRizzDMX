import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'units.dart';

/// Factory pan/tilt travel in degrees for the target fixtures (Focus Hybrid
/// and Hydro Spot 1 can be switched to 630° pan in their menus).
const defaultTravel = {
  Fixtures.focusHybrid: (pan: 540.0, tilt: 270.0),
  Fixtures.hydroSpot1: (pan: 540.0, tilt: 270.0),
  Fixtures.hydroBeamX12: (pan: 540.0, tilt: 270.0),
};

/// A new event's room: 30 × 40 ft, 12 ft high, back wall 3 ft behind the DJ.
Venue defaultVenue() => Venue.room(
  width: fromFeet(30),
  depth: fromFeet(40),
  height: fromFeet(12),
  behindDj: fromFeet(3),
);

/// What the manual control pages have set on one fixture. Mirrors the
/// engine's programmer state so sliders don't wait for a snapshot.
/// Which axis a limit sweep moves.
enum SweepAxis { pan, tilt }

/// A limit sweep in progress: fixture [id] moving back and forth on [axis].
typedef LimitSweep = ({String id, SweepAxis axis});

/// The back-and-forth motion of a limit sweep, as a pure function of time
/// so it can be tested without timers.
///
/// The head travels from [min] to [max] and back at [degPerSecond] (each
/// pass takes at least [minPass]), and waits [dwell] at each end so a real
/// head has time to arrive and the user can see exactly where it stops.
/// [min] and [max] are 0–1 pan or tilt values; [travelDeg] is the axis's
/// full travel in degrees.
abstract final class SweepMotion {
  static const degPerSecond = 120.0;
  static const minPass = Duration(milliseconds: 800);
  static const dwell = Duration(milliseconds: 400);

  /// Seconds for one pass from one end to the other.
  static double passSeconds(double min, double max, double travelDeg) {
    final deg = (max - min).abs() * travelDeg;
    final floor = minPass.inMicroseconds / 1e6;
    final t = deg / degPerSecond;
    return t < floor ? floor : t;
  }

  /// The value at [t] seconds after the sweep started, which began at [min].
  static double at(double t, double min, double max, double travelDeg) {
    final pass = passSeconds(min, max, travelDeg);
    final hold = dwell.inMicroseconds / 1e6;
    final cycle = 2 * (pass + hold);
    final u = t % cycle;
    if (u < hold) return min;
    if (u < hold + pass) return min + (max - min) * (u - hold) / pass;
    if (u < 2 * hold + pass) return max;
    return max - (max - min) * (u - 2 * hold - pass) / pass;
  }
}

class ManualState {
  double? intensity;
  double? pan;
  double? tilt;
  Rgb? color;
  final Map<String, int> raw = {};
  final Map<String, int> fine = {};

  bool get isEmpty =>
      intensity == null &&
      pan == null &&
      tilt == null &&
      color == null &&
      raw.isEmpty;
}

/// A group effect the app has started.
class RunningGroupEffect {
  RunningGroupEffect({
    required this.runId,
    required this.groupId,
    required this.name,
    required this.spec,
    this.level = 1,
  });

  final String runId;
  final String groupId;
  final String name;
  final EffectSpec spec;
  double level;
}

/// The app's view of the rig: the patch, what each fixture is set to, and
/// the latest engine snapshot. Pages read from it and call its methods; it
/// turns those into engine commands.
class RigController extends ChangeNotifier {
  RigController(
    this.engine, {
    FixtureLibrary? library,
    List<FixturePatchEntry>? patch,
    this.universes = const [1, 2],
    DateTime Function()? clock,
  }) : library = library ?? FixtureLibrary.builtin(),
       _now = clock ?? DateTime.now {
    validator = PatchValidator(this.library, universes: universes);
    _patch = List.of(patch ?? demoRig.fixtures);
    engine.send(SetPatch(_patch));
    _sub = engine.snapshots.listen((s) {
      snapshot = s;
      _expected.clear();
      _trackLive(s);
      _fromSnapshot = true;
      notifyListeners();
      _fromSnapshot = false;
    });
  }

  final EngineConnection engine;
  final FixtureLibrary library;
  final List<int> universes;
  late final PatchValidator validator;
  late List<FixturePatchEntry> _patch;
  final Map<String, ManualState> _manual = {};
  StreamSubscription<EngineSnapshot>? _sub;

  EngineSnapshot? snapshot;
  double master = 1;
  bool blackout = false;

  // The event: everything that is saved in a .djevent file besides the
  // patch. Live programmer values (above) are not saved; scenes are.
  String eventId = ShowEvent.newId();
  String eventName = 'Untitled event';
  String eventNotes = '';
  DateTime eventCreated = DateTime.now().toUtc();
  OutputSettings output = const OutputSettings();
  Venue venue = defaultVenue();
  final Map<String, FixturePlacement> _placements = {};
  List<Scene> _scenes = [];
  List<FixtureGroup> _groups = [];
  List<EffectPreset> _effectPresets = [];
  List<SpecialEffect> _specialEffects = [];
  Map<String, dynamic> _extensions = const {};

  // Live group state: not saved.
  final Map<String, double> _groupMasters = {};
  final Map<String, RunningGroupEffect> _running = {};
  int _runCounter = 0;
  double bpm = 120;
  final List<DateTime> _taps = [];

  /// True when the event has changes that are not in its file.
  bool dirty = false;

  /// Bumped on every change to saved data, so autosave can tell.
  int revision = 0;

  List<Scene> get scenes => List.unmodifiable(_scenes);

  /// Fixture groups, in display order. Each group's fixture order drives
  /// chases, phase spread and fans.
  List<FixtureGroup> get groups => List.unmodifiable(_groups);

  /// Effects saved in this event.
  List<EffectPreset> get effectPresets => List.unmodifiable(_effectPresets);

  /// Special effects made with the AI generator, saved in this event.
  List<SpecialEffect> get specialEffects => List.unmodifiable(_specialEffects);

  /// Saves [fx] (replacing one with the same id), giving it an id if it
  /// has none. Returns the saved effect.
  SpecialEffect saveSpecialEffect(SpecialEffect fx) {
    final saved = fx.id.isEmpty
        ? fx.copyWith(id: 'sfx-${ShowEvent.newId().substring(0, 8)}')
        : fx;
    final i = _specialEffects.indexWhere((e) => e.id == saved.id);
    _specialEffects = [..._specialEffects];
    if (i < 0) {
      _specialEffects.add(saved);
    } else {
      _specialEffects[i] = saved;
    }
    _eventChanged();
    return saved;
  }

  void renameSpecialEffect(String id, String name) {
    _specialEffects = [
      for (final e in _specialEffects) e.id == id ? e.copyWith(name: name) : e,
    ];
    _eventChanged();
  }

  void deleteSpecialEffect(String id) {
    _specialEffects = [
      for (final e in _specialEffects)
        if (e.id != id) e,
    ];
    _eventChanged();
  }

  FixtureGroup? group(String id) =>
      _groups.where((g) => g.id == id).firstOrNull;

  FixturePlacement? placement(String id) => _placements[id];

  void _eventChanged() {
    dirty = true;
    revision++;
    notifyListeners();
  }

  /// Everything a saved AI Busk design depends on besides the song and the
  /// biases: the patch (modes, addresses, invert, pan/tilt limits), where
  /// each fixture sits, the venue and the groups. AI Busk keys designs on
  /// it, so any change here makes saved designs out of date and the song is
  /// designed again the next time it is queued.
  String get designSetup {
    if (_setupRevision != revision) {
      _setupRevision = revision;
      _setupCache = jsonEncode({
        'fixtures': [
          for (final e in _patch)
            EventFixture(e, placement: _placements[e.id]).toJson(),
        ],
        'venue': venue.toJson(),
        'groups': [for (final g in _groups) g.toJson()],
      });
    }
    return _setupCache;
  }

  int _setupRevision = -1;
  String _setupCache = '';

  /// The live patch (what the engine is using).
  List<FixturePatchEntry> get patch => List.unmodifiable(_patch);

  FixturePatchEntry? entry(String id) {
    for (final e in _patch) {
      if (e.id == id) return e;
    }
    return null;
  }

  FixtureProfile profileOf(FixturePatchEntry e) => library[e.profileKey];
  FixtureMode modeOf(FixturePatchEntry e) => validator.modeOf(e)!;

  FixtureControlLayout layoutOf(FixturePatchEntry e) =>
      FixtureControlLayout.of(profileOf(e), modeOf(e));

  /// Full pan and tilt travel of [e] in degrees: from its venue placement
  /// if it has one, otherwise the factory figures.
  ({double pan, double tilt}) travelDeg(FixturePatchEntry e) {
    final p = _placements[e.id];
    if (p != null) return (pan: p.panRangeDeg, tilt: p.tiltRangeDeg);
    return defaultTravel[e.profileKey] ?? (pan: 540.0, tilt: 270.0);
  }

  ManualState manual(String id) => _manual.putIfAbsent(id, ManualState.new);

  /// [manual] for a change: also notes the time, so the live feedback
  /// doesn't take the engine catching up for another source.
  ManualState _edit(String id) {
    _touched[id] = _now();
    return manual(id);
  }

  void _touchAll() {
    final now = _now();
    for (final e in _patch) {
      _touched[e.id] = now;
    }
  }

  // ---- Live output feedback ----

  final DateTime Function() _now;
  bool _fromSnapshot = false;

  /// When each fixture's manual settings last changed.
  final Map<String, DateTime> _touched = {};

  /// When the output last differed from the manual settings, per fixture
  /// and channel offset.
  final Map<String, Map<int, DateTime>> _differs = {};

  /// What each fixture would put out from its manual settings alone,
  /// rendered on demand and dropped on every change.
  final Map<String, Uint8List> _expected = {};

  /// Sources outside the control pages that send looks straight to the
  /// engine (AI Busk), by name, with the fixtures they drive (null: all).
  final Map<String, Set<String>?> _liveDrivers = {};

  /// How long after a manual change the engine gets to catch up before a
  /// difference counts as another source.
  static const catchUp = Duration(milliseconds: 400);

  /// How long a channel stays marked as driven after the output last
  /// differed, so strobes and waves crossing the set value don't flicker.
  static const hold = Duration(milliseconds: 1200);

  @override
  void notifyListeners() {
    if (!_fromSnapshot) _expected.clear();
    super.notifyListeners();
  }

  /// [e] as the renderer sees it.
  PatchedFixture resolved(FixturePatchEntry e) => PatchedFixture(
    id: e.id,
    label: e.label,
    profile: profileOf(e),
    mode: modeOf(e),
    universe: e.universe,
    address: e.address,
    invertPan: e.invertPan,
    invertTilt: e.invertTilt,
    limits: e.limits,
  );

  /// The bytes [e] would send from its manual settings alone (grand master
  /// and blackout included), one per channel of its mode.
  Uint8List expectedFrame(FixturePatchEntry e) {
    return _expected.putIfAbsent(e.id, () {
      final f = resolved(e);
      final frame = Uint8List(512);
      final m = _manual[e.id];
      Renderer.renderFixture(
        f,
        FixtureState(
          intensity: m?.intensity,
          color: m?.color,
          pan: m?.pan,
          tilt: m?.tilt,
          channels: m == null ? null : Map.of(m.raw),
          fine: m == null ? null : Map.of(m.fine),
        ),
        blackout ? 0 : master,
        frame,
      );
      return Uint8List.sublistView(
        frame,
        e.address - 1,
        e.address - 1 + f.mode.channelCount,
      );
    });
  }

  /// The DMX value [e]'s manual settings put at [offset].
  int? expectedValue(FixturePatchEntry e, int offset) {
    final f = expectedFrame(e);
    return offset >= 0 && offset < f.length ? f[offset] : null;
  }

  /// Offsets of [channel]'s coarse and fine bytes in [e]'s mode.
  ({int coarse, int? fine})? channelOffsets(
    FixturePatchEntry e,
    String channel,
  ) {
    int? coarse, fine;
    for (final (i, slot) in modeOf(e).slots.indexed) {
      if (slot?.channel.key != channel) continue;
      if (slot!.byte == 0) coarse = i;
      if (slot.byte == 1) fine = i;
    }
    return coarse == null ? null : (coarse: coarse, fine: fine);
  }

  /// [channel]'s value going out now, 0–1, fine byte included.
  double? liveFraction(FixturePatchEntry e, String channel) {
    final o = channelOffsets(e, channel);
    if (o == null) return null;
    final c = liveValue(e, o.coarse);
    if (c == null) return null;
    final fine = o.fine;
    if (fine == null) return c / 255;
    return ((c << 8) | (liveValue(e, fine) ?? 0)) / 65535;
  }

  /// [e]'s live pan and tilt in programmer units (0–1, before invert), or
  /// null without a snapshot or pan/tilt channels.
  ({double pan, double tilt})? livePanTilt(FixturePatchEntry e) {
    String? key(ChannelRole r) =>
        profileOf(e).channels.values.where((c) => c.role == r).firstOrNull?.key;
    final pk = key(ChannelRole.pan), tk = key(ChannelRole.tilt);
    final p = pk == null ? null : liveFraction(e, pk);
    final t = tk == null ? null : liveFraction(e, tk);
    if (p == null || t == null) return null;
    return (pan: e.invertPan ? 1 - p : p, tilt: e.invertTilt ? 1 - t : t);
  }

  /// True when something other than the control pages has recently been
  /// changing the output at any of [offsets] from [e]'s start address.
  bool isDriven(FixturePatchEntry e, Iterable<int> offsets) {
    final d = _differs[e.id];
    if (d == null) return false;
    final now = _now();
    for (final o in offsets) {
      final t = d[o];
      if (t != null && now.difference(t) < hold) return true;
    }
    return false;
  }

  /// Names what is driving fixture [id]: effects, group masters, busk
  /// flash and strobe that change one of [changes] (all when null), and
  /// any live driver such as AI Busk.
  List<String> driversOf(String id, {Set<EffectAttribute>? changes}) {
    final names = <String>[];
    for (final l in snapshot?.layers[id] ?? const <FixtureLayer>[]) {
      if (changes != null && !changes.contains(l.changes)) continue;
      names.add(_layerName(l));
    }
    _liveDrivers.forEach((name, ids) {
      if (ids == null || ids.contains(id)) names.add(name);
    });
    return names.toSet().toList();
  }

  String _layerName(FixtureLayer l) {
    final id = l.id ?? '';
    switch (l.kind) {
      case LayerKind.effect:
        if (_running[id] case final r?) {
          final g = group(r.groupId);
          return g == null ? r.name : '${r.name} · ${g.name}';
        }
        return id.startsWith('busk:') ? 'Busk effect' : 'Effect';
      case LayerKind.groupMaster:
        if (id.startsWith('busk:')) return 'Busk master';
        final g = group(id);
        return g == null ? 'Group master' : '${g.name} master';
      case LayerKind.flash:
        return 'Busk flash';
      case LayerKind.strobe:
        return 'Busk strobe';
    }
  }

  /// Marks a source outside the control pages, such as AI Busk, as driving
  /// [fixtureIds] (every fixture when null). Its name shows on the controls
  /// whose output it changes. Clear it with [clearLiveDriver].
  void setLiveDriver(String name, [Iterable<String>? fixtureIds]) {
    _liveDrivers[name] = fixtureIds?.toSet();
    notifyListeners();
  }

  void clearLiveDriver(String name) {
    if (_liveDrivers.remove(name) != null) notifyListeners();
  }

  /// Names of the live drivers running now.
  Iterable<String> get liveDrivers => _liveDrivers.keys;

  /// Compares the snapshot with what the manual settings would send and
  /// notes every channel where they differ.
  void _trackLive(EngineSnapshot s) {
    final now = _now();
    for (final e in _patch) {
      final touched = _touched[e.id];
      if (touched != null && now.difference(touched) < catchUp) continue;
      final frame = s.frames[e.universe];
      if (frame == null) continue;
      final want = expectedFrame(e);
      for (var i = 0; i < want.length; i++) {
        final at = e.address - 1 + i;
        if (at >= frame.length) break;
        if (frame[at] != want[i]) {
          (_differs[e.id] ??= {})[i] = now;
        }
      }
    }
  }

  /// The DMX value going out right now at [offset] from [e]'s start
  /// address, from the latest snapshot.
  int? liveValue(FixturePatchEntry e, int offset) {
    final frame = snapshot?.frames[e.universe];
    final i = e.address - 1 + offset;
    if (frame == null || i < 0 || i >= frame.length) return null;
    return frame[i];
  }

  /// Sets fixture [id]'s pan/tilt limits (the rest of the patch stays).
  void setLimits(String id, PanTiltLimits limits) {
    applyPatch([
      for (final e in _patch) e.id == id ? e.copyWith(limits: limits) : e,
    ]);
    if (limits.isNone && _sweep?.id == id) stopSweep();
  }

  /// Moving fixtures other than [id] that have limits to copy.
  List<({String id, String label, PanTiltLimits limits})> limitSources(
    String id,
  ) => [
    for (final e in _patch)
      if (e.id != id && !e.limits.isNone)
        (id: e.id, label: e.label, limits: e.limits),
  ];

  /// Replaces the patch if it is valid. Returns the problems otherwise and
  /// leaves the live patch alone. Manual settings carry over by fixture id,
  /// so changing a mode or address keeps the look.
  List<PatchIssue> applyPatch(List<FixturePatchEntry> entries) {
    final issues = validator.validate(entries);
    if (issues.isNotEmpty) return issues;
    final changed =
        entries.length != _patch.length ||
        [
          for (var i = 0; i < entries.length; i++)
            entries[i].toJson().toString() != _patch[i].toJson().toString(),
        ].any((c) => c);
    _patch = List.of(entries);
    _touchAll();
    _differs.removeWhere((id, _) => entry(id) == null);
    _manual.removeWhere((id, _) => entry(id) == null);
    _placements.removeWhere((id, _) => entry(id) == null);
    final ids = [for (final e in _patch) e.id];
    _groups = [for (final g in _groups) g.prunedTo(ids)];
    engine.send(SetPatch(_patch));
    _sendAutoFocus();
    // The engine drops state for removed fixtures but keeps the rest; resend
    // so a fixture that changed mode picks up channels it didn't have.
    for (final e in _patch) {
      final m = _manual[e.id];
      if (m != null && !m.isEmpty) _resend(e.id, m);
    }
    if (changed) {
      _eventChanged();
    } else {
      notifyListeners();
    }
    return const [];
  }

  void _resend(String id, ManualState m) {
    engine.send(
      SetFixtureState(
        id,
        FixtureUpdate(
          intensity: m.intensity,
          pan: m.pan,
          tilt: m.tilt,
          color: m.color,
          channels: Map.of(m.raw),
          fine: Map.of(m.fine),
        ),
      ),
    );
  }

  void setIntensity(String id, double v) {
    _edit(id).intensity = v;
    engine.send(SetFixtureState(id, FixtureUpdate(intensity: v)));
    notifyListeners();
  }

  // ---- Limit sweep ----

  /// How often a sweep sends a new position (the engine sends 40 frames a
  /// second regardless).
  static const sweepTick = Duration(milliseconds: 25);

  /// The intensity a sweep opens a dark fixture to, so the beam is visible.
  static const sweepIntensity = 0.5;

  LimitSweep? _sweep;
  Timer? _sweepTimer;
  final Stopwatch _sweepClock = Stopwatch();

  /// Time since the sweep started. Tests swap in a fake clock.
  @visibleForTesting
  Duration Function()? sweepElapsed;

  /// The limit sweep running now, if any. One at a time.
  LimitSweep? get sweep => _sweep;

  /// Moves fixture [id] back and forth on [axis] between its current
  /// limits, so the user can see on the real light how a trim changes the
  /// travel. It follows the limits live as they are trimmed. The other
  /// axis holds where it is, and a dark fixture is opened to 50% so the
  /// beam shows. The fixture's own settings are not changed: [stopSweep]
  /// puts it back exactly as it was.
  void startSweep(String id, SweepAxis axis) {
    if (entry(id) == null) return;
    stopSweep(notify: false);
    _sweep = (id: id, axis: axis);
    _sweepClock
      ..reset()
      ..start();
    _sweepTimer = Timer.periodic(sweepTick, (_) => _sweepStep());
    _sweepStep();
    notifyListeners();
  }

  /// Stops the sweep and returns the fixture to its own settings.
  void stopSweep({bool notify = true}) {
    final s = _sweep;
    if (s == null) return;
    _sweepTimer?.cancel();
    _sweepTimer = null;
    _sweepClock.stop();
    _sweep = null;
    if (entry(s.id) != null) {
      final m = manual(s.id);
      engine.send(
        SetFixtureState(
          s.id,
          FixtureUpdate(
            clear: const {
              FixtureAttribute.intensity,
              FixtureAttribute.pan,
              FixtureAttribute.tilt,
            },
            intensity: m.intensity,
            pan: m.pan,
            tilt: m.tilt,
          ),
        ),
      );
    }
    if (notify) notifyListeners();
  }

  void _sweepStep() {
    final s = _sweep;
    if (s == null) return;
    final e = entry(s.id);
    if (e == null || e.limits.isNone) {
      stopSweep();
      return;
    }
    final m = manual(s.id);
    final travel = travelDeg(e);
    final t =
        (sweepElapsed?.call() ?? _sweepClock.elapsed).inMicroseconds / 1e6;
    final limits = e.limits;
    // Hold the other axis where it is (or at the middle of the travel).
    var (pan, tilt) = (m.pan ?? 0.5, m.tilt ?? 0.5);
    if (s.axis == SweepAxis.pan) {
      final r = limits.panRange;
      pan = SweepMotion.at(t, r.min, r.max, travel.pan);
    } else {
      final r = limits.tiltRangeAt(limits.clamp(pan, tilt).pan);
      tilt = SweepMotion.at(t, r.min, r.max, travel.tilt);
    }
    (pan: pan, tilt: tilt) = limits.clamp(pan, tilt);
    final level = m.intensity ?? 0;
    engine.send(
      SetFixtureState(
        s.id,
        FixtureUpdate(
          pan: pan,
          tilt: tilt,
          intensity: level > 0 ? null : sweepIntensity,
        ),
      ),
    );
  }

  /// Moves fixture [id]'s head, held inside its pan/tilt limits. The
  /// engine clamps as well; clamping here keeps the controls honest about
  /// where the head really is.
  void setPanTilt(String id, double pan, double tilt) {
    final limits = entry(id)?.limits ?? PanTiltLimits.none;
    (pan: pan, tilt: tilt) = limits.clamp(pan, tilt);
    _edit(id)
      ..pan = pan
      ..tilt = tilt;
    engine.send(SetFixtureState(id, FixtureUpdate(pan: pan, tilt: tilt)));
    notifyListeners();
  }

  /// Sets an RGB colour and hands the [emitters] back to it (clearing any
  /// per-emitter values).
  void setColor(String id, Rgb color, {Iterable<String> emitters = const []}) {
    final m = _edit(id)..color = color;
    for (final k in emitters) {
      m.raw.remove(k);
      m.fine.remove(k);
    }
    engine.send(
      SetFixtureState(
        id,
        FixtureUpdate(color: color, clearChannels: emitters.toSet()),
      ),
    );
    notifyListeners();
  }

  /// Sets a channel's raw DMX value (and fine byte for 16-bit channels).
  void setRaw(String id, String channel, int value, {int? fine}) {
    final m = _edit(id);
    m.raw[channel] = value;
    if (fine != null) {
      m.fine[channel] = fine;
    } else {
      m.fine.remove(channel);
    }
    engine.send(
      SetFixtureState(
        id,
        FixtureUpdate(
          channels: {channel: value},
          fine: fine == null ? const {} : {channel: fine},
        ),
      ),
    );
    notifyListeners();
  }

  /// Returns [channels] to their defaults.
  void releaseChannels(String id, Iterable<String> channels) {
    final m = _edit(id);
    for (final c in channels) {
      m.raw.remove(c);
      m.fine.remove(c);
    }
    engine.send(
      SetFixtureState(id, FixtureUpdate(clearChannels: channels.toSet())),
    );
    notifyListeners();
  }

  void releaseAttributes(String id, Set<FixtureAttribute> attributes) {
    final m = _edit(id);
    for (final a in attributes) {
      switch (a) {
        case FixtureAttribute.intensity:
          m.intensity = null;
        case FixtureAttribute.color:
          m.color = null;
        case FixtureAttribute.pan:
          m.pan = null;
        case FixtureAttribute.tilt:
          m.tilt = null;
        case FixtureAttribute.channels:
          m.raw.clear();
          m.fine.clear();
      }
    }
    engine.send(SetFixtureState(id, FixtureUpdate(clear: attributes)));
    notifyListeners();
  }

  /// Everything on [id] back to defaults: dark, centred, wheels open.
  void resetFixture(String id) =>
      releaseAttributes(id, FixtureAttribute.values.toSet());

  // ---- Live layers (AI Busk) ----

  /// Sends a look straight to the engine without touching what the manual
  /// control pages have set. AI Busk calls this about 40 times a second
  /// while it runs; [restoreManual] puts the manual looks back.
  ///
  /// When the engine gets a proper playback/effect layer, this becomes a
  /// layer above the programmer instead.
  void sendLive(Map<String, FixtureUpdate> updates) {
    updates.forEach((id, u) {
      if (entry(id) != null) engine.send(SetFixtureState(id, u));
    });
  }

  /// Puts every fixture (or only [ids]) back to what the manual control
  /// pages set.
  void restoreManual([Iterable<String>? ids]) {
    final only = ids?.toSet();
    for (final e in _patch) {
      if (only != null && !only.contains(e.id)) continue;
      engine.send(
        SetFixtureState(
          e.id,
          FixtureUpdate(clear: FixtureAttribute.values.toSet()),
        ),
      );
      final m = _manual[e.id];
      if (m != null && !m.isEmpty) _resend(e.id, m);
    }
  }

  /// The live patch as the engine sees it (profiles and modes resolved).
  Patch resolvedPatch() => Patch([
    for (final e in _patch)
      PatchedFixture(
        id: e.id,
        label: e.label,
        profile: profileOf(e),
        mode: modeOf(e),
        universe: e.universe,
        address: e.address,
        invertPan: e.invertPan,
        invertTilt: e.invertTilt,
      ),
  ]);

  void setMaster(double v) {
    master = v;
    _touchAll();
    engine.send(SetGrandMaster(v));
    notifyListeners();
  }

  void setBlackout(bool on) {
    blackout = on;
    _touchAll();
    engine.send(SetBlackout(on));
    notifyListeners();
  }

  // ---- Output ----

  void setOutput(OutputSettings settings) {
    output = settings;
    engine.setOutputs(settings.configs);
    _eventChanged();
  }

  // ---- Event details, venue and placements ----

  void setEventDetails({String? name, String? notes}) {
    if (name != null) eventName = name;
    if (notes != null) eventNotes = notes;
    _eventChanged();
  }

  void setVenue(Venue v) {
    venue = v;
    _sendAutoFocus();
    _eventChanged();
  }

  /// Sets (or with null, clears) where fixture [id] sits in the venue.
  void setPlacement(String id, FixturePlacement? p) {
    if (p == null) {
      _placements.remove(id);
    } else {
      _placements[id] = p;
    }
    _sendAutoFocus();
    _eventChanged();
  }

  /// Points fixture [id] at [target] in the venue. Returns false if the
  /// fixture has no placement or can't reach the point.
  ///
  /// Uses the natural aim (head turned to face the target, beam leaning
  /// forward), so the same target always gives the same pan and tilt no
  /// matter where the head was before.
  bool aimAt(String id, Vec3 target) {
    final p = _placements[id];
    if (p == null) return false;
    final aim = p.aimAt(
      target,
      limits: entry(id)?.limits ?? PanTiltLimits.none,
    );
    if (aim == null) return false;
    setPanTilt(id, aim.pan, aim.tilt);
    return true;
  }

  /// Where fixture [id]'s head is right now in programmer units (0–1,
  /// before invert): what the Control page shows, or the channel default
  /// if pan/tilt hasn't been touched.
  PanTilt headPosition(String id) {
    final m = manual(id);
    final e = entry(id);
    double dflt(ChannelRole role) {
      if (e == null) return 0.5;
      for (final s in modeOf(e).slots) {
        if (s != null && s.byte == 0 && s.channel.role == role) {
          return s.channel.defaultValue / 255;
        }
      }
      return 0.5;
    }

    return (
      pan: m.pan ?? dflt(ChannelRole.pan),
      tilt: m.tilt ?? dflt(ChannelRole.tilt),
    );
  }

  /// The room and every fixture's placement as plain JSON, for AI Busk and
  /// any other designer that plans from the venue (see [VenueBrief]).
  Map<String, dynamic> venueBrief() => VenueBrief.describe(venue, [
    for (final e in _patch)
      VenueBriefFixture(
        id: e.id,
        label: e.label,
        model: profileOf(e).displayName,
        canMove: modeOf(e).slots
            .any((s) => s != null && s.channel.role == ChannelRole.pan),
        placement: _placements[e.id],
        limits: e.limits,
      ),
  ]);

  /// Calibration step 1: the beam points straight out of the base
  /// (straight up on an upright fixture, straight down when hung). Stores
  /// the head's tilt as tilt zero.
  void calibrateBaseAxis(String id) {
    final p = _placements[id];
    if (p == null) return;
    setPlacement(id, p.copyWith(tiltZero: headPosition(id).tilt));
  }

  /// Calibration step 2: the beam points level, out of the fixture's front
  /// (along its heading). Stores the head's pan as pan zero, and works out
  /// which way tilt runs from how tilt moved since step 1.
  void calibrateFront(String id) {
    final p = _placements[id];
    if (p == null) return;
    final h = headPosition(id);
    setPlacement(
      id,
      p.copyWith(
        panZero: h.pan,
        tiltReversed: (h.tilt - p.tiltZero).abs() < 1e-6
            ? p.tiltReversed
            : h.tilt < p.tiltZero,
      ),
    );
  }

  /// Calibration step 3: the beam points level, 90° clockwise from the
  /// heading seen from above (heading 0: towards the DJ's right). Works out
  /// which way pan runs, for any mounting.
  void calibrateClockwise(String id) {
    final p = _placements[id];
    if (p == null) return;
    final h = headPosition(id);
    final yaw = (p.orientation.yaw + 90) * math.pi / 180;
    final want = Vec3(math.sin(yaw), math.cos(yaw), 0);
    double err(bool reversed) => -p
        .copyWith(panReversed: reversed)
        .beamDirection(h.pan, h.tilt)
        .dot(want);
    setPlacement(id, p.copyWith(panReversed: err(true) < err(false)));
  }

  /// Calibration check: points the beam level along fixture [id]'s zero
  /// heading (tilted 90° forward from zero). If the beam goes backwards or
  /// sideways, the zeros, heading or reversed flags need fixing.
  void pointAlongHeading(String id) {
    final p = _placements[id];
    if (p == null) return;
    final dt = 90 / p.tiltRangeDeg * (p.tiltReversed ? -1 : 1);
    setPanTilt(id, p.panZero, (p.tiltZero + dt).clamp(0.0, 1.0));
  }

  // ---- Focus calibration and auto focus ----

  /// What the app remembers about each physical fixture (by fixture id),
  /// whatever the venue: focus models and auto focus settings.
  FixtureCalibrationBook calibration = FixtureCalibrationBook();

  /// Where [calibration] is saved; null keeps it in memory (tests).
  File? calibrationFile;

  /// Fixtures being focused by hand right now (calibration open), so auto
  /// focus leaves their focus channel alone.
  final Set<String> _focusingByHand = {};

  /// Loads the calibration book from [file] (once, at startup, before the
  /// first event loads).
  Future<void> loadCalibration(File file) async {
    calibrationFile = file;
    calibration = await FixtureCalibrationBook.load(file);
    _sendAutoFocus();
    notifyListeners();
  }

  Future<void> _saveCalibration() async {
    final f = calibrationFile;
    if (f == null) return;
    try {
      await calibration.save(f);
    } catch (_) {
      // Never stop the show over a settings write.
    }
  }

  /// The optics of fixture [id] (focus, zoom, gobo wheels, prisms, frost),
  /// or null if its mode has no focus channel.
  FocusOptics? focusOptics(String id) {
    final e = entry(id);
    return e == null ? null : FocusOptics.of(resolved(e));
  }

  /// True if fixture [id] has a focus channel, so focus calibration and
  /// auto focus apply to it.
  bool hasFocusChannel(String id) => focusOptics(id) != null;

  /// Fixture [id]'s calibration, if it was made on the profile it is
  /// patched as now.
  FixtureCalibration? calibrationOf(String id) {
    final e = entry(id);
    return e == null ? null : calibration.of(id, e.profileKey);
  }

  /// Fixture [id]'s focus model (empty if not calibrated yet).
  FocusModel focusModel(String id) =>
      calibrationOf(id)?.focus ??
      FocusModel(profileKey: entry(id)?.profileKey ?? '');

  /// What auto focus is doing on fixture [id] now, from the engine.
  AutoFocusReading? autoFocusReading(String id) => snapshot?.autoFocus[id];

  /// True when auto focus is driving fixture [id]'s focus channel.
  bool autoFocusActive(String id) {
    final c = calibrationOf(id);
    return c != null &&
        c.autoFocus &&
        c.focus.isReady &&
        _placements[id] != null &&
        !_focusingByHand.contains(id);
  }

  /// Where fixture [id]'s beam lands from where its head points now (its
  /// manual pan/tilt): a surface, or a room object in the way such as the
  /// mirror ball, and how far that is. Null without a placement, or if the
  /// beam leaves the room.
  BeamTarget? beamHit(String id) {
    final p = _placements[id];
    if (p == null) return null;
    final h = headPosition(id);
    return venue.throwTo(p.position, p.beamDirection(h.pan, h.tilt));
  }

  /// Stops auto focus on fixture [id] while the user focuses it by hand.
  void beginHandFocus(String id) {
    if (_focusingByHand.add(id)) {
      _sendAutoFocus();
      notifyListeners();
    }
  }

  /// Hands fixture [id]'s focus back to auto focus.
  void endHandFocus(String id) {
    if (_focusingByHand.remove(id)) {
      _sendAutoFocus();
      notifyListeners();
    }
  }

  /// Sets fixture [id]'s focus channel (0–1, fine byte included).
  void setFocus(String id, double value) {
    final o = focusOptics(id);
    if (o == null) return;
    final b = o.focusBytes(value);
    setRaw(id, o.focusChannel, b.coarse, fine: o.focusHasFine ? b.fine : null);
  }

  /// Fixture [id]'s manual focus, 0–1 (the channel default if untouched).
  double manualFocus(String id) {
    final o = focusOptics(id);
    if (o == null) return 0;
    return o.focusOf(_manualState(id));
  }

  /// What fixture [id]'s manual settings put in the beam, and its zoom.
  OpticalState manualOptics(String id) =>
      focusOptics(id)?.read(_manualState(id)) ?? const OpticalState();

  FixtureState _manualState(String id) {
    final m = manual(id);
    return FixtureState(channels: Map.of(m.raw), fine: Map.of(m.fine));
  }

  /// Sets fixture [id]'s zoom (0–1 of the channel) and puts exactly
  /// [inBeam] (gobo wheels, prisms) in the beam, every other element out.
  /// Opens the dimmer if it is dark, so the beam shows while focusing.
  void setFocusBeam(String id, {double? zoom, Iterable<String>? inBeam}) {
    final o = focusOptics(id);
    if (o == null) return;
    final now = manualOptics(id);
    final set = o.setup(zoom ?? now.zoom, inBeam ?? now.elements.keys);
    set.channels.forEach((k, v) => setRaw(id, k, v, fine: set.fine[k]));
    if ((manual(id).intensity ?? 0) <= 0) setIntensity(id, 1);
  }

  /// Which open-beam table fixture [id]'s zoom is nearer to now.
  FocusZoom focusZoomNow(String id) {
    final o = focusOptics(id);
    if (o == null || o.zoomChannel == null) return FocusZoom.narrow;
    final z = manualOptics(id).zoom;
    return (z - o.narrowZoom).abs() <= 0.5 ? FocusZoom.narrow : FocusZoom.wide;
  }

  /// Fixture [id]'s focus calibration table: replaced wholesale (rows
  /// edited, offsets set). Saved with the fixture and sent to auto focus.
  void setFocusModel(String id, FocusModel m) => _setFocusModel(id, m);

  /// Adds a row to fixture [id]'s [zoom] table from where its beam lands
  /// now (or [distance] metres, measured by hand) and its focus now.
  /// Returns the row, or null without a throw distance.
  FocusRow? captureFocusRow(String id, FocusZoom zoom, {double? distance}) {
    if (entry(id) == null || focusOptics(id) == null) return null;
    final d = distance ?? beamHit(id)?.distance;
    if (d == null || d <= 0) return null;
    final row = FocusRow(distance: d, focus: manualFocus(id));
    _setFocusModel(id, focusModel(id).withRow(zoom, row));
    return row;
  }

  /// Forgets fixture [id]'s focus calibration.
  void clearFocusModel(String id) {
    if (calibration.fixtures.remove(id) != null) _calibrationChanged();
  }

  /// Gives fixture [to] a copy of [from]'s calibration (a unit renamed on
  /// the Patch page, or a spare of the same model as a starting point).
  bool copyCalibration(String from, String to) {
    final src = calibration.fixtures[from];
    final e = entry(to);
    if (src == null || e == null || src.profileKey != e.profileKey) {
      return false;
    }
    calibration.fixtures[to] = src;
    _calibrationChanged();
    return true;
  }

  /// Other fixtures' calibrations that could be copied to [id]: same
  /// profile, with something in the table.
  List<String> calibrationSources(String id) {
    final e = entry(id);
    if (e == null) return const [];
    return [
      for (final c in calibration.fixtures.entries)
        if (c.key != id &&
            c.value.profileKey == e.profileKey &&
            !c.value.focus.isEmpty)
          c.key,
    ];
  }

  void setAutoFocusEnabled(String id, bool on) {
    final c = calibrationOf(id);
    if (c == null) return;
    calibration.fixtures[id] = c.copyWith(autoFocus: on);
    _calibrationChanged();
  }

  /// Nudges fixture [id]'s auto focus by [trim] (0–1 of the channel).
  void setFocusTrim(String id, double trim) {
    final c = calibrationOf(id);
    if (c == null) return;
    calibration.fixtures[id] = c.copyWith(trim: trim.clamp(-0.25, 0.25));
    _calibrationChanged();
  }

  void _setFocusModel(String id, FocusModel m) {
    final c = calibration.fixtures[id];
    calibration.fixtures[id] = c != null && c.profileKey == m.profileKey
        ? c.copyWith(focus: m)
        : FixtureCalibration(focus: m);
    _calibrationChanged();
  }

  void _calibrationChanged() {
    _sendAutoFocus();
    unawaited(_saveCalibration());
    // The event carries a copy, so it needs saving too.
    _eventChanged();
  }

  void _sendAutoFocus() {
    final fixtures = <String, AutoFocusFixture>{};
    for (final e in _patch) {
      final c = calibration.of(e.id, e.profileKey);
      final p = _placements[e.id];
      if (c == null || p == null || !c.focus.isReady) continue;
      fixtures[e.id] = AutoFocusFixture(
        placement: p,
        model: c.focus,
        enabled: c.autoFocus && !_focusingByHand.contains(e.id),
        trim: c.trim,
      );
    }
    engine.send(SetAutoFocus(venue, fixtures));
  }

  // ---- Groups ----

  String _newGroupId() => 'g-${ShowEvent.newId().substring(0, 8)}';

  /// Adds a group of [fixtureIds] (kept in the order given).
  FixtureGroup addGroup(String name, List<String> fixtureIds) {
    final g = FixtureGroup(
      id: _newGroupId(),
      name: name,
      fixtureIds: [
        for (final id in fixtureIds.toSet())
          if (entry(id) != null) id,
      ],
    );
    _groups = [..._groups, g];
    _eventChanged();
    return g;
  }

  /// Renames group [id] and/or changes its members or their order.
  void updateGroup(String id, {String? name, List<String>? fixtureIds}) {
    final g = group(id);
    if (g == null) return;
    final next = g.copyWith(
      name: name,
      fixtureIds: fixtureIds == null
          ? null
          : [
              for (final f in fixtureIds.toSet())
                if (entry(f) != null) f,
            ],
    );
    _groups = [for (final x in _groups) x.id == id ? next : x];
    // Running effects and the master follow the new membership.
    if (fixtureIds != null) {
      for (final r in _running.values.where((r) => r.groupId == id).toList()) {
        _sendEffect(r, next);
      }
      final m = _groupMasters[id];
      if (m != null) engine.send(SetGroupMaster(id, next.fixtureIds, m));
    }
    _eventChanged();
  }

  void deleteGroup(String id) {
    stopGroupEffects(id);
    if (_groupMasters.remove(id) != null) {
      engine.send(SetGroupMaster(id, const [], null));
    }
    _groups = [
      for (final g in _groups)
        if (g.id != id) g,
    ];
    _eventChanged();
  }

  /// Moves group [id] to [index] in the list.
  void moveGroup(String id, int index) {
    final g = group(id);
    if (g == null) return;
    final list = [..._groups]..remove(g);
    list.insert(index.clamp(0, list.length), g);
    _groups = list;
    _eventChanged();
  }

  /// Adds the suggested groups (one per model with two or more units,
  /// Movers, All) that the event doesn't have yet. Returns how many.
  int addSuggestedGroups() {
    final have = {for (final g in _groups) g.id};
    final names = {for (final g in _groups) g.name.toLowerCase()};
    final add = [
      for (final g in FixtureGroup.suggest(_patch, library))
        if (!have.contains(g.id) && !names.contains(g.name.toLowerCase())) g,
    ];
    if (add.isEmpty) return 0;
    _groups = [..._groups, ...add];
    _eventChanged();
    return add.length;
  }

  List<FixturePatchEntry> _members(String groupId) => [
    for (final id in group(groupId)?.fixtureIds ?? const <String>[]) ?entry(id),
  ];

  void setGroupIntensity(String groupId, double v) {
    for (final e in _members(groupId)) {
      _edit(e.id).intensity = v;
      engine.send(SetFixtureState(e.id, FixtureUpdate(intensity: v)));
    }
    notifyListeners();
  }

  /// Sets every member's colour. Pars mix it; wheel fixtures snap to the
  /// nearest slot.
  void setGroupColor(String groupId, Rgb color) {
    for (final e in _members(groupId)) {
      // Hand the emitters back to the colour, as the swatches do.
      final emitters = [
        for (final c in profileOf(e).channels.values)
          if (c.role == ChannelRole.colorIntensity) c.key,
      ];
      setColor(e.id, color, emitters: emitters);
    }
  }

  /// Points every moving member at the same [pan]/[tilt] (each held inside
  /// its own limits).
  void setGroupPanTilt(String groupId, double pan, double tilt) {
    for (final e in _members(groupId)) {
      if (!_moves(e)) continue;
      setPanTilt(e.id, pan, tilt);
    }
  }

  bool _moves(FixturePatchEntry e) =>
      profileOf(e).channels.values
          .any((c) => c.role == ChannelRole.pan || c.role == ChannelRole.tilt);

  /// The mean pan/tilt of the group's moving members (0.5 where unset).
  ({double pan, double tilt})? groupPosition(String groupId) {
    final movers = _members(groupId).where(_moves).toList();
    if (movers.isEmpty) return null;
    var p = 0.0, t = 0.0;
    for (final e in movers) {
      p += manual(e.id).pan ?? 0.5;
      t += manual(e.id).tilt ?? 0.5;
    }
    return (pan: p / movers.length, tilt: t / movers.length);
  }

  /// Fans the group's movers out around their shared centre: [panDeg] and
  /// [tiltDeg] are the total spread from the first mover to the last, in
  /// real degrees. [mirror] makes a V (ends out, middle in). 0 brings them
  /// back together. Each head stays inside its limits.
  void fanGroup(
    String groupId, {
    double panDeg = 0,
    double tiltDeg = 0,
    bool mirror = false,
    ({double pan, double tilt})? centre,
  }) {
    final movers = _members(groupId).where(_moves).toList();
    if (movers.isEmpty) return;
    final c = centre ?? groupPosition(groupId)!;
    final panFan = EffectMath.fan(movers.length, panDeg, mirror: mirror);
    final tiltFan = EffectMath.fan(movers.length, tiltDeg, mirror: mirror);
    for (var i = 0; i < movers.length; i++) {
      final travel = travelDeg(movers[i]);
      setPanTilt(
        movers[i].id,
        c.pan + panFan[i] / travel.pan,
        c.tilt + tiltFan[i] / travel.tilt,
      );
    }
  }

  /// Aims every placed mover in the group at [target]. Returns how many
  /// could reach it.
  int aimGroupAt(String groupId, Vec3 target) {
    var n = 0;
    for (final e in _members(groupId)) {
      if (_moves(e) && aimAt(e.id, target)) n++;
    }
    return n;
  }

  /// Every member back to defaults, and the group's effects stopped.
  void resetGroup(String groupId) {
    stopGroupEffects(groupId);
    for (final e in _members(groupId)) {
      resetFixture(e.id);
    }
  }

  // ---- Group masters ----

  double groupMaster(String groupId) => _groupMasters[groupId] ?? 1;

  /// Scales the intensity of the group's fixtures (after effects).
  void setGroupMaster(String groupId, double level) {
    final g = group(groupId);
    if (g == null) return;
    level = level.clamp(0.0, 1.0);
    if (level >= 1) {
      _groupMasters.remove(groupId);
      engine.send(SetGroupMaster(groupId, const [], null));
    } else {
      _groupMasters[groupId] = level;
      engine.send(SetGroupMaster(groupId, g.fixtureIds, level));
    }
    notifyListeners();
  }

  // ---- Group effects ----

  /// Effects running now, in start order.
  List<RunningGroupEffect> get runningEffects =>
      List.unmodifiable(_running.values);

  List<RunningGroupEffect> effectsOn(String groupId) => [
    for (final r in _running.values)
      if (r.groupId == groupId) r,
  ];

  void _sendEffect(RunningGroupEffect r, FixtureGroup g) {
    engine.send(
      StartEffect(
        r.runId,
        g.fixtureIds,
        r.spec,
        travelDeg: {
          for (final id in g.fixtureIds)
            if (entry(id) case final e?) id: travelDeg(e),
        },
        level: r.level,
      ),
    );
  }

  /// Runs [spec] on group [groupId]. By default it replaces any effect
  /// already running on the group for the same attribute, so tapping a new
  /// colour effect swaps the old one out. Returns the run id.
  String? startGroupEffect(
    String groupId,
    EffectSpec spec, {
    String? name,
    double level = 1,
    bool replace = true,
  }) {
    final g = group(groupId);
    if (g == null) return null;
    if (replace) {
      for (final r in effectsOn(groupId)) {
        if (r.spec.attribute == spec.attribute) {
          _running.remove(r.runId);
          engine.send(StopEffect(r.runId));
        }
      }
    }
    final r = RunningGroupEffect(
      runId: 'fx${++_runCounter}',
      groupId: groupId,
      name: name ?? spec.attribute.name,
      spec: spec,
      level: level.clamp(0.0, 1.0),
    );
    _running[r.runId] = r;
    _sendEffect(r, g);
    notifyListeners();
    return r.runId;
  }

  /// Changes a running effect's parameters without restarting its phase
  /// from scratch in the UI's eyes (same run id).
  void updateEffect(String runId, EffectSpec spec) {
    final r = _running[runId];
    final g = r == null ? null : group(r.groupId);
    if (r == null || g == null) return;
    final next = RunningGroupEffect(
      runId: runId,
      groupId: r.groupId,
      name: r.name,
      spec: spec,
      level: r.level,
    );
    _running[runId] = next;
    _sendEffect(next, g);
    notifyListeners();
  }

  void stopEffect(String runId) {
    if (_running.remove(runId) == null) return;
    engine.send(StopEffect(runId));
    notifyListeners();
  }

  void stopGroupEffects(String groupId) {
    for (final r in effectsOn(groupId)) {
      _running.remove(r.runId);
      engine.send(StopEffect(r.runId));
    }
    notifyListeners();
  }

  void stopAllEffects() {
    _running.clear();
    engine.send(const StopAllEffects());
    notifyListeners();
  }

  void setEffectLevel(String runId, double level) {
    final r = _running[runId];
    if (r == null) return;
    r.level = level.clamp(0.0, 1.0);
    engine.send(SetEffectLevel(runId, r.level));
    notifyListeners();
  }

  // ---- Tempo ----

  void setTempo(double value) {
    bpm = value.clamp(20, 300).toDouble();
    engine.send(SetTempo(bpm));
    notifyListeners();
  }

  /// Tap tempo: the average of the last few taps sets the BPM, and the tap
  /// lands on the beat. A gap over 2 s starts again.
  void tapTempo([DateTime? now]) {
    now ??= DateTime.now();
    if (_taps.isNotEmpty &&
        now.difference(_taps.last) > const Duration(seconds: 2)) {
      _taps.clear();
    }
    _taps.add(now);
    if (_taps.length > 5) _taps.removeAt(0);
    if (_taps.length >= 2) {
      final span = _taps.last.difference(_taps.first).inMicroseconds / 1e6;
      setTempo(60 * (_taps.length - 1) / span);
    }
    resyncBeat();
  }

  void resyncBeat({bool bar = false}) => engine.send(ResyncBeat(bar: bar));

  // ---- Saved effects ----

  EffectPreset saveEffectPreset(String name, String? groupId, EffectSpec spec) {
    final p = EffectPreset(
      id: 'fx-${ShowEvent.newId().substring(0, 8)}',
      name: name,
      groupId: groupId,
      spec: spec,
    );
    _effectPresets = [..._effectPresets, p];
    _eventChanged();
    return p;
  }

  void deleteEffectPreset(String id) {
    _effectPresets = [
      for (final p in _effectPresets)
        if (p.id != id) p,
    ];
    _eventChanged();
  }

  // ---- Scenes ----

  Map<String, FixtureLook> _currentLooks() => {
    for (final e in _patch)
      if (_manual[e.id] case final m? when !m.isEmpty)
        e.id: FixtureLook(
          intensity: m.intensity,
          color: m.color,
          pan: m.pan,
          tilt: m.tilt,
          channels: Map.of(m.raw),
          fine: Map.of(m.fine),
        ),
  };

  /// Stores what every fixture is doing right now as a new scene.
  Scene captureScene(String name) {
    final scene = Scene(
      id: ShowEvent.newId().substring(0, 12),
      name: name,
      looks: _currentLooks(),
    );
    _scenes = [..._scenes, scene];
    _eventChanged();
    return scene;
  }

  /// Replaces the looks in scene [id] with what the rig is doing now.
  void updateScene(String id) {
    _scenes = [
      for (final s in _scenes)
        s.id == id ? s.copyWith(looks: _currentLooks()) : s,
    ];
    _eventChanged();
  }

  void renameScene(String id, String name) {
    _scenes = [
      for (final s in _scenes) s.id == id ? s.copyWith(name: name) : s,
    ];
    _eventChanged();
  }

  void deleteScene(String id) {
    _scenes = [
      for (final s in _scenes)
        if (s.id != id) s,
    ];
    _eventChanged();
  }

  /// Puts the rig into scene [id]: fixtures in the scene take its look,
  /// everything else goes back to default. Looks with an aim target are
  /// re-aimed from the fixture's current placement.
  void recallScene(String id) {
    final scene = _scenes.where((s) => s.id == id).firstOrNull;
    if (scene == null) return;
    _touchAll();
    for (final e in _patch) {
      _manual.remove(e.id);
      engine.send(
        SetFixtureState(
          e.id,
          FixtureUpdate(clear: FixtureAttribute.values.toSet()),
        ),
      );
      final look = scene.looks[e.id];
      if (look == null) continue;
      var pan = look.pan, tilt = look.tilt;
      final place = _placements[e.id];
      if (look.aimTarget != null && place != null) {
        final from = pan != null && tilt != null
            ? (pan: pan, tilt: tilt)
            : null;
        final aim = place.aimAt(look.aimTarget!, from: from, limits: e.limits);
        if (aim != null) (pan, tilt) = (aim.pan, aim.tilt);
      }
      if (pan != null && tilt != null) {
        (pan: pan, tilt: tilt) = e.limits.clamp(pan, tilt);
      }
      final m = _edit(e.id)
        ..intensity = look.intensity
        ..color = look.color
        ..pan = pan
        ..tilt = tilt;
      m.raw.addAll(look.channels);
      m.fine.addAll(look.fine);
      _resend(e.id, m);
    }
    notifyListeners();
  }

  // ---- Save and load ----

  /// The event as it stands, ready to save.
  ShowEvent toEvent() => ShowEvent(
    id: eventId,
    name: eventName,
    notes: eventNotes,
    createdAt: eventCreated,
    modifiedAt: DateTime.now(),
    fixtures: [
      for (final e in _patch) EventFixture(e, placement: _placements[e.id]),
    ],
    output: output,
    venue: venue,
    scenes: _scenes,
    groups: _groups,
    effects: _effectPresets,
    specialEffects: _specialEffects,
    extensions: _extensionsWithCalibration(),
  );

  Map<String, dynamic> _extensionsWithCalibration() {
    final copy = calibration.toEventJson(_patch.map((e) => e.id));
    return {
      for (final e in _extensions.entries)
        if (e.key != FixtureCalibrationBook.eventKey) e.key: e.value,
      if (copy.isNotEmpty) FixtureCalibrationBook.eventKey: copy,
    };
  }

  /// Replaces the rig with [event]. If its patch doesn't validate against
  /// this app's fixture library, nothing changes and the problems are
  /// returned.
  List<PatchIssue> loadEvent(ShowEvent event, {bool dirty = false}) {
    final issues = validator.validate(event.patch);
    if (issues.isNotEmpty) return issues;
    for (final e in _patch) {
      engine.send(
        SetFixtureState(
          e.id,
          FixtureUpdate(clear: FixtureAttribute.values.toSet()),
        ),
      );
    }
    _manual.clear();
    _patch = List.of(event.patch);
    _touchAll();
    _differs.clear();
    engine.send(SetPatch(_patch));
    eventId = event.id;
    eventName = event.name;
    eventNotes = event.notes;
    eventCreated = event.createdAt;
    venue = event.venue;
    _placements
      ..clear()
      ..addAll({for (final f in event.fixtures) f.id: ?f.placement});
    _scenes = List.of(event.scenes);
    _groups = List.of(event.groups);
    _effectPresets = List.of(event.effects);
    _specialEffects = List.of(event.specialEffects);
    _running.clear();
    engine.send(const StopAllEffects());
    for (final id in _groupMasters.keys) {
      engine.send(SetGroupMaster(id, const [], null));
    }
    _groupMasters.clear();
    _extensions = event.extensions;
    output = event.output;
    engine.setOutputs(output.configs);
    // A file from another computer brings calibrations this one lacks.
    if (calibration.adoptMissing(
      event.extensions[FixtureCalibrationBook.eventKey],
    )) {
      unawaited(_saveCalibration());
    }
    _focusingByHand.clear();
    _sendAutoFocus();
    this.dirty = dirty;
    revision++;
    notifyListeners();
    return const [];
  }

  /// Marks the event as saved under [event]'s id and times.
  void markSaved(ShowEvent event) {
    eventId = event.id;
    eventCreated = event.createdAt;
    dirty = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _sweepTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}
