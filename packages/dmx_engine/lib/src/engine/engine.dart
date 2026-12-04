import 'dart:async';
import 'dart:typed_data';

import '../busk/busk.dart';
import '../fixtures/library.dart';
import '../fixtures/patch.dart';
import '../fixtures/render.dart';
import '../output/sinks.dart';
import 'commands.dart';
import 'frame_clock.dart';

/// The DMX engine: owns the show state, renders full frames at a fixed rate
/// and pushes them to every output, whether or not anything changed.
///
/// Runs anywhere. In the app it lives in its own isolate (see [EngineHost])
/// so a busy UI can never stall output.
class DmxEngine {
  DmxEngine({
    this.universes = const [1, 2],
    this.hz = 40,
    List<DmxSink> sinks = const [],
    FixtureLibrary? library,
  })  : library = library ?? FixtureLibrary.builtin(),
        _sinks = List.of(sinks) {
    for (final u in universes) {
      frames[u] = Uint8List(512);
    }
    _clock = FrameClock(hz: hz, onTick: (_) => tick());
  }

  final List<int> universes;
  final double hz;
  final FixtureLibrary library;
  final ShowState state = ShowState();

  /// Live effects, flash, strobe and group masters over the programmer.
  final BuskRunner busk = BuskRunner();
  final Stopwatch _wall = Stopwatch()..start();
  Duration? _lastTick;

  /// The frames sent on the last tick, by app universe.
  final Map<int, Uint8List> frames = {};

  List<DmxSink> _sinks;
  late final FrameClock _clock;

  List<DmxSink> get sinks => List.unmodifiable(_sinks);
  JitterStats get stats => _clock.stats;
  bool get isRunning => _clock.isRunning;

  Future<void> start() async {
    for (final s in _sinks) {
      await s.open();
    }
    _clock.start();
  }

  Future<void> stop() async {
    _clock.stop();
    for (final s in _sinks) {
      await s.close();
    }
  }

  /// Swaps the outputs without stopping the loop.
  Future<void> setSinks(List<DmxSink> sinks) async {
    final old = _sinks;
    for (final s in sinks) {
      await s.open();
    }
    _sinks = List.of(sinks);
    for (final s in old) {
      await s.close();
    }
  }

  /// Renders and sends one frame per universe. Called by the clock; tests
  /// call it directly.
  ///
  /// [dt] is the time since the last frame in seconds; by default it is
  /// measured, so busk effects run in real time.
  void tick({double? dt}) {
    final now = _wall.elapsed;
    final measured =
        _lastTick == null ? 0.0 : (now - _lastTick!).inMicroseconds / 1e6;
    _lastTick = now;
    // A stalled isolate shouldn't make effects leap.
    busk.advance((dt ?? measured).clamp(0.0, 0.2));
    Renderer.render(state, frames, busk: busk);
    for (final sink in _sinks) {
      for (final u in sink.universes) {
        final f = frames[u];
        if (f != null) sink.send(u, f);
      }
    }
  }

  /// Applies a command from the UI (or any other input).
  void apply(EngineCommand command) {
    switch (command) {
      case SetPatch(:final fixtures):
        state.patch = Patch([
          for (final f in fixtures)
            PatchedFixture(
              id: f.id,
              label: f.label,
              profile: library[f.profileKey],
              mode: library[f.profileKey].mode(f.mode),
              universe: f.universe,
              address: f.address,
              invertPan: f.invertPan,
              invertTilt: f.invertTilt,
            ),
        ]);
        state.fixtures.removeWhere((id, _) => state.patch.byId(id) == null);
      case SetFixtureState(:final fixtureId, :final update):
        update.applyTo(state.stateOf(fixtureId));
      case SetGrandMaster(:final level):
        state.grandMaster = level.clamp(0.0, 1.0);
      case SetBlackout(:final on):
        state.blackout = on;
      case SetUniverseChannel(:final universe, :final address, :final value):
        final map = state.universeOverrides.putIfAbsent(universe, () => {});
        if (value == null) {
          map.remove(address);
        } else {
          map[address] = value;
        }
      case SetBusk(:final busk):
        this.busk.setState(busk);
      case BuskBeat(:final downbeat):
        downbeat ? busk.resync() : busk.beat();
      case ClearProgrammer():
        state.fixtures.clear();
        state.universeOverrides.clear();
    }
  }
}
