# DJRizzDMX – High-Level Requirements

Draft, Nov 30, 2026; events and venue model added Dec 4, 2026. The living version is the shared Claude Doc; this file is a snapshot for the repo.

## Purpose and scope

DJRizzDMX is a lighting controller that runs a small mobile DJ rig of four fixture models from a Windows PC and an iPad, live or from pre-built shows. It should be faster to use than a general-purpose console for this exact rig, because every fixture is profiled in advance.

**Goals**

- Control the four target fixtures with no manual channel math: pick a fixture, pick its mode, set its address, done.
- Three ways to run a gig: live busking (faders, colour/position pickers, effects, flash buttons), programmed cues/chases synced to music (tap tempo, MIDI clock, audio beat detection), and an Auto Show autopilot that runs the rig from live audio.
- Same event file opens on PC and iPad; the iPad works as a standalone controller or as a wireless remote for the PC.
- Output over USB DMX on PC and over the network (Art-Net/sACN) on every platform.
- Ability to add other fixtures in the future.
- Should (v1): recognise the music and think ahead, using Claude to shape the live lighting design. Recognition either by listening or by monitoring a Spotify playlist on the PC.

**Non-goals for v1**

- Generic support for thousands of fixtures (an open fixture-definition format keeps the door open later).
- Pixel mapping, video, 3D visualiser, timecode-locked theatre shows (a 2D stage preview is in scope).
- Large multi-universe rigs; v1 supports two universes (1,024 channels), matching the two DMX ports on the ENTTEC ODE Mk3, with a design that allows more.
- Planned for v2, not v1: per-track scripted shows, DJ-software integrations (Serato, Engine, rekordbox, Pro DJ Link), an LLM "describe the vibe" assistant, and camera feedback with Claude (see the Later rows in Functional requirements).

**Target user and positioning**

One person designs and runs the lights at a mid-size party, wedding, club night or corporate event, often while also DJing or hosting: 10 to 40 fixtures across one or two universes, under an hour to set up, little or no rehearsal. DJRizzDMX is a fast busking controller with a built-in Auto Show autopilot, pre-profiled for this rig, on Windows and iPad, with no subscription needed to perform. The reasoning is in the [market research](https://claude.ai/artifact/CR1kLheX12DjwuBQZ21p7z).

## Hosted platforms

Windows is the primary platform and the only one that should drive a USB DMX dongle; iPad talks to the lights over the network. iPadOS has no general USB-serial driver support for DMX dongles, so an iPad needs an Art-Net/sACN node (or the PC) between it and the lights.

| Platform | Role | Minimum target | DMX output paths | Notes |
| --- | --- | --- | --- | --- |
| Windows PC / laptop | Primary show machine, programming, busking | Windows 10 22H2 / 11, x64 | USB DMX (Enttec Pro-protocol), Art-Net, sACN | Touchscreen and MIDI controller friendly; must survive sleep/USB unplug gracefully |
| iPad | Standalone controller or wireless remote for the PC | iPadOS 17+, iPad 9th gen or newer | Art-Net, sACN over Wi-Fi/Ethernet adapter | Needs Local Network permission; sACN multicast needs Apple's multicast entitlement, so default to unicast |
| macOS (optional) | Same role as PC | macOS 13+, Apple silicon | USB DMX, Art-Net, sACN | Comes almost free with a cross-platform UI stack; ship after Windows |
| Phone (later) | Remote only: blackout, scene buttons, tap tempo | iOS / Android | Talks to PC/iPad, not to lights | Optional; out of v1 scope |

**Platform requirements**

- One event file format, readable on every platform, so an event programmed on the PC runs on the iPad.
- Touch-first UI (large targets, no hover-only actions) that also works with mouse, keyboard shortcuts and MIDI.
- Run fully offline at a venue; no cloud account required to perform.
- When the iPad is a remote, the PC stays the single source of DMX output so two devices never fight over the same universe.

## Target fixtures

Three ADJ moving heads plus one battery LED par; one of each in their largest mode uses 77 of 512 channels, so a single universe covers a typical mobile rig; a second universe is available to split fixtures by cable run or wireless link. Recommended default: the largest mode on the movers (smooth 16-bit pan/tilt) and the 8-channel mode on the Hex-4 pars.

| Fixture | Type | DMX modes (channels) | 16-bit channels | Connectors | RDM | Built-in wireless | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| [ADJ Focus Hybrid](https://goknight.com/content/documentation/Focus%20Hybrid%20-%20User%20Manual%2001-30-2023.pdf) | 200 W LED beam/spot/wash mover | Basic 19, Standard 23, Extended 25 | Pan, tilt, dimmer (23/25); zoom (25) | 5-pin XLR in/out | Yes | ADJ WiFLY | Pan 540/630 deg selectable, tilt 270 deg; zoom 2–24 deg; colour wheel, rotating + static gobo wheels, 2 prisms, frost |
| [ADJ Hydro Beam X12](https://www.adj.com/hydro-beam-x12) | 260 W discharge-lamp beam, IP65 | 14, 18 | Pan, tilt, focus | 5-pin XLR in/out | Yes | WiFLY EXR (listed; built-in vs add-on unclear) | Pan 540, tilt 270 deg; 2 deg beam; lamp life 6,000 h; needs lamp on/off/reset control; discontinued by ADJ |
| [ADJ Hydro Spot 1](https://goknight.com/content/documentation/ADJ%20HYDRO%20SPOT%201%20-%20USER%20MANUAL.pdf) | LED spot, IP65 | Basic 17, Standard 20, Extended 22 | Pan, tilt (20/22); dimmer, zoom (22) | 5-pin XLR in/out | Yes | ADJ WiFLY | Pan 540/630, tilt 270 deg; zoom 12–23 deg; 2 colour wheels, gobo wheel, 2 prisms, 2 frosts; sleeps after minutes with no DMX |
| [CHAUVET DJ Freedom Par Hex-4](https://www.chauvetdj.com/products/freedom-par-hex-4/) | Battery RGBAW+UV LED par, 4 × 10 W | 6, 8, 12 | None | 3-pin XLR in/out | Not stated | CHAUVET D-Fi (2.4 GHz) | Up to 8 h on battery (20 h single colour); IR remote; discontinued in 2023 |

**Channel layouts to profile (from the manufacturer DMX charts)**

- Focus Hybrid, 25 ch: pan, pan fine, tilt, tilt fine, colour, rotating gobo, gobo rotation, static gobo, shutter/strobe, dimmer, dimmer fine, prism 1, prism 1 rotate, prism 1 macros, prism 2, prism 2 rotate, prism 2 macros, focus, zoom, zoom fine, frost, dimmer mode, dim curve, pan/tilt speed, special functions.
- Hydro Spot 1, 22 ch: pan, pan fine, tilt, tilt fine, colour wheel 1, colour wheel 2, gobo, gobo rotation, shutter/strobe, dimmer, dimmer fine, prism, prism rotation, focus, zoom, zoom fine, heavy frost, medium frost, dimmer mode, dim curve, pan/tilt speed, special functions.
- Hydro Beam X12, 14/18 ch: per-channel chart still to be pulled from [ADJ's DMX traits sheet](https://assets.centryngroup.com/dl/files/HYD120__DL__006.pdf).
- Freedom Par Hex-4, 8 ch: dimmer, red, green, blue, amber, white, UV, strobe. The 6 ch mode drops dimmer and strobe; the 12 ch mode adds colour macros, auto/sound programs, program speed and dimmer curve.

**What the software must handle because of these fixtures**

- Colour from two different models: wheel-based colour on the movers (snap to the nearest slot) and additive RGBAW+UV mixing on the pars. One colour picker must drive both.
- "Special functions" channels that reset, toggle WiFLY or fans, or switch lamps: never touched by effects, and only sent from deliberate commands.
- Fixtures that blackout or sleep when DMX is lost, so continuous output matters.
- Mode-specific profiles: the same fixture in a different mode is a different channel map, and the patch must say which mode each unit is set to.

## Hardware

Chosen interface: the ENTTEC ODE Mk3 (ordered), a 2-universe Art-Net/sACN node with two 5-pin DMX ports, on a small dedicated router, so the PC and iPad drive the lights the same way. A Pro-protocol USB interface stays an optional cable-only backup for the PC. Wireless is optional and needs two separate transmitters, one per brand.

| Item | Purpose | Requirement | Product |
| --- | --- | --- | --- |
| Art-Net/sACN node (primary) | PC or iPad to wired DMX over the network, 2 universes | Two 5-pin XLR ports, each set to DMX out, DMX out with RDM, or DMX in; Art-Net 1–4, sACN, ESP; PoE (802.3af) or 12–24 V DC; 40 fps default, 44 max; web config, DHCP with fallback to 192.168.0.10 | [ENTTEC ODE Mk3](https://www.enttec.com/product/din/ode-mk3-dmx-ethernet-converter) (chosen, ordered) |
| USB DMX interface (optional backup) | PC to wired DMX without a network | Enttec "DMX USB Pro" widget protocol, opto-isolated, 1 universe; RDM capable is a bonus | Enttec DMX USB Pro, DMXking ultraDMX Micro |
| Show router | Private network for PC, iPad, node | Dedicated 5 GHz Wi-Fi, no internet needed, DHCP reservations or a static IP for the ODE Mk3; PoE switch or the ODE's DC supply | Any travel router |
| ADJ WiFLY transmitter | Wireless DMX to Focus Hybrid, Hydro Spot 1 (and X12 if fitted) | Fed by wired DMX from an ODE Mk3 port; WiFLY channel set to match the fixtures (00–14) | ADJ WiFLY EXR transceiver |
| CHAUVET D-Fi transmitter | Wireless DMX to Freedom Par Hex-4 | Fed by wired DMX from an ODE Mk3 port; D-Fi channel matched on the pars | CHAUVET DJ D-Fi Hub |
| Cabling | Wired runs | 110-ohm DMX cable, 120-ohm terminator per chain; ODE Mk3 and ADJ movers are 5-pin, the Hex-4 is 3-pin, so its chain needs a 5-to-3-pin adapter | |
| Optional | Hands-on control | USB/BLE MIDI controller with faders and pads | Akai APC mini, Novation Launch Control |

**Hardware requirements for the software**

- Discover Art-Net nodes (ArtPoll) and sACN sources, show each node's name and IP, and let the user pin a node's IP. The ODE Mk3 is the default target.
- Two universes in v1: map universe 1 and 2 to ODE Mk3 ports 1 and 2 by default, with unicast Art-Net or sACN to the node's IP. Typical use: one universe per cable run or per wireless brand (WiFLY on one port, D-Fi on the other).
- Map logical universes to outputs, with the option to send the same universe to more than one output (e.g. Art-Net and USB at once, for a backup path).
- Keep one sender per universe (the PC, or the iPad when standalone). The ODE Mk3 merges at most two sources per universe, so merging stays off by default.
- The ODE Mk3 documents no blackout-or-hold setting for a lost network stream, so test how the fixtures behave when the PC or Wi-Fi drops.
- Auto-detect supported USB interfaces on Windows/macOS and list them by serial number (backup path only).
- Treat wireless links as plain DMX ports: the app's job is to set the right universe and addresses; WiFLY/D-Fi pairing happens on the hardware.

## Protocols

DMX512 is the wire to the fixtures; Art-Net and sACN carry that same DMX data over a network; MIDI and OSC are inputs from controllers and other software. v1 must support DMX512 (via USB), Art-Net 4 and sACN; MIDI input should be in v1 because DJ controllers are the natural hands-on surface.

| Protocol | What it does | Priority | Key requirements |
| --- | --- | --- | --- |
| DMX512-A (ANSI E1.11) | 512 8-bit channels per universe over RS-485 | Must (v1) | Send full 512-slot frames at a steady ~40 Hz (protocol max is ~44 Hz); keep sending even when nothing changes; 16-bit pan/tilt as coarse+fine pairs |
| Art-Net 4 | DMX over UDP port 6454 | Must (v1) | ArtDmx unicast to configured node IPs (avoid broadcast on shared Wi-Fi); ArtPoll discovery to list nodes; universe numbering shown as Net/Sub-Net/Universe and as a plain number |
| sACN (ANSI E1.31) | DMX over UDP port 5568, multicast or unicast | Must (v1) | Universes 1–63999; priority field (default 100); unicast on iPad unless the multicast entitlement is granted; stream-terminated packets on shutdown |
| RDM (ANSI E1.20) | Two-way: discover fixtures, set address/mode remotely | Should (v2) | Only over USB interfaces that support RDM, or RDMnet/Art-RDM nodes; check per fixture whether RDM is implemented before relying on it |
| MIDI (USB, BLE, network) | Hardware faders/pads and DJ software | Should (v1) | MIDI-learn mapping to any fader/button; MIDI clock in for BPM sync |
| Audio in (mic / line-in) | Beat and energy analysis for tempo and Auto Show | Must (v1) | BPM and beat phase, energy, low/mid/high bands, silence detection; works with any DJ setup |
| Ableton Link | Network tempo and phase sync | Should (v1) | Join a Link session for BPM and beat phase |
| OS2L | Beat and BPM messages from VirtualDJ | Should (v1) | Receive beat/BPM over the local network |
| OSC (UDP) | Remote control from TouchOSC, other apps | Could (v2) | Documented address space, e.g. /cue/go, /master/level |
| ADJ WiFLY / CHAUVET D-Fi | Proprietary 2.4 GHz wireless DMX | Via hardware only | Not something the software speaks: the app outputs DMX to a wired transmitter, which broadcasts. WiFLY and D-Fi are not compatible with each other |

## Functional requirements

The app needs seven capabilities: patch, control, program, play back, sync to music, run itself (Auto Show), and stay safe. Priorities use MoSCoW (Must / Should / Could) for v1.

| Area | Requirement | Priority |
| --- | --- | --- |
| Patch | Add a fixture from the built-in library, choose its DMX mode, set universe (1 or 2) + start address; warn on overlapping addresses. Two universes in v1, each mapped to its own output port (e.g. ODE Mk3 ports 1 and 2), with a DMX monitor per universe | Must |
| Patch | Fixture groups (e.g. "Movers", "Uplights") and a visual stage layout for selecting fixtures | Must |
| Patch | Invert/swap pan and tilt per fixture; pan/tilt soft limits so beams stay off the audience | Must |
| Live control | Programmer with attribute pickers: intensity, colour (RGB picker mapped to each fixture's emitters or colour wheel), position (XY pad), gobo, prism, focus, zoom, strobe | Must |
| Live control | Grand master, blackout, flash/solo buttons, per-group masters | Must |
| Live control | Busker screen for a large touch screen: group masters, colour palette and position preset buttons, effect buttons, blinder, strobe and blackout on one screen (see [Busker screen](#busker-screen)) | Must |
| Effects | Built-in effect engine: dimmer chase, colour chase, pan/tilt shapes (circle, figure-8, sweep) with speed, size, phase spread across a group | Must |
| Programming | Record scenes/presets (position, colour, gobo palettes) and cues; cue lists with fade/delay times; chases | Must |
| Playback | Playback buttons/faders that run cue lists and chases, with HTP for intensity and LTP for everything else | Must |
| Music sync | Tap tempo and BPM-locked chases/effects; MIDI clock input | Must |
| Music sync | Audio beat detection (BPM and beat phase) from mic/line-in | Must |
| Music sync | Ableton Link and OS2L (VirtualDJ) tempo sync | Should |
| Auto Show | Live-audio autopilot: detects beat, energy, builds, drops and silence, and picks looks on 8/16/32-bar phrase boundaries. Operator controls: vibe, energy ceiling, colour lock, no-strobe and no-movement toggles, Hold, Next, accent pads. Manual control always overrides | Must |
| Auto Show | Music recognition and look-ahead with Claude: identify the current and upcoming tracks (by listening, or from a Spotify playlist on the PC) and have Claude choose vibe, palette and energy plan for Auto Show ahead of time. Optional and online-only: if the network or Claude is unavailable, Auto Show carries on from live audio alone | Should |
| Auto Design | Generate an editable starter bank of about 30 looks from the patch (palette, mover position and movement, par effect, intensity, strobe rule), tagged by energy 1–5 and vibe (Chill, Party, Club, Ceremony) | Must |
| Ambient / talk mode | Dim and slow the show on silence or speech, for speeches and breaks | Should |
| Stage preview | 2D stage preview with virtual beams, for programming without the lights | Should |
| MIDI | MIDI learn plus ready-made templates for one or two popular pad controllers (e.g. Akai APC mini) | Must |
| Fixture library | Profiles for the four target fixtures in every DMX mode, stored as open JSON (Open Fixture Library format) so new fixtures can be added without code | Must |
| Lamp control | Lamp on/off/reset commands for the discharge-lamp Hydro Beam X12, with a confirmation and a cooldown timer | Must |
| Remote | iPad as remote for the PC over Wi-Fi | Should |
| RDM | Discover fixtures and set address/mode remotely | Could |
| Events | Save and open an event file holding the patch, each fixture's place and orientation in the venue, the venue layout, output settings and scenes; autosave for crash recovery; copy between PC and iPad | Must |
| Venue | Room model (walls, floor, ceiling, zones) and per-fixture position and zero orientation, with a top-down plan | Must |
| Venue | Aim a fixture at a point in the room (walls, floor) from its placement | Should |
| AI aiming | An AI designer that knows the room and the rig, points and fires fixtures at walls and the floor, and adjusts zoom and focus to keep gobos tight as beams move | Could (v2) |
| Licensing | No subscription or online licence check needed to perform; works fully offline (online features such as music recognition are optional extras) | Must |
| Later | Per-track scripted shows from analysed audio files; Serato/Engine/rekordbox integrations; LLM "describe the vibe" assistant; camera feedback with Claude, in this order: (1) setup check, flashing each fixture to confirm its address, wiring and DMX mode; (2) auto-calibration of fixture positions and pan/tilt mapping; (3) live critique and adjustment of looks, e.g. too dark, or beams in the crowd's eyes | Could (v2) |

## Busker screen

The Busk page is the live-show screen: everything needed to run a set without leaving it, sized for a 15–27" touch screen used standing in the dark, often with one hand on the DJ mixer. It follows the layout in section 9 of the lighting design manual (project files, `lighting-manual/lighting-design-manual.md`) and the busking pages of ChamSys QuickQ and Wolfmix WMX1: select a group, then tap content.

```
+--------------------------------------------------------------------------------------+
| 128.0 BPM  ●●●○   [TAP] [THIS IS THE 1] [÷2] [×2]   [Fire now|On beat|On bar]  [Lock] |
+-------------+----------------------------------------------+-------------------------+
| GROUPS      | LOOKS     saved scenes + [Save look]         | MASTERS                 |
| [All     ]  | COLOUR    12 swatches in their real colour    | Grand, one fader per    |
| [Movers  ]  | INTENSITY Full 75 50 25 Off                  | group with FLASH under  |
| [Pars    ]  | POSITION  Centre Fan Cross (movers)          | it, Energy, FX size,    |
| [per model] | EFFECTS   Intensity: Pulse Chase Hit Sparkle  | FX speed ×2 ×1 ½ ¼      |
|             |           Colour: Rainbow, Colour chase      |                         |
|             |           Movement: Circle, Figure 8, sweeps |                         |
+-------------+----------------------------------------------+-------------------------+
| [BLACKOUT] [PUNT LOOK] [RELEASE]   [STROBE hold][Latch][1 2 3 Hz][Unlock]  [FLASH hold] |
+--------------------------------------------------------------------------------------+
```

| Area | Requirement | Priority | Status |
| --- | --- | --- | --- |
| Layout | Tempo across the top, groups left, content centre, masters right, safety and flash along the bottom; same order every time. Pads at least 64 px (about 15 mm on a 24" 1080p screen), flash and strobe bigger. Stacks into one scrolling column on an iPad in portrait | Must | Done |
| Groups | Tap a group to select it, hold to add it to the selection. Content and effects apply to the selected fixtures. Until saved fixture groups exist, groups are built from the patch: All, Movers, Pars, one per model | Must | Done (auto groups; saved groups to plug in) |
| Looks | One pad per saved scene, plus Save look. Optional quantise: fire now, on the next beat or on the next bar | Must | Done |
| Colour, intensity, position | 12-colour palette that drives both colour wheels and RGBAW mixing (dark fixtures come up so the colour shows); intensity steps; Centre, Fan and Cross for movers | Must | Done |
| Effects | Pulse, Chase, Hit, Sparkle, Rainbow, Colour chase, Circle, Figure 8, Pan sweep, Tilt sweep. Tap to start on the selection, tap again to stop. One effect per family per fixture. Phase Spread or Together. Movement effects skip fixtures without pan/tilt | Must | Done |
| Masters | Grand master; a fader per group (multiplies with other groups); Energy (one fader that scales effect size and switches half/normal/double speed); FX size; FX speed ×2, ×1, ½, ¼ | Must | Done |
| Tempo | Tap tempo (first tap is the 1, later taps set BPM and pull the beat onto the tap), "This is the 1" resync, ÷2 and ×2, a 4-dot beat indicator. Audio beat detection plugs into the same calls (`setBpm`, `beat`, `resync`) | Must | Done (tap); audio pending |
| Flash and strobe | Flash per group and for the selection, momentary (held only while pressed, multi-touch). Strobe is hold-to-fire with an optional latch, 1–3 Hz by default; faster rates (up to 10 Hz) only after a long-press on Unlock, per photosensitive-safety guidance | Must | Done |
| Safety | Blackout and Punt look (warm white 70%, centred, all effects, flashes and strobe off, masters restored) always work, even when the screen is locked. Lock makes every other pad and fader ignore touches. Blackout always wins over flash | Must | Done |
| Next | Saved fixture groups; aim presets (walls, ceiling, corners) as position pads; gobo and beam pads; mini stage view; phrase quantise; MIDI learn for every pad and fader; AI Busk pause and "now playing" in the tempo bar | Should | Planned |

**How it works.** Busking is a layer in the engine on top of the programmer: the app sends one small `SetBusk` state (tempo, masters, flash, strobe, running effects) whenever something changes, and the engine runs the effects at 40 Hz on its own beat clock, so effects stay smooth however busy the UI is. Effects run in beats, so they follow the tempo; phase is integrated per effect, so a BPM or speed change never makes an effect jump. Grand master and blackout still apply after the busk layer.

## Events, venue model and AI aiming

An **event** is one gig: the rig as patched for it, the room, how to reach the DMX node there, and the looks built for it. Saving an event and opening it on another night (or on the iPad) must bring back everything except the live programmer.

**What an event file holds**

| Part | Contents |
| --- | --- |
| Header | `format: "djrizzdmx.event"`, `schemaVersion`, `savedBy` (app name and version), event id (random 128-bit), name, notes, created and modified times (UTC, ISO 8601) |
| Fixtures | For each fixture: id, label, profile key, DMX mode, universe, start address, pan/tilt invert, and an optional venue placement (below) |
| Output | Protocol (simulator, Art-Net, sACN), node IP, universe-to-port mapping |
| Venue | Name, units (metres only), axis convention, surfaces, zones |
| Scenes | Id, name, fade time, and per-fixture looks: intensity, colour, pan/tilt, an optional aim target in the room, raw channel values (gobo, prism, zoom, focus and so on) with fine bytes |
| Extensions | Anything this version doesn't recognise, kept and written back unchanged |

**File format best practices**

- One UTF-8 JSON file per event, extension `.djevent`, pretty-printed so it diffs and can be read by hand or by an AI. It may become a zip container later if events carry pictures (venue photos, a floor plan); the `format` tag would change with it.
- Every file names its format and schema version. The app upgrades older files step by step through a chain of migrations (schema n to n+1) on open, and refuses files from a newer schema with a clear "update the app" message instead of guessing.
- Unknown fields are kept and written back, so a file saved by a newer minor version or a plug-in doesn't lose data when an older app saves it.
- Saves are atomic: write a temporary file, then rename it over the old one, keeping the previous version as `.bak`. A crash or full disk mid-save can never leave a half-written event.
- Autosave a recovery copy a couple of seconds after every change and when the app goes to the background or closes; on start, restore it (including whether it had unsaved changes).
- Fixtures are referred to by stable ids, not by address, so scenes survive re-addressing and mode changes. Profiles are referenced by key; a later version should embed any custom (non-built-in) profiles so the file opens on a device that doesn't have them.
- Files load with structural validation that names the bad field (for example `fixtures[2]`), then the patch is validated against the fixture library before anything changes on the rig.
- Storage: Documents/DJRizzDMX/Events on PC and Mac; the app's Documents folder on iPad, shared in the Files app, so events can be moved between devices with the Files app, AirDrop or a USB stick.

**Venue coordinate system**

- Metres. Origin on the floor at a reference point, by default the front centre of the DJ booth.
- +X is to the DJ's right when facing the room, +Y is forward from the DJ into the room, +Z is up.
- Surfaces are flat rectangles (corner plus two edge vectors) tagged floor, wall, ceiling, stage, screen or other, so "the back wall" or "the floor" can be found by meaning. A box room (width, depth, height, distance from the DJ to the wall behind) generates floor, ceiling and four walls; any other shape can be described surface by surface.
- Zones are boxes tagged audience, stage or keep-out (a mirror, a doorway, the head table), for future safety rules such as keeping beams out of audience eye level.

**Fixture placement (each fixture's "zero")**

| Field | Meaning |
| --- | --- |
| Position X, Y, Z | Where the pan and tilt axes cross, in metres |
| Zero heading (yaw) | The venue direction the fixture's front faces, clockwise from above like a compass: 0 into the room, 90 to the DJ's right, 180 towards the DJ |
| Mounting (pitch, roll) | Upright on the floor or a stand (0, 0), hung from a truss or T-bar (roll 180), or any custom angle (pitch tips the front up or down) |
| Zero azimuth (pan zero) | The pan value at which the head faces the fixture's front, so a beam tilted forward travels along the zero heading |
| Zero tilt | The tilt value at which the beam points straight out of the base (straight up when upright, straight down when hung) |
| Pan and tilt range | Total mechanical travel across the DMX range (540 or 630° pan and 270° tilt on the ADJ movers) |
| Pan and tilt reversed | Set when the fixture moves the other way from the convention |

Calibration in the venue is quick: set heading and mounting from how the fixture is rigged, then nudge pan until the head faces front and tilt until the beam is square to the base, and store those as zero. With these numbers the app can turn any point in the room into pan/tilt and back, and find where a beam lands and how far it travels.

**AI aiming (future, v2)**

The goal is a designer, driven by Claude, that knows where the walls, floor and fixtures are and can point and fire fixtures to build effects. For example: put a tight gobo on the front wall, pan it across the wall and down onto the dance floor, and keep it sharp and the same size the whole way.

- Aim by place, not by number: scenes and effects store targets as points or paths on venue surfaces, and pan/tilt is worked out per fixture from its placement. A look keeps working when a fixture is rigged somewhere else next week. (The event file already stores an optional aim target per look, and recall re-aims from it.)
- Auto zoom: from the throw distance to the hit point, set the beam angle that keeps the spot the requested size (spot diameter = 2 × distance × tan(beam angle ÷ 2)), within each fixture's zoom range (Focus Hybrid 2–24°, Hydro Spot 1 12–23°).
- Auto focus: needs a per-fixture calibration table of focus DMX against throw distance (a few points measured in the venue, interpolated). To be added to the placement in a later schema version.
- Hydro Beam X12 has a fixed 2° beam and focus only; Freedom Par Hex-4 has no movement, but its position and heading still let the designer know which wall it washes.
- Paths: move along a surface at constant speed in metres per second, not in DMX units, so a sweep looks even whether the wall is near or far; split a wall-to-floor move at the corner.
- Safety stays in charge: never aim into an audience zone below eye level (about 2 m) or into a keep-out zone, respect pan/tilt soft limits and the strobe cap, and never touch special-function channels.
- Claude's role: it gets a compact description of the venue, the placements and each fixture's capabilities, and returns targets, paths, gobo and colour choices and timing; the app's geometry turns those into DMX. Claude never writes raw DMX.
- Later: camera feedback to check that beams land where the model says, and to correct calibration.

## Non-functional requirements and best practices

The show must never stop because of the software: output keeps running at a steady rate even if the UI hangs, a cable is pulled or the app is backgrounded.

**Reliability and timing**

- Run the DMX output loop on its own thread/isolate at a fixed rate (target 40 Hz, jitter under 5 ms), separate from the UI. The UI only edits state; the engine renders frames.
- Always transmit full frames continuously. Many fixtures blackout or freeze if the signal stops for about 1 s.
- Auto-reconnect a USB interface after unplug, and show a clear red "No output" banner until it returns.
- Autosave the event shortly after every change and when the app is backgrounded; recover cleanly after a crash or battery death.
- On iPad, keep output running while the screen is on and warn that iPadOS suspends network output when the app goes to the background.

**Safety for the rig and audience**

- Pan/tilt limits per fixture so beam fixtures (Hydro Beam X12 is a 2-degree, 260 W beam) can be kept out of audience eye level.
- Strobe rate cap (photosensitive epilepsy guidance commonly cites keeping flashes at or under 3 per second for audience-facing effects), with an explicit override.
- Lamp strike, douse and reset on the X12 behind a hold-to-confirm, with a hot-restrike lockout timer.
- Blackout and grand master always one tap away, on every screen.

**Hardware and wiring best practice (document in the app's help)**

- Use 110-ohm DMX cable, not microphone cable; terminate the last fixture of a daisy chain with a 120-ohm terminator.
- Keep a chain to 32 devices and 300 m; use an opto-isolated splitter for long or branching runs.
- Prefer opto-isolated USB interfaces; cheap "Open DMX" style FTDI dongles have unreliable timing on Windows.
- The three ADJ movers use 5-pin XLR and the Freedom Par Hex-4 uses 3-pin, so a mixed chain needs 3-to-5-pin adapters.
- On Wi-Fi, use a dedicated 5 GHz router for the show (2.4 GHz is shared with D-Fi/WiFLY and the crowd's phones), static IPs for nodes, and unicast Art-Net/sACN.

**Usability**

- First-run wizard: pick interface, add fixtures by model, auto-assign addresses, print a patch sheet showing each fixture's DMX address and mode.
- Dark theme, high-contrast and readable in a dark venue; touch targets at least 44 pt.
- Every fader and button MIDI-learnable.

**Engineering practice**

- Pure, testable engine core (fixture model, cue engine, effect engine) with unit tests that assert exact DMX byte output.
- A loopback/virtual output and an on-screen DMX channel monitor for testing without hardware.
- Version the event-file schema and fixture profiles; migrate old files automatically.
- CI builds for Windows and iPad on every PR; signed releases.

## Suggested tech stack and architecture

Recommendation: Flutter (Dart) for one codebase across Windows, iPad and macOS, with the DMX engine as a pure-Dart package running in its own isolate. It is the simplest route to a touch-first UI on all three platforms from one developer.

```mermaid
flowchart LR
  subgraph Inputs
    UI[Flutter touch UI]
    MIDI[MIDI controller]
    REM[iPad remote, OSC]
    TEMPO[Tap tempo, clock]
  end
  subgraph Core["Engine (own isolate)"]
    LIB[Show + fixture library]
    CUE[Cues, chases, effects]
    LOOP[40 Hz DMX frame loop]
  end
  subgraph Drivers[Output drivers]
    USBD[USB DMX Pro]
    AN[Art-Net 4]
    SACN[sACN E1.31]
  end
  UI --> Core
  MIDI --> Core
  REM --> Core
  TEMPO --> Core
  Core --> USBD --> USBI[USB interface]
  Core --> AN --> NODE[Network node]
  Core --> SACN --> NODE
  USBI --> RIG["DMX to 4 fixtures (wired or WiFLY / D-Fi)"]
  NODE --> RIG
```

Inputs only change show state; the engine owns timing and pushes the same frame to every output that universe is patched to.

| Layer | Choice | Why |
| --- | --- | --- |
| UI | Flutter 3.x, Material 3 dark theme | One codebase for Windows, iPadOS, macOS; good touch and custom-widget support (faders, XY pads) |
| Engine | Pure Dart package, own isolate, fixed-rate loop | Testable without UI; isolate keeps output steady while the UI is busy |
| USB DMX | Enttec Pro widget protocol over serial (libserialport via FFI) | Covers Enttec and DMXking interfaces; desktop only |
| Network | Dart UDP sockets: Art-Net 4, sACN | Works on every platform including iPad |
| MIDI / OSC | flutter_midi_command (USB + BLE MIDI); small OSC codec over UDP | Hardware controllers and TouchOSC |
| Fixture profiles | Open Fixture Library JSON | Open, documented format; community profiles for future fixtures |
| Event files | Versioned JSON (`.djevent`) with step-by-step migrations, atomic saves with a backup, autosave for recovery | Human-readable, diffable, portable PC to iPad, readable by an AI designer |
| Tests and CI | Dart unit tests asserting DMX bytes; GitHub Actions building Windows and iPad | Catch regressions without hardware |

Alternatives considered: .NET MAUI (strong on Windows, weaker iPad tooling and custom touch controls); Rust engine + Flutter UI via FFI (best timing, more build complexity; a good upgrade path if Dart timing ever falls short); web app/PWA (no USB serial on iPad Safari and background limits, so not suitable).

## Open questions for Lee

- [ ] How many of each fixture do you own, and are there plans to add other fixtures?
- [ ] Which wireless transmitters do you already have (WiFLY, D-Fi Hub)? The interface is decided: ENTTEC ODE Mk3.
- [ ] Mostly live busking, mostly pre-programmed shows, or both equally?
- [ ] Is the iPad a standalone controller, a remote for the PC, or both? Which iPad model?
- [ ] Is a Mac needed, or Windows + iPad only?
- [ ] Do you use DJ software (Serato, rekordbox, VirtualDJ) that we should sync tempo with?
- [ ] Which audio feed can the PC or iPad get at gigs (mixer booth/record out, line-in, or room mic only), so Auto Show hears a clean signal?
- [ ] Any MIDI controller you want to use?
- [ ] Budget for hardware, and for an Apple Developer account ($99/year) needed to install on iPad beyond 7-day test builds?
- [ ] Is this for your own gigs only, or might it be sold/shared (affects licensing and fixture-library scope)?
- [ ] Is the Hydro Beam X12's WiFLY built in on your units, or does it need an add-on?

## Sources

- [ADJ Focus Hybrid user manual (Jan 2023)](https://goknight.com/content/documentation/Focus%20Hybrid%20-%20User%20Manual%2001-30-2023.pdf) and [DMX traits](https://goknight.com/content/documentation/ADJ%20Focus%20Hybrid%20-%20DMX%20Traits.pdf)
- [ADJ Hydro Beam X12 product page](https://www.adj.com/hydro-beam-x12) and [datasheet](https://www.fullcompass.com/common/files/85994-HydroBeamX12Datasheet.pdf)
- [ADJ Hydro Spot 1 user manual](https://goknight.com/content/documentation/ADJ%20HYDRO%20SPOT%201%20-%20USER%20MANUAL.pdf) and [DMX traits](https://goknight.com/content/documentation/ADJ%20Hydro%20Spot%201%20-%20DMX%20Traits%202022-07-21.pdf)
- [CHAUVET DJ Freedom Par Hex-4 product page](https://www.chauvetdj.com/products/freedom-par-hex-4/), [spec sheet](https://www.chauvetdj.com/wp-content/uploads/pdf/en/freedom-par-hex-4.pdf) and [quick reference guide](https://www.fullcompass.com/common/files/32467-ChauvetFreedomParHex4QuickReferenceGuide.pdf)
- [DJRizzDMX market research and AI design feature](https://claude.ai/artifact/CR1kLheX12DjwuBQZ21p7z) (Nov 30, 2026): competitor comparison and the basis for Auto Show, Auto Design and the music-sync priorities
- [ENTTEC ODE Mk3 product page](https://www.enttec.com/product/din/ode-mk3-dmx-ethernet-converter) and [user manual](https://support.enttec.com/user-manuals/ode-mk3)
- Protocol, interface and stack guidance is from general knowledge of the ANSI E1.11/E1.31/E1.20 and Art-Net 4 standards, not re-checked against the specs for this draft.
