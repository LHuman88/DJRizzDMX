# dmx_engine

The DJRizzDMX engine. Pure Dart.

- `src/protocols`: Art-Net 4 (ArtDmx, ArtPoll, ArtPollReply) and sACN E1.31 encoders/decoders, unit-tested byte for byte.
- `src/output`: sinks. `ArtNetSink` and `SacnSink` (unicast by default, stream-terminated on close), `LoopbackSink` for tests and the on-screen monitor.
- `src/engine`: `DmxEngine` renders and sends full frames for every universe on every tick from a drift-free `FrameClock`; `EngineHost` runs it in its own isolate and exposes commands in, snapshots out.
- `src/fixtures`: profile model, built-in library, patch (overlap checks, next free address) and the renderer (16-bit channels, RGB to RGBAW+UV mixing, nearest colour-wheel slot, pan/tilt invert, grand master, blackout). Special-function channels are never written except by an explicit raw value.
- `src/fixtures/control_layout.dart`: turns a profile and mode into a manual control page (faders, pan/tilt pad, colour mixer, wheel slot buttons, range choices, locked special functions). Nothing in it is fixture-specific. `patch_validation.dart` checks a patch being edited (unknown mode, address outside 1–512, overlaps) without throwing.
- `src/simulator`: `VirtualNode` (a two-port ODE Mk3 stand-in that answers ArtPoll), `ArtNetDiscovery`, and the demo rig and show.

Fixture JSON lives in `fixtures/`. After editing it run `dart run tool/gen_builtin_fixtures.dart`; a test fails if you forget.

## Adding a fixture

1. Add `fixtures/<manufacturer>__<name>.json` in Open Fixture Library format, with every DMX mode under `modes`. Downloading the fixture from open-fixture-library.org is usually the quickest start.
2. Run `dart run tool/gen_builtin_fixtures.dart`, then `dart test`.
3. Check the control page it gets: `dart run tool/dump_controls.dart <manufacturer>/<name>`.

The control page is derived from the capabilities: a dimmer gets a fader, pan and tilt a pad, colour emitters a colour mixer, wheel slots become buttons, a channel with one capability across 0–255 gets a fader, and anything else becomes a list of ranges (with a fader inside a range when it sweeps a speed or angle). `Maintenance` capabilities mark special-function channels, which sit behind an unlock switch. If the derived control is wrong for a channel, add a hint to the profile:

```json
"djrizz": {
  "controls": {
    "Mode": { "control": "ranges", "section": "effects", "label": "Run mode" },
    "Fan": { "hidden": true }
  }
}
```

`control` is `fader`, `ranges` or `wheel`; `section` is `intensity`, `position`, `color`, `gobo`, `prism`, `beam` (focus, zoom, frost), `shutter`, `effects`, `speed` or `special`.
