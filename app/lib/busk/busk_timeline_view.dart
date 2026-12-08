import 'dart:async';
import 'dart:math';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_busk_controller.dart';

/// AI Busk's whole-song plan, as the operator sees it: what is playing
/// now, a countdown to the next part, a scrolling strip of the song's
/// parts (coloured by their looks, height by how hard they play, ramps
/// and hits drawn in) with a playhead, and the next few parts spelled out.
///
/// Repaints about 15 times a second, so the playhead and countdown move
/// smoothly between beats.
class BuskTimelineView extends StatefulWidget {
  const BuskTimelineView({super.key, required this.busk});
  final AiBuskController busk;

  @override
  State<BuskTimelineView> createState() => _BuskTimelineViewState();
}

class _BuskTimelineViewState extends State<BuskTimelineView> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 66), (_) {
      if (mounted && widget.busk.running) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.busk.design;
    final p = widget.busk.player;
    if (d == null || p == null) return const SizedBox.shrink();
    if (d.timeline.isEmpty || p.cueIndex < 0) {
      // Say why the bars aren't shown, rather than leaving a gap.
      final why = switch (d.source) {
        'fallback' when widget.busk.designing =>
          'Song timeline: Claude is planning this song…',
        'fallback' => 'Song timeline: none for the built-in looks',
        _ when widget.busk.designing =>
          'Song timeline: this saved design is from before song timelines; '
              'Claude is planning it again…',
        _ =>
          'Song timeline: this design has none. Press "Redesign this song" '
              'to plan the whole song.',
      };
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          why,
          key: const Key('busk-timeline-none'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    final plan = TimelinePlan.of(d, p);
    final theme = Theme.of(context);
    final now = plan.cues[plan.current];
    final next = plan.current + 1 < plan.cues.length
        ? plan.cues[plan.current + 1]
        : null;
    return Column(
      key: const Key('busk-timeline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _PartTag(
              caption: 'NOW',
              cue: now,
              big: true,
              trailing: 'bar ${plan.bar.floor() + 1} of ${plan.totalBars}',
            ),
            if (next != null)
              _PartTag(
                key: const Key('busk-next'),
                caption: 'NEXT',
                cue: next,
                trailing: _countdown(plan, next),
              )
            else
              Text('Last part of the song', style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 110,
            child: CustomPaint(
              key: const Key('busk-strip'),
              painter: TimelineStripPainter(
                plan,
                labelStyle: theme.textTheme.labelSmall!.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  shadows: const [
                    Shadow(color: Colors.black, blurRadius: 3),
                    Shadow(color: Colors.black, blurRadius: 1),
                  ],
                ),
                tickStyle: theme.textTheme.labelSmall!.copyWith(
                  color: Colors.white60,
                  fontSize: 10,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text('Coming up', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        for (final c in plan.cues.skip(plan.current + 1).take(3))
          _UpcomingRow(cue: c, plan: plan),
        if (plan.current + 1 >= plan.cues.length)
          Text('Nothing after this part', style: theme.textTheme.bodySmall),
      ],
    );
  }

  static String _countdown(TimelinePlan plan, TimelineCue next) {
    final bars = max(0.0, next.start - plan.bar);
    final whole = bars.ceil();
    final secs = (bars * plan.secondsPerBar).round();
    return whole <= 0
        ? 'starting'
        : 'in $whole bar${whole == 1 ? '' : 's'} · ${secs}s';
  }
}

/// One cue of the timeline, ready to draw.
class TimelineCue {
  TimelineCue({
    required this.index,
    required this.part,
    required this.name,
    required this.start,
    required this.colours,
    required this.section,
  });

  final int index;
  final BuskPart part;
  final String name;
  final double start;
  final List<Color> colours;
  final BuskSection section;

  double get end => start + part.bars;

  /// 0–1 drawing height at the cue's start and end: the section's energy
  /// times the cue's level, with its ramp.
  double heightAt(double t) =>
      ((0.25 + 0.75 * section.energy / 5) * part.levelAt(t)).clamp(0.08, 1.0);

  /// A short description of the look: movement, beam and strobe.
  String get lookText {
    final l = section.looks.isEmpty ? null : section.looks.first;
    if (l == null) return section.name;
    final bits = <String>[
      section.name,
      if (l.shape != MoveShape.still) '${l.shape.name} on ${l.target.name}',
      if (l.shape == MoveShape.still) 'still',
      if (l.gobo != GoboChoice.open) '${l.gobo.name} gobo',
      if (l.prism) 'prism',
      if (l.strobe != StrobeMode.off) 'strobe ${l.strobe.name}',
      '${l.pattern.name} intensity',
    ];
    return bits.join(' · ');
  }
}

/// Everything the strip needs, from the design and the player's position.
class TimelinePlan {
  TimelinePlan({
    required this.cues,
    required this.current,
    required this.bar,
    required this.totalBars,
    required this.secondsPerBar,
  });

  factory TimelinePlan.of(BuskDesign d, BuskPlayer p) {
    final starts = p.cueStarts;
    Color c(Rgb x) => Color.from(alpha: 1, red: x.r, green: x.g, blue: x.b);
    return TimelinePlan(
      cues: [
        for (var i = 0; i < d.timeline.length; i++)
          () {
            final part = d.timeline[i];
            final section = d.sections[part.section];
            final idx = <int>{for (final l in section.looks) ...l.colours}
                .take(3);
            return TimelineCue(
              index: i,
              part: part,
              section: section,
              name: part.label.isEmpty ? section.name : part.label,
              start: i < starts.length ? starts[i] : 0,
              colours: [
                for (final k in idx.isEmpty ? const [0] : idx)
                  if (d.palette.isNotEmpty)
                    c(d.palette[(k + part.colourShift) % d.palette.length]),
              ],
            );
          }(),
      ],
      current: p.cueIndex.clamp(0, d.timeline.length - 1),
      bar: p.barPosition,
      totalBars: d.timelineBars,
      secondsPerBar: p.secondsPerBar,
    );
  }

  final List<TimelineCue> cues;
  final int current;
  final double bar;
  final int totalBars;
  final double secondsPerBar;
}

/// The scrolling strip: parts as coloured blocks along the bars, the
/// playhead fixed a fifth of the way in, past parts dimmed.
class TimelineStripPainter extends CustomPainter {
  TimelineStripPainter(
    this.plan, {
    required this.labelStyle,
    required this.tickStyle,
    this.pixelsPerBar = 14,
  });

  final TimelinePlan plan;
  final TextStyle labelStyle;
  final TextStyle tickStyle;
  final double pixelsPerBar;

  /// Where the playhead sits, as a fraction of the width.
  static const playheadAt = 0.2;

  /// X for [bar], given the strip [width].
  double xOf(double bar, double width) =>
      width * playheadAt + (bar - plan.bar) * pixelsPerBar;

  @override
  void paint(Canvas canvas, Size size) {
    const tickBand = 16.0;
    final floor = size.height - tickBand;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF101218),
    );

    for (final c in plan.cues) {
      final x0 = xOf(c.start, size.width);
      final x1 = xOf(c.end, size.width);
      if (x1 < 0 || x0 > size.width) continue;
      final h0 = c.heightAt(0) * (floor - 6);
      final h1 = c.heightAt(1) * (floor - 6);
      final shape = Path()
        ..moveTo(x0 + 1, floor)
        ..lineTo(x0 + 1, floor - h0)
        ..lineTo(x1 - 1, floor - h1)
        ..lineTo(x1 - 1, floor)
        ..close();
      final colours = c.colours.isEmpty
          ? [Colors.grey, Colors.grey]
          : (c.colours.length == 1
                ? [c.colours.first, c.colours.first]
                : c.colours);
      final past = c.end <= plan.bar;
      canvas.drawPath(
        shape,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [
              for (final k in colours) k.withValues(alpha: past ? 0.25 : 0.9),
            ],
          ).createShader(Rect.fromLTRB(x0, floor - max(h0, h1), x1, floor)),
      );
      if (c.index == plan.current) {
        canvas.drawPath(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = Colors.white,
        );
      }
      // A hit on the first beat: a white (flash) or striped (strobe) bar.
      if (c.part.accent != Accent.none) {
        final hit = Paint()
          ..color = c.part.accent == Accent.strobe
              ? Colors.yellowAccent
              : Colors.white;
        canvas.drawRect(Rect.fromLTWH(x0 + 1, floor - h0 - 6, 4, h0 + 6), hit);
      }
      // Label, if it fits.
      final tp = TextPainter(
        text: TextSpan(text: c.name, style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: max(0.0, x1 - x0 - 10));
      if (x1 - x0 > 28) {
        tp.paint(canvas, Offset(x0 + 7, 4));
      }
    }

    // Bar ticks: small every 4 bars, numbered every 16.
    final first = (plan.bar - size.width * playheadAt / pixelsPerBar).floor();
    final last = (plan.bar + size.width / pixelsPerBar).ceil();
    final tick = Paint()..color = Colors.white24;
    for (var b = max(0, first - first % 4); b <= last; b += 4) {
      final x = xOf(b.toDouble(), size.width);
      final major = b % 16 == 0;
      canvas.drawLine(
        Offset(x, floor),
        Offset(x, floor + (major ? 8 : 4)),
        tick,
      );
      if (major) {
        TextPainter(
            text: TextSpan(text: '${b + 1}', style: tickStyle),
            textDirection: TextDirection.ltr,
          )
          ..layout()
          ..paint(canvas, Offset(x + 2, floor + 3));
      }
    }

    // Playhead.
    final px = size.width * playheadAt;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, px, size.height),
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );
    canvas.drawLine(
      Offset(px, 0),
      Offset(px, size.height),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(TimelineStripPainter old) =>
      old.plan.bar != plan.bar ||
      old.plan.current != plan.current ||
      !identical(old.plan.cues, plan.cues);
}

class _PartTag extends StatelessWidget {
  const _PartTag({
    super.key,
    required this.caption,
    required this.cue,
    required this.trailing,
    this.big = false,
  });

  final String caption;
  final TimelineCue cue;
  final String trailing;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(caption, style: theme.textTheme.labelSmall),
        const SizedBox(width: 6),
        _Swatches(cue.colours, size: big ? 18 : 14),
        const SizedBox(width: 6),
        Text(
          cue.name,
          style: big ? theme.textTheme.titleLarge : theme.textTheme.titleSmall,
        ),
        const SizedBox(width: 8),
        Text(trailing, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({required this.cue, required this.plan});
  final TimelineCue cue;
  final TimelinePlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ramp = switch (cue.part.ramp) {
      Ramp.up => ' · builds up',
      Ramp.down => ' · winds down',
      Ramp.none => '',
    };
    final hit = switch (cue.part.accent) {
      Accent.flash => ' · flash on entry',
      Accent.strobe => ' · strobe hit on entry',
      Accent.none => '',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              'bar ${cue.start.round() + 1}',
              style: theme.textTheme.bodySmall,
            ),
          ),
          SizedBox(width: 46, child: _Swatches(cue.colours, size: 12)),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${cue.name} ',
                    style: theme.textTheme.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text:
                        '${cue.part.bars} bars · ${(cue.part.level * 100).round()}%$ramp$hit\n',
                    style: theme.textTheme.bodySmall,
                  ),
                  TextSpan(
                    text: cue.lookText,
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches(this.colours, {this.size = 14});
  final List<Color> colours;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final c in colours)
        Container(
          width: size,
          height: size,
          margin: const EdgeInsets.only(right: 2),
          decoration: BoxDecoration(
            color: c,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
    ],
  );
}
