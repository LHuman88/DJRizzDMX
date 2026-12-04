import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../widgets/gobo_icon.dart';
import '../widgets/xy_pad.dart';

Color rgbColor(Rgb c) => Color.from(alpha: 1, red: c.r, green: c.g, blue: c.b);

/// Builds the widget for one [ChannelControl]. New control kinds plug in
/// here; everything else on the page is generic.
Widget buildChannelControl({
  required RigController rig,
  required FixturePatchEntry entry,
  required FixtureControlLayout layout,
  required ChannelControl control,
  bool enabled = true,
}) {
  final key = ValueKey('${entry.id}/${control.label}');
  return switch (control.kind) {
    ControlKind.fader => FaderControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      enabled: enabled,
    ),
    ControlKind.xyPad => PanTiltControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
    ),
    ControlKind.colorMix => ColorMixControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      showIntensity: !layout.controls.any(
        (c) => c.channels.any((ch) => ch.role == ChannelRole.intensity),
      ),
    ),
    ControlKind.goboShake => GoboShakeControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      enabled: enabled,
    ),
    ControlKind.wheel || ControlKind.ranges => RangeControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      enabled: enabled,
    ),
  };
}

/// Title row shared by every control: name, DMX address, live value and a
/// release button.
class _ControlHeader extends StatelessWidget {
  const _ControlHeader({
    required this.label,
    required this.entry,
    required this.control,
    required this.rig,
    this.onRelease,
    this.trailing,
    this.actions = const [],
  });

  final List<Widget> actions;
  final String label;
  final FixturePatchEntry entry;
  final ChannelControl control;
  final RigController rig;
  final VoidCallback? onRelease;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final addresses = [for (final o in control.offsets) entry.address + o];
    final live = control.offsets.length == 1
        ? rig.liveValue(entry, control.offsets.first)
        : null;
    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: label, style: text.titleSmall),
                TextSpan(
                  text:
                      '  ch ${addresses.length > 2 ? '${addresses.first}–${addresses.last}' : addresses.join(', ')}',
                  style: text.bodySmall?.copyWith(color: Colors.white54),
                ),
              ],
            ),
          ),
        ),
        if (trailing != null)
          Text(trailing!, style: text.bodySmall)
        else if (live != null)
          Text('DMX $live', style: text.bodySmall),
        ...actions,
        if (onRelease != null)
          IconButton(
            tooltip: 'Back to default',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            icon: const Icon(Icons.restart_alt),
            onPressed: onRelease,
          ),
      ],
    );
  }
}

/// A single value across the channel's range: dimmer, focus, zoom, speed.
class FaderControl extends StatelessWidget {
  const FaderControl({
    super.key,
    required this.rig,
    required this.entry,
    required this.control,
    this.enabled = true,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ch = control.channel;
    final m = rig.manual(entry.id);
    if (ch.role == ChannelRole.intensity) {
      final v = m.intensity ?? 0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ControlHeader(
            label: control.label,
            entry: entry,
            control: control,
            rig: rig,
            trailing: '${(v * 100).round()}%',
            onRelease: m.intensity == null
                ? null
                : () => rig.releaseAttributes(entry.id, {
                    FixtureAttribute.intensity,
                  }),
          ),
          Slider(
            key: Key('fader:${entry.id}:${ch.key}'),
            value: v,
            onChanged: enabled ? (x) => rig.setIntensity(entry.id, x) : null,
          ),
        ],
      );
    }

    final max = control.is16Bit ? 65535 : 255;
    final coarse =
        m.raw[ch.key] ??
        rig.liveValue(entry, control.offsets.first) ??
        ch.defaultValue;
    final value = control.is16Bit
        ? (coarse << 8) | (m.fine[ch.key] ?? 0)
        : coarse;
    final cap = ch.capabilityAt(coarse);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          trailing:
              '${(value / max * 100).round()}% · DMX $coarse'
              '${control.is16Bit ? '.${m.fine[ch.key] ?? 0}' : ''}',
          onRelease: m.raw.containsKey(ch.key)
              ? () => rig.releaseChannels(entry.id, [ch.key])
              : null,
        ),
        Slider(
          key: Key('fader:${entry.id}:${ch.key}'),
          value: value.toDouble().clamp(0, max.toDouble()),
          max: max.toDouble(),
          onChanged: enabled
              ? (x) {
                  final v = x.round();
                  if (control.is16Bit) {
                    rig.setRaw(entry.id, ch.key, v >> 8, fine: v & 0xff);
                  } else {
                    rig.setRaw(entry.id, ch.key, v);
                  }
                }
              : null,
        ),
        if (cap != null && cap.props.keys.any((k) => k.endsWith('Start')))
          Text(
            cap.describe(rig.profileOf(entry)),
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Pan and tilt on a pad, with a fader for each axis for precise moves.
class PanTiltControl extends StatelessWidget {
  const PanTiltControl({
    super.key,
    required this.rig,
    required this.entry,
    required this.control,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;

  @override
  Widget build(BuildContext context) {
    final m = rig.manual(entry.id);
    final pan = m.pan ?? control.channels[0].defaultValue / 255;
    final tilt = m.tilt ?? control.channels[1].defaultValue / 255;
    void set(double p, double t) => rig.setPanTilt(entry.id, p, t);
    String pct(double v) => '${(v * 100).toStringAsFixed(1)}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          trailing: control.is16Bit ? '16-bit' : '8-bit',
          actions: [
            IconButton(
              tooltip: 'Centre',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              icon: const Icon(Icons.center_focus_strong),
              onPressed: () => set(0.5, 0.5),
            ),
          ],
          onRelease: m.pan == null && m.tilt == null
              ? null
              : () => rig.releaseAttributes(entry.id, {
                  FixtureAttribute.pan,
                  FixtureAttribute.tilt,
                }),
        ),
        const SizedBox(height: 4),
        Center(
          child: SizedBox(
            width: 200,
            child: XyPad(
              key: Key('xy:${entry.id}'),
              x: pan,
              y: tilt,
              onChanged: set,
            ),
          ),
        ),
        Row(
          children: [
            SizedBox(width: 80, child: Text('Pan ${pct(pan)}')),
            Expanded(
              child: Slider(
                key: Key('pan:${entry.id}'),
                value: pan,
                onChanged: (v) => set(v, tilt),
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(width: 80, child: Text('Tilt ${pct(tilt)}')),
            Expanded(
              child: Slider(
                key: Key('tilt:${entry.id}'),
                value: tilt,
                onChanged: (v) => set(pan, v),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Colour swatches that mix across the fixture's emitters, plus a fader per
/// emitter for exact mixes (amber, white and UV included).
class ColorMixControl extends StatelessWidget {
  const ColorMixControl({
    super.key,
    required this.rig,
    required this.entry,
    required this.control,
    this.showIntensity = false,
  });

  static const swatches = <(String, Rgb)>[
    ('White', Rgb.white),
    ('Red', Rgb.red),
    ('Orange', Rgb(1, 0.5, 0)),
    ('Yellow', Rgb(1, 1, 0)),
    ('Green', Rgb.green),
    ('Cyan', Rgb(0, 1, 1)),
    ('Blue', Rgb.blue),
    ('Purple', Rgb(0.5, 0, 1)),
    ('Magenta', Rgb(1, 0, 1)),
    ('Pink', Rgb(1, 0.4, 0.7)),
  ];

  static const _emitterColors = {
    'Red': Color(0xFFFF3B30),
    'Green': Color(0xFF34C759),
    'Blue': Color(0xFF0A84FF),
    'Amber': Color(0xFFFFB000),
    'White': Color(0xFFF2F2F7),
    'UV': Color(0xFF8E44FF),
    'Cyan': Color(0xFF00E5FF),
    'Magenta': Color(0xFFFF2BD6),
    'Yellow': Color(0xFFFFE600),
    'Lime': Color(0xFFB4FF00),
  };

  /// Shows an intensity fader here when the mode has no dimmer channel,
  /// since the emitters are then scaled by the virtual intensity.
  final bool showIntensity;
  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;

  @override
  Widget build(BuildContext context) {
    final m = rig.manual(entry.id);
    final keys = [for (final c in control.channels) c.key];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          onRelease: m.color == null && !keys.any(m.raw.containsKey)
              ? null
              : () {
                  rig.releaseChannels(entry.id, keys);
                  rig.releaseAttributes(entry.id, {FixtureAttribute.color});
                },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (name, rgb) in swatches)
              Tooltip(
                message: name,
                child: InkWell(
                  key: Key('swatch:${entry.id}:$name'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => rig.setColor(entry.id, rgb, emitters: keys),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: rgbColor(rgb),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        width: 3,
                        color: m.color == rgb && !keys.any(m.raw.containsKey)
                            ? Colors.white
                            : Colors.transparent,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (showIntensity) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 90,
                child: Text('Level ${((m.intensity ?? 0) * 100).round()}%'),
              ),
              Expanded(
                child: Slider(
                  key: Key('level:${entry.id}'),
                  value: m.intensity ?? 0,
                  onChanged: (v) => rig.setIntensity(entry.id, v),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        for (final (i, ch) in control.channels.indexed)
          Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(
                  '${ch.color ?? ch.name} '
                  '${m.raw[ch.key] ?? rig.liveValue(entry, control.offsets[i]) ?? 0}',
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: _emitterColors[ch.color],
                    thumbColor: _emitterColors[ch.color],
                  ),
                  child: Slider(
                    key: Key('emitter:${entry.id}:${ch.key}'),
                    value:
                        (m.raw[ch.key] ??
                                rig.liveValue(entry, control.offsets[i]) ??
                                0)
                            .toDouble(),
                    max: 255,
                    onChanged: (v) => rig.setRaw(entry.id, ch.key, v.round()),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// A channel made of ranges (shutter, prism, macros) or a wheel (colour or
/// gobo slots). Wheels show their slots as buttons and the other ranges
/// (rotation, shake, split colours) in a menu. When the chosen range sweeps
/// a speed or angle, a fader within the range appears.
class RangeControl extends StatelessWidget {
  const RangeControl({
    super.key,
    required this.rig,
    required this.entry,
    required this.control,
    this.enabled = true,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;
  final bool enabled;

  static const _maxChips = 8;

  @override
  Widget build(BuildContext context) {
    final ch = control.channel;
    final m = rig.manual(entry.id);
    final v =
        m.raw[ch.key] ??
        rig.liveValue(entry, control.offsets.first) ??
        ch.defaultValue;
    final selected = control.optionAt(v);
    void pick(RangeOption o) => rig.setRaw(entry.id, ch.key, o.value);

    final isWheel = control.kind == ControlKind.wheel;
    final buttons = isWheel
        ? control.options.where((o) => o.isSlot).toList()
        : (control.options.length <= _maxChips
              ? control.options
              : const <RangeOption>[]);
    final menu = control.options.where((o) => !buttons.contains(o)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          onRelease: m.raw.containsKey(ch.key)
              ? () => rig.releaseChannels(entry.id, [ch.key])
              : null,
        ),
        const SizedBox(height: 6),
        if (buttons.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in buttons)
                ChoiceChip(
                  key: Key('option:${entry.id}:${ch.key}:${o.start}'),
                  avatar: isWheel ? _slotIcon(o) : null,
                  label: Text(o.label),
                  selected: identical(o, selected),
                  onSelected: enabled ? (_) => pick(o) : null,
                ),
            ],
          ),
        if (menu.isNotEmpty) ...[
          const SizedBox(height: 6),
          DropdownButton<RangeOption>(
            key: Key('menu:${entry.id}:${ch.key}'),
            isExpanded: true,
            hint: Text(isWheel ? 'Rotation, shake and more…' : 'Choose…'),
            value: menu.contains(selected) ? selected : null,
            items: [
              for (final o in menu)
                DropdownMenuItem(
                  value: o,
                  child: Text(
                    '${o.label}  (${o.start}–${o.end})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: enabled
                ? (o) {
                    if (o != null) pick(o);
                  }
                : null,
          ),
        ],
        if (selected != null && selected.isProportional)
          Row(
            children: [
              Expanded(
                child: Slider(
                  key: Key('within:${entry.id}:${ch.key}'),
                  value: v.toDouble().clamp(
                    selected.start.toDouble(),
                    selected.end.toDouble(),
                  ),
                  min: selected.start.toDouble(),
                  max: selected.end.toDouble(),
                  divisions: selected.end - selected.start,
                  label: '$v',
                  onChanged: enabled
                      ? (x) => rig.setRaw(entry.id, ch.key, x.round())
                      : null,
                ),
              ),
              Text(
                '$v  (${selected.start}–${selected.end})',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
      ],
    );
  }

  Widget? _slotIcon(RangeOption o) {
    final c = o.slotColor;
    if (c != null) {
      return CircleAvatar(backgroundColor: rgbColor(c), radius: 10);
    }
    if (o.slotGobo != null) return GoboIcon(o.slotGobo);
    final label = o.label.toLowerCase();
    if (label.startsWith('open')) {
      return const Icon(Icons.circle_outlined, size: 18);
    }
    return const GoboIcon(null);
  }
}

/// A gobo wheel that can shake: gobo buttons, a Shake checkbox with a
/// speed slider, and one rotate slider (CW on the left, stop in the
/// middle, CCW on the right). The DMX value comes from the selected gobo,
/// so shaking gobo 4 sends gobo 4's shake range. The channels and values
/// being sent are shown under the controls. Every other range (index
/// angles, wheel scroll) stays reachable under "All ranges".
class GoboShakeControl extends StatefulWidget {
  const GoboShakeControl({
    super.key,
    required this.rig,
    required this.entry,
    required this.control,
    this.enabled = true,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;
  final bool enabled;

  @override
  State<GoboShakeControl> createState() => _GoboShakeControlState();
}

class _GoboShakeControlState extends State<GoboShakeControl> {
  /// Remembered while the wheel is scrolling or shake is off, so ticking
  /// Shake again picks up where it was.
  int? _slot;
  double _shakeSpeed = 0.5;

  GoboShake get _g => widget.control.goboShake!;

  int _value(int index) {
    final ch = widget.control.channels[index];
    return widget.rig.manual(widget.entry.id).raw[ch.key] ??
        widget.rig.liveValue(widget.entry, widget.control.offsets[index]) ??
        ch.defaultValue;
  }

  void _sendWheel(int slot, bool shake) {
    setState(() => _slot = slot);
    widget.rig.setRaw(
      widget.entry.id,
      _g.wheel.key,
      _g.wheelValue(slot, shake: shake, shakeSpeed: _shakeSpeed),
    );
  }

  void _sendSpin(double speed, int slot, bool shake) {
    if (_g.spinsWheel && speed.abs() <= 0.02) {
      // Back to zero: the wheel returns to the selected gobo.
      _sendWheel(slot, shake);
      return;
    }
    widget.rig.setRaw(widget.entry.id, _g.spinChannel.key, _g.spinValue(speed));
  }

  @override
  Widget build(BuildContext context) {
    final rig = widget.rig;
    final entry = widget.entry;
    final control = widget.control;
    final g = _g;
    final text = Theme.of(context).textTheme;
    final profile = rig.profileOf(entry);
    final m = rig.manual(entry.id);
    final on = widget.enabled;

    final wheelValue = _value(0);
    final state = g.readWheel(wheelValue);
    if (state != null) {
      _slot = state.slot;
      if (state.shake) _shakeSpeed = state.shakeSpeed;
    }
    final slot = _slot ?? g.slots.keys.first;
    final shaking = state?.shake ?? false;
    final spinIndex = g.spinsWheel ? 0 : 1;
    final spinRaw = _value(spinIndex);
    final spin = g.readSpin(spinRaw) ?? 0;
    final wheelSpinning = g.spinsWheel && spin != 0;
    final canShake = g.canShake(slot) && !wheelSpinning;

    final keys = [for (final c in control.channels) c.key];
    final slotButtons = control.options.where((o) => o.isSlot).toList();

    String describe(ChannelDef ch, int v) =>
        ch.capabilityAt(v)?.describe(profile) ?? '';

    Widget readout(int index) {
      final ch = control.channels[index];
      final v = _value(index);
      return Text(
        '${ch.name}: ch ${entry.address + control.offsets[index]} '
        '= DMX $v  (${describe(ch, v)})',
        key: Key('goboDmx:${entry.id}:${ch.key}'),
        style: text.bodySmall?.copyWith(color: Colors.white70),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          trailing: 'DMX $wheelValue',
          onRelease: keys.any(m.raw.containsKey)
              ? () => rig.releaseChannels(entry.id, keys)
              : null,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final o in slotButtons)
              ChoiceChip(
                key: Key('option:${entry.id}:${g.wheel.key}:${o.start}'),
                avatar: o.slotGobo != null
                    ? GoboIcon(o.slotGobo)
                    : const GoboIcon(null),
                label: Text(o.label),
                selected:
                    !wheelSpinning &&
                    o.capability.slotNumber?.toInt() == slot &&
                    state != null,
                onSelected: on
                    ? (_) => _sendWheel(
                        o.capability.slotNumber!.toInt(),
                        shaking && g.canShake(o.capability.slotNumber!.toInt()),
                      )
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Checkbox(
              key: Key('shake:${entry.id}:${g.wheel.key}'),
              value: shaking,
              onChanged: on && canShake
                  ? (v) => _sendWheel(slot, v ?? false)
                  : null,
            ),
            const Text('Shake'),
            const SizedBox(width: 12),
            Text('Speed', style: text.bodySmall),
            Expanded(
              child: Slider(
                key: Key('shakeSpeed:${entry.id}:${g.wheel.key}'),
                value: _shakeSpeed,
                label: '${(_shakeSpeed * 100).round()}%',
                onChanged: on && canShake
                    ? (v) {
                        setState(() => _shakeSpeed = v);
                        if (shaking) _sendWheel(slot, true);
                      }
                    : null,
              ),
            ),
          ],
        ),
        if (!g.canShake(slot))
          Text(
            'This gobo has no shake on the fixture.',
            style: text.bodySmall?.copyWith(color: Colors.white54),
          ),
        if (g.canSpin) ...[
          Row(
            children: [
              SizedBox(
                width: 76,
                child: Text(g.spinsWheel ? 'Wheel spin' : 'Rotate'),
              ),
              Text('CW', style: text.bodySmall),
              Expanded(
                child: Slider(
                  key: Key('spin:${entry.id}:${g.wheel.key}'),
                  value: spin.clamp(-1.0, 1.0),
                  min: -1,
                  max: 1,
                  label: spin == 0
                      ? 'Stop'
                      : '${spin < 0 ? 'CW' : 'CCW'} ${(spin.abs() * 100).round()}%',
                  onChanged: on ? (v) => _sendSpin(v, slot, shaking) : null,
                ),
              ),
              Text('CCW', style: text.bodySmall),
              IconButton(
                tooltip: 'Stop rotation',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: const Icon(Icons.stop_circle_outlined),
                onPressed: on ? () => _sendSpin(0, slot, shaking) : null,
              ),
            ],
          ),
          if (g.spinsWheel)
            Text(
              'This wheel has no gobo rotation; spinning scrolls the whole '
              'wheel and replaces the gobo until you stop it.',
              style: text.bodySmall?.copyWith(color: Colors.white54),
            ),
        ],
        const SizedBox(height: 4),
        for (var i = 0; i < control.channels.length; i++) readout(i),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: Key('goboAll:${entry.id}:${g.wheel.key}'),
            tilePadding: EdgeInsets.zero,
            dense: true,
            title: Text('All ranges', style: text.bodySmall),
            children: [
              for (final p in control.parts)
                RangeControl(rig: rig, entry: entry, control: p, enabled: on),
            ],
          ),
        ),
      ],
    );
  }
}
