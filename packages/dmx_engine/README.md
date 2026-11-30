# dmx_engine

The DJRizzDMX engine. Pure Dart.

- `src/protocols`: Art-Net 4 (ArtDmx, ArtPoll, ArtPollReply) and sACN E1.31 encoders/decoders, unit-tested byte for byte.
- `src/output`: sinks. `ArtNetSink` and `SacnSink` (unicast by default, stream-terminated on close), `LoopbackSink` for tests and the on-screen monitor.
- `src/engine`: `DmxEngine` renders and sends full frames for every universe on every tick from a drift-free `FrameClock`; `EngineHost` runs it in its own isolate and exposes commands in, snapshots out.
- `src/fixtures`: profile model, built-in library, patch (overlap checks, next free address) and the renderer (16-bit channels, RGB to RGBAW+UV mixing, nearest colour-wheel slot, pan/tilt invert, grand master, blackout). Special-function channels are never written except by an explicit raw value.
- `src/simulator`: `VirtualNode` (a two-port ODE Mk3 stand-in that answers ArtPoll), `ArtNetDiscovery`, and the demo rig and show.

Fixture JSON lives in `fixtures/`. After editing it run `dart run tool/gen_builtin_fixtures.dart`; a test fails if you forget.
