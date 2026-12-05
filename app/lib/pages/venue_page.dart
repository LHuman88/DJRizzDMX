import 'dart:convert';
import 'dart:math' as math;

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../focus/focus_calibration_sheet.dart';
import '../rig_controller.dart';
import '../units.dart';
import '../venue3d/venue_view_3d.dart';
import '../widgets/step_slider.dart';

/// The venue: a 3D view of the room and fixtures with aim and calibration
/// targets in the scene, the room size, and where each fixture sits and
/// which way it faces. The same room and placements are what AI Busk is
/// told about (see [RigController.venueBrief]).
class VenuePage extends StatefulWidget {
  const VenuePage({super.key, required this.rig});

  final RigController rig;

  @override
  State<VenuePage> createState() => _VenuePageState();
}

class _VenuePageState extends State<VenuePage> {
  String? _selected;

  /// The last aim target used from the 3D view, drawn highlighted.
  String? _lastAim;

  /// Where the last tap on a surface aimed, if that was the last aim.
  Vec3? _tapPoint;
  final _cardKeys = <String, GlobalKey>{};

  RigController get rig => widget.rig;

  bool _moves(FixturePatchEntry e) =>
      rig.modeOf(e).slots.any((s) => s?.channel.role == ChannelRole.pan);

  /// The selected fixture, if it is a placed mover.
  FixturePatchEntry? get _selectedMover {
    final id = _selected;
    if (id == null || rig.placement(id) == null) return null;
    final e = rig.entry(id);
    return e != null && _moves(e) ? e : null;
  }

  void _select(String? id) {
    setState(() => _selected = id);
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _cardKeys[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 250),
          alignment: 0.05,
        );
      }
    });
  }

  void _snack(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));

  /// Aims the selected mover at [point], or every placed mover if none is
  /// selected.
  void _aim(String markerId, String label, Vec3 point) {
    final sel = _selectedMover;
    final ids = sel != null
        ? [sel.id]
        : [
            for (final e in rig.patch)
              if (rig.placement(e.id) != null && _moves(e)) e.id,
          ];
    if (ids.isEmpty) {
      _snack('Place a moving head first');
      return;
    }
    final missed = [
      for (final id in ids)
        if (!rig.aimAt(id, point)) rig.entry(id)!.label,
    ];
    setState(() => _lastAim = markerId);
    if (missed.isNotEmpty) {
      _snack(
        '${missed.join(', ')} cannot reach $label within '
        'its travel and limits',
      );
    }
  }

  void _setPoint(VenuePoint p) {
    rig.setVenue(
      rig.venue.copyWith(
        points: [for (final q in rig.venue.points) q.id == p.id ? p : q],
      ),
    );
  }

  /// The buttons floating in the 3D view.
  ///
  /// The selected mover also gets [VenueMarkerKind.focus] targets, one per
  /// aim point it can reach (never the back wall), that open focus
  /// calibration for that throw.
  List<VenueMarker> _markers() {
    final markers = <VenueMarker>[
      for (final a in rig.venue.aimTestPoints)
        VenueMarker(
          id: a.id,
          label: 'Aim test: ${a.label}',
          point: a.point,
          kind: VenueMarkerKind.aim,
          active: _lastAim == a.id,
          onTap: () => _aim(a.id, a.label, a.point),
        ),
      if (_tapPoint case final t? when _lastAim == 'tap')
        VenueMarker(
          id: 'tap',
          label: 'Aim here again',
          point: t,
          kind: VenueMarkerKind.aim,
          active: true,
          onTap: () => _aim('tap', 'that point', t),
        ),
    ];
    final sel = _selectedMover;
    final p = sel == null ? null : rig.placement(sel.id);
    if (sel != null && p != null) {
      final id = sel.id;
      final o = p.orientation;
      final base = o.toVenue(const Vec3(0, 0, 1));
      final yaw = p.orientation.yaw * math.pi / 180;
      final ahead = Vec3(math.sin(yaw), math.cos(yaw), 0);
      final cw = Vec3(math.cos(yaw), -math.sin(yaw), 0);
      const reach = 1.0;
      VenueMarker cal(
        String glyph,
        String label,
        Vec3 dir,
        VoidCallback f, {
        double at = reach,
      }) => VenueMarker(
        id: glyph,
        label: label,
        glyph: glyph,
        point: p.position + dir * at,
        anchor: p.position,
        kind: VenueMarkerKind.calibrate,
        onTap: f,
      );
      markers.addAll([
        cal(
          '1',
          '1. Jog the beam straight out of the base, towards this marker, '
              'then tap to save tilt zero',
          base,
          () {
            rig.calibrateBaseAxis(id);
            _snack('${sel.label}: saved step 1 (tilt zero)');
          },
        ),
        cal(
          '2',
          '2. Jog the beam level, out of the front, towards this marker, '
              'then tap to save pan zero',
          ahead,
          () {
            rig.calibrateFront(id);
            _snack('${sel.label}: saved step 2 (pan zero)');
          },
        ),
        cal(
          '3',
          '3. Jog the beam level, a quarter turn clockwise, towards this '
              'marker, then tap to save pan direction',
          cw,
          () {
            rig.calibrateClockwise(id);
            _snack('${sel.label}: saved step 3 (pan direction)');
          },
        ),
        cal(
          '✓',
          'Check: point the beam along the heading. It should pass '
              'through marker 2 and this one.',
          ahead,
          () => rig.pointAlongHeading(id),
          at: reach * 1.8,
        ),
      ]);
      // Focus calibration targets: each aim point the mover can reach,
      // nudged towards it so it doesn't sit on the aim button. Tapping
      // aims there and opens focus calibration for that throw.
      if (rig.hasFocusChannel(id)) {
        final plan = rig.focusPlan(id);
        final model = rig.focusModel(id);
        final next = plan?.remaining(model).firstOrNull?.target?.id;
        for (final a in rig.venue.aimTestPoints) {
          // Focus never uses the back wall behind the DJ.
          if (FocusCalibrationPlan.isBackWall(a.id)) continue;
          final aim = p.aimAt(a.point, limits: sel.limits);
          final hit = aim == null
              ? null
              : rig.venue.throwTo(
                  p.position,
                  p.beamDirection(aim.pan, aim.tilt),
                );
          if (hit == null) continue;
          final back = p.position - a.point;
          final nudge = back.length < 1e-6
              ? Vec3.zero
              : back * (math.min(0.35, back.length / 4) / back.length);
          markers.add(
            VenueMarker(
              id: 'focus:${a.id}',
              label:
                  'Focus at ${a.label} '
                  '(${toFeet(hit.distance).toStringAsFixed(0)} $lengthUnit)'
                  '${next == a.id ? ': next calibration step' : ''}',
              glyph: 'F',
              point: a.point + nudge,
              anchor: p.position,
              kind: VenueMarkerKind.focus,
              active: next == a.id,
              onTap: () => showFocusCalibration(
                context,
                rig,
                id,
                target: a.point,
                targetLabel: a.label,
              ),
            ),
          );
        }
      }
    }
    return markers;
  }

  /// The side panel. Not lazy, so selecting a fixture in 3D can always
  /// scroll its card into view.
  Widget _list(List<Widget> children) => SingleChildScrollView(
    key: const Key('venue-fixtures'),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final size = rig.venue.roomSize;
    if (_selected != null && rig.entry(_selected!) == null) _selected = null;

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
                        points: rig.venue.points,
                      ).copyWith(zones: rig.venue.zones),
                    );
                  },
                ),
              ),
          ],
        ),
      const SizedBox(height: 12),
      Text('Room points', style: text.titleSmall),
      const SizedBox(height: 4),
      const Text(
        'Places the show is built around, in feet from the DJ like the room. '
        'They appear as aim targets in the 3D view, can be used for focus '
        'calibration, and are sent to AI Busk.',
      ),
      const SizedBox(height: 4),
      for (final pt in rig.venue.points)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: double.infinity,
                child: Text(pt.name, key: Key('room-point:${pt.id}')),
              ),
              for (final (axis, value) in [
                ('X', pt.point.x),
                ('Y', pt.point.y),
                ('Z', pt.point.z),
              ])
                SizedBox(
                  width: 80,
                  child: NumberField(
                    key: Key('room-point:${pt.id}:$axis'),
                    label: '$axis ($lengthUnit)',
                    value: toFeet(value),
                    onChanged: (ft) {
                      final v = fromFeet(ft);
                      final q = pt.point;
                      _setPoint(
                        pt.copyWith(
                          point: Vec3(
                            axis == 'X' ? v : q.x,
                            axis == 'Y' ? v : q.y,
                            axis == 'Z' ? v : q.z,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              OutlinedButton(
                key: Key('room-point:${pt.id}:aim'),
                onPressed: () => _aim('point:${pt.id}', pt.name, pt.point),
                child: const Text('Aim'),
              ),
            ],
          ),
        ),
      ExpansionTile(
        key: const Key('venue-brief'),
        tilePadding: EdgeInsets.zero,
        title: const Text('What AI Busk is told about the room'),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Sent with every AI Busk design request, in metres: the room, '
            'each fixture\'s position and mounting, which aim points each '
            'mover can reach and its throw to each surface.',
          ),
          const SizedBox(height: 8),
          SelectableText(
            const JsonEncoder.withIndent('  ').convert(rig.venueBrief()),
            style: text.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ],
      ),
    ];

    final fixtures = [
      Text('Fixture positions', style: text.titleMedium),
      const SizedBox(height: 4),
      const Text(
        'Tap a fixture in the 3D view (or its name here) to select it. '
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
            'Do this once per mover. Select it in the 3D view: numbered '
            'amber markers show where the beam should point for each step. '
            'Turn on Light and use the pan and tilt arrows (in the 3D view '
            'or the Head box) to move the beam.\n'
            '1. Enter position, heading and mounting (Upright or Hung). Make '
            'sure pan range matches the fixture\'s menu (540° or 630°).\n'
            '2. Move the beam so it points straight out '
            'of the base (towards marker 1): straight up if upright, '
            'straight down if hung. Tap marker 1, or press '
            '"1. Beam out of base".\n'
            '3. Tilt and pan so the beam is level and points straight out of '
            'the fixture\'s front, the way the heading says (marker 2). Tap '
            'marker 2, or press "2. Level, out the front".\n'
            '4. Keep it level and pan it a quarter turn clockwise seen from '
            'above (marker 3; for heading 0, towards the DJ\'s right). Tap '
            'marker 3, or press "3. Level, 90° clockwise".\n'
            '5. Tap ✓ (or "Check: point along heading"), then tap the cyan '
            'aim targets or anywhere on a wall, the floor or the ceiling. '
            'Small misses mean the position or height is off; a miss that '
            'grows the further the beam turns means the pan or tilt range '
            'is wrong.\n'
            'Changing Invert pan/tilt on the Patch page afterwards undoes '
            'steps 3 and 4, so redo them.',
          ),
        ],
      ),
      for (final e in rig.patch)
        _PlacementCard(
          key: _cardKeys.putIfAbsent(e.id, GlobalKey.new),
          rig: rig,
          entry: e,
          selected: e.id == _selected,
          onSelect: () => _select(e.id == _selected ? null : e.id),
        ),
    ];

    final sel = _selectedMover;
    final view = Stack(
      children: [
        Positioned.fill(
          child: Venue3DView(
            rig: rig,
            selectedId: _selected,
            onSelect: _select,
            markers: _markers(),
            onSurfaceTap: (point, surface) {
              if (_selectedMover == null) return;
              _tapPoint = point;
              _aim('tap', surface.name, point);
            },
          ),
        ),
        if (sel != null)
          Positioned(
            left: 8,
            bottom: 8,
            child: _HeadPad(rig: rig, entry: sel, onClose: () => _select(null)),
          )
        else
          const Positioned(
            left: 12,
            bottom: 10,
            right: 12,
            child: IgnorePointer(
              child: Text(
                'Drag to turn · pinch or scroll to zoom · two fingers to '
                'move · tap a fixture to select it · cyan targets aim every '
                'placed mover',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: view),
              const VerticalDivider(width: 1),
              SizedBox(
                width: 460,
                child: _list([...room, const Divider(height: 24), ...fixtures]),
              ),
            ],
          );
        }
        final h = (box.maxHeight * 0.45).clamp(240.0, 520.0);
        return Column(
          children: [
            SizedBox(height: h, child: view),
            const Divider(height: 1),
            Expanded(
              child: _list([...room, const Divider(height: 32), ...fixtures]),
            ),
          ],
        );
      },
    );
  }
}

/// Pan/tilt arrows, Light and Centre for the selected mover, floating on
/// the 3D view so calibration and aim checks happen without scrolling.
class _HeadPad extends StatelessWidget {
  const _HeadPad({
    required this.rig,
    required this.entry,
    required this.onClose,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final id = entry.id;
    final travel = rig.travelDeg(entry);
    final h = rig.headPosition(id);
    final lit = (rig.manual(id).intensity ?? 0) > 0;
    void nudge(double dPan, double dTilt) => rig.setPanTilt(
      id,
      (h.pan + dPan / travel.pan).clamp(0.0, 1.0),
      (h.tilt + dTilt / travel.tilt).clamp(0.0, 1.0),
    );
    Widget arrow(String key, IconData icon, String tip, VoidCallback f) =>
        IconButton(
          key: Key('v3d-head:$key'),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon),
          onPressed: f,
        );
    return Card(
      color: Colors.black.withValues(alpha: 0.75),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.label,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 8),
                const Text('Light'),
                Switch(
                  key: const Key('v3d-head:light'),
                  value: lit,
                  onChanged: (on) => rig.setIntensity(id, on ? 1 : 0),
                ),
                IconButton(
                  key: const Key('v3d-head:centre'),
                  tooltip: 'Centre',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.center_focus_strong),
                  onPressed: () => rig.setPanTilt(id, 0.5, 0.5),
                ),
                IconButton(
                  key: const Key('v3d-head:close'),
                  tooltip: 'Deselect',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Pan'),
                arrow(
                  'pan-',
                  Icons.chevron_left,
                  'Pan −1°',
                  () => nudge(-1, 0),
                ),
                arrow(
                  'pan+',
                  Icons.chevron_right,
                  'Pan +1°',
                  () => nudge(1, 0),
                ),
                const SizedBox(width: 8),
                const Text('Tilt'),
                arrow(
                  'tilt-',
                  Icons.expand_more,
                  'Tilt −1°',
                  () => nudge(0, -1),
                ),
                arrow(
                  'tilt+',
                  Icons.expand_less,
                  'Tilt +1°',
                  () => nudge(0, 1),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 8),
                  child: Text(
                    '${(h.pan * travel.pan).toStringAsFixed(1)}° / '
                    '${(h.tilt * travel.tilt).toStringAsFixed(1)}°',
                    key: const Key('v3d-head:readout'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _Mount { upright, hung, custom }

class _PlacementCard extends StatelessWidget {
  const _PlacementCard({
    super.key,
    required this.rig,
    required this.entry,
    this.selected = false,
    this.onSelect,
  });

  final RigController rig;
  final FixturePatchEntry entry;
  final bool selected;
  final VoidCallback? onSelect;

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
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Colors.white, width: 2),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: Key('select:$id'),
                    onTap: p == null ? null : onSelect,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        entry.label,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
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
