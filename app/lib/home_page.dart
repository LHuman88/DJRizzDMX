import 'dart:async';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets/dmx_monitor.dart';
import 'widgets/xy_pad.dart';

enum OutputMode { simulator, artNet, sacn }

/// Foundation screen: pick an output, poke the four fixtures, and watch both
/// universes live. The real busking UI comes in M2.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.connect});

  final Future<EngineConnection> Function() connect;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _FixtureUi {
  _FixtureUi(this.entry);
  final FixturePatchEntry entry;
  double intensity = 0;
  Rgb color = Rgb.white;
  double pan = 0.5;
  double tilt = 0.5;
}

class _HomePageState extends State<HomePage> {
  static const _swatches = <(String, Rgb)>[
    ('White', Rgb.white),
    ('Red', Rgb.red),
    ('Orange', Rgb(1, 0.5, 0)),
    ('Yellow', Rgb(1, 1, 0)),
    ('Green', Rgb.green),
    ('Cyan', Rgb(0, 1, 1)),
    ('Blue', Rgb.blue),
    ('Magenta', Rgb(1, 0, 1)),
  ];

  final library = FixtureLibrary.builtin();
  late final List<_FixtureUi> fixtures = [
    for (final f in demoRig.fixtures) _FixtureUi(f),
  ];

  EngineConnection? _engine;
  StreamSubscription<EngineSnapshot>? _sub;
  EngineSnapshot? _snapshot;
  String? _error;

  OutputMode _mode = OutputMode.simulator;
  final _host = TextEditingController(text: '192.168.0.10');
  double _master = 1;
  bool _blackout = false;
  int _selected = 0;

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
      engine.send(demoRig);
      _sub = engine.snapshots.listen((s) => setState(() => _snapshot = s));
      setState(() => _engine = engine);
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _engine?.shutdown();
    _host.dispose();
    super.dispose();
  }

  void _applyOutput() {
    final host = _host.text.trim();
    _engine?.setOutputs([
      const LoopbackOutput(),
      if (_mode == OutputMode.artNet) ArtNetOutput(host: host),
      if (_mode == OutputMode.sacn) SacnOutput(host: host),
    ]);
  }

  void _update(_FixtureUi f) {
    _engine?.send(
      SetFixtureState(
        f.entry.id,
        FixtureUpdate(
          intensity: f.intensity,
          color: f.color,
          pan: f.pan,
          tilt: f.tilt,
        ),
      ),
    );
  }

  Set<int> _addresses(int universe) {
    final f = fixtures[_selected].entry;
    if (f.universe != universe) return const {};
    final count = library[f.profileKey].mode(f.mode).channelCount;
    return {for (var i = 0; i < count; i++) f.address + i};
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(body: Center(child: Text('Engine failed: $_error')));
    }
    if (_engine == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('DJRizzDMX'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              key: const Key('blackout'),
              style: FilledButton.styleFrom(
                backgroundColor: _blackout ? Colors.red : null,
                minimumSize: const Size(120, 44),
              ),
              onPressed: () {
                setState(() => _blackout = !_blackout);
                _engine!.send(SetBlackout(_blackout));
              },
              child: Text(_blackout ? 'BLACKOUT ON' : 'Blackout'),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final controls = _controls(context);
          final monitors = _monitors(context);
          if (box.maxWidth >= 900) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 420,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: controls,
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: monitors,
                  ),
                ),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [...controls, ...monitors],
          );
        },
      ),
    );
  }

  List<Widget> _controls(BuildContext context) {
    final f = fixtures[_selected];
    final text = Theme.of(context).textTheme;
    return [
      Text('Output', style: text.titleMedium),
      const SizedBox(height: 8),
      SegmentedButton<OutputMode>(
        segments: const [
          ButtonSegment(value: OutputMode.simulator, label: Text('Simulator')),
          ButtonSegment(value: OutputMode.artNet, label: Text('Art-Net')),
          ButtonSegment(value: OutputMode.sacn, label: Text('sACN')),
        ],
        selected: {_mode},
        onSelectionChanged: (s) {
          setState(() => _mode = s.first);
          _applyOutput();
        },
      ),
      if (_mode != OutputMode.simulator) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _host,
          decoration: const InputDecoration(
            labelText: 'Node IP (ODE Mk3 fallback is 192.168.0.10)',
          ),
          onSubmitted: (_) => _applyOutput(),
        ),
      ],
      const SizedBox(height: 8),
      for (final o in _snapshot?.outputs ?? const <OutputStatus>[])
        Text(
          '${o.ok ? '●' : '✕'} ${o.description}: ${o.framesSent} frames'
          '${o.error != null ? '\n   ${o.error}' : ''}',
          style: text.bodySmall?.copyWith(
            color: o.ok ? Colors.greenAccent : Colors.redAccent,
          ),
        ),
      const Divider(height: 32),
      Text('Grand master ${(_master * 100).round()}%', style: text.titleMedium),
      Slider(
        value: _master,
        onChanged: (v) {
          setState(() => _master = v);
          _engine!.send(SetGrandMaster(v));
        },
      ),
      const Divider(height: 32),
      Text('Fixtures', style: text.titleMedium),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, fx) in fixtures.indexed)
            ChoiceChip(
              label: Text(fx.entry.label),
              selected: i == _selected,
              onSelected: (_) => setState(() => _selected = i),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        '${f.entry.mode} · universe ${f.entry.universe} · '
        'address ${f.entry.address}',
        style: text.bodySmall,
      ),
      const SizedBox(height: 8),
      Text('Intensity ${(f.intensity * 100).round()}%'),
      Slider(
        key: const Key('intensity'),
        value: f.intensity,
        onChanged: (v) {
          setState(() => f.intensity = v);
          _update(f);
        },
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (name, rgb) in _swatches)
            Tooltip(
              message: name,
              child: InkWell(
                onTap: () {
                  setState(() => f.color = rgb);
                  _update(f);
                },
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Color.from(
                      alpha: 1,
                      red: rgb.r,
                      green: rgb.g,
                      blue: rgb.b,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      width: 3,
                      color: f.color == rgb ? Colors.white : Colors.transparent,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      if (f.entry.profileKey != Fixtures.freedomParHex4) ...[
        const SizedBox(height: 16),
        Text('Pan / tilt', style: text.titleSmall),
        const SizedBox(height: 8),
        SizedBox(
          width: 240,
          child: XyPad(
            x: f.pan,
            y: f.tilt,
            onChanged: (x, y) {
              setState(() {
                f.pan = x;
                f.tilt = y;
              });
              _update(f);
            },
          ),
        ),
      ],
    ];
  }

  List<Widget> _monitors(BuildContext context) {
    final s = _snapshot;
    final text = Theme.of(context).textTheme;
    return [
      Text(
        s == null
            ? 'Waiting for engine…'
            : 'Engine 40 Hz · ${s.ticks} ticks · late mean '
                  '${(s.meanLateMicros / 1000).toStringAsFixed(1)} ms, max '
                  '${(s.maxLateMicros / 1000).toStringAsFixed(1)} ms',
        style: text.bodySmall,
      ),
      for (final u in const [1, 2]) ...[
        const SizedBox(height: 16),
        Text('Universe $u (ODE port $u)', style: text.titleMedium),
        const SizedBox(height: 8),
        DmxMonitor(universe: u, data: s?.frames[u], highlight: _addresses(u)),
      ],
    ];
  }
}
