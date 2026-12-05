import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_busk_controller.dart';
import 'busk/busk_controller.dart';
import 'event_session.dart';
import 'music/music_controller.dart';
import 'pages/busk_page.dart';
import 'pages/control_page.dart';
import 'pages/event_page.dart';
import 'pages/groups_page.dart';
import 'pages/music_page.dart';
import 'pages/output_page.dart';
import 'pages/patch_page.dart';
import 'pages/venue_page.dart';
import 'rig_controller.dart';
import 'settings/app_settings.dart';

/// App shell: control, groups, patch, venue, music, event and output pages, with blackout always
/// in reach.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.connect,
    this.openStore,
    this.settingsDir,
  });

  final Future<EngineConnection> Function() connect;
  final Future<EventStore> Function()? openStore;

  /// Where this computer's settings and the AI Busk design cache live.
  /// Null keeps them in memory (tests).
  final Directory? settingsDir;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  RigController? _rig;
  BuskController? _busk;
  EventSession? _session;
  AppSettings? _settings;
  MusicController? _music;
  AiBuskController? _aiBusk;
  StreamSubscription<BeatEvent>? _beatSub;
  late final AppLifecycleListener _lifecycle;

  /// The event session, once the engine is up. For tests.
  @visibleForTesting
  EventSession? get session => _session;

  /// The running rig, once the engine is up. For tests.
  @visibleForTesting
  RigController? get rig => _rig;

  /// Beat detection and now playing, once the engine is up. For tests.
  @visibleForTesting
  MusicController? get music => _music;

  /// The busk screen's state, once the engine is up. For tests.
  @visibleForTesting
  BuskController? get busk => _busk;
  String? _error;
  int _page = 0;
  String? _selectedId;

  static const _destinations = [
    (Icons.tune, 'Control'),
    (Icons.grid_view_rounded, 'Busk'),
    (Icons.workspaces_outline, 'Groups'),
    (Icons.cable, 'Patch'),
    (Icons.map_outlined, 'Venue'),
    (Icons.graphic_eq, 'Music'),
    (Icons.event_note, 'Event'),
    (Icons.settings_input_antenna, 'Output'),
  ];

  @override
  void initState() {
    super.initState();
    // Write any pending autosave before iPadOS suspends the app or the
    // window closes.
    _lifecycle = AppLifecycleListener(
      onHide: () => _session?.flush(),
      onExitRequested: () async {
        await _session?.flush();
        return AppExitResponse.exit;
      },
    );
    _start();
  }

  Future<void> _start() async {
    try {
      final engine = await widget.connect();
      if (!mounted) {
        await engine.shutdown();
        return;
      }
      final rig = RigController(engine);
      // Fixture calibrations (focus models) belong to this computer and
      // the physical lights, not to an event; load them before the first
      // event so auto focus is ready when it opens.
      final calDir = widget.settingsDir;
      if (calDir != null) {
        await rig.loadCalibration(
          File('${calDir.path}/fixture-calibration.json'),
        );
      }
      EventStore? store;
      try {
        store = await widget.openStore?.call();
      } catch (_) {
        // Run without saving rather than not at all.
      }
      final session = EventSession(rig, store);
      await session.start();
      if (!mounted) {
        session.dispose();
        rig.dispose();
        await engine.shutdown();
        return;
      }
      final dir = widget.settingsDir;
      final settings = AppSettings(
        file: dir == null ? null : File('${dir.path}/settings.json'),
      );
      await settings.load();
      final music = MusicController(settings: settings);
      final aiBusk = AiBuskController(
        rig: rig,
        music: music,
        settings: settings,
        cacheFile: dir == null
            ? null
            : File('${dir.path}/ai-busk-designs.json'),
      );
      if (!mounted) {
        aiBusk.dispose();
        music.dispose();
        session.dispose();
        rig.dispose();
        await engine.shutdown();
        return;
      }
      rig.addListener(_changed);
      final busk = BuskController(rig)..start();
      setState(() {
        _busk = busk;
        _rig = rig;
        _session = session;
        _settings = settings;
        _music = music;
        _aiBusk = aiBusk;
      });
      // Live beat detection drives the effect engine's tempo: BPM when it
      // moves, and the bar on confident downbeats. The busk screen's lock
      // mode freezes it.
      _beatSub = music.beats.listen((b) {
        if (!music.isLocked || busk.locked) return;
        if ((music.bpm - rig.bpm).abs() > 0.5) rig.setTempo(music.bpm);
        if (b.isDownbeat) rig.resyncBeat(bar: true);
      });
      // The busk screen's tempo bar shows when audio is in charge.
      music.addListener(
        () => busk.setAudioTempo(music.isLocked && !busk.locked),
      );
      // Audio and song watching start after the UI is up; a missing
      // microphone or permission never blocks the show.
      unawaited(music.start());
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _beatSub?.cancel();
    _aiBusk?.stop();
    _aiBusk?.dispose();
    _music?.dispose();
    _settings?.dispose();
    _session?.dispose();
    _busk?.dispose();
    final rig = _rig;
    if (rig != null) {
      rig.removeListener(_changed);
      rig.dispose();
      rig.engine.shutdown();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(body: Center(child: Text('Engine failed: $_error')));
    }
    final rig = _rig;
    final session = _session;
    final music = _music;
    final aiBusk = _aiBusk;
    final settings = _settings;
    final busk = _busk;
    if (rig == null ||
        session == null ||
        busk == null ||
        music == null ||
        aiBusk == null ||
        settings == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final page = switch (_page) {
      0 => ControlPage(
        rig: rig,
        selectedId: _selectedId,
        onSelect: (id) => setState(() => _selectedId = id),
      ),
      1 => BuskPage(rig: rig, busk: busk),
      2 => GroupsPage(key: ValueKey('groups:${rig.eventId}'), rig: rig),
      3 => PatchPage(key: ValueKey(rig.eventId), rig: rig),
      4 => VenuePage(rig: rig),
      5 => MusicPage(music: music, busk: aiBusk, settings: settings),
      6 => EventPage(rig: rig, session: session),
      _ => OutputPage(rig: rig, highlightId: _selectedId),
    };
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 700;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              'DJRizzDMX · ${rig.eventName}${rig.dirty ? ' •' : ''}',
              key: const Key('title'),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  key: const Key('blackout'),
                  style: FilledButton.styleFrom(
                    backgroundColor: rig.blackout ? Colors.red : null,
                    minimumSize: const Size(120, 44),
                  ),
                  onPressed: () => rig.setBlackout(!rig.blackout),
                  child: Text(rig.blackout ? 'BLACKOUT ON' : 'Blackout'),
                ),
              ),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _page,
                  onDestinationSelected: (i) => setState(() => _page = i),
                  destinations: [
                    for (final (icon, label) in _destinations)
                      NavigationDestination(icon: Icon(icon), label: label),
                  ],
                ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _page,
                      labelType: NavigationRailLabelType.all,
                      onDestinationSelected: (i) => setState(() => _page = i),
                      destinations: [
                        for (final (icon, label) in _destinations)
                          NavigationRailDestination(
                            icon: Icon(icon, key: Key('nav:$label')),
                            label: Text(label),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: page),
                  ],
                )
              : page,
        );
      },
    );
  }
}
