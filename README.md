# DJRizzDMX

Lighting controller for a mobile DJ rig (ADJ Focus Hybrid, ADJ Hydro Beam X12, ADJ Hydro Spot 1, CHAUVET DJ Freedom Par Hex-4), for Windows, iPad and Mac. Requirements: [docs/requirements.md](docs/requirements.md). Plan: [docs/milestones.md](docs/milestones.md).

## Download for Windows

The latest Windows build is posted after every merge to `main`: [djrizzdmx-windows.zip](https://github.com/LHuman88/DJRizzDMX/releases/latest/download/djrizzdmx-windows.zip). Unzip it anywhere and run `djrizzdmx.exe` from inside the folder.

## Layout

| Path | What |
| --- | --- |
| `packages/dmx_engine` | Pure-Dart engine: 40 Hz frame loop, Art-Net 4 and sACN output, fixture profiles and rendering, virtual ODE Mk3 simulator. No Flutter, so it is fully testable on the command line. |
| `packages/dmx_engine/lib/src/show`, `lib/src/venue` | Event files (`.djevent`: patch, venue, placements, output, scenes) with versioned migrations and atomic saves; venue geometry and fixture aiming. |
| `packages/dmx_engine/lib/src/focus` | Per-fixture focus tables (throw distance against focus for the open beam at zoom narrow and wide, entered by hand, plus a simple offset per gobo and prism), and auto focus applied every frame from where the beam lands. Calibrations are kept per physical fixture in the app's settings folder (`fixture-calibration.json`), not in the event. |
| `packages/dmx_engine/lib/src/groups`, `lib/src/effects` | Fixture groups and the group effect engine (beat-clocked chases, waves, shapes, fans, group masters), shared by the Groups page, the busker screen and AI Busk. |
| `packages/dmx_engine/fixtures` | Fixture profiles (Open Fixture Library style JSON), one file per fixture, every DMX mode. |
| `packages/dmx_engine/lib/src/music`, `lib/src/ai` | Beat tracker, Spotify now-playing client, song maps (sung form from synced lyrics on LRCLIB; tempo, beat grid and energy learned while a song plays) and `.djsong` song files, AI Busk (Claude design request, validation, section player) and the AI special effect generator. |
| `app/lib/music` | Audio input, now playing, the song library (learns songs as they play; one `.djsong` per song in `Documents/DJRizzDMX/Songs`, or `Documents/Songs` on iPad, found even after renaming or moving into sub-folders) and Song prep (lyrics and designs for a whole playlist ahead of the show). |
| `app/lib/venue3d` | The Venue page's 3D room view: orbit camera and painter, fixtures with live beams, and tappable aim, calibration and (later) focus targets. `VenueBrief` in the engine is the room and placements as JSON, which AI Busk receives with every design request. |
| `app` | Flutter app (Windows, iPad, macOS). Runs the engine in its own isolate. Native audio capture and Windows "now playing" are in `app/windows/runner`, `app/ios/Runner/AppDelegate.swift` and `app/macos/Runner/MainFlutterWindow.swift`. |
| `docs` | Requirements and milestone plan. |

## Try it without hardware

Install Flutter 3.50 (which includes Dart), then:

```sh
cd packages/dmx_engine
dart pub get
dart test                                # protocol bytes, fixtures, rendering, network loopback
dart run dmx_engine:simulate --demo      # virtual ODE Mk3 + demo show, live channel monitor
```

`simulate` without `--demo` just listens on Art-Net (6454) and sACN (5568), so the app or any other console can send to `127.0.0.1` and you can watch what each ODE port would output.

Run the app (Windows example):

```sh
cd app
flutter run -d windows
```

Pick **Simulator** to watch the DMX monitor only, or **Art-Net** / **sACN** with the node's IP.

## When the ODE Mk3 arrives

1. In the ODE's web page set port 1 to Art-Net universe 0:0:0 (or sACN 1) and port 2 to 0:0:1 (or sACN 2), both as DMX output. These are the app's defaults.
2. `dart run dmx_engine:discover` should list the node.
3. `dart run dmx_engine:send <ode-ip>` runs the demo show on the real rig. Default patch: Focus Hybrid 25ch at 1, Hydro Spot 1 22ch at 26, Hydro Beam X12 18ch at 48 (universe 1); Freedom Par Hex-4 8ch at 1 (universe 2).
