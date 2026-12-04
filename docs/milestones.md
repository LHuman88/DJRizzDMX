# DJRizzDMX milestone plan

Short plan for getting from the requirements in [requirements.md](requirements.md) to a gig-ready v1. Each milestone ends with something Lee can run. Milestones are ordered so the riskiest part (steady DMX output to real fixtures) is proven first.

| # | Milestone | What it delivers | Done when |
| --- | --- | --- | --- |
| M0 | Foundation | Repo layout, pure-Dart DMX engine with a fixed 40 Hz loop in its own isolate, Art-Net 4 and sACN output for 2 universes, ArtPoll node discovery, fixture profiles for the four fixtures in every mode, patch-to-DMX rendering, a virtual ODE Mk3 simulator, a Flutter app shell with a live DMX monitor, CI | `dart test` passes; the simulator shows correct bytes arriving on both universes without hardware |
| M1 | First light | Patch screen (add fixture, mode, universe, address, overlap warnings), output settings (node IP, Art-Net or sACN, universe to port mapping), discovery list, event file save/load/autosave with venue model and fixture placement (started early, see requirements "Events, venue model and AI aiming"), fixture test page | With the ODE Mk3, every fixture responds to every channel; signal-loss behaviour is recorded per fixture |
| M2 | Busking | Programmer (intensity, one colour picker for wheels and RGBAW+UV, XY pad, gobo, prism, focus, zoom, strobe), groups, stage layout, grand master, blackout, flash, busking page, pan/tilt limits, strobe cap, Hydro Beam X12 lamp control with cooldown | A full set can be busked from the busking page alone |
| M3 | Effects and music sync | Effect engine (dimmer and colour chases, circle, figure-8, sweep with phase spread), tap tempo, MIDI clock, audio beat detection (BPM, phase, energy, bands), MIDI learn and an Akai APC mini template | Effects lock to live music from line-in |
| M4 | Programming and playback | Palettes, scenes, cues, cue lists with fades, chases, playback faders with HTP/LTP | A pre-built show runs from playbacks |
| M5 | Auto Design and Auto Show | Starter bank of about 30 looks generated from the patch, tagged by energy and vibe; audio autopilot choosing looks on phrase boundaries with Hold, Next, vibe and safety toggles | Auto Show runs a 30-minute set unattended |
| M6 | iPad, backup and extras | iPad standalone and remote-for-PC, USB DMX Pro backup output on Windows, Ableton Link and OS2L, 2D stage preview, Claude music recognition and look-ahead (Should), signed builds | Same event file runs from PC or iPad |
| v2 | AI aiming | Claude designs from the venue model: aim by place, wall and floor paths, auto zoom and focus to keep gobos tight, focus calibration per fixture, audience and keep-out safety | A gobo pans across a wall and down to the floor and stays sharp |

## M0 scope in detail (this first PR)

- `packages/dmx_engine`: pure Dart, no Flutter dependency, so it runs in tests, on the command line and inside the app.
  - Art-Net 4 ArtDmx and ArtPoll encoding, ArtPollReply decoding.
  - sACN (E1.31) data packets with priority, sequence numbers and stream-terminated packets on shutdown, unicast by default.
  - A frame clock that schedules ticks against absolute deadlines (no drift) and reports jitter.
  - The engine owns two universes and sends full 512-slot frames continuously, even when nothing changes.
  - Universe 1 and 2 map to ODE Mk3 ports 1 and 2 by default (Art-Net port-address 0 and 1, sACN universe 1 and 2). These must match the ODE's web settings; both are configurable.
  - Fixture profiles as Open Fixture Library style JSON, and a renderer that turns fixture attributes (intensity, RGB colour, pan/tilt, raw channels) into DMX bytes, including 16-bit coarse/fine, pan/tilt invert, grand master and blackout. Special-function channels stay at their safe default.
- Simulator: a virtual ODE Mk3 that answers ArtPoll and receives Art-Net and sACN on localhost, plus a command-line monitor and demo.
- `app`: Flutter shell for Windows, iPad and macOS that runs the engine in its own isolate and shows the two universes live.

Out of scope for M0: any real UI beyond the monitor and a few test controls, show files, USB DMX.
