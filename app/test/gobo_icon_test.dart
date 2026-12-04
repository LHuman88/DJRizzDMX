import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:djrizzdmx/widgets/gobo_icon.dart';

void main() {
  testWidgets('every gobo drawing paints', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(
          children: [
            for (final s in [...GoboIcon.shapes, null, 'unknown'])
              GoboIcon(s, size: 32),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  test('every built-in gobo slot uses a known drawing', () {
    for (final p in FixtureLibrary.builtin().profiles) {
      for (final w in p.wheels.values) {
        for (final s in w.slots) {
          if (s.gobo != null) {
            expect(GoboIcon.shapes, contains(s.gobo), reason: p.displayName);
          }
        }
      }
    }
  });
}
