# DJRizzDMX – High-Level Requirements

Draft, Nov 30, 2026. Updated Dec 10, 2026 to match `main` through PR #35 (Dec 8), plus the Dec 10 update (focus tables, tilt limits that vary with pan, Busk and Music on one page, live AI group hand-off, room-point pads, AI special effects): the Control, Patch, Groups, Busk (with music), Venue (3D), Event, Output and Settings pages, per-fixture focus tables and auto focus, beat sync, now playing, AI Busk with whole-song timelines and song learning, and Windows-first CI. The shared Claude Doc started this document; this file is now the up-to-date copy. Each requirement row has a Status column; see [What's built so far](#whats-built-so-far) for the summary.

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
- Pixel mapping, video, a full 3D beam visualiser (with haze, gobo projection and so on), timecode-locked theatre shows. A 3D venue view for placing, aiming and calibrating fixtures, with simple live beam lines, is in scope and built (see [3D venue view](#3d-venue-view)).
- Large multi-universe rigs; v1 supports two universes (1,024 channels), matching the two DMX ports on the ENTTEC ODE Mk3, with a design that allows more.
- Planned for v2, not v1: per-track scripted shows, DJ-software integrations (Serato, Engine, rekordbox, Pro DJ Link), an LLM "describe the vibe" assistant, and camera feedback with Claude (see the Later rows in Functional requirements).

**Target user and positioning**

One person designs and runs the lights at a mid-size party, wedding, club night or corporate event, often while also DJing or hosting: 10 to 40 fixtures across one or two universes, under an hour to set up, little or no rehearsal. DJRizzDMX is a fast busking controller with a built-in Auto Show autopilot, pre-profiled for this rig, on Windows and iPad, with no subscription needed to perform. The reasoning is in the [market research](https://claude.ai/artifact/CR1kLheX12DjwuBQZ21p7z).

## What's built so far

Status on Dec 10, 2026. Nothing below has been run on the real rig yet; it is tested with unit and widget tests, a virtual ODE Mk3 and synthetic music.

| Page | What it does today |
| --- | --- |
| Control | A manual control page per patched fixture, generated from its profile: faders (16-bit where the mode has a fine channel), XY pad, wheel slots with real gobo drawings, range choices, emitter mix, special functions behind Unlock. Every control shows the live DMX going out and names who is driving it (an effect, a group master, Busk flash or strobe, AI Busk, Auto focus). Focus setup opens the fixture's focus tables. Movers get their pan/tilt limits here too: a fold-away editor above the controls, with a Sweep test, extra tilt points by pan, and copy from another fixture of the same type |
| Patch | Add fixtures (with a quantity, at adjacent addresses), mode, universe, start address, drag to reorder, invert pan/tilt, a chip showing each mover's limits (edited on the Control page), overlap and past-512 checks with Next free, a strip per universe |
| Groups | Ordered fixture groups, suggested groups, odd/even and left/right sub-groups, group intensity, master, colour, XY and fan, 12 built-in group effects with an editor, saved effects, tempo bar |
| Busk | The live busker screen for a large touch screen (see [Busker screen](#busker-screen)), with tempo from tap or live audio. The beat input (off, mic / line-in, PC audio) and its lock state sit in the top bar. AI DRIVES toggles sit under the groups, AI Busk's biases at the bottom of the centre zone, and the AI Busk and Now playing cards beside the masters. The centre zone fits a 1080p screen without scrolling |
| Venue | Room size in feet, room points (dance floor, stage, presenter, mirror ball), a 3D room view with live beams, aim targets, calibration and focus targets, per-fixture placement, a three-step pan/tilt calibration and a head jog, and the JSON brief AI Busk receives |
| Event | Save, Save as new, New and Open `.djevent` files with autosave and recovery; scenes (save current look, recall, update, rename, delete) |
| Output | Simulator, Art-Net or sACN with node IP and universe mapping, grand master, compact live monitors for both universes |
| Settings | This computer's setup, not changed during a show (added Dec 10): the Claude API key and design settings, Spotify sign-in (with Reconnect for when Spotify stops accepting the saved sign-in), the beat input device with meters, half/double feel and latency trim, Song prep (the song list, Prep all, Redesign all), and song learning (learn as songs play, Spotify crossfade, where song files are kept). Two columns on a wide screen |

**Not started yet:** cue lists, chases and playback faders (scenes store a fade time, but there is no fade engine yet), MIDI input, MIDI clock, Ableton Link and OS2L, USB DMX output, the ArtPoll discovery list in the app (the engine and simulator have ArtPoll), the X12 lamp commands with cooldown (special functions are only reachable through Unlock on the Control page), Auto Design's starter bank of looks, ambient/talk mode, the iPad remote, RDM, and the first-run wizard. Gobo shake simplification (a Shake checkbox, speed and a CW/stop/CCW rotate slider, PR #7) was closed without merging; the Control page still offers shake and rotation through each wheel's range menu.

**Build and download:** CI runs the engine and app tests and builds the Windows app side by side; after every merge to `main` that passes both, it posts the Windows build as one zip on a rolling `latest` release ([djrizzdmx-windows.zip](https://github.com/LHuman88/DJRizzDMX/releases/latest/download/djrizzdmx-windows.zip)). The iPad and macOS builds are paused in CI (since Dec 7) while work focuses on Windows; turning them back on is one line each in `ci.yml`.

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
- Current focus (Dec 2026): Windows first. The iPad and Mac code paths stay in the codebase (audio capture, file locations, permissions), but their CI builds are paused, so they may drift until they are switched back on.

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
- Hydro Beam X12, 18 ch: pan, pan fine, tilt, tilt fine, colour wheel, gobo wheel, prism 1, prism 1 rotation, prism 2, prism 2 rotation, strobe, dimmer, dimmer fine, focus, focus fine, frost, pan/tilt speed, special functions. The 14 ch mode drops the four fine channels. Focus defaults to 100% (255, and 65535 with the fine byte), so the beam is sharp from startup and after a reset. Still to verify on a real unit: which prism is linear and which circular, what "Open" means on prism and frost, and the gobo order on ADJ's unnumbered wheel drawing.
- All four profiles were checked against the manufacturer DMX charts and manuals (Dec 2): modes, channel order and ranges matched. The Hex-4's manual colour range is split into the 8 RGB fades its QRG lists. Each gobo slot carries a drawing key so the Control page shows the gobo as it looks in the manual.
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
| Audio in (mic / line-in / PC audio) | Beat and energy analysis for tempo, Auto Show and AI Busk | Must (v1) | BPM and beat phase, energy, low/mid/high bands, silence detection; works with any DJ setup. On Windows also "PC audio" (WASAPI loopback of an output device), so Spotify or DJ software on the same PC needs no cable |
| Ableton Link | Network tempo and phase sync | Should (v1) | Join a Link session for BPM and beat phase |
| OS2L | Beat and BPM messages from VirtualDJ | Should (v1) | Receive beat/BPM over the local network |
| OSC (UDP) | Remote control from TouchOSC, other apps | Could (v2) | Documented address space, e.g. /cue/go, /master/level |
| ADJ WiFLY / CHAUVET D-Fi | Proprietary 2.4 GHz wireless DMX | Via hardware only | Not something the software speaks: the app outputs DMX to a wired transmitter, which broadcasts. WiFLY and D-Fi are not compatible with each other |

## Functional requirements

The app needs seven capabilities: patch, control, program, play back, sync to music, run itself (Auto Show), and stay safe. Priorities use MoSCoW (Must / Should / Could) for v1. Status: **Done** (built and tested, not yet tried on the rig), **Partial**, or **Not started**.

| Area | Requirement | Priority | Status |
| --- | --- | --- | --- |
| Patch | Add a fixture from the built-in library, choose its DMX mode, set universe (1 or 2) + start address; warn on overlapping addresses. Two universes in v1, each mapped to its own output port (e.g. ODE Mk3 ports 1 and 2), with a DMX monitor per universe | Must | Done |
| Patch | Add several fixtures of one type at once, at adjacent addresses ("Name 1", "Name 2"); drag to reorder the patch; a "Next free" fix for clashes; edits go live only when the whole patch is valid, otherwise the engine keeps the last good patch and the problems are listed | Must | Done |
| Patch | Fixture groups (e.g. "Movers", "Uplights") and a visual stage layout for selecting fixtures. Groups are ordered (order drives chases, phase spread and fans), a fixture can be in many groups, starting groups are suggested from the patch, and odd/even and left/right sub-groups are one tap away (see Fixture groups and group effects) | Must | Done (the 3D venue view is the layout) |
| Patch | Invert/swap pan and tilt per fixture; pan/tilt soft limits per moving fixture (a min and max for pan and for tilt) so beams stay off the audience, enforced on the DMX output, in scenes and in aiming (see Pan and tilt limits) | Must | Done (swap not built) |
| Patch | Sweep test for limits: while trimming an axis, the fixture sweeps back and forth between that axis's limits so the user sees the travel on the real light | Must | Done |
| Patch | Tilt limits by pan: the allowed tilt range varies with the pan angle, e.g. tilt further down over the stage than over the crowd; simple pan and tilt ranges by default, extra points as needed, copy from another fixture of the same type. Edited on the Control page | Should | Done |
| Live control | Manual control page per fixture, generated from its profile: every channel of the current mode gets a control (fader, XY pad, wheel slot buttons with gobo drawings, range choices with an in-range fader, emitter mix), with its DMX address and a reset. Special functions, dimmer mode and dim curve sit behind an Unlock switch. A profile can override a derived control with `djrizz.controls` | Must | Done |
| Live control | Live output on every control: an amber tick or outline shows the value actually going out, and a "Live from …" line names the source (a group effect, a group master, Busk flash or strobe, AI Busk, Auto focus) | Must | Done |
| Live control | Programmer with attribute pickers: intensity, colour (RGB picker mapped to each fixture's emitters or colour wheel), position (XY pad), gobo, prism, focus, zoom, strobe | Must | Done |
| Live control | Simple gobo shake control: Shake checkbox, speed, CW/stop/CCW rotate slider | Should | Not merged (PR #7 closed); shake is in each wheel's range menu |
| Live control | Every slider has − and + arrow buttons that step it by one unit (hold to repeat): 1% for intensity, levels and the grand master, 1 DMX value for raw channels (the coarse byte on 16-bit channels), 1° for pan and tilt and for each end of a limit | Must | Done |
| Live control | Grand master, blackout, flash/solo buttons, per-group masters | Must | Done (solo not built) |
| Live control | Group control: set intensity, colour and position for a whole group at once; fan movers apart by real degrees (linear or mirrored V) around their shared centre, inside each head's limits; aim a group at one point in the room | Must | Done |
| Live control | Busker screen for a large touch screen: group masters, colour palette and position preset buttons, effect buttons, gobo, prism and frost pads (greyed out when the selection can't use a control), blinder, strobe and blackout on one screen (see [Busker screen](#busker-screen)) | Must | Done |
| Effects | Built-in effect engine: dimmer chase, colour chase, pan/tilt shapes (circle, figure-8, sweep) with speed, size, phase spread across a group | Must | Done |
| Effects | Group effects use the MagicQ/Titan vocabulary: waveform, cycle length in beats, size, spread per fixture (or "even" across the group), offset, wings, blocks and order (forward, reverse, centre-out, outside-in, random). Effects lock to the engine's tempo, run in the engine at the frame rate, layer latest-wins per attribute, have their own level, and can be saved to the event | Must | Done |
| Programming | Record scenes/presets (position, colour, gobo palettes) and cues; cue lists with fade/delay times; chases | Must | Partial: scenes save, recall and re-aim; fade time is stored but not played; no palettes, cue lists or chases |
| Playback | Playback buttons/faders that run cue lists and chases, with HTP for intensity and LTP for everything else | Must | Not started |
| Music sync | Tap tempo and BPM-locked chases/effects; MIDI clock input | Must | Partial: tap tempo and beat-locked effects done; no MIDI clock |
| Music sync | Audio beat detection (BPM and beat phase) from mic/line-in, and from PC audio (loopback) on Windows. Live beats drive the engine tempo and resync the bar on confident downbeats; the busk screen's Lock freezes it | Must | Done |
| Music sync | Now playing: show the current song from the Windows media session (any player, no sign-in), or from the Spotify Web API (adds playlist name and the next songs in the queue; works on iPad too) Settings are saved one write at a time so a refreshed Spotify sign-in is never lost, overlapping Spotify token refreshes share one request, and a refused sign-in says to reconnect in Settings. Spotify is asked only as often as needed and waits out a 429 (rate limit) as Retry-After says, with the song from Windows meanwhile | Should | Done (Spotify sign-in on Windows and Mac; iPad later) |
| AI Busk | Claude designs the whole song as a timeline (palette, a look per group for each kind of part, then every part in order with bars, level, ramps and accents), from the song, its learned form, the rig, the venue, and the operator's biases; the app plays it against the song's position and beat grid. Built-in looks when offline; designs saved per song. See "Beat sync, now playing and AI Busk" | Should | Done |
| AI Busk | Up-next design: the next song in the queue is designed ahead whenever the queue changes, so it plays its own design from its first bar (including through a Spotify crossfade) | Should | Done |
| Song prep | Learn each song while it plays (tempo, beat grid, downbeat, energy), time its sung form from synced lyrics, keep one `.djsong` file per song, and prep lyrics and designs for a whole playlist before the show | Should | Done |
| Music sync | Ableton Link and OS2L (VirtualDJ) tempo sync | Should | Not started |
| Auto Show | Live-audio autopilot: detects beat, energy, builds, drops and silence, and picks looks on 8/16/32-bar phrase boundaries. Operator controls: vibe, energy ceiling, colour lock, no-strobe and no-movement toggles, Hold, Next, accent pads. Manual control always overrides | Must | Partial: AI Busk covers this with built-in looks and live energy (Hold, Auto, Next, No strobe, No movement, AI master); no silence or speech mode, colour lock or accent pads yet |
| Auto Show | Music recognition and look-ahead with Claude: identify the current and upcoming tracks (by listening, or from a Spotify playlist on the PC) and have Claude choose vibe, palette and energy plan for Auto Show ahead of time. Optional and online-only: if the network or Claude is unavailable, Auto Show carries on from live audio alone | Should | Partial: from now playing and the Spotify queue; no recognition by listening |
| Auto Design | Generate an editable starter bank of about 30 looks from the patch (palette, mover position and movement, par effect, intensity, strobe rule), tagged by energy 1–5 and vibe (Chill, Party, Club, Ceremony) | Must | Not started |
| Ambient / talk mode | Dim and slow the show on silence or speech, for speeches and breaks | Should | Not started |
| Stage preview | Preview with virtual beams, for programming without the lights | Should | Partial: the 3D venue view draws each mover's live beam where it lands; no colour or gobo rendering |
| MIDI | MIDI learn plus ready-made templates for one or two popular pad controllers (e.g. Akai APC mini) | Must | Not started |
| Fixture library | Profiles for the four target fixtures in every DMX mode, stored as open JSON (Open Fixture Library format) so new fixtures can be added without code; checked against the manufacturer charts | Must | Done |
| Lamp control | Lamp on/off/reset commands for the discharge-lamp Hydro Beam X12, with a confirmation and a cooldown timer | Must | Not started (special functions reachable behind Unlock) |
| Remote | iPad as remote for the PC over Wi-Fi | Should | Not started |
| RDM | Discover fixtures and set address/mode remotely | Could | Not started |
| Events | Save and open an event file holding the patch, each fixture's place and orientation in the venue, the venue layout, output settings and scenes; autosave for crash recovery; copy between PC and iPad | Must | Done |
| Venue | Room model (walls, floor, ceiling, zones, room points) and per-fixture position and zero orientation, shown in a 3D room view | Must | Done |
| Venue | Calibrate each mover's pan and tilt zero in three poses (beam out of base, level out the front, level 90° clockwise), in degrees, with a head jog on the Venue page | Must | Done |
| Venue | Aim a fixture at a point in the room (walls, floor, ceiling, upper corners, room points) from its placement, using the natural solution (pan to face, tilt forward) so the same button always gives the same pan/tilt | Should | Done |
| Focus | Per-fixture focus tables entered by hand: throw distance against focus for the open beam at zoom narrow and (with zoom) wide, any number of rows, one offset per gobo and prism, no frost; copy from another fixture of the same type; auto focus every frame from where the beam lands | Should | Done |
| AI aiming | An AI designer that knows the room and the rig, points and fires fixtures at walls and the floor, and adjusts zoom and focus to keep gobos tight as beams move | Could (v2) | Partial: AI Busk gets the venue brief and aims movement at room targets; auto focus keeps gobos sharp; no auto zoom or wall paths yet |
| Licensing | No subscription or online licence check needed to perform; works fully offline (online features such as music recognition are optional extras) | Must | Done |
| Distribution | A Windows download posted automatically after every merge to `main` that passes tests | Must | Done |
| Later | Per-track scripted shows from analysed audio files; Serato/Engine/rekordbox integrations; LLM "describe the vibe" assistant; camera feedback with Claude, in this order: (1) setup check, flashing each fixture to confirm its address, wiring and DMX mode; (2) auto-calibration of fixture positions and pan/tilt mapping; (3) live critique and adjustment of looks, e.g. too dark, or beams in the crowd's eyes | Could (v2) | Not started |

## Busker screen

The Busk page is the live-show screen: everything needed to run a set without leaving it, sized for a 15–27" touch screen used standing in the dark, often with one hand on the DJ mixer. It follows the layout in section 9 of the lighting design manual (project files, `lighting-manual/lighting-design-manual.md`) and the busking pages of ChamSys QuickQ and Wolfmix WMX1: select a group, then tap content.

```
+--------------------------------------------------------------------------------------+
| 128.0 BPM ●●●○ [Off|Mic|PC] Locked  [TAP] [THE 1] [÷2] [×2]  [Fire now|On beat|On bar] [Lock] |
+-------------+----------------------------------------------+-------------------------+
| GROUPS      | LOOKS     saved scenes + [Save look]         | MASTERS                 |
| [All     ]  | COLOUR    12 swatches in their real colour    | Grand, one fader per    |
| [Movers  ]  | INTENSITY Full 75 50 25 Off                  | group with FLASH under  |
| [Pars    ]  | POSITION  Centre Fan Cross + room points     | it, Energy, FX size,    |
| [per model] | EFFECTS   Intensity: Pulse Chase Hit Sparkle  | FX speed ×2 ×1 ½ ¼      |
|             |             + its own speed ¼ ½ ×1 ×2 ×4     +-------------------------+
| AI DRIVES   |           Colour: Rainbow, Colour chase      | AI BUSK                 |
| [x] group   |             + chase colour picker            | Start/Stop, status,     |
| [x] group   |           Movement: Circle, Figure 8, sweeps | timeline, AI master     |
| [ ] group   | SPECIAL FX  saved AI effects + [New]         +-------------------------+
|             | AI BUSK BIASES 6 sliders, palette, style,    | NOW PLAYING             |
|             |           event, note for Claude             |                         |
+-------------+----------------------------------------------+-------------------------+
| [BLACKOUT] [PUNT LOOK] [RELEASE]   [STROBE hold][Latch][1 2 3 Hz][Unlock]  [FLASH hold] |
+--------------------------------------------------------------------------------------+
```

| Area | Requirement | Priority | Status |
| --- | --- | --- | --- |
| Layout | Tempo across the top, groups left, content centre, masters right, safety and flash along the bottom; same order every time. Compact pads (Dec 10): 44–52 px tall (about 11–12 mm on a 24" 1080p screen), flash and strobe 60 px; icon pads put the icon beside the label. The centre zone (looks, colour, intensity and position on one row, effects, special FX, biases) fits 1080p without scrolling, even with a dozen looks and a few special effects; it only scrolls on a smaller screen. Stacks into one scrolling column on an iPad in portrait | Must | Done |
| Groups | Tap a group to select it, hold to add it to the selection. Content and effects apply to the selected fixtures. Shows All plus the event's saved fixture groups (Groups page); with none saved, groups are built from the patch: All, Movers, Pars, one per model | Must | Done |
| Looks | One pad per saved scene, plus Save look; hold a look to rename or delete it (delete asks first). Optional quantise: fire now, on the next beat or on the next bar | Must | Done |
| Colour, intensity, position | 12-colour palette that drives both colour wheels and RGBAW mixing (dark fixtures come up so the colour shows); intensity steps; Centre, Fan and Cross for movers, plus one pad per venue room point (Venue page) that aims the selected movers there (placed movers that can reach it; a note says so when none can) | Must | Done |
| Effects | Pulse, Chase, Hit, Sparkle, Rainbow, Colour chase, Circle, Figure 8, Pan sweep, Tilt sweep, built on the engine's group effect library. Tap to start on the selection, tap again to stop. One effect per family per fixture. Phase Spread or Together. Movement effects skip fixtures without pan/tilt. Intensity effects have their own speed (¼, ½, ×1, ×2, ×4) on top of FX speed. Colour chase runs the colours the operator picks (2 to 8 from the palette, red and blue to start); changing them restarts a chase running on the selection | Must | Done |
| Beam: gobo, prism, frost | On the Colour effects row (Dec 10): Open, Gobo (each press steps to the next gobo on the wheel), Shake (a shaking gobo), Prism (in or out) and Frost (in or out), for the selected fixtures that have them. Values come from each fixture's profile (the same ones AI Busk uses); a pad lights when the whole selection shows it | Must | Done |
| Greyed-out controls | Controls that no fixture in the selection can use are greyed out and ignore taps: colour pads and colour effects need RGB or a colour wheel, intensity a dimmer or RGB, position pads, room points and movement effects pan and tilt, Gobo and Shake a gobo wheel (with shake slots), Prism and Frost a prism or frost channel. With only pars selected, movement and beam controls are greyed out | Must | Done |
| Special FX | Effects made with AI (see [AI special effects](#ai-special-effects)): one pad per saved effect that starts it on the selection and stops it on a second tap; hold for Refine, Rename and Delete; New opens the generator | Should | Done |
| Music | AI Busk and now playing on the same page (the Music page is gone): under the masters on wide screens, after them in portrait. The beat input and lock are in the top bar, AI DRIVES under the groups, biases in the centre zone. Song prep and beat, Spotify and Claude setup are on the Settings page | Must | Done |
| Speed | The screen stays responsive with a big song library: each music card redraws only when what it shows changes (not on every engine or audio frame), the setup hash behind design keys is worked out once per change, and Song prep shows 25 songs with Show all. The Settings page keeps its cards the same way | Must | Done |
| Masters | Grand master; a fader per group (the same group master as the Groups page; masters multiply); Energy (one fader that scales effect size and switches half/normal/double speed); FX size; FX speed ×2, ×1, ½, ¼ | Must | Done |
| Tempo | Tap tempo (first tap is the 1, later taps set BPM and pull the beat onto the tap), "This is the 1" resync, ÷2 and ×2, a 4-dot beat indicator. Shares the engine's beat clock with group effects. When live beat detection is locked it sets the tempo and resyncs the bar on downbeats, and the tempo bar shows that audio is in charge; Lock freezes it | Must | Done |
| Flash and strobe | Flash per group and for the selection, momentary (held only while pressed, multi-touch). Strobe is hold-to-fire with an optional latch, 1–3 Hz by default; faster rates (up to 10 Hz) only after a long-press on Unlock, per photosensitive-safety guidance | Must | Done |
| Safety | Blackout and Punt look (warm white 70%, centred, all effects, flashes and strobe off, masters restored) always work, even when the screen is locked. Lock makes every other pad and fader ignore touches. Blackout always wins over flash | Must | Done |
| Next | Aim presets for walls, ceiling and corners as position pads; mini stage view; phrase quantise; MIDI learn for every pad and fader; AI Busk pause and "now playing" in the tempo bar | Should | Not started |

**How it works.** Busk effect pads start the engine's beat-clocked group effects on the selected fixtures (one effect per family per fixture), with FX speed and Energy setting the cycle length and FX size and Energy setting the effect level. Group faders are the engine's group masters. Flash and strobe are a small layer in the engine (`SetBusk`) applied after effects, so they always win; grand master and blackout still apply after that. Release and Punt stop every effect, including ones started from the Groups page.

## Events, venue model and AI aiming

An **event** is one gig: the rig as patched for it, the room, how to reach the DMX node there, and the looks built for it. Saving an event and opening it on another night (or on the iPad) must bring back everything except the live programmer.

**What an event file holds**

| Part | Contents |
| --- | --- |
| Header | `format: "djrizzdmx.event"`, `schemaVersion`, `savedBy` (app name and version), event id (random 128-bit), name, notes, created and modified times (UTC, ISO 8601) |
| Fixtures | For each fixture: id, label, profile key, DMX mode, universe, start address, pan/tilt invert, optional pan/tilt limits, and an optional venue placement (below) |
| Output | Protocol (simulator, Art-Net, sACN), node IP, universe-to-port mapping |
| Venue | Name, units (always metres in the file; the app shows feet), axis convention, surfaces, zones, and optional room `points` (dance floor, stage, presenter, mirror ball). Files without points get the defaults |
| Scenes | Id, name, fade time, and per-fixture looks: intensity, colour, pan/tilt, an optional aim target in the room, raw channel values (gobo, prism, zoom, focus and so on) with fine bytes |
| Groups | Optional. Id, name and the ordered list of member fixture ids. Members missing from the patch are skipped on load |
| Effects | Optional. Saved group effects: id, name, the group it was made for, and the effect spec (see Fixture groups and group effects) |
| Fixture calibration | Optional `fixtureCalibration`: a copy of the focus models for the event's fixtures. Opening the event on another computer fills in fixtures that computer has no calibration for, and never overwrites its own (see [Focus model and auto focus](#focus-model-and-auto-focus)) |
| Extensions | Anything this version doesn't recognise, kept and written back unchanged |

**File format best practices**

- One UTF-8 JSON file per event, extension `.djevent`, pretty-printed so it diffs and can be read by hand or by an AI. It may become a zip container later if events carry pictures (venue photos, a floor plan); the `format` tag would change with it.
- Schema history: 1 is the first release; 2 adds optional per-fixture pan/tilt `limits`; 3 (Dec 10) lets those limits carry a `tiltCurve` (tilt limits that vary with pan). Older files open unchanged. The bump makes an older app refuse a file with limits instead of quietly dropping them, since losing a safety limit without a word is worse than asking for an update.
- Groups, saved effects, room points, AI special effects (`specialEffects`) and the fixture calibration copy were added without a schema bump (the current schema is 3): they are optional top-level keys, and an older app keeps unknown keys and writes them back, so nothing is lost if it saves the file.
- Every file names its format and schema version. The app upgrades older files step by step through a chain of migrations (schema n to n+1) on open, and refuses files from a newer schema with a clear "update the app" message instead of guessing.
- Unknown fields are kept and written back, so a file saved by a newer minor version or a plug-in doesn't lose data when an older app saves it.
- Saves are atomic: write a temporary file, then rename it over the old one, keeping the previous version as `.bak`. A crash or full disk mid-save can never leave a half-written event.
- Autosave a recovery copy a couple of seconds after every change and when the app goes to the background or closes; on start, restore it (including whether it had unsaved changes).
- Fixtures are referred to by stable ids, not by address, so scenes survive re-addressing and mode changes. Profiles are referenced by key; a later version should embed any custom (non-built-in) profiles so the file opens on a device that doesn't have them.
- Files load with structural validation that names the bad field (for example `fixtures[2]`), then the patch is validated against the fixture library before anything changes on the rig.
- Storage: Documents/DJRizzDMX/Events on PC and Mac; the app's Documents folder on iPad, shared in the Files app, so events can be moved between devices with the Files app, AirDrop or a USB stick.

**Venue coordinate system**

- The file and the geometry work in metres, so the format and the maths stay the same everywhere; the app shows and takes every length in feet (1 ft = 0.3048 m), converting at the screen. A metric display could later be an app setting without touching files. A new event starts as a 30 × 40 ft room, 12 ft high, with the back wall 3 ft behind the DJ.
- Origin on the floor at a reference point, by default the front centre of the DJ booth.
- +X is to the DJ's right when facing the room, +Y is forward from the DJ into the room, +Z is up.
- Surfaces are flat rectangles (corner plus two edge vectors) tagged floor, wall, ceiling, stage, screen or other, so "the back wall" or "the floor" can be found by meaning. A box room (width, depth, height, distance from the DJ to the wall behind) generates floor, ceiling and four walls; any other shape can be described surface by surface.
- Zones are boxes tagged audience, stage or keep-out (a mirror, a doorway, the head table), for future safety rules such as keeping beams out of audience eye level.
- Room points are named X/Y/Z points in feet from the DJ origin, edited on the Venue page, each with an Aim button. Defaults: dance floor in the middle of the room, stage to the DJ's left, presenter to the DJ's right at chest height, mirror ball over the dance floor 2 ft below the ceiling. Resizing the room keeps them. The mirror ball (0.2 m radius) and presenter (0.3 m) are objects in the air, so a beam aimed at one stops there, and focus uses the throw to the object, not the wall behind it.
- Aim test points come from the venue: floor and ceiling centres, the centre of each wall, the four upper corners (where two walls meet the ceiling; needs a box room) and the room points.

**Fixture placement (each fixture's "zero")**

| Field | Meaning |
| --- | --- |
| Position X, Y, Z | Where the pan and tilt axes cross, entered in feet (stored in metres) |
| Zero heading (yaw) | The venue direction the fixture's front faces, clockwise from above like a compass: 0 into the room, 90 to the DJ's right, 180 towards the DJ |
| Mounting (pitch, roll) | Upright on the floor or a stand (0, 0), hung from a truss or T-bar (roll 180), or any custom angle (pitch tips the front up or down) |
| Zero azimuth (pan zero) | The pan value at which the head faces the fixture's front, so a beam tilted forward travels along the zero heading |
| Zero tilt | The tilt value at which the beam points straight out of the base (straight up when upright, straight down when hung) |
| Pan and tilt range | Total mechanical travel across the DMX range (540 or 630° pan and 270° tilt on the ADJ movers) |
| Pan and tilt reversed | Set when the fixture moves the other way from the convention |

With these numbers the app can turn any point in the room into pan/tilt and back, and find where a beam lands and how far it travels.

**Calibrating a mover in the venue**

- Pan zero and tilt zero are entered in degrees from the start of travel, the same numbers the Control page shows (the file still stores 0–1, so this needed no schema change).
- Set heading and mounting from how the fixture is rigged, then run three steps, each reading the head's current position: (1) **Beam out of base** sets tilt zero; (2) **Level, out the front** sets pan zero and works out which way tilt runs; (3) **Level, 90° clockwise** works out which way pan runs. This works for upright and hung fixtures. **Check: point along heading** confirms the result.
- Each placed mover has a **Head** box on the Venue page (pan and tilt sliders with 1° arrows, the degree and DMX coarse/fine readings, a Light switch and Centre), so calibration doesn't need the Control page. The same pad sits on the 3D view for the selected mover.
- Aiming uses the natural solution: pan turns from pan zero to face the target and tilt leans forward. The flipped solution (pan 180° the other way, tilt backwards) is used only when the natural one is outside the travel or the limits. So the same aim button always gives the same pan/tilt, and calibration errors aren't doubled by going the long way round. Smooth moves that start from a known position (scene recall, AI Busk) still take the shortest move.

**Pan and tilt limits**

Each moving fixture can have soft limits that keep the head inside a safe area, typically to keep a beam out of the crowd's eyes. They belong to the fixture as rigged, not to a scene. Since Dec 10 they are set on the Control page, in a fold-away card above the fixture's controls, so the operator trims them next to the pan/tilt pad while watching the head; the Patch page shows a chip with each mover's limits.

- Today: one range for pan (min, max) and one for tilt (min, max), so the allowed area is a rectangle. Shown and stepped in degrees from the start of the travel, using the fixture's travel from its venue placement or the factory figure (540° pan, 270° tilt).
- Units: the same 0–1 values as the pan and tilt controls, before the patch's pan/tilt invert, so the limits line up with what the controls show. In the file: `"limits": {"pan": [min, max], "tilt": [min, max]}` on the fixture, left out when the fixture is unlimited.
- Enforced in the engine on every frame, whatever asks for the position: the programmer, a recalled scene, a raw value typed on the pan or tilt channel, or (later) effects and Auto Show. An axis nobody has set rests at its default and is clamped too, so a limited head never sits outside its limits.
- The controls clamp as well, so the XY pad dot stops at the edge, and the pad shades the area the head may not enter.
- Aiming at a point in the room only picks pan/tilt solutions inside the limits; if neither way round fits, the point counts as out of reach.
- Sweep test while trimming: each axis has a Sweep button that moves the real head back and forth between that axis's current limits, so the user sees on the light how a trim changes the travel. It runs at a moderate, steady 120°/s (each pass takes at least 0.8 s) and pauses 0.4 s at each end so the head arrives and the end point is easy to judge. It follows the limits live as they are trimmed. The other axis holds where it is, and a dark fixture is opened to 50% so the beam shows (grand master and blackout still apply). The fixture's own programmer settings are not changed: stopping the sweep, turning the limits off, switching fixture or leaving the Control page puts the head back where it was. One sweep runs at a time. A running group position effect on the same fixture would override it.

**Tilt limits by pan** (added Dec 10): for different pan angles, different tilt limits. For example, allow the beam down onto the floor while it points at the stage, but keep it above head height while it points at the dance floor.

- Simple by default: one pan range and one tilt range. **Add tilt point** adds a point at the head's current pan with the current tilt range; each point has a pan slider, a tilt range and a delete button. With any points, the flat tilt range is replaced by the points.
- Everything that checks limits asks one question: "what tilt range is allowed at this pan?" Between points the answer is a straight line; beyond the first and last point it holds that point's range. The renderer, the controls, the pad drawing and aiming all use it.
- Clamping picks the pan first, then the tilt within the range allowed at that pan.
- Stored with the limits as `"tiltCurve": [{"pan": p, "min": a, "max": b}, …]`, sorted by pan. Files with it are schema 3, so an older app refuses them instead of ignoring the curve.
- **Copy limits from** lists the other fixtures of the same type that have limits, and copies the pan range, tilt range and points in one tap.
- Later still, limits could be drawn in the venue instead (for example "never below 6.5 ft over the audience zone"), and turned into curves per fixture from its placement.

**AI aiming (future, v2)**

The goal is a designer, driven by Claude, that knows where the walls, floor and fixtures are and can point and fire fixtures to build effects. For example: put a tight gobo on the front wall, pan it across the wall and down onto the dance floor, and keep it sharp and the same size the whole way.

- Aim by place, not by number: scenes and effects store targets as points or paths on venue surfaces, and pan/tilt is worked out per fixture from its placement. A look keeps working when a fixture is rigged somewhere else next week. (The event file already stores an optional aim target per look, and recall re-aims from it.)
- Auto zoom: from the throw distance to the hit point, set the beam angle that keeps the spot the requested size (spot diameter = 2 × distance × tan(beam angle ÷ 2)), within each fixture's zoom range (Focus Hybrid 2–24°, Hydro Spot 1 12–23°).
- Auto focus: built (Dec 5). See [Focus model and auto focus](#focus-model-and-auto-focus). The model is stored per physical fixture rather than in the placement, so it carries between venues.
- Hydro Beam X12 has a fixed 2° beam and focus only; Freedom Par Hex-4 has no movement, but its position and heading still let the designer know which wall it washes.
- Paths: move along a surface at constant speed (feet per second on screen, metres per second in the model), not in DMX units, so a sweep looks even whether the wall is near or far; split a wall-to-floor move at the corner.
- Safety stays in charge: never aim into an audience zone below eye level (about 6.5 ft) or into a keep-out zone, respect pan/tilt soft limits and the strobe cap, and never touch special-function channels.
- Claude's role: it gets a compact description of the venue, the placements and each fixture's capabilities, and returns targets, paths, gobo and colour choices and timing; the app's geometry turns those into DMX. Claude never writes raw DMX.
- Later: camera feedback to check that beams land where the model says, and to correct calibration.

## 3D venue view

The Venue page shows the room and the rig in 3D (added Dec 5), replacing the top-down plan.

- A cut-away box room (near walls see-through), a floor grid every 2 ft, zones, the DJ point and room dimensions. Drag to orbit, pinch or scroll to zoom, two fingers or right-drag to pan; presets for 3D, Top, DJ and Front, plus Fit.
- Each placed fixture shows its base and heading arrow. Movers show their live beam where the head really points: bright when lit, dashed when dark. Tap a fixture to select it; its card on the side scrolls into view.
- **Aim targets** (cyan) at the aim test points. With a mover selected they aim that mover; with none selected they aim every placed mover. Tapping any wall, the floor or the ceiling aims the selected mover there and leaves a target to tap again.
- **Calibration targets** (amber) 1, 2 and 3 show where the beam should point for each pan/tilt calibration step; jog the beam onto one and tap it to save that step.
- **Focus targets** (F, behind a Focus layer toggle) beside each aim point the selected mover can reach, with the throw distance. Tapping one aims there and opens focus calibration for that throw.
- **Move mode** drags the selected fixture across the room at its height, snapping to ½ ft.
- **Venue brief:** the engine's `VenueBrief` describes the room, surfaces, aim points, room points and each fixture's position, mounting, heading, reachable aim points (inside its limits) and throw to each surface, in metres. Every AI Busk request includes it, and the Venue page shows the exact JSON.

## Focus model and auto focus

Each physical fixture with a focus channel (Focus Hybrid, Hydro Spot 1, Hydro Beam X12) can have a focus model, so gobos stay sharp wherever the beam lands, through effects and AI Busk. Added Dec 5.

- **Model (tables entered by hand, Dec 10):** each fixture has an open-beam table of throw distance against focus for zoom narrow, and on fixtures with zoom a second table for zoom wide. Each table holds as many rows as the operator wants. Between rows focus is interpolated in 1/d (a lens moves about f²/d to stay sharp at distance d), and past the ends it follows the end segment; one row is a fixed focus. Between narrow and wide, the zoom blends the two tables. Each gobo and prism gets one simple offset added to the open-beam focus (left out means no change). Frost is not modelled. Older saved points are turned into table rows on load.
- **Auto focus in the engine:** every frame, for each fixture with a model and a placement, take the head position after effects, busk and limits, raycast to where the beam lands, read zoom and what is in the beam from the live channels, and write focus (with the fine byte on the Hydro Beam). If the beam leaves the modelled room the last focus holds. A per-fixture trim nudges it on the night, and auto focus has an on/off switch per fixture. The Control page's focus slider shows "Auto focus" as its driver.
- **Focus tables:** open from **Focus setup** on the Control page, **Focus** on the Venue page, or an F target in 3D. The panel has aim chips for the venue aim points (each shows its throw; the back wall behind the DJ is never offered), beam chips (open, a gobo or prism, zoom narrow or wide), focus and zoom sliders with what the table says for this throw, and the tables themselves: type distance (ft) and focus (DMX) into rows, **Add row**, or **Capture** the current throw and focus. Offsets: **Try** puts the gobo or prism in the beam, **Capture** stores the focus difference from the open beam, or type it. A fixture with no placement takes a measured throw. Auto focus turns on with the first row.
- **Storage:** with the fixture, not the event: `fixture-calibration.json` in the app's settings folder (atomic, with `.bak`), keyed by fixture id. A model only applies to the profile it was measured on. Events carry a copy for other computers (see the event file table). **Copy table from** copies the tables and offsets from another unit of the same type (asking first if this fixture already has rows); **Forget all** clears them.
- Still to check on the rig: how many rows each lens needs. More rows only make the interpolation follow the lens more closely.

## Fixture groups and group effects

A **group** is an ordered list of fixtures controlled as one. Order is deliberate: chases start at the first member, a fan runs from the first member to the last, and wings mirror around the middle. A fixture can belong to many groups. The design brief is the lighting manual's "Fixture groups" and "The effect engine" sections (in the project files, `lighting-manual/lighting-design-manual.md`).

**Groups page**

- Groups list (drag to reorder), **New group**, **Suggest groups** (one group per model with two or more units, Movers when more than one moving model is patched, and All).
- Members in order, drag to reorder, add and remove fixtures; one-tap odd, even, left and right sub-groups saved as new groups.
- Control together: intensity, group master (scales intensity after effects), colour swatches (pars mix, wheel fixtures snap to the nearest slot), one XY pad for all movers, fan pan and fan tilt in degrees with a mirror (V) switch, reset group.
- Group effects: built-in effect buttons, running effects with a level fader, edit and stop, an effect editor for every parameter, and saving an effect to the event.
- Tempo bar: BPM with step arrows, Tap, Sync bar, Stop all FX.

**Effect engine** (`packages/dmx_engine/lib/src/effects`, pure Dart, reusable by the busker screen and AI Busk)

| Parameter | Meaning |
| --- | --- |
| Attribute | Intensity (between Low and High), Colour (through a palette, stepping or fading; empty palette is a rainbow), or Position (a shape around each head's current position) |
| Waveform | Sine, triangle, ramp up, ramp down, square (chase; on-time is one step by default), random (sparkle) |
| Shape | Circle, figure-8, pan sweep, tilt sweep |
| Cycle | Length of one cycle in beats (1/4 beat to 32 beats) |
| Size | Position: pan and tilt swing in real degrees, so mixed fixtures move the same amount |
| Spread | Degrees each fixture (or block) lags the one before: 0 together, 180 alternate, 360 ÷ N one even wave. "Even" fits one cycle to whatever group it runs on |
| Offset | Starting phase of the whole effect, to interlock two effects |
| Wings, blocks, order | Mirrored parts, neighbours moving as one, and forward, reverse, centre-out, outside-in or seeded random order |
| Level | How much of the effect is applied: intensity and colour crossfade from the programmer value, position scales the size |

Rules:

- Effects run inside the engine isolate on every 40 Hz frame, on a **beat clock**. Changing tempo never makes an effect jump; Tap sets the tempo and lands the beat, Sync bar makes now a downbeat. Beat detection and MIDI clock only need to feed the tempo and resync commands.
- Layering: programmer, then effects (latest started wins per attribute), then group masters, then the grand master and blackout.
- Starting an effect on a group replaces the group's running effect on the same attribute, so a colour effect and a movement effect run together but two colour effects don't fight.
- Position effects respect pan/tilt limits by shrinking the shape and moving its centre inside the limits, so a circle near a limit stays a circle instead of flattening against the edge. The renderer still clamps every value as a backstop.
- Effect specs are plain JSON with tolerant parsing (unknown keys ignored, values clamped, unknown names refused), so Claude can write them for AI Busk.
- Built-in effects with stable ids: pulse, breathe, dimmer-chase, centre-out-chase, alternate, sparkle, rainbow, colour-chase, circle, figure-8, pan-sweep, tilt-sweep.

## Beat sync, now playing and AI Busk

Added Dec 4, 2026; updated through Dec 8. The app listens to the music, knows which song is playing and what's up next, learns each song's form, and can have Claude design the lights for each whole song.

**Beat detection** (`packages/dmx_engine/lib/src/music/beat_tracker.dart`)

- Sources: microphone or line-in on every platform; "PC audio" on Windows (WASAPI loopback of any output device, so Spotify or DJ software on the same PC is heard with no cable). iPadOS cannot capture other apps' audio, so the iPad uses its mic or a line-in interface. Native code: `app/windows/runner/audio_capture.cpp` and the `DjrizzAudio` class in the iOS `AppDelegate.swift` and macOS `MainFlutterWindow.swift`, on the `djrizz/audio` channel.
- Method: bass-weighted spectral-flux onsets, tempo from autocorrelation over the last 8 s (75–170 BPM, gently preferring 90–140, with hysteresis so the tempo holds through breakdowns), beat phase from a comb filter, then a phase-locked beat grid that predicts beats. Downbeat guessed from where the bass is strongest in the bar.
- Outputs: BPM, confidence (shown on the Settings page's Beat input card, with the lock state in the busk screen's top bar; "Locked" from 20%, where steady music scores 30–80% and noise, speech or random hits stay under about 12%), beat phase and count, downbeat, energy (short vs long-term loudness and bass, 0.5 = the track's normal level), bass/mid/high meters, silence. Half-time / double-time switch and a latency trim (default 60 ms) shift the grid.
- Lock (reworked Dec 7): gained at confidence 0.2 plus a repeated tempo, then held until confidence stays under 0.1 for 6 s (or drops sharply with an erratic tempo), and lost at once on silence. While locked, a half, double or 2:3 tempo must repeat for 3 s before it takes over. Tempo and confidence are scored at the beat, 2 beats and a bar, so syncopated grooves lock too. Onsets come from quarter-octave band flux; tempo is refined on the bar-length lag, phase is searched to a quarter frame, and onset lag is calibrated (12 ms). On iPad the mic runs in measurement mode so iPadOS doesn't apply auto gain or cut the bass.
- Tested on a bench of 60 synthetic "real music" cases (house, pop, hip-hop, breakbeat, dembow at 88–165 BPM, with sloppy timing, room echo and noise): locked 100% of the time on line-in and 99.6% through a room mic, the right tempo in nearly every case, beats within about 12 ms of the kick, and noise, speech and crowd never lock. Real-room accuracy still needs testing at a gig.
- Integration: `MusicController.beats` (one event per beat, downbeats marked), `state`, `beatPosition` and `isLocked`. Effect engines and the busker screen drive their tempo from these (e.g. `rig.setTempo(bpm)` and `rig.resyncBeat()` on downbeats when locked).

**Now playing**

| Source | What it gives | Setup | Platforms |
| --- | --- | --- | --- |
| Windows media session (`GlobalSystemMediaTransportControlsSessionManager`) | Title, artist, album, playing/paused, position, for Spotify's desktop app and most players | None | Windows |
| Spotify Web API (`/me/player/currently-playing`, `/me/player/queue`, playlist name) | The above plus playlist name and the next songs in the queue (for designing ahead), on any device playing on the account | Lee registers a Spotify app (Client ID) with redirect URI `http://127.0.0.1/callback`, then presses Connect Spotify once | Windows, Mac (iPad sign-in later) |

- Spotify rules as of 2026: sign-in uses Authorization Code with PKCE; redirect URIs must use a loopback IP (`localhost` is refused). Since February 2026, development-mode apps need the app owner to have Spotify Premium and allow 5 users. Playlist contents are only readable for playlists the user owns or collaborates on, so look-ahead uses the queue instead.
- Spotify's audio features and audio analysis endpoints (tempo, energy, sections) are not available to apps created after November 27, 2024, so tempo and energy come from local beat detection and song knowledge from Claude.
- Up next: when Windows and Spotify report the same song with different artist strings (Windows may give only the first artist), a matching title and first artist counts as the same song, so Spotify's copy with the queue wins. If Spotify's queue comes back empty (common for playback resumed from an earlier session), up next falls back to the album's or the user's own playlist's order, unless shuffle is on. The playing song at the front of Spotify's queue is skipped, and a failed queue call keeps the last known list.
- Spotify rate limit: Spotify caps the calls an app makes in a rolling 30 s window and answers 429 past it. Windows is read every 2 s (every second near a song's end); Spotify every 10 s, 5 s after Windows shows a different song, or every 2 s near a song's end when Windows can't see the song. The queue is read once per song and at most every 30 s, and a playlist's name once (even when Spotify refuses it). On a 429 no Spotify call is sent until Retry-After has passed (30 s doubling to 10 minutes when it doesn't say); meanwhile the song comes from Windows, the up next already known stays, and Now playing says until when.
- Song clock: Windows only updates its media position on play, pause or seek, so the Windows runner carries it forward from its `LastUpdatedTime`; Spotify's `progress_ms` is dated at the middle of its own request. When both report the same song the local Windows clock is used unless they disagree by more than 3 s, and small poll jitter is smoothed. Song checks run every 4 s, and every second near a song's end.
- Crossfade: the player's crossfade (Spotify's is often about 5 s) is detected at each song change from where the next song began on the outgoing song's clock (median of the last 5 changes, skips ignored, saved), or set by hand (Off, or 2 to 12 s) on the Settings page.

**AI Busk** (`packages/dmx_engine/lib/src/ai/`, `app/lib/ai/`)

- When a song starts, AI Busk plays a saved design for it if there is one (Claude is called once per song), or built-in looks generated from the biases, and asks Claude in the background. Claude's design replaces the built-in looks when it arrives (a few seconds on the "Fast" setting). A design that loads mid-song starts at the part playing now.
- Request: Claude Opus 5.5 (`claude-opus-5-5`) over the Messages API with structured outputs (a JSON schema), effort `low` (Fast) or `medium` (Thorough), and server-side refusal fallbacks. Claude gets the song (title, artist, album, duration, playlist, up next), its song map when known (below), the rig as the operator's fixture groups plus one group per model for ungrouped fixtures (capabilities only: no DMX, no special channels), the venue brief, safety limits, live BPM and energy (left out when designing ahead), the biases, and the last 3 design summaries so back-to-back songs differ.
- Design: a palette of 2–6 colours; one section per kind of part (intro, verse, chorus, build, drop, breakdown, bridge, outro), each with an energy 1–5, an accent on entry and a look per group: intensity pattern (steady, pulse, chase, alternate, breathe, sparkle), colour mode (static, chase, alternate, beat step, fade), movement (circle, figure-8, pan/tilt sweep, fan, ballyhoo) around a venue target (floor, walls, ceiling, corners, room points such as the mirror ball), strobe, gobo, prism, zoom, frost. Every group gets a look in every section: one Claude left out borrows from the nearest section that has one, so no light goes dark on a song change.
- **Whole-song timeline:** Claude also returns every part of the song in playing order as cues: which section look, length in bars, a label ("verse 2", "final chorus"), level, ramp (up through builds, down into breakdowns), an accent on the first beat and a colour shift for repeats, adding up to the song's length.
- **Out-of-date designs (Dec 10):** a saved design is keyed by the song, the biases and a hash of the setup: the patch (fixtures, modes, addresses, limits), placements, the venue and group membership. Any change there makes every saved design out of date. An out-of-date design still plays at once when its song comes up, while Claude redesigns it in the background; Song prep shows it as out of date.
- Validation: unknown groups dropped, numbers clamped, beat lengths snapped to musical divisions, strobe or movement stripped when not allowed (strobe becomes a flash). Claude never writes DMX.
- **Playback against the song:** the player maps the song position (from the song clock) to a bar in the timeline and changes cue on the planned bar. On a learned song the timeline is first fitted to the song (`fitTimeline`): cue starts move onto measured part starts within about two bars, the cues between are spread in proportion, every start lands on a learned downbeat, and it copes with Claude counting at double or half tempo. On an unlearned song, a change heard in the audio within 4 bars nudges the timeline for the rest of the song, but never holds a change back. Cue changes get the same latency trim as the beat grid.
- Fallbacks: no song position, beats carry the timeline; no timeline (built-in looks or an old saved design), sections follow live energy and the song's form, stepping through sections in order on phrase starts and on the free-running beat clock when there is no audio. A saved design with no timeline counts as out of date: it plays at once while Claude makes a whole-song plan.
- Look-ahead: the up-next song is designed whenever the queue changes and when AI Busk starts mid-song; requests are shared by cache key, so a song that starts while its look-ahead is in flight joins it. With a crossfade, AI Busk switches to the next song's design at the start of the crossfade, on that song's own clock.
- Operator: Start/Stop, hold a section, Auto, Next, No strobe, No movement, AI master, Redesign, and **AI DRIVES** toggles under the busk screen's groups, one per AI Busk group: turning a group off while AI Busk runs hands it back to the operator at once (its fixtures return to their own looks and busk pads, and AI Busk's output for them is dropped), while the other groups stay AI driven. Turning it back on gives it back. The AI Busk card shows a timeline view: NOW (the part's colours and bar), NEXT with a countdown in bars and seconds, a scrolling strip of the song's parts (coloured by look, height by level, ramps as slopes, hits marked, a fixed playhead), and the next three parts. When there is no timeline it says why.
- Safety: strobe is done on the dimmer and never faster than 3 flashes per second (the fixtures' own strobe channels have no published rate); colour wheels change at most every 2 beats; protected channels are never written; movement centres on venue targets through each fixture's placement.
- Biases (saved on the device): Energy (chill–intense), Movement (still–busy; 0 = movers stay still), Colours (one–rainbow), Strobe (none–lots; 0 = none at all), Change rate, Beams vs texture, Palette lean (auto, warm, cool, neon, pastel, brand colours), Style (auto, elegant, party, club, rock), Event (party, wedding, club, corporate, birthday), and a free-text note for Claude. They sit at the bottom of the busk screen's centre zone: six sliders in three columns, then palette, style, event and the note on one row.
- Needs a Claude API key from console.anthropic.com, entered on the Settings page (or `ANTHROPIC_API_KEY`). Stored on the device only, in the app's settings folder (`%APPDATA%\DJRizzDMX\settings.json` on Windows), not in event files. Without a key AI Busk runs on the built-in looks.
- Today AI Busk sends its looks straight to the engine as the live look for its fixtures and puts the manual looks back when stopped; the Control page shows those fixtures as "Live from AI Busk". Still to do: map the plan onto the group effect engine so AI Busk becomes one layer under manual control, with an "AI pause" on the busker screen.

**Song learning and song files** (`packages/dmx_engine/lib/src/music`, `app/lib/music`)

- **Sung form from lyrics:** synced lyrics from LRCLIB (free, no key) give the sung form with times: intro, verses, repeated choruses, instrumental breaks, outro. No lyric text is stored or sent to Claude.
- **Learning while it plays:** with Beat input on, each song's tempo, beat grid and energy (every 0.25 s) are learned against the song's position. Every locked beat is placed by its own audio time and the tempo is a straight-line fit through them (within a few hundredths of a BPM); the bar's first beat is where the energy changes most, with the tracker's bass guess only breaking ties. Partial plays add up and a song counts as learned at 80% heard. Its energy is cut into 4-bar phrase parts (intro, build, high, breakdown, outro).
- With a crossfade, the outgoing song is cut where the next one began, and the incoming song's first crossfade + 0.5 s (and its beats for 3 s more) are skipped. Learning a playlist is best with crossfade off in Spotify, switched back on for the show.
- The song map (lyrics form plus learned data) goes to Claude with every request, with instructions to put cue boundaries on it. When a song becomes learned, or its grid moves, it is designed again automatically. Songs that aren't learned behave as before.
- **Song files:** one `.djsong` JSON per song in `Documents/DJRizzDMX/Songs` (`Documents/Songs` on iPad), holding the map and up to 6 designs (one per rig and biases). Versioned, saved atomically, and found by content, so they can be renamed, sorted into sub-folders or copied between machines. The song map has no rig in it: a song designed for another rig passes its palette, section energies and timeline shape (`songIdentity`) to the new design, so it keeps its character on new fixtures. Older designs in `ai-busk-designs.json` still play.
- **Song prep card** (Settings page): learning progress ("Learning now: … · 45% heard") and a list of saved songs, the playing and up-next songs, or a Spotify playlist, each with its state (Learned, Heard %, Lyrics timing, No lyrics found, Not learned) and design status. The list shows 25 songs, with Show all for the rest. Prep all / Redesign all looks up lyrics and designs a whole playlist without playing it; a per-song reset asks to confirm. Spotify only plays in real time, so learning a playlist means playing it through. The learning switch and crossfade are on the Settings page.

## AI special effects

Added Dec 10. The operator describes an effect in words ("a slow red wave across the movers that flashes white on the 1"), Claude writes it, the operator tests it live, refines it as often as needed, and saves it under a name.

- Open from **New** in the Busk page's SPECIAL FX section, or **Refine** on a saved effect's hold menu. Needs the Claude API key.
- Request: Claude Opus 5.5 (`claude-opus-5-5`) with structured outputs and server-side refusal fallbacks, like AI Busk. Claude gets the description, the selected fixtures (label, model, whether they move, how they make colour), the live BPM, and when refining the current effect plus the feedback.
- An effect is up to 4 layers of the engine's group effects: intensity, colour (with its own palette), position (circle, figure 8, sweeps, or a custom path of up to 64 pan/tilt points), each with its waveform, cycle in beats, size, phase spread and width. Validation drops unknown or empty layers, clamps numbers, keeps square or random intensity at half a beat or slower, and caps movement at 180° pan and 120° tilt. Pan/tilt limits still apply.
- **Test** runs the draft on the busk selection; **Refine** sends feedback; **Undo** goes back a version; **Save** names it. Saved effects are stored in the event (`specialEffects`) and each gets a pad in SPECIAL FX that starts it on the selection.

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
- Lengths in feet throughout (room size, fixture positions).
- Every slider has −/+ arrows for exact one-step moves without dragging; hold an arrow to repeat.
- Every fader and button MIDI-learnable.

**Engineering practice**

- Pure, testable engine core (fixture model, cue engine, effect engine) with unit tests that assert exact DMX byte output.
- A loopback/virtual output and an on-screen DMX channel monitor for testing without hardware.
- Version the event-file schema and fixture profiles; migrate old files automatically.
- CI on every PR and push: engine and app tests, and the Windows build running side by side; a new push to a PR branch cancels its older run. After every passing push to `main`, the Windows build is zipped and posted to a rolling `latest` release. The iPad and macOS builds are paused (`if: false` in `ci.yml`) while work focuses on Windows. Signed releases are still to do.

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
- [ ] AI Busk needs a Claude API key (console.anthropic.com, billed per use). Should the app keep it in the Windows credential store rather than the settings file?
- [ ] Do you want Spotify look-ahead? It needs a free Spotify developer app under your account (Premium required since Feb 2026).
- [ ] When should the iPad (and macOS) CI builds be switched back on?
- [ ] The simpler gobo shake control (Shake checkbox, speed, CW/stop/CCW rotate; PR #7) was closed without merging. Is it still wanted?
- [ ] Which v1 gaps come next: cue lists and playback, MIDI, USB DMX backup, X12 lamp control, or Auto Design?

## Sources

- [ADJ Focus Hybrid user manual (Jan 2023)](https://goknight.com/content/documentation/Focus%20Hybrid%20-%20User%20Manual%2001-30-2023.pdf) and [DMX traits](https://goknight.com/content/documentation/ADJ%20Focus%20Hybrid%20-%20DMX%20Traits.pdf)
- [ADJ Hydro Beam X12 product page](https://www.adj.com/hydro-beam-x12) and [datasheet](https://www.fullcompass.com/common/files/85994-HydroBeamX12Datasheet.pdf)
- [ADJ Hydro Spot 1 user manual](https://goknight.com/content/documentation/ADJ%20HYDRO%20SPOT%201%20-%20USER%20MANUAL.pdf) and [DMX traits](https://goknight.com/content/documentation/ADJ%20Hydro%20Spot%201%20-%20DMX%20Traits%202022-07-21.pdf)
- [CHAUVET DJ Freedom Par Hex-4 product page](https://www.chauvetdj.com/products/freedom-par-hex-4/), [spec sheet](https://www.chauvetdj.com/wp-content/uploads/pdf/en/freedom-par-hex-4.pdf) and [quick reference guide](https://www.fullcompass.com/common/files/32467-ChauvetFreedomParHex4QuickReferenceGuide.pdf)
- Spotify: [February 2026 development mode changes](https://developer.spotify.com/documentation/web-api/tutorials/february-2026-migration-guide), [redirect URI rules](https://developer.spotify.com/documentation/web-api/concepts/redirect_uri), [PKCE flow](https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow)
- [DJRizzDMX market research and AI design feature](https://claude.ai/artifact/CR1kLheX12DjwuBQZ21p7z) (Nov 30, 2026): competitor comparison and the basis for Auto Show, Auto Design and the music-sync priorities
- [ENTTEC ODE Mk3 product page](https://www.enttec.com/product/din/ode-mk3-dmx-ethernet-converter) and [user manual](https://support.enttec.com/user-manuals/ode-mk3)
- [LRCLIB](https://lrclib.net) synced lyrics, used for each song's sung form (no lyric text is stored)
- Protocol, interface and stack guidance is from general knowledge of the ANSI E1.11/E1.31/E1.20 and Art-Net 4 standards, not re-checked against the specs for this draft.
