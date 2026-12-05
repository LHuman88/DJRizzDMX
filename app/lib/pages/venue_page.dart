import 'dart:math' as math;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../focus/focus_calibration_sheet.dart';
import '../rig_controller.dart';
import '../units.dart';
import '../widgets/step_slider.dart';

/// The venue: room size, a top-down plan, and where each fixture sits and
/// which way it faces. This is the groundwork for aiming beams at places in
/// the room instead of at pan/tilt numbers.
class VenuePage extends StatelessWidget {
  const VenuePage({super.key, required this.rig});

  final RigController rig;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final size = rig.venue.roomSize;
    final room = [
      Text('Room', style: text.titleMedium),
      const SizedBox(height: 4),
      const Text(
        'Feet. The origin is on the floor at the front centre of the DJ '
        'booth: X is to the DJ\'s right, Y is forward into the room, Z is up.',
      ),
      const SizedBox(height: 8),
      if (size == null)
        const Text('This venue has a custom layout.')
      else
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (key, label, value) in [
              ('width', 'Width ($lengthUnit)', size.width),
              ('depth', 'Depth ($lengthUnit)', size.depth),
              ('height', 'Height ($lengthUnit)', size.height),
              ('behind', 'Back wall behind DJ ($lengthUnit)', size.behindDj),
            ])
              SizedBox(
                width: 150,
                child: NumberField(
                  key: Key('room-$key'),
                  label: label,
                  value: toFeet(value),
                  onChanged: (ft) {
                    final v = fromFeet(ft);
                    if (v <= 0 && key != 'behind') return;
                    final s = rig.venue.roomSize!;
                    rig.setVenue(
                      Venue.room(
                        name: rig.venue.name,
                        width: key == 'width' ? v : s.width,
                        depth: key == 'depth' ? v : s.depth,
                        height: key == 'height' ? v : s.height,
                        behindDj: key == 'behind' ? v : s.behindDj,
                      ).copyWith(zones: rig.venue.zones),
                    );
                  },
                ),
              ),
          ],
        ),
      const SizedBox(height: 16),
      AspectRatio(
        aspectRatio: size == null ? 1 : math.max(0.5, size.width / size.depth),
        child: CustomPaint(painter: _PlanPainter(rig)),
      ),
    ];

    final fixtures = [
      Text('Fixture positions', style: text.titleMedium),
      const SizedBox(height: 4),
      const Text(
        'Position is the point where pan and tilt cross. Heading is the way '
        'the fixture\'s front (display side) faces: 0 = into the room, '
        '90 = DJ\'s right, 180 = towards the DJ. Pan zero and tilt zero are '
        'the pan and tilt (in degrees, as on the Control page) where the head '
        'faces the front and the beam points straight out of the base.',
      ),
      const ExpansionTile(
        key: Key('calibrate-help'),
        tilePadding: EdgeInsets.zero,
        title: Text('How to calibrate a mover'),
        childrenPadding: EdgeInsets.only(bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Do this once per mover. Turn on Light in its Head box and use '
            'the pan and tilt arrows there to move the beam.\n'
            '1. Enter position, heading and mounting (Upright or Hung). Make '
            'sure pan range matches the fixture\'s menu (540° or 630°).\n'
            '2. Move the beam so it points straight out '
            'of the base: straight up if upright, straight down if hung. '
            'Press "1. Beam out of base".\n'
            '3. Tilt and pan so the beam is level and points straight out of '
            'the fixture\'s front, the way the heading says. Press '
            '"2. Level, out the front".\n'
            '4. Keep it level and pan it a quarter turn clockwise seen from '
            'above (for heading 0, towards the DJ\'s right). Press '
            '"3. Level, 90° clockwise".\n'
            '5. Press "Check: point along heading", then try an aim test. '
            'Small misses mean the position or height is off; a miss that '
            'grows the further the beam turns means the pan or tilt range '
            'is wrong.\n'
            'Changing Invert pan/tilt on the Patch page afterwards undoes '
            'steps 3 and 4, so redo them.',
          ),
        ],
      ),
      for (final e in rig.patch) _PlacementCard(rig: rig, entry: e),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 420,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: room,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: ListView(
                  key: const Key('venue-fixtures'),
                  padding: const EdgeInsets.all(16),
                  children: fixtures,
                ),
              ),
            ],
          );
        }
        return ListView(
          key: const Key('venue-fixtures'),
          padding: const EdgeInsets.all(16),
          children: [...room, const Divider(height: 32), ...fixtures],
        );
      },
    );
  }
}

enum _Mount { upright, hung, custom }

class _PlacementCard extends StatelessWidget {
  const _PlacementCard({required this.rig, required this.entry});

  final RigController rig;
  final FixturePatchEntry entry;

  bool get _moves =>
      rig.modeOf(entry).slots.any((s) => s?.channel.role == ChannelRole.pan);

  FixturePlacement _default() {
    final t = defaultTravel[entry.profileKey] ?? (pan: 540.0, tilt: 270.0);
    return FixturePlacement(
      position: Vec3(0, 0, fromFeet(6)),
      panRangeDeg: t.pan,
      tiltRangeDeg: t.tilt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = rig.placement(entry.id);
    final id = entry.id;
    void set(FixturePlacement n) => rig.setPlacement(id, n);
    final mount = switch (p?.orientation) {
      FixtureOrientation(pitch: 0.0, roll: 0.0) => _Mount.upright,
      FixtureOrientation(pitch: 0.0, roll: 180.0) => _Mount.hung,
      _ => _Mount.custom,
    };

    Widget num(
      String key,
      String label,
      double value,
      void Function(double) f, {
      double width = 110,
    }) => SizedBox(
      width: width,
      child: NumberField(
        key: Key('place:$id:$key'),
        label: label,
        value: value,
        onChanged: f,
      ),
    );

    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const Text('Placed'),
                Switch(
                  key: Key('place:$id'),
                  value: p != null,
                  onChanged: (on) =>
                      rig.setPlacement(id, on ? _default() : null),
                ),
              ],
            ),
            if (p != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  num('x', 'X ($lengthUnit)', toFeet(p.position.x), (ft) {
                    final v = fromFeet(ft);
                    set(
                      p.copyWith(position: Vec3(v, p.position.y, p.position.z)),
                    );
                  }),
                  num('y', 'Y ($lengthUnit)', toFeet(p.position.y), (ft) {
                    final v = fromFeet(ft);
                    set(
                      p.copyWith(position: Vec3(p.position.x, v, p.position.z)),
                    );
                  }),
                  num('z', 'Z height ($lengthUnit)', toFeet(p.position.z), (
                    ft,
                  ) {
                    final v = fromFeet(ft);
                    set(
                      p.copyWith(position: Vec3(p.position.x, p.position.y, v)),
                    );
                  }),
                  num('yaw', 'Heading (°)', p.orientation.yaw, (v) {
                    final o = p.orientation;
                    set(
                      p.copyWith(
                        orientation: FixtureOrientation(
                          yaw: v,
                          pitch: o.pitch,
                          roll: o.roll,
                        ),
                      ),
                    );
                  }),
                  DropdownButton<_Mount>(
                    key: Key('place:$id:mount'),
                    value: mount,
                    items: const [
                      DropdownMenuItem(
                        value: _Mount.upright,
                        child: Text('Upright'),
                      ),
                      DropdownMenuItem(value: _Mount.hung, child: Text('Hung')),
                      DropdownMenuItem(
                        value: _Mount.custom,
                        child: Text('Custom'),
                      ),
                    ],
                    onChanged: (m) {
                      final yaw = p.orientation.yaw;
                      if (m == _Mount.upright) {
                        set(
                          p.copyWith(
                            orientation: FixtureOrientation.upright(yaw),
                          ),
                        );
                      } else if (m == _Mount.hung) {
                        set(
                          p.copyWith(orientation: FixtureOrientation.hung(yaw)),
                        );
                      }
                    },
                  ),
                  if (mount == _Mount.custom) ...[
                    num('pitch', 'Pitch (°)', p.orientation.pitch, (v) {
                      final o = p.orientation;
                      set(
                        p.copyWith(
                          orientation: FixtureOrientation(
                            yaw: o.yaw,
                            pitch: v,
                            roll: o.roll,
                          ),
                        ),
                      );
                    }),
                    num('roll', 'Roll (°)', p.orientation.roll, (v) {
                      final o = p.orientation;
                      set(
                        p.copyWith(
                          orientation: FixtureOrientation(
                            yaw: o.yaw,
                            pitch: o.pitch,
                            roll: v,
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
              if (_moves) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Degrees from the start of travel, the same numbers
                    // the Control page shows under the pan/tilt pad.
                    num(
                      'panZero',
                      'Pan zero (°)',
                      p.panZero * p.panRangeDeg,
                      (v) => set(
                        p.copyWith(
                          panZero: (v / p.panRangeDeg).clamp(0.0, 1.0),
                        ),
                      ),
                    ),
                    num(
                      'tiltZero',
                      'Tilt zero (°)',
                      p.tiltZero * p.tiltRangeDeg,
                      (v) => set(
                        p.copyWith(
                          tiltZero: (v / p.tiltRangeDeg).clamp(0.0, 1.0),
                        ),
                      ),
                    ),
                    num('panRange', 'Pan range (°)', p.panRangeDeg, (v) {
                      if (v > 0) set(p.copyWith(panRangeDeg: v));
                    }),
                    num('tiltRange', 'Tilt range (°)', p.tiltRangeDeg, (v) {
                      if (v > 0) set(p.copyWith(tiltRangeDeg: v));
                    }),
                    FilterChip(
                      label: const Text('Pan reversed'),
                      selected: p.panReversed,
                      onSelected: (v) => set(p.copyWith(panReversed: v)),
                    ),
                    FilterChip(
                      label: const Text('Tilt reversed'),
                      selected: p.tiltReversed,
                      onSelected: (v) => set(p.copyWith(tiltReversed: v)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                HeadJog(rig: rig, entry: entry),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Calibrate:'),
                    FilledButton.tonal(
                      key: Key('cal-base:$id'),
                      onPressed: () => rig.calibrateBaseAxis(id),
                      child: const Text('1. Beam out of base'),
                    ),
                    FilledButton.tonal(
                      key: Key('cal-front:$id'),
                      onPressed: () => rig.calibrateFront(id),
                      child: const Text('2. Level, out the front'),
                    ),
                    FilledButton.tonal(
                      key: Key('cal-cw:$id'),
                      onPressed: () => rig.calibrateClockwise(id),
                      child: const Text('3. Level, 90° clockwise'),
                    ),
                    OutlinedButton(
                      key: Key('check-heading:$id'),
                      onPressed: () => rig.pointAlongHeading(id),
                      child: const Text('Check: point along heading'),
                    ),
                    if (rig.hasFocusChannel(id))
                      FilledButton.tonalIcon(
                        key: Key('focus-cal-open:$id'),
                        icon: const Icon(Icons.center_focus_strong),
                        onPressed: () => showFocusCalibration(context, rig, id),
                        label: const Text('Focus'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Aim test:'),
                    for (final a in rig.venue.aimTestPoints)
                      OutlinedButton(
                        key: Key('aim:$id:${a.id}'),
                        onPressed: () {
                          if (!rig.aimAt(id, a.point)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${entry.label} cannot reach '
                                  '${a.label} within its travel and limits',
                                ),
                              ),
                            );
                          }
                        },
                        child: Text(a.label),
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// A number text field that takes edits as you type and follows outside
/// changes when it isn't being edited.
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _ctl = TextEditingController(text: _fmt(widget.value));
  final _focus = FocusNode();

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.contains('.')
        ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
        : s;
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && double.tryParse(_ctl.text) != widget.value) {
      _ctl.text = _fmt(widget.value);
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _ctl,
    focusNode: _focus,
    keyboardType: const TextInputType.numberWithOptions(
      signed: true,
      decimal: true,
    ),
    decoration: InputDecoration(labelText: widget.label, isDense: true),
    onChanged: (t) {
      final v = double.tryParse(t.trim());
      if (v != null && v.isFinite) widget.onChanged(v);
    },
  );
}

/// Top-down plan: room outline, the DJ origin, and each placed fixture with
/// an arrow for its heading.
class _PlanPainter extends CustomPainter {
  _PlanPainter(this.rig) : _revision = rig.revision;

  final RigController rig;
  final int _revision;

  @override
  void paint(Canvas canvas, Size size) {
    final floor = rig.venue.surface('floor');
    final placed = [
      for (final e in rig.patch)
        if (rig.placement(e.id) case final p?) (e, p),
    ];
    // Bounds in venue metres (the model's unit; only labels are in feet).
    var minX = -5.0, maxX = 5.0, minY = -1.0, maxY = 11.0;
    if (floor != null) {
      minX = floor.origin.x;
      maxX = floor.origin.x + floor.u.x;
      minY = floor.origin.y;
      maxY = floor.origin.y + floor.v.y;
    }
    for (final (_, p) in placed) {
      minX = math.min(minX, p.position.x - 0.5);
      maxX = math.max(maxX, p.position.x + 0.5);
      minY = math.min(minY, p.position.y - 0.5);
      maxY = math.max(maxY, p.position.y + 0.5);
    }
    const pad = 16.0;
    final scale = math.min(
      (size.width - 2 * pad) / (maxX - minX),
      (size.height - 2 * pad) / (maxY - minY),
    );
    // Y forward is drawn up the screen, so the DJ is at the bottom.
    Offset at(double x, double y) => Offset(
      pad + (x - minX) * scale,
      size.height - pad - (y - minY) * scale,
    );

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white54;
    if (floor != null) {
      canvas.drawRect(
        Rect.fromPoints(
          at(floor.origin.x, floor.origin.y),
          at(floor.origin.x + floor.u.x, floor.origin.y + floor.v.y),
        ),
        line,
      );
    }
    // DJ reference point.
    final dj = at(0, 0);
    canvas.drawCircle(dj, 5, Paint()..color = Colors.amberAccent);
    _label(canvas, 'DJ', dj + const Offset(8, -6), Colors.amberAccent);

    for (final (e, p) in placed) {
      final c = at(p.position.x, p.position.y);
      final front = p.orientation.toVenue(const Vec3(0, 1, 0));
      final tip = at(
        p.position.x + front.x * 0.8,
        p.position.y + front.y * 0.8,
      );
      final paint = Paint()
        ..color = Colors.purpleAccent
        ..strokeWidth = 3;
      canvas.drawLine(c, tip, paint);
      canvas.drawCircle(c, 7, paint);
      _label(canvas, e.label, c + const Offset(10, 4), Colors.white);
    }
  }

  void _label(Canvas canvas, String s, Offset at, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: color, fontSize: 12),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_PlanPainter old) => old._revision != _revision;
}

/// A small pan/tilt control for one mover, right next to its calibration,
/// so the head can be jogged to each calibration pose without leaving the
/// Venue page. Pan and tilt read in degrees from the start of travel, the
/// same numbers as the Control page and the zero fields.
class HeadJog extends StatelessWidget {
  const HeadJog({super.key, required this.rig, required this.entry});

  final RigController rig;
  final FixturePatchEntry entry;

  bool _is16(ChannelRole role) => rig
      .modeOf(entry)
      .slots
      .any((s) => s != null && s.byte == 1 && s.channel.role == role);

  String _dmx(double v, bool fine) {
    if (!fine) return '${(v * 255).round()}';
    final v16 = (v * 65535).round();
    return '${v16 >> 8}/${v16 & 0xff}';
  }

  @override
  Widget build(BuildContext context) {
    final id = entry.id;
    final travel = rig.travelDeg(entry);
    final h = rig.headPosition(id);
    final lit = (rig.manual(id).intensity ?? 0) > 0;
    final small = Theme.of(context).textTheme.bodySmall;
    Widget axis(
      String name,
      double value,
      double range,
      bool fine,
      void Function(double) set,
    ) {
      return Row(
        children: [
          SizedBox(
            width: 132,
            child: Text(
              '$name ${(value * range).toStringAsFixed(1)}°\n'
              'DMX ${_dmx(value, fine)}',
              key: Key('jog:$id:$name:readout'),
              style: small,
            ),
          ),
          Expanded(
            child: StepSlider(
              id: 'jog:$id:$name',
              value: value,
              step: 1 / range,
              onChanged: set,
            ),
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Head (arrows move 1°)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              const Text('Light'),
              Switch(
                key: Key('jog:$id:light'),
                value: lit,
                onChanged: (on) => rig.setIntensity(id, on ? 1 : 0),
              ),
              IconButton(
                key: Key('jog:$id:centre'),
                tooltip: 'Centre',
                icon: const Icon(Icons.center_focus_strong),
                onPressed: () => rig.setPanTilt(id, 0.5, 0.5),
              ),
            ],
          ),
          axis(
            'Pan',
            h.pan,
            travel.pan,
            _is16(ChannelRole.pan),
            (v) => rig.setPanTilt(id, v, h.tilt),
          ),
          axis(
            'Tilt',
            h.tilt,
            travel.tilt,
            _is16(ChannelRole.tilt),
            (v) => rig.setPanTilt(id, h.pan, v),
          ),
        ],
      ),
    );
  }
}
