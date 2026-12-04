import 'dart:async';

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

/// The app's view of the rig: the patch, what each fixture is set to, and
/// the latest engine snapshot. Pages read from it and call its methods; it
/// turns those into engine commands.
class RigController extends ChangeNotifier {
  RigController(
    this.engine, {
    FixtureLibrary? library,
    List<FixturePatchEntry>? patch,
    this.universes = const [1, 2],
  }) : library = library ?? FixtureLibrary.builtin() {
    validator = PatchValidator(this.library, universes: universes);
    _patch = List.of(patch ?? demoRig.fixtures);
    engine.send(SetPatch(_patch));
    _sub = engine.snapshots.listen((s) {
      snapshot = s;
      notifyListeners();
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
  Map<String, dynamic> _extensions = const {};

  /// True when the event has changes that are not in its file.
  bool dirty = false;

  /// Bumped on every change to saved data, so autosave can tell.
  int revision = 0;

  List<Scene> get scenes => List.unmodifiable(_scenes);

  FixturePlacement? placement(String id) => _placements[id];

  void _eventChanged() {
    dirty = true;
    revision++;
    notifyListeners();
  }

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

  /// The DMX value going out right now at [offset] from [e]'s start
  /// address, from the latest snapshot.
  int? liveValue(FixturePatchEntry e, int offset) {
    final frame = snapshot?.frames[e.universe];
    final i = e.address - 1 + offset;
    if (frame == null || i < 0 || i >= frame.length) return null;
    return frame[i];
  }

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
    _manual.removeWhere((id, _) => entry(id) == null);
    _placements.removeWhere((id, _) => entry(id) == null);
    engine.send(SetPatch(_patch));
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
    manual(id).intensity = v;
    engine.send(SetFixtureState(id, FixtureUpdate(intensity: v)));
    notifyListeners();
  }

  /// Moves fixture [id]'s head, held inside its pan/tilt limits. The
  /// engine clamps as well; clamping here keeps the controls honest about
  /// where the head really is.
  void setPanTilt(String id, double pan, double tilt) {
    final limits = entry(id)?.limits ?? PanTiltLimits.none;
    (pan: pan, tilt: tilt) = limits.clamp(pan, tilt);
    manual(id)
      ..pan = pan
      ..tilt = tilt;
    engine.send(SetFixtureState(id, FixtureUpdate(pan: pan, tilt: tilt)));
    notifyListeners();
  }

  /// Sets an RGB colour and hands the [emitters] back to it (clearing any
  /// per-emitter values).
  void setColor(String id, Rgb color, {Iterable<String> emitters = const []}) {
    final m = manual(id)..color = color;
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
    final m = manual(id);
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
    final m = manual(id);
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
    final m = manual(id);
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

  void setMaster(double v) {
    master = v;
    engine.send(SetGrandMaster(v));
    notifyListeners();
  }

  void setBlackout(bool on) {
    blackout = on;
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
    _eventChanged();
  }

  /// Sets (or with null, clears) where fixture [id] sits in the venue.
  void setPlacement(String id, FixturePlacement? p) {
    if (p == null) {
      _placements.remove(id);
    } else {
      _placements[id] = p;
    }
    _eventChanged();
  }

  /// Points fixture [id] at [target] in the venue. Returns false if the
  /// fixture has no placement or can't reach the point.
  bool aimAt(String id, Vec3 target) {
    final p = _placements[id];
    if (p == null) return false;
    final m = manual(id);
    final from = m.pan != null && m.tilt != null
        ? (pan: m.pan!, tilt: m.tilt!)
        : null;
    final aim = p.aimAt(
      target,
      from: from,
      limits: entry(id)?.limits ?? PanTiltLimits.none,
    );
    if (aim == null) return false;
    setPanTilt(id, aim.pan, aim.tilt);
    return true;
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
      final m = manual(e.id)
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
    extensions: _extensions,
  );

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
    _extensions = event.extensions;
    output = event.output;
    engine.setOutputs(output.configs);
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
    _sub?.cancel();
    super.dispose();
  }
}
