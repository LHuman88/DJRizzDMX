import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  final library = FixtureLibrary.builtin();

  FixtureControlLayout layout(String key, String mode) =>
      FixtureControlLayout.of(library[key], library[key].mode(mode));

  ChannelControl control(FixtureControlLayout l, String label) =>
      l.controls.firstWhere((c) => c.label == label);

  for (final profile in library.profiles) {
    for (final mode in profile.modes) {
      test(
          '${profile.displayName} ${mode.shortName}: every channel has a '
          'control', () {
        final l = FixtureControlLayout.of(profile, mode);
        final covered = <int>{};
        for (final c in l.controls) {
          for (final o in c.offsets) {
            expect(covered.add(o), isTrue, reason: 'offset $o twice');
          }
          if (c.kind == ControlKind.wheel ||
              c.kind == ControlKind.ranges ||
              c.kind == ControlKind.goboShake) {
            expect(c.options, isNotEmpty, reason: c.label);
            for (final o in c.options) {
              expect(o.label, isNotEmpty);
              expect(o.contains(o.value), isTrue);
            }
          }
        }
        final coarseOffsets = [
          for (final (i, s) in mode.slots.indexed)
            if (s != null && s.byte == 0) i,
        ];
        expect(covered, coarseOffsets.toSet());
        // Special functions always come last.
        final sections = [for (final g in l.groups) g.section];
        if (sections.contains(ControlSection.special)) {
          expect(sections.last, ControlSection.special);
          for (final c in l.groups.last.controls) {
            expect(c.isProtected, isTrue);
          }
        }
      });
    }
  }

  test('Focus Hybrid 25ch gets the right control types', () {
    final l = layout(Fixtures.focusHybrid, '25ch');
    final dimmer = control(l, 'Dimmer');
    expect(dimmer.kind, ControlKind.fader);
    expect(dimmer.is16Bit, isTrue);
    expect(dimmer.offsets, [9]);

    final pt = control(l, 'Pan / tilt');
    expect(pt.kind, ControlKind.xyPad);
    expect(pt.offsets, [0, 2]);
    expect(pt.is16Bit, isTrue);

    final wheel = control(l, 'Color Wheel');
    expect(wheel.kind, ControlKind.wheel);
    expect(wheel.section, ControlSection.color);
    final red = wheel.options.firstWhere((o) => o.label == 'Red');
    expect(red.isSlot, isTrue);
    expect(red.slotColor, isNotNull);
    expect(red.value, inInclusiveRange(9, 13));

    final shutter = control(l, 'Shutter');
    expect(shutter.kind, ControlKind.ranges);
    expect(shutter.section, ControlSection.shutter);
    final strobe =
        shutter.options.firstWhere((o) => o.label.startsWith('Strobe'));
    expect(strobe.isProportional, isTrue);
    expect(shutter.optionAt(70), strobe);

    expect(control(l, 'Zoom').kind, ControlKind.fader);
    expect(control(l, 'Zoom').section, ControlSection.beam);
    expect(control(l, 'Rotating Gobo Wheel').section, ControlSection.gobo);
    expect(control(l, 'Rotating Gobo Wheel').kind, ControlKind.goboShake);
    // Gobo rotation is folded into the rotating wheel's shake control.
    expect(l.controls.any((c) => c.label == 'Gobo Rotation'), isFalse);
    expect(control(l, 'Prism 1 Macros').section, ControlSection.prism);
    expect(control(l, 'Special Functions').isProtected, isTrue);
  });

  test('wheel slots get one button each; repeats go in the menu', () {
    final wheel = control(layout(Fixtures.hydroBeamX12, '18ch'), 'Color Wheel');
    final slots = wheel.options.where((o) => o.isSlot).toList();
    expect(slots, hasLength(15));
    expect(slots.map((o) => o.capability.slotNumber).toSet(), hasLength(15));
  });

  for (final profile in library.profiles) {
    for (final wheel in profile.wheels.values) {
      if (!wheel.slots.any((s) => s.type == 'Gobo')) continue;
      test(
          '${profile.displayName} ${wheel.name}: every slot has a gobo '
          'drawing', () {
        for (final s in wheel.slots) {
          expect(s.gobo, isNotNull, reason: s.name ?? s.type);
        }
      });
    }
  }

  test('Gobo slot buttons carry their drawing', () {
    final l = layout(Fixtures.hydroSpot1, '22ch');
    final slots = control(l, 'Gobo Wheel').options.where((o) => o.isSlot);
    expect([
      for (final o in slots) o.slotGobo
    ], [
      'open',
      'ring-of-dots',
      'triangles-scatter',
      'waves',
      'petals-8',
      'dots-dense',
      'vortex',
    ]);
  });

  test('Freedom Par Hex-4 gets a colour mixer over all six emitters', () {
    final l = layout(Fixtures.freedomParHex4, '12ch');
    final mix = control(l, 'Colour mix');
    expect(mix.kind, ControlKind.colorMix);
    expect([for (final c in mix.channels) c.color],
        ['Red', 'Green', 'Blue', 'Amber', 'White', 'UV']);
    expect(mix.offsets, [1, 2, 3, 4, 5, 6]);
    expect(control(l, 'Programs').section, ControlSection.effects);
    expect(control(l, 'Program Speed').kind, ControlKind.fader);
    expect(l.groups.map((g) => g.section),
        isNot(contains(ControlSection.position)));
  });

  test('a new fixture only needs a profile, and hints override the defaults',
      () {
    final profile = FixtureProfile.parse('acme/wash', '''
{
  "name": "Wash",
  "manufacturer": "Acme",
  "availableChannels": {
    "Dimmer": {"capability": {"type": "Intensity"}},
    "Red": {"capability": {"type": "ColorIntensity", "color": "Red"}},
    "Green": {"capability": {"type": "ColorIntensity", "color": "Green"}},
    "Blue": {"capability": {"type": "ColorIntensity", "color": "Blue"}},
    "Mode": {"capabilities": [
      {"dmxRange": [0, 127], "type": "Generic", "comment": "Manual"},
      {"dmxRange": [128, 255], "type": "Generic", "comment": "Auto"}
    ]},
    "Fan": {"capability": {"type": "Maintenance", "comment": "Fan"}}
  },
  "modes": [
    {"shortName": "4ch", "name": "4-channel", "channels": ["Red", "Green", "Blue", "Dimmer"]},
    {"shortName": "6ch", "name": "6-channel", "channels": ["Dimmer", "Red", "Green", "Blue", "Mode", "Fan"]}
  ],
  "djrizz": {"controls": {
    "Mode": {"section": "effects", "label": "Run mode"},
    "Fan": {"hidden": true}
  }}
}
''');
    final small = FixtureControlLayout.of(profile, profile.mode('4ch'));
    expect([for (final c in small.controls) c.kind],
        [ControlKind.fader, ControlKind.colorMix]);

    final full = FixtureControlLayout.of(profile, profile.mode('6ch'));
    final mode = control(full, 'Run mode');
    expect(mode.kind, ControlKind.ranges);
    expect(mode.section, ControlSection.effects);
    expect([for (final o in mode.options) o.label], ['Manual', 'Auto']);
    expect(full.controls.any((c) => c.label == 'Fan'), isFalse);
  });

  test('capability labels read well', () {
    final hybrid = library[Fixtures.focusHybrid];
    String label(String channel, int value) =>
        hybrid.channels[channel]!.capabilityAt(value)!.describe(hybrid);
    expect(label('Color Wheel', 10), 'Red');
    expect(label('Shutter', 200), 'Random strobe slow–fast');
    expect(label('Gobo Rotation', 10), 'Index 0°–360° (Indexing)');
    expect(label('Rotating Gobo Wheel', 80), 'Shake Gobo 1 slow–fast');
    expect(label('Prism 1', 40), 'Prism: 8-facet circular');
  });
}
