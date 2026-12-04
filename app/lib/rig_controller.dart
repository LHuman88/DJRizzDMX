import 'dart:async';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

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
    _patch = List.of(entries);
    _manual.removeWhere((id, _) => entry(id) == null);
    engine.send(SetPatch(_patch));
    // The engine drops state for removed fixtures but keeps the rest; resend
    // so a fixture that changed mode picks up channels it didn't have.
    for (final e in _patch) {
      final m = _manual[e.id];
      if (m != null && !m.isEmpty) _resend(e.id, m);
    }
    notifyListeners();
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

  void setPanTilt(String id, double pan, double tilt) {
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

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
