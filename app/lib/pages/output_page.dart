import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../widgets/dmx_monitor.dart';
import '../widgets/step_slider.dart';

/// Where DMX goes, the grand master, and both universes live.
class OutputPage extends StatefulWidget {
  const OutputPage({super.key, required this.rig, this.highlightId});

  final RigController rig;

  /// Fixture whose channels are outlined on the monitor.
  final String? highlightId;

  @override
  State<OutputPage> createState() => _OutputPageState();
}

class _OutputPageState extends State<OutputPage> {
  late final _host = TextEditingController(text: widget.rig.output.host);

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  /// Output settings are part of the event, so they are saved with it.
  void _applyOutput({OutputProtocol? protocol}) {
    final rig = widget.rig;
    rig.setOutput(
      rig.output.copyWith(protocol: protocol, host: _host.text.trim()),
    );
  }

  Set<int> _addresses(int universe) {
    final e = widget.rig.entry(widget.highlightId ?? '');
    if (e == null || e.universe != universe) return const {};
    final count = widget.rig.modeOf(e).channelCount;
    return {for (var i = 0; i < count; i++) e.address + i};
  }

  @override
  Widget build(BuildContext context) {
    final rig = widget.rig;
    final s = rig.snapshot;
    final text = Theme.of(context).textTheme;
    final controls = <Widget>[
      Text('Output', style: text.titleMedium),
      const SizedBox(height: 8),
      SegmentedButton<OutputProtocol>(
        segments: const [
          ButtonSegment(
            value: OutputProtocol.simulator,
            label: Text('Simulator'),
          ),
          ButtonSegment(value: OutputProtocol.artNet, label: Text('Art-Net')),
          ButtonSegment(value: OutputProtocol.sacn, label: Text('sACN')),
        ],
        selected: {rig.output.protocol},
        onSelectionChanged: (sel) => _applyOutput(protocol: sel.first),
      ),
      if (rig.output.protocol != OutputProtocol.simulator) ...[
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
      for (final o in s?.outputs ?? const <OutputStatus>[])
        Text(
          '${o.ok ? '●' : '✕'} ${o.description}: ${o.framesSent} frames'
          '${o.error != null ? '\n   ${o.error}' : ''}',
          style: text.bodySmall?.copyWith(
            color: o.ok ? Colors.greenAccent : Colors.redAccent,
          ),
        ),
      const Divider(height: 32),
      Text(
        'Grand master ${(rig.master * 100).round()}%',
        style: text.titleMedium,
      ),
      StepSlider(
        id: 'master',
        value: rig.master,
        step: 0.01,
        onChanged: rig.setMaster,
      ),
    ];
    final monitors = <Widget>[
      Text(
        s == null
            ? 'Waiting for engine…'
            : 'Engine 40 Hz · ${s.ticks} ticks · late mean '
                  '${(s.meanLateMicros / 1000).toStringAsFixed(1)} ms, max '
                  '${(s.maxLateMicros / 1000).toStringAsFixed(1)} ms',
        style: text.bodySmall,
      ),
      for (final u in rig.universes) ...[
        const SizedBox(height: 16),
        Text('Universe $u (ODE port $u)', style: text.titleMedium),
        const SizedBox(height: 8),
        DmxMonitor(universe: u, data: s?.frames[u], highlight: _addresses(u)),
      ],
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 380,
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
    );
  }
}
