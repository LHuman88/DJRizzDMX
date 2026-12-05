import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../busk/busk_controller.dart';
import '../rig_controller.dart';

/// The live busker screen, for a large touch screen used standing in the
/// dark. Same order every time: tempo across the top, groups on the left,
/// content (looks, colour, intensity, position, effects) in the middle,
/// masters on the right, safety and flash buttons along the bottom.
class BuskPage extends StatelessWidget {
  const BuskPage({super.key, required this.rig, required this.busk});

  final RigController rig;
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: busk,
      builder: (context, _) {
        busk.syncGroups();
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 1000;
            final groups = _GroupColumn(busk: busk, wide: wide);
            final content = _Content(rig: rig, busk: busk);
            final masters = _Masters(rig: rig, busk: busk);
            return Column(
              children: [
                _TempoBar(busk: busk),
                const Divider(height: 1),
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: 170, child: groups),
                            const VerticalDivider(width: 1),
                            Expanded(child: content),
                            const VerticalDivider(width: 1),
                            SizedBox(
                              width: [
                                (busk.groups.length + 4) * 76.0 + 48,
                                box.maxWidth * 0.48,
                              ].reduce((a, b) => a < b ? a : b),
                              child: masters,
                            ),
                          ],
                        )
                      : ListView(
                          children: [
                            groups,
                            content,
                            SizedBox(height: 360, child: masters),
                          ],
                        ),
                ),
                const Divider(height: 1),
                _BottomBar(rig: rig, busk: busk),
              ],
            );
          },
        );
      },
    );
  }
}

// ---- Tempo bar ----

class _TempoBar extends StatelessWidget {
  const _TempoBar({required this.busk});
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 104,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  busk.bpm.toStringAsFixed(1),
                  key: const Key('busk-bpm'),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  busk.audioTempo ? 'BPM · audio' : 'BPM · tap',
                  key: const Key('busk-tempo-source'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: busk.audioTempo ? Colors.greenAccent : null,
                  ),
                ),
              ],
            ),
          ),
          _BeatDots(busk: busk),
          _Pad(
            key: const Key('busk-tap'),
            label: 'TAP',
            width: 120,
            height: 64,
            color: const Color(0xFF3A2A66),
            onDown: busk.tap,
          ),
          _Pad(
            key: const Key('busk-sync'),
            label: 'THIS IS\nTHE 1',
            width: 100,
            height: 64,
            onDown: busk.resync,
          ),
          _Pad(
            key: const Key('busk-half'),
            label: '÷2',
            width: 64,
            height: 64,
            onTap: () => busk.setBpm(busk.bpm / 2),
          ),
          _Pad(
            key: const Key('busk-double'),
            label: '×2',
            width: 64,
            height: 64,
            onTap: () => busk.setBpm(busk.bpm * 2),
          ),
          const SizedBox(width: 8),
          SegmentedButton<Quantize>(
            key: const Key('busk-quantize'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(minimumSize: const Size(0, 56)),
            segments: [
              for (final q in Quantize.values)
                ButtonSegment(
                  value: q,
                  label: Text(q == Quantize.off ? 'Fire now' : 'On ${q.label}'),
                ),
            ],
            selected: {busk.quantize},
            onSelectionChanged: (s) => busk.setQuantize(s.first),
          ),
          const SizedBox(width: 8),
          _Pad(
            key: const Key('busk-lock'),
            label: busk.locked ? 'LOCKED' : 'Lock',
            icon: busk.locked ? Icons.lock : Icons.lock_open,
            width: 120,
            height: 64,
            lit: busk.locked,
            litColor: Colors.orange,
            onTap: () => busk.setLocked(!busk.locked),
          ),
        ],
      ),
    );
  }
}

/// Four dots, one lit per beat of the bar, plus a pulse on each beat.
class _BeatDots extends StatefulWidget {
  const _BeatDots({required this.busk});
  final BuskController busk;

  @override
  State<_BeatDots> createState() => _BeatDotsState();
}

class _BeatDotsState extends State<_BeatDots>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  int _beat = -1;
  double _frac = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      final b = widget.busk.beatsNow;
      final beat = b.floor() % 4;
      final frac = b - b.floorToDouble();
      if (beat != _beat || (frac < 0.25) != (_frac < 0.25)) {
        setState(() {
          _beat = beat;
          _frac = frac;
        });
      }
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hot = _frac < 0.25;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 4; i++)
          Container(
            key: Key('beat-dot:$i'),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i == _beat
                  ? (i == 0 ? Colors.redAccent : Colors.greenAccent).withValues(
                      alpha: hot ? 1 : 0.45,
                    )
                  : Colors.white12,
            ),
          ),
      ],
    );
  }
}

// ---- Groups ----

class _GroupColumn extends StatelessWidget {
  const _GroupColumn({required this.busk, required this.wide});
  final BuskController busk;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final pads = [
      for (final g in busk.groups)
        _Pad(
          key: Key('busk-group:${g.id}'),
          label: g.name,
          sub: '${g.fixtureIds.length}',
          width: wide ? double.infinity : 150,
          height: 72,
          lit: busk.selected.contains(g.id),
          onTap: () => busk.selectGroup(g.id),
          onLongPress: () => busk.selectGroup(g.id, add: true),
        ),
    ];
    final header = const _Header('GROUPS', hint: 'hold to add');
    if (!wide) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            Wrap(spacing: 8, runSpacing: 8, children: pads),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        header,
        for (final p in pads)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: p),
      ],
    );
  }
}

// ---- Content ----

class _Content extends StatelessWidget {
  const _Content({required this.rig, required this.busk});
  final RigController rig;
  final BuskController busk;

  static const _fxIcons = {
    BuskEffectKind.pulse: Icons.waves,
    BuskEffectKind.chase: Icons.double_arrow,
    BuskEffectKind.hit: Icons.bolt,
    BuskEffectKind.sparkle: Icons.auto_awesome,
    BuskEffectKind.rainbow: Icons.looks,
    BuskEffectKind.colorChase: Icons.palette,
    BuskEffectKind.circle: Icons.radio_button_unchecked,
    BuskEffectKind.figure8: Icons.all_inclusive,
    BuskEffectKind.panSweep: Icons.swap_horiz,
    BuskEffectKind.tiltSweep: Icons.swap_vert,
  };

  @override
  Widget build(BuildContext context) {
    final scenes = rig.scenes;
    return ListView(
      padding: const EdgeInsets.all(12),
      shrinkWrap: true,
      primary: false,
      children: [
        const _Header('LOOKS'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in scenes)
              _Pad(
                key: Key('busk-look:${s.id}'),
                label: s.name,
                width: 150,
                height: 72,
                onTap: () => busk.recallLook(s.id),
              ),
            _Pad(
              key: const Key('busk-save-look'),
              label: 'Save look',
              icon: Icons.add,
              width: 150,
              height: 72,
              outlined: true,
              onTap: busk.locked
                  ? null
                  : () => rig.captureScene('Look ${scenes.length + 1}'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const _Header('COLOUR'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in BuskController.palette)
              _Pad(
                key: Key('busk-color:${c.name}'),
                label: c.name,
                width: 96,
                height: 72,
                color: _toColor(c.rgb),
                darkText: c.rgb.g > 0.6 || (c.rgb.r > 0.9 && c.rgb.b > 0.6),
                onTap: () => busk.setColor(c.rgb),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 32,
          runSpacing: 16,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Header('INTENSITY'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, v) in const [
                      ('Full', 1.0),
                      ('75%', 0.75),
                      ('50%', 0.5),
                      ('25%', 0.25),
                      ('Off', 0.0),
                    ])
                      _Pad(
                        key: Key('busk-int:$label'),
                        label: label,
                        width: 80,
                        height: 64,
                        onTap: () => busk.setIntensity(v),
                      ),
                  ],
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Header('POSITION', hint: 'movers'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, id) in const [
                      ('Centre', 'centre'),
                      ('Fan', 'fan'),
                      ('Cross', 'cross'),
                    ])
                      _Pad(
                        key: Key('busk-pos:$id'),
                        label: label,
                        width: 96,
                        height: 64,
                        onTap: () => busk.setPosition(id),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const _Header('EFFECTS'),
            const SizedBox(width: 24),
            SegmentedButton<double>(
              key: const Key('busk-spread'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, label: Text('Together')),
                ButtonSegment(value: 1, label: Text('Spread')),
              ],
              selected: {busk.spread},
              onSelectionChanged: (s) => busk.setSpread(s.first),
            ),
            TextButton.icon(
              key: const Key('busk-stop-fx'),
              onPressed: busk.locked ? null : () => busk.stopEffects(),
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop FX on selection'),
            ),
          ],
        ),
        for (final family in BuskEffectFamily.values) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Text(switch (family) {
              BuskEffectFamily.intensity => 'Intensity',
              BuskEffectFamily.color => 'Colour',
              BuskEffectFamily.position => 'Movement',
            }, style: Theme.of(context).textTheme.labelMedium),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in BuskEffectKind.values)
                if (k.family == family)
                  _Pad(
                    key: Key('busk-fx:${k.name}'),
                    label: k.label,
                    icon: _fxIcons[k],
                    width: 130,
                    height: 72,
                    lit: busk.activeOnSelection(k) != null,
                    dim: busk.isRunning(k),
                    onTap: () => busk.toggleEffect(k),
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

Color _toColor(Rgb c) => Color.from(alpha: 1, red: c.r, green: c.g, blue: c.b);

// ---- Masters ----

class _Masters extends StatelessWidget {
  const _Masters({required this.rig, required this.busk});
  final RigController rig;
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    final strips = <Widget>[
      _FaderStrip(
        key: const Key('busk-strip:grand'),
        label: 'Grand',
        value: rig.master,
        color: Colors.white,
        onChanged: busk.setGrandMaster,
      ),
      for (final g in busk.groups)
        _FaderStrip(
          key: Key('busk-strip:${g.id}'),
          label: g.name,
          value: busk.groupLevel(g.id),
          onChanged: (v) => busk.setGroupLevel(g.id, v),
          flashKey: Key('busk-flash:${g.id}'),
          flashing: busk.isFlashing(g.id),
          onFlash: (down) => busk.flash(g.id, down),
        ),
      const VerticalDivider(width: 16),
      _FaderStrip(
        key: const Key('busk-strip:energy'),
        label: 'Energy',
        value: busk.energy,
        color: Colors.deepOrangeAccent,
        onChanged: busk.setEnergy,
      ),
      _FaderStrip(
        key: const Key('busk-strip:size'),
        label: 'FX size',
        value: busk.size,
        color: Colors.lightBlueAccent,
        onChanged: busk.setSize,
      ),
      _SpeedStrip(busk: busk),
    ];
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Header('MASTERS'),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: strips,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FaderStrip extends StatelessWidget {
  const _FaderStrip({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.color,
    this.flashKey,
    this.flashing = false,
    this.onFlash,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final Color? color;
  final Key? flashKey;
  final bool flashing;
  final ValueChanged<bool>? onFlash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 76,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          children: [
            Text(
              '${(value * 100).round()}%',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Expanded(
              child: _VFader(
                value: value,
                color: color ?? theme.colorScheme.primary,
                onChanged: onChanged,
              ),
            ),
            const SizedBox(height: 6),
            if (onFlash != null)
              _Pad(
                key: flashKey,
                label: 'FLASH',
                width: 68,
                height: 56,
                lit: flashing,
                litColor: Colors.white,
                onHold: onFlash,
              )
            else
              const SizedBox(height: 56),
            const SizedBox(height: 4),
            SizedBox(
              height: 34,
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedStrip extends StatelessWidget {
  const _SpeedStrip({required this.busk});
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 76,
      child: Column(
        children: [
          Text('FX speed', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 4),
          for (final (label, v) in const [
            ('×2', 2.0),
            ('×1', 1.0),
            ('½', 0.5),
            ('¼', 0.25),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Pad(
                key: Key('busk-speed:$v'),
                label: label,
                width: 68,
                height: 60,
                lit: busk.speed == v,
                onTap: () => busk.setSpeed(v),
              ),
            ),
        ],
      ),
    );
  }
}

/// A tall touch fader: touch anywhere on it to jump there, drag to move.
class _VFader extends StatelessWidget {
  const _VFader({
    required this.value,
    required this.color,
    required this.onChanged,
  });

  final double value;
  final Color color;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        void set(Offset p) =>
            onChanged((1 - p.dy / box.maxHeight).clamp(0.0, 1.0));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => set(d.localPosition),
          onVerticalDragStart: (d) => set(d.localPosition),
          onVerticalDragUpdate: (d) => set(d.localPosition),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: value.clamp(0.0, 1.0),
              widthFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---- Bottom bar ----

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.rig, required this.busk});
  final RigController rig;
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    final rates = [
      1.0,
      2.0,
      3.0,
      if (busk.strobeUnlocked) ...[6.0, 10.0],
    ];
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.all(10),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _Pad(
            key: const Key('busk-blackout'),
            label: rig.blackout ? 'BLACKOUT\nON' : 'BLACKOUT',
            width: 140,
            height: 76,
            lit: rig.blackout,
            litColor: Colors.red,
            color: const Color(0xFF4A1212),
            onTap: () => rig.setBlackout(!rig.blackout),
          ),
          _Pad(
            key: const Key('busk-punt'),
            label: 'PUNT LOOK',
            sub: 'safe warm wash',
            width: 140,
            height: 76,
            color: const Color(0xFF3B3320),
            onTap: busk.punt,
          ),
          _Pad(
            key: const Key('busk-release'),
            label: 'RELEASE',
            sub: 'FX, flash, masters',
            width: 140,
            height: 76,
            onTap: busk.locked ? null : busk.releaseAll,
          ),
          const SizedBox(width: 24),
          _Pad(
            key: const Key('busk-strobe'),
            label: 'STROBE',
            sub: 'hold · ${busk.strobeHz.toStringAsFixed(0)} Hz',
            width: 150,
            height: 76,
            lit: busk.strobing,
            litColor: Colors.white,
            color: const Color(0xFF2A2A3A),
            onHold: busk.strobe,
          ),
          _Pad(
            key: const Key('busk-strobe-latch'),
            label: 'Latch',
            icon: Icons.push_pin_outlined,
            width: 90,
            height: 76,
            lit: busk.strobeLatched,
            onTap: () => busk.setStrobeLatched(!busk.strobeLatched),
          ),
          for (final hz in rates)
            _Pad(
              key: Key('busk-strobe-rate:${hz.toStringAsFixed(0)}'),
              label: '${hz.toStringAsFixed(0)} Hz',
              width: 70,
              height: 76,
              lit: busk.strobeHz == hz,
              onTap: () => busk.setStrobeRate(hz),
            ),
          _Pad(
            key: const Key('busk-strobe-unlock'),
            label: busk.strobeUnlocked ? 'Fast strobe\nON' : 'Unlock\n> 3 Hz',
            width: 100,
            height: 76,
            lit: busk.strobeUnlocked,
            litColor: Colors.orange,
            outlined: !busk.strobeUnlocked,
            // Hold to confirm: a long-press, never a tap, lifts the
            // photosensitive-safety cap.
            onLongPress: () => busk.setStrobeUnlocked(!busk.strobeUnlocked),
          ),
          const SizedBox(width: 24),
          _Pad(
            key: const Key('busk-flash-selected'),
            label: 'FLASH',
            sub: 'selected · hold',
            width: 170,
            height: 76,
            lit: busk.selected.any(busk.isFlashing),
            litColor: Colors.white,
            color: const Color(0xFF3A3A3A),
            onHold: (down) {
              for (final g in busk.selected) {
                busk.flash(g, down);
              }
            },
          ),
        ],
      ),
    );
  }
}

// ---- Shared bits ----

class _Header extends StatelessWidget {
  const _Header(this.text, {this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          text: text,
          style: t.labelLarge?.copyWith(
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
            color: Colors.white70,
          ),
          children: [
            if (hint != null)
              TextSpan(
                text: '  $hint',
                style: t.labelSmall?.copyWith(color: Colors.white38),
              ),
          ],
        ),
      ),
    );
  }
}

/// A big touch pad. [onTap] latches; [onHold] fires on press and again on
/// release (for flash and strobe), and works with several fingers at once;
/// [onDown] fires on touch, without waiting for release (tap tempo).
class _Pad extends StatelessWidget {
  const _Pad({
    super.key,
    required this.label,
    this.sub,
    this.icon,
    required this.width,
    required this.height,
    this.color,
    this.lit = false,
    this.dim = false,
    this.litColor,
    this.darkText = false,
    this.outlined = false,
    this.onTap,
    this.onLongPress,
    this.onHold,
    this.onDown,
  });

  final String label;
  final String? sub;
  final IconData? icon;
  final double width;
  final double height;
  final Color? color;
  final bool lit;

  /// Running somewhere, but not on the selection.
  final bool dim;
  final Color? litColor;
  final bool darkText;
  final bool outlined;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHold;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = litColor ?? scheme.primary;
    final base = color ?? const Color(0xFF1E1E26);
    final enabled =
        onTap != null ||
        onLongPress != null ||
        onHold != null ||
        onDown != null;
    final textColor = darkText ? Colors.black : Colors.white;
    Widget body = AnimatedContainer(
      duration: const Duration(milliseconds: 80),
      width: width,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: outlined
            ? Colors.transparent
            : lit && color == null
            ? accent.withValues(alpha: 0.35)
            : base,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: lit
              ? accent
              : dim
              ? accent.withValues(alpha: 0.4)
              : Colors.white12,
          width: lit ? 3 : 1.5,
        ),
        boxShadow: lit
            ? [BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 12)]
            : null,
      ),
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) Icon(icon, size: 22, color: textColor),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: textColor,
                fontWeight: FontWeight.w600,
                fontSize: 15,
                height: 1.1,
              ),
            ),
            if (sub != null)
              Text(
                sub!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textColor.withValues(alpha: 0.6),
                  fontSize: 11,
                ),
              ),
          ],
        ),
      ),
    );
    if (onHold != null || onDown != null) {
      // Raw pointer events: fire on touch, release on lift, several pads
      // at once.
      return Listener(
        onPointerDown: (_) {
          onDown?.call();
          onHold?.call(true);
        },
        onPointerUp: (_) => onHold?.call(false),
        onPointerCancel: (_) => onHold?.call(false),
        child: body,
      );
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onLongPress,
        child: body,
      ),
    );
  }
}
