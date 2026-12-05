import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../rig_controller.dart';
import '../widgets/gobo_icon.dart';
import '../widgets/step_slider.dart';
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
      live: LiveInfo.of(rig, entry, layout, control),
      enabled: enabled,
    ),
    ControlKind.xyPad => PanTiltControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      live: LiveInfo.of(rig, entry, layout, control),
    ),
    ControlKind.colorMix => ColorMixControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      live: LiveInfo.of(rig, entry, layout, control),
      showIntensity: !layout.controls.any(
        (c) => c.channels.any((ch) => ch.role == ChannelRole.intensity),
      ),
    ),
    ControlKind.wheel || ControlKind.ranges => RangeControl(
      key: key,
      rig: rig,
      entry: entry,
      control: control,
      live: LiveInfo.of(rig, entry, layout, control),
      enabled: enabled,
    ),
  };
}

/// What the live output looks like for one control: whether another source
/// is driving it, and who.
class LiveInfo {
  const LiveInfo({required this.driven, this.sources = const []});

  /// Works out [control]'s live state on [entry].
  factory LiveInfo.of(
    RigController rig,
    FixturePatchEntry entry,
    FixtureControlLayout layout,
    ChannelControl control,
  ) {
    final offsets = <int>{};
    for (final ch in control.channels) {
      final o = rig.channelOffsets(entry, ch.key);
      if (o == null) continue;
      offsets.add(o.coarse);
      if (o.fine != null) offsets.add(o.fine!);
    }
    if (!rig.isDriven(entry, offsets)) return const LiveInfo(driven: false);
    final hasDimmer = layout.controls.any(
      (c) => c.channels.any((ch) => ch.role == ChannelRole.intensity),
    );
    final changes = <EffectAttribute>{
      for (final ch in control.channels)
        ...switch (ch.role) {
          ChannelRole.intensity => [EffectAttribute.intensity],
          ChannelRole.pan || ChannelRole.tilt => [EffectAttribute.position],
          ChannelRole.colorIntensity => [
            EffectAttribute.color,
            if (!hasDimmer) EffectAttribute.intensity,
          ],
          ChannelRole.colorWheel => [EffectAttribute.color],
          _ => const <EffectAttribute>[],
        },
    };
    final sources = rig.driversOf(entry.id, changes: changes);
    final focus = rig.focusOptics(entry.id)?.focusChannel;
    if (focus != null &&
        control.channels.any((c) => c.key == focus) &&
        rig.autoFocusReading(entry.id) != null) {
      sources.insert(0, 'Auto focus');
    }
    return LiveInfo(
      driven: true,
      sources: sources.isEmpty ? const ['another source'] : sources,
    );
  }

  final bool driven;
  final List<String> sources;
}

/// Title row shared by every control: name, DMX address, your setting,
/// the value going out and a release button. When another source is
/// driving the control, a second line says which.
class _ControlHeader extends StatelessWidget {
  const _ControlHeader({
    required this.label,
    required this.entry,
    required this.control,
    required this.rig,
    this.live = const LiveInfo(driven: false),
    this.onRelease,
    this.trailing,
    this.out,
    this.actions = const [],
  });

  final List<Widget> actions;
  final String label;
  final FixturePatchEntry entry;
  final ChannelControl control;
  final RigController rig;
  final LiveInfo live;
  final VoidCallback? onRelease;

  /// Your setting.
  final String? trailing;

  /// What is going out, e.g. `out 143`. Defaults to the live DMX value for
  /// single-channel controls.
  final String? out;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final addresses = [for (final o in control.offsets) entry.address + o];
    final liveDmx = control.offsets.length == 1
        ? rig.liveValue(entry, control.offsets.first)
        : null;
    final outText = out ?? (liveDmx == null ? null : 'out $liveDmx');
    final row = Row(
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
          Flexible(
            child: Text(
              trailing!,
              style: text.bodySmall,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
            ),
          ),
        if (outText != null)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              outText,
              key: Key('out:${entry.id}:${control.label}'),
              style: text.bodySmall?.copyWith(
                color: live.driven ? StepSlider.liveColor : Colors.white38,
                fontWeight: live.driven ? FontWeight.w600 : null,
              ),
            ),
          ),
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
    if (!live.driven) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Row(
          key: Key('driven:${entry.id}:${control.label}'),
          children: [
            const Icon(Icons.sensors, size: 14, color: StepSlider.liveColor),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                'Live from ${live.sources.join(', ')}',
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: StepSlider.liveColor),
              ),
            ),
          ],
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
    this.live = const LiveInfo(driven: false),
    this.enabled = true,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;

  /// Whether another source is driving this control, and who.
  final LiveInfo live;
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
            live: live,
            trailing: '${(v * 100).round()}%',
            onRelease: m.intensity == null
                ? null
                : () => rig.releaseAttributes(entry.id, {
                    FixtureAttribute.intensity,
                  }),
          ),
          StepSlider(
            id: 'fader:${entry.id}:${ch.key}',
            value: v,
            step: 0.01,
            live: rig.liveFraction(entry, ch.key),
            driven: live.driven,
            onChanged: enabled ? (x) => rig.setIntensity(entry.id, x) : null,
          ),
        ],
      );
    }

    final max = control.is16Bit ? 65535 : 255;
    // The thumb shows your setting (or what it implies); the live marker
    // shows what is going out.
    final offs = rig.channelOffsets(entry, ch.key);
    final coarse =
        m.raw[ch.key] ??
        rig.expectedValue(entry, control.offsets.first) ??
        ch.defaultValue;
    final fineSet = m.raw.containsKey(ch.key)
        ? (m.fine[ch.key] ?? 0)
        : (offs?.fine == null ? 0 : rig.expectedValue(entry, offs!.fine!) ?? 0);
    final value = control.is16Bit ? (coarse << 8) | fineSet : coarse;
    final liveFrac = rig.liveFraction(entry, ch.key);
    final liveCoarse = rig.liveValue(entry, control.offsets.first);
    final liveFine = offs?.fine == null
        ? null
        : rig.liveValue(entry, offs!.fine!);
    final cap = ch.capabilityAt(coarse);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          live: live,
          trailing:
              '${(value / max * 100).round()}% · DMX $coarse'
              '${control.is16Bit ? '.$fineSet' : ''}',
          out: liveCoarse == null
              ? null
              : 'out $liveCoarse${control.is16Bit ? '.${liveFine ?? 0}' : ''}',
          onRelease: m.raw.containsKey(ch.key)
              ? () => rig.releaseChannels(entry.id, [ch.key])
              : null,
        ),
        StepSlider(
          id: 'fader:${entry.id}:${ch.key}',
          value: value.toDouble().clamp(0, max.toDouble()),
          max: max.toDouble(),
          // One DMX step: the coarse byte on 16-bit channels.
          step: control.is16Bit ? 256 : 1,
          live: liveFrac == null ? null : liveFrac * max,
          driven: live.driven,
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
    this.live = const LiveInfo(driven: false),
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;

  /// Whether another source is driving this control, and who.
  final LiveInfo live;

  @override
  Widget build(BuildContext context) {
    final m = rig.manual(entry.id);
    final pan = m.pan ?? control.channels[0].defaultValue / 255;
    final tilt = m.tilt ?? control.channels[1].defaultValue / 255;
    final travel = rig.travelDeg(entry);
    void set(double p, double t) => rig.setPanTilt(entry.id, p, t);
    String deg(double v, double range) => '${(v * range).toStringAsFixed(1)}°';
    final limited = !entry.limits.isNone;
    final out = rig.livePanTilt(entry);
    final outDmx = [for (final o in control.offsets) rig.liveValue(entry, o)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlHeader(
          label: control.label,
          entry: entry,
          control: control,
          rig: rig,
          live: live,
          trailing:
              '${control.is16Bit ? '16-bit' : '8-bit'}'
              '${limited ? ' · limited' : ''}',
          out: outDmx.contains(null) ? null : 'out ${outDmx.join(' / ')}',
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
              limits: entry.limits,
              live: out,
              driven: live.driven,
              onChanged: set,
            ),
          ),
        ),
        Row(
          children: [
            SizedBox(width: 88, child: Text('Pan ${deg(pan, travel.pan)}')),
            Expanded(
              child: StepSlider(
                id: 'pan:${entry.id}',
                value: pan,
                step: 1 / travel.pan,
                live: out?.pan,
                driven: live.driven,
                onChanged: (v) => set(v, tilt),
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(width: 88, child: Text('Tilt ${deg(tilt, travel.tilt)}')),
            Expanded(
              child: StepSlider(
                id: 'tilt:${entry.id}',
                value: tilt,
                step: 1 / travel.tilt,
                live: out?.tilt,
                driven: live.driven,
                onChanged: (v) => set(pan, v),
              ),
            ),
          ],
        ),
        if (live.driven && out != null)
          Text(
            'Going out: pan ${deg(out.pan, travel.pan)}, '
            'tilt ${deg(out.tilt, travel.tilt)}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: StepSlider.liveColor),
          ),
        Text(
          'Arrows move 1°. Degrees count from the start of the travel '
          '(${travel.pan.round()}° pan, ${travel.tilt.round()}° tilt).',
          style: Theme.of(context).textTheme.bodySmall,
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
    this.live = const LiveInfo(driven: false),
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

  /// Whether another source is driving this control, and who.
  final LiveInfo live;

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
          live: live,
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
                child: StepSlider(
                  id: 'level:${entry.id}',
                  value: m.intensity ?? 0,
                  step: 0.01,
                  onChanged: (v) => rig.setIntensity(entry.id, v),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        for (final (i, ch) in control.channels.indexed)
          _emitterRow(context, m, i, ch),
      ],
    );
  }

  Widget _emitterRow(
    BuildContext context,
    ManualState m,
    int i,
    ChannelDef ch,
  ) {
    final offset = control.offsets[i];
    final set = m.raw[ch.key] ?? rig.expectedValue(entry, offset) ?? 0;
    final out = rig.liveValue(entry, offset);
    final driven = rig.isDriven(entry, [offset]);
    return Row(
      children: [
        SizedBox(width: 90, child: Text('${ch.color ?? ch.name} $set')),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: _emitterColors[ch.color],
              thumbColor: _emitterColors[ch.color],
            ),
            child: StepSlider(
              id: 'emitter:${entry.id}:${ch.key}',
              step: 1,
              value: set.toDouble(),
              max: 255,
              live: out?.toDouble(),
              driven: driven,
              onChanged: (v) => rig.setRaw(entry.id, ch.key, v.round()),
            ),
          ),
        ),
        SizedBox(
          width: 30,
          child: Text(
            driven && out != null ? '$out' : '',
            key: Key('emitter-out:${entry.id}:${ch.key}'),
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: StepSlider.liveColor,
              fontWeight: FontWeight.w600,
            ),
          ),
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
    this.live = const LiveInfo(driven: false),
    this.enabled = true,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final ChannelControl control;

  /// Whether another source is driving this control, and who.
  final LiveInfo live;
  final bool enabled;

  static const _maxChips = 8;

  @override
  Widget build(BuildContext context) {
    final ch = control.channel;
    final m = rig.manual(entry.id);
    final v =
        m.raw[ch.key] ??
        rig.expectedValue(entry, control.offsets.first) ??
        ch.defaultValue;
    final selected = control.optionAt(v);
    final out = rig.liveValue(entry, control.offsets.first);
    // The option going out, when another source has picked a different one.
    final outOption = live.driven && out != null ? control.optionAt(out) : null;
    final showOut = outOption != null && !identical(outOption, selected);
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
          live: live,
          onRelease: m.raw.containsKey(ch.key)
              ? () => rig.releaseChannels(entry.id, [ch.key])
              : null,
        ),
        if (showOut && !buttons.contains(outOption))
          Text(
            'Going out: ${outOption.label} ($out)',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: StepSlider.liveColor),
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
                  // Amber ring: what another source is sending now.
                  side: showOut && identical(o, outOption)
                      ? const BorderSide(color: StepSlider.liveColor, width: 2)
                      : null,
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
                child: StepSlider(
                  id: 'within:${entry.id}:${ch.key}',
                  step: 1,
                  value: v.toDouble().clamp(
                    selected.start.toDouble(),
                    selected.end.toDouble(),
                  ),
                  min: selected.start.toDouble(),
                  max: selected.end.toDouble(),
                  divisions: selected.end - selected.start,
                  label: '$v',
                  live: out != null && selected.contains(out)
                      ? out.toDouble()
                      : null,
                  driven: live.driven,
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
