import 'dart:ui' show AppExitResponse;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'busk/busk_controller.dart';
import 'event_session.dart';
import 'pages/busk_page.dart';
import 'pages/control_page.dart';
import 'pages/event_page.dart';
import 'pages/groups_page.dart';
import 'pages/output_page.dart';
import 'pages/patch_page.dart';
import 'pages/venue_page.dart';
import 'rig_controller.dart';

/// App shell: control, groups, patch, venue, event and output pages, with blackout always
/// in reach.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.connect, this.openStore});

  final Future<EngineConnection> Function() connect;
  final Future<EventStore> Function()? openStore;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  RigController? _rig;
  BuskController? _busk;
  EventSession? _session;
  late final AppLifecycleListener _lifecycle;

  /// The event session, once the engine is up. For tests.
  @visibleForTesting
  EventSession? get session => _session;

  /// The running rig, once the engine is up. For tests.
  @visibleForTesting
  RigController? get rig => _rig;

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
      rig.addListener(_changed);
      final busk = BuskController(rig)..start();
      setState(() {
        _busk = busk;
        _rig = rig;
        _session = session;
      });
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
    final busk = _busk;
    if (rig == null || session == null || busk == null) {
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
      5 => EventPage(rig: rig, session: session),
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
