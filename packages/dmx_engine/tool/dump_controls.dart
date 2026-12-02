import 'package:dmx_engine/dmx_engine.dart';

/// Prints the manual control page each fixture mode gets. Handy when
/// writing a new profile: `dart run tool/dump_controls.dart [profile-key]`.
void main(List<String> args) {
  final library = FixtureLibrary.builtin();
  for (final p in library.profiles) {
    if (args.isNotEmpty && !args.contains(p.key)) continue;
    for (final m in p.modes) {
      print('${p.displayName} ${m.shortName}');
      final layout = FixtureControlLayout.of(p, m);
      for (final g in layout.groups) {
        print('  ${g.section.title}');
        for (final c in g.controls) {
          final ch = [for (final o in c.offsets) o + 1].join('+');
          print('    [ch $ch] ${c.label}: ${c.kind.name}'
              '${c.is16Bit ? ' (16-bit)' : ''}'
              '${c.isProtected ? ' (protected)' : ''}');
          for (final o in c.options) {
            print('        ${o.start}-${o.end} ${o.label}'
                '${o.isProportional ? ' ~' : ''}');
          }
        }
      }
    }
  }
}
