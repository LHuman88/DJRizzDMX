import 'dart:math';

import '../engine/commands.dart';
import '../fixtures/library.dart';
import '../fixtures/render.dart';

/// Lee's rig, one of each fixture: movers on universe 1 (WiFLY port), the
/// par on universe 2 (D-Fi port).
const demoRig = SetPatch([
  FixturePatchEntry(
      id: 'focus-1',
      label: 'Focus Hybrid',
      profileKey: Fixtures.focusHybrid,
      mode: '25ch',
      universe: 1,
      address: 1),
  FixturePatchEntry(
      id: 'spot-1',
      label: 'Hydro Spot 1',
      profileKey: Fixtures.hydroSpot1,
      mode: '22ch',
      universe: 1,
      address: 26),
  FixturePatchEntry(
      id: 'beam-1',
      label: 'Hydro Beam X12',
      profileKey: Fixtures.hydroBeamX12,
      mode: '18ch',
      universe: 1,
      address: 48),
  FixturePatchEntry(
      id: 'par-1',
      label: 'Freedom Par Hex-4',
      profileKey: Fixtures.freedomParHex4,
      mode: '8ch',
      universe: 2,
      address: 1),
]);

const _palette = [
  Rgb(1, 0, 0),
  Rgb(1, 0.5, 0),
  Rgb(0, 1, 0),
  Rgb(0, 0, 1),
  Rgb(1, 0, 1),
  Rgb(1, 1, 1),
];

/// A simple look for testing: movers draw a slow circle, colours step every
/// beat, the par pulses. [t] is seconds since start.
List<EngineCommand> demoFrame(double t, {double bpm = 120}) {
  final beat = t * bpm / 60;
  final color = _palette[beat.floor() % _palette.length];
  final phase = t * 2 * pi / 8; // one circle every 8 s
  final pulse = 1 - (beat - beat.floor());
  return [
    for (final (i, id) in const ['focus-1', 'spot-1', 'beam-1'].indexed)
      SetFixtureState(
        id,
        FixtureUpdate(
          intensity: 1,
          color: color,
          pan: 0.5 + 0.1 * cos(phase + i * 2 * pi / 3),
          tilt: 0.5 + 0.1 * sin(phase + i * 2 * pi / 3),
        ),
      ),
    SetFixtureState('par-1', FixtureUpdate(intensity: pulse, color: color)),
  ];
}
