import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'pages/control_page.dart';
import 'pages/output_page.dart';
import 'pages/patch_page.dart';
import 'rig_controller.dart';

/// App shell: manual control, patch and output pages, with blackout always
/// in reach.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.connect});

  final Future<EngineConnection> Function() connect;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  RigController? _rig;

  /// The running rig, once the engine is up. For tests.
  @visibleForTesting
  RigController? get rig => _rig;
  String? _error;
  int _page = 0;
  String? _selectedId;

  static const _destinations = [
    (Icons.tune, 'Control'),
    (Icons.cable, 'Patch'),
    (Icons.settings_input_antenna, 'Output'),
  ];

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final engine = await widget.connect();
      if (!mounted) {
        await engine.shutdown();
        return;
      }
      final rig = RigController(engine)..addListener(_changed);
      setState(() => _rig = rig);
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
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
    if (rig == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final page = switch (_page) {
      0 => ControlPage(
        rig: rig,
        selectedId: _selectedId,
        onSelect: (id) => setState(() => _selectedId = id),
      ),
      1 => PatchPage(rig: rig),
      _ => OutputPage(rig: rig, highlightId: _selectedId),
    };
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 700;
        return Scaffold(
          appBar: AppBar(
            title: const Text('DJRizzDMX'),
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
