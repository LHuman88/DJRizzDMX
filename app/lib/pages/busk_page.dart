import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_busk_controller.dart';
import '../ai/special_effect_sheet.dart';
import '../busk/busk_controller.dart';
import '../music/music_controller.dart';
import '../music/song_prep.dart';
import '../rig_controller.dart';
import '../settings/app_settings.dart';
import 'music_page.dart';

/// The live busker screen, for a large touch screen used standing in the
/// dark. Same order every time: tempo across the top, groups on the left,
/// content (looks, colour, intensity, position, effects) in the middle,
/// masters on the right, safety and flash buttons along the bottom.
///
/// With the music side ([music], [ai], [settings]) it is also the music
/// page: the beat input sits in the top bar, and AI Busk, now playing,
/// song prep and biases sit under the masters on a wide screen, and after
/// them on a narrow one.
class BuskPage extends StatefulWidget {
  const BuskPage({
    super.key,
    required this.rig,
    required this.busk,
    this.music,
    this.ai,
    this.settings,
    this.prep,
  });

  final RigController rig;
  final BuskController busk;
  final MusicController? music;
  final AiBuskController? ai;
  final AppSettings? settings;
  final SongPrep? prep;

  @override
  State<BuskPage> createState() => _BuskPageState();
}

class _BuskPageState extends State<BuskPage> {
  RigController get rig => widget.rig;
  BuskController get busk => widget.busk;

  /// The music cards, made once and kept: the page rebuilds with every
  /// engine frame, and handing Flutter the same card widgets lets it skip
  /// them. Each card listens to what it shows and rebuilds on its own.
  List<Widget>? _cards;

  List<Widget>? _musicCards() {
    final w = widget;
    if (w.music == null || w.ai == null || w.settings == null) return null;
    return _cards ??= MusicPanel(
      music: w.music!,
      busk: w.ai!,
      settings: w.settings!,
      prep: w.prep,
    ).cards();
  }

  @override
  void didUpdateWidget(BuskPage old) {
    super.didUpdateWidget(old);
    if (old.music != widget.music ||
        old.ai != widget.ai ||
        old.settings != widget.settings ||
        old.prep != widget.prep) {
      _cards = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: busk,
      builder: (context, _) {
        busk.syncGroups();
        final panel = _musicCards();
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 1000;
            final groups = _GroupColumn(busk: busk, wide: wide, ai: widget.ai);
            final content = _Content(
              rig: rig,
              busk: busk,
              settings: widget.settings,
              ai: widget.ai,
            );
            final masters = _Masters(rig: rig, busk: busk);
            return Column(
              children: [
                _TempoBar(busk: busk, music: widget.music),
                const Divider(height: 1),
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: 190, child: groups),
                            const VerticalDivider(width: 1),
                            Expanded(child: content),
                            const VerticalDivider(width: 1),
                            SizedBox(
                              width: panel == null
                                  ? [
                                      (busk.groups.length + 4) * 76.0 + 48,
                                      box.maxWidth * 0.48,
                                    ].reduce((a, b) => a < b ? a : b)
                                  : (box.maxWidth * 0.3).clamp(380.0, 480.0),
                              child: panel == null
                                  ? masters
                                  : Column(
                                      children: [
                                        SizedBox(height: 320, child: masters),
                                        const Divider(height: 1),
                                        Expanded(
                                          child: ListView(
                                            key: const Key('music-panel'),
                                            padding: const EdgeInsets.all(8),
                                            children: panel,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        )
                      : ListView(
                          key: const Key('busk-scroll'),
                          children: [
                            groups,
                            content,
                            SizedBox(height: 360, child: masters),
                            if (panel != null)
                              Padding(
                                key: const Key('music-panel'),
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: panel,
                                ),
                              ),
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
  const _TempoBar({required this.busk, this.music});
  final BuskController busk;

  /// The beat input (source and lock), when the music side is there.
  final MusicController? music;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                  style: theme.textTheme.headlineSmall?.copyWith(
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
          if (music != null) BeatInputBar(music: music!),
          _Pad(
            key: const Key('busk-tap'),
            label: 'TAP',
            width: 120,
            height: 52,
            color: const Color(0xFF3A2A66),
            onDown: busk.tap,
          ),
          _Pad(
            key: const Key('busk-sync'),
            label: 'THIS IS\nTHE 1',
            width: 100,
            height: 52,
            onDown: busk.resync,
          ),
          _Pad(
            key: const Key('busk-half'),
            label: '÷2',
            width: 64,
            height: 52,
            onTap: () => busk.setBpm(busk.bpm / 2),
          ),
          _Pad(
            key: const Key('busk-double'),
            label: '×2',
            width: 64,
            height: 52,
            onTap: () => busk.setBpm(busk.bpm * 2),
          ),
          const SizedBox(width: 8),
          SegmentedButton<Quantize>(
            key: const Key('busk-quantize'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(minimumSize: const Size(0, 48)),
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
            height: 52,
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
  const _GroupColumn({required this.busk, required this.wide, this.ai});
  final BuskController busk;
  final bool wide;

  /// AI Busk, for its AI DRIVES toggles under the groups.
  final AiBuskController? ai;

  @override
  Widget build(BuildContext context) {
    final pads = [
      for (final g in busk.groups)
        _Pad(
          key: Key('busk-group:${g.id}'),
          label: g.name,
          sub: '${g.fixtureIds.length}',
          width: wide ? double.infinity : 150,
          height: 52,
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
            if (ai != null) ...[
              const SizedBox(height: 10),
              const _Header('AI DRIVES', hint: 'untick to run by hand'),
              SizedBox(width: 320, child: AiDrivesList(busk: ai!)),
            ],
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        header,
        for (final p in pads)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: p),
        if (ai != null) ...[
          const SizedBox(height: 6),
          const _Header('AI DRIVES'),
          AiDrivesList(busk: ai!),
        ],
      ],
    );
  }
}

// ---- Content ----

class _Content extends StatelessWidget {
  const _Content({
    required this.rig,
    required this.busk,
    this.settings,
    this.ai,
  });
  final RigController rig;
  final BuskController busk;

  /// AI Busk, for its biases at the bottom of the centre zone.
  final AiBuskController? ai;

  /// For the AI special effect generator's Claude key.
  final AppSettings? settings;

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
    // Controls no fixture in the selection can use are greyed out.
    final can = busk.selectionAbilities;
    VoidCallback? ifCan(BuskAbility a, VoidCallback f) =>
        can.contains(a) ? f : null;
    return SingleChildScrollView(
      key: const Key('busk-content'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Header('LOOKS', hint: 'hold to rename or delete'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in scenes)
                _Pad(
                  key: Key('busk-look:${s.id}'),
                  label: s.name,
                  width: 120,
                  height: 48,
                  onTap: () => busk.recallLook(s.id),
                  onLongPress: busk.locked ? null : () => _lookMenu(context, s),
                ),
              _Pad(
                key: const Key('busk-save-look'),
                label: 'Save look',
                icon: Icons.add,
                width: 120,
                height: 48,
                outlined: true,
                onTap: busk.locked
                    ? null
                    : () => rig.captureScene('Look ${scenes.length + 1}'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const _Header('COLOUR'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in BuskController.palette)
                _Pad(
                  key: Key('busk-color:${c.name}'),
                  label: c.name,
                  width: 84,
                  height: 44,
                  color: _toColor(c.rgb),
                  darkText: c.rgb.g > 0.6 || (c.rgb.r > 0.9 && c.rgb.b > 0.6),
                  onTap: ifCan(BuskAbility.color, () => busk.setColor(c.rgb)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 24,
            runSpacing: 10,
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
                          width: 60,
                          height: 48,
                          onTap: ifCan(
                            BuskAbility.intensity,
                            () => busk.setIntensity(v),
                          ),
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
                          width: 80,
                          height: 48,
                          onTap: ifCan(
                            BuskAbility.movement,
                            () => busk.setPosition(id),
                          ),
                        ),
                      // The venue's own points (Venue page): aim the
                      // selected movers there.
                      for (final p in rig.venue.points)
                        _Pad(
                          key: Key('busk-room:${p.id}'),
                          label: p.name,
                          icon: Icons.place_outlined,
                          width: 124,
                          height: 48,
                          color: const Color(0xFF16303A),
                          onTap: ifCan(BuskAbility.movement, () {
                            if (busk.aimAt(p.point) == 0) {
                              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'No selected mover is placed in the venue '
                                    'and can reach ${p.name}',
                                  ),
                                ),
                              );
                            }
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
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
          for (final family in BuskEffectFamily.values)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              // Label, pads, then the family's own options, on one row
              // when there is room.
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(switch (family) {
                      BuskEffectFamily.intensity => 'Intensity',
                      BuskEffectFamily.color => 'Colour',
                      BuskEffectFamily.position => 'Movement',
                    }, style: Theme.of(context).textTheme.labelMedium),
                  ),
                  for (final k in BuskEffectKind.values)
                    if (k.family == family)
                      _Pad(
                        key: Key('busk-fx:${k.name}'),
                        label: k.label,
                        icon: _fxIcons[k],
                        width: 120,
                        height: 48,
                        lit: busk.activeOnSelection(k) != null,
                        dim: busk.isRunning(k),
                        onTap: ifCan(
                          BuskAbility.forFamily(family),
                          () => busk.toggleEffect(k),
                        ),
                      ),
                  if (family == BuskEffectFamily.intensity)
                    SegmentedButton<double>(
                      key: const Key('busk-int-speed'),
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(value: 0.25, label: Text('¼')),
                        ButtonSegment(value: 0.5, label: Text('½')),
                        ButtonSegment(value: 1, label: Text('×1')),
                        ButtonSegment(value: 2, label: Text('×2')),
                        ButtonSegment(value: 4, label: Text('×4')),
                      ],
                      selected: {busk.intensitySpeed},
                      onSelectionChanged: (v) =>
                          busk.setIntensitySpeed(v.first),
                    ),
                  if (family == BuskEffectFamily.color)
                    _ChaseColors(busk: busk),
                  if (family == BuskEffectFamily.color) ...[
                    // Beam: gobo wheel, prism and frost, on this row so the
                    // centre zone still fits a 1080p screen.
                    const SizedBox(width: 8),
                    Text(
                      'Beam',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    for (final (choice, label, icon, ability) in const [
                      (
                        GoboChoice.open,
                        'Open',
                        Icons.circle_outlined,
                        BuskAbility.gobo,
                      ),
                      (
                        GoboChoice.pattern,
                        'Gobo',
                        Icons.blur_circular,
                        BuskAbility.gobo,
                      ),
                      (
                        GoboChoice.shake,
                        'Shake',
                        Icons.vibration,
                        BuskAbility.goboShake,
                      ),
                    ])
                      _Pad(
                        key: Key('busk-gobo:${choice.name}'),
                        label: label,
                        icon: icon,
                        width: 92,
                        height: 48,
                        lit:
                            can.contains(ability) &&
                            busk.goboOnSelection() == choice,
                        onTap: busk.locked
                            ? null
                            : ifCan(ability, () => busk.setGobo(choice)),
                      ),
                    _Pad(
                      key: const Key('busk-prism'),
                      label: 'Prism',
                      icon: Icons.change_history,
                      width: 92,
                      height: 48,
                      lit: busk.prismOnSelection,
                      onTap: busk.locked
                          ? null
                          : ifCan(BuskAbility.prism, busk.togglePrism),
                    ),
                    _Pad(
                      key: const Key('busk-frost'),
                      label: 'Frost',
                      icon: Icons.blur_on,
                      width: 92,
                      height: 48,
                      lit: busk.frostOnSelection,
                      onTap: busk.locked
                          ? null
                          : ifCan(BuskAbility.frost, busk.toggleFrost),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 8),
          const _Header('SPECIAL FX', hint: 'made with AI · hold for options'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final fx in rig.specialEffects)
                _Pad(
                  key: Key('busk-sfx:${fx.id}'),
                  label: fx.name,
                  icon: Icons.auto_awesome_motion,
                  width: 120,
                  height: 48,
                  lit: busk.specialOnSelection(fx.id),
                  dim: busk.specialRunning(fx.id),
                  onTap: () => busk.toggleSpecial(fx),
                  onLongPress: busk.locked
                      ? null
                      : () => _specialMenu(context, fx),
                ),
              _Pad(
                key: const Key('busk-sfx-new'),
                label: 'New AI effect',
                icon: Icons.auto_awesome,
                width: 120,
                height: 48,
                outlined: true,
                onTap: busk.locked || settings == null
                    ? null
                    : () => showSpecialEffectStudio(
                        context,
                        busk: busk,
                        settings: settings!,
                      ),
              ),
            ],
          ),
          if (ai != null) ...[
            const SizedBox(height: 8),
            const _Header(
              'AI BUSK BIASES',
              hint: 'used for the next design; Redesign applies them now',
            ),
            BiasStrip(busk: ai!),
          ],
        ],
      ),
    );
  }

  /// Hold on a look: rename or delete it (delete asks first).
  Future<void> _lookMenu(BuildContext context, Scene look) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(look.name)),
            ListTile(
              key: const Key('look-menu:rename'),
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              key: const Key('look-menu:delete'),
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'rename':
        final name = await _askName(
          context,
          title: 'Rename look',
          initial: look.name,
        );
        if (name != null) rig.renameScene(look.id, name);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: Text('Delete "${look.name}"?'),
            content: const Text(
              'The look is removed from this event. This can\'t be undone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('look-delete-ok'),
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (ok == true) rig.deleteScene(look.id);
    }
  }

  Future<void> _specialMenu(BuildContext context, SpecialEffect fx) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(fx.name),
              subtitle: fx.summary.isEmpty ? null : Text(fx.summary),
            ),
            if (settings != null)
              ListTile(
                key: const Key('sfx-menu:refine'),
                leading: const Icon(Icons.auto_fix_high),
                title: const Text('Test and refine with AI'),
                onTap: () => Navigator.pop(c, 'refine'),
              ),
            ListTile(
              key: const Key('sfx-menu:rename'),
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              key: const Key('sfx-menu:delete'),
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'refine':
        await showSpecialEffectStudio(
          context,
          busk: busk,
          settings: settings!,
          editing: fx,
        );
      case 'rename':
        final name = await _askName(
          context,
          title: 'Rename effect',
          initial: fx.name,
        );
        if (name != null) rig.renameSpecialEffect(fx.id, name);
      case 'delete':
        busk.stopSpecial(fx.id);
        rig.deleteSpecialEffect(fx.id);
    }
  }
}

/// Asks for a name; null if cancelled or left empty.
Future<String?> _askName(
  BuildContext context, {
  required String title,
  required String initial,
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (d) => _NameDialog(title: title, initial: initial),
  );
  final t = name?.trim() ?? '';
  return t.isEmpty ? null : t;
}

/// Asks for a name. Owns its text controller, so it lives as long as the
/// dialog does, closing animation included.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const Key('name-field'),
      controller: _c,
      autofocus: true,
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('name-ok'),
        onPressed: () => Navigator.pop(context, _c.text),
        child: const Text('OK'),
      ),
    ],
  );
}

/// The colour chase's colours as swatches; tap to pick them.
class _ChaseColors extends StatelessWidget {
  const _ChaseColors({required this.busk});
  final BuskController busk;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('busk-chase-colors'),
      // Short label, so the beam pads fit on this row.
      borderRadius: BorderRadius.circular(8),
      onTap: busk.locked ? null : () => _pick(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Chase ', style: Theme.of(context).textTheme.labelMedium),
            for (final c in busk.chaseColors)
              Container(
                width: 18,
                height: 18,
                margin: const EdgeInsets.only(left: 3),
                decoration: BoxDecoration(
                  color: _toColor(c),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: Colors.white24),
                ),
              ),
            const Icon(Icons.edit, size: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showDialog<List<Rgb>>(
      context: context,
      builder: (_) => _ChaseColorDialog(initial: busk.chaseColors),
    );
    if (picked != null) busk.setChaseColors(picked);
  }
}

class _ChaseColorDialog extends StatefulWidget {
  const _ChaseColorDialog({required this.initial});
  final List<Rgb> initial;

  @override
  State<_ChaseColorDialog> createState() => _ChaseColorDialogState();
}

class _ChaseColorDialogState extends State<_ChaseColorDialog> {
  late final List<Rgb> _chosen = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Colour chase colours'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tap colours in the order the chase should step '
              'through them (2 to 8). Tap a chosen colour below to remove it.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in BuskController.palette)
                  InkWell(
                    key: Key('chase-pick:${c.name}'),
                    onTap: _chosen.length >= 8
                        ? null
                        : () => setState(() => _chosen.add(c.rgb)),
                    child: Container(
                      width: 56,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _toColor(c.rgb),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        c.name,
                        style: TextStyle(
                          fontSize: 11,
                          color:
                              c.rgb.g > 0.6 || (c.rgb.r > 0.9 && c.rgb.b > 0.6)
                              ? Colors.black
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Chase order'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, c) in _chosen.indexed)
                  InkWell(
                    key: Key('chase-chosen:$i'),
                    onTap: () => setState(() => _chosen.removeAt(i)),
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _toColor(c),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white38),
                      ),
                      child: Text('${i + 1}'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('chase-ok'),
          onPressed: _chosen.length < 2
              ? null
              : () => Navigator.pop(context, _chosen),
          child: const Text('Use these'),
        ),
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
              padding: const EdgeInsets.only(bottom: 6),
              child: _Pad(
                key: Key('busk-speed:$v'),
                label: label,
                width: 68,
                height: 48,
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
            height: 60,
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
            height: 60,
            color: const Color(0xFF3B3320),
            onTap: busk.punt,
          ),
          _Pad(
            key: const Key('busk-release'),
            label: 'RELEASE',
            sub: 'FX, flash, masters',
            width: 140,
            height: 60,
            onTap: busk.locked ? null : busk.releaseAll,
          ),
          const SizedBox(width: 24),
          _Pad(
            key: const Key('busk-strobe'),
            label: 'STROBE',
            sub: 'hold · ${busk.strobeHz.toStringAsFixed(0)} Hz',
            width: 150,
            height: 60,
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
            height: 60,
            lit: busk.strobeLatched,
            onTap: () => busk.setStrobeLatched(!busk.strobeLatched),
          ),
          for (final hz in rates)
            _Pad(
              key: Key('busk-strobe-rate:${hz.toStringAsFixed(0)}'),
              label: '${hz.toStringAsFixed(0)} Hz',
              width: 70,
              height: 60,
              lit: busk.strobeHz == hz,
              onTap: () => busk.setStrobeRate(hz),
            ),
          _Pad(
            key: const Key('busk-strobe-unlock'),
            label: busk.strobeUnlocked ? 'Fast strobe\nON' : 'Unlock\n> 3 Hz',
            width: 100,
            height: 60,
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
            height: 60,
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
      padding: const EdgeInsets.only(bottom: 4),
      child: Text.rich(
        TextSpan(
          text: text,
          style: t.labelMedium?.copyWith(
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
        opacity: enabled ? 1 : 0.5,
        child: icon != null && height < 60
            // Short pads put the icon beside the label.
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: textColor),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              )
            : Column(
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
                      fontSize: height < 60 ? 14 : 15,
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
    // Disabled pads (nothing selected can use them) fade, colour and all.
    if (!enabled) body = Opacity(opacity: 0.45, child: body);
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
