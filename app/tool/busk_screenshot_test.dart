// Renders the busk screen at 1080p with real fonts and writes a PNG, to
// check the layout by eye. Not part of the test suite:
//   flutter test tool/busk_screenshot_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dmx_engine/dmx_engine.dart';

import '../test/busk_page_test.dart' show openBusk;
import '../test/event_test.dart' show rigOf;

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    l.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await l.load();
}

void main() {
  testWidgets('busk screen at 1080p', (tester) async {
    final fonts =
        Platform.environment['FONTS'] ??
        '/opt/flutter/bin/cache/artifacts/material_fonts';
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/Roboto-Regular.ttf',
        '$fonts/Roboto-Medium.ttf',
        '$fonts/Roboto-Bold.ttf',
      ]);
      await _font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    });
    await openBusk(tester, size: const Size(1920, 1080));
    if (Platform.environment['FULL'] != null) {
      // A busy night: a dozen looks and a few AI effects.
      final rig = rigOf(tester);
      for (var i = 1; i <= 12; i++) {
        rig.captureScene('Look $i');
      }
      for (final n in [
        'Red wave',
        'Ballyhoo hits',
        'Slow sunrise',
        'Strobe drop',
      ]) {
        rig.saveSpecialEffect(
          SpecialEffect(
            id: '',
            name: n,
            description: n,
            layers: const [EffectSpec(attribute: EffectAttribute.intensity)],
          ),
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
    }
    // SELECT=pars: shows the controls a group can't use greyed out.
    if (Platform.environment['SELECT'] case final g?) {
      await tester.tap(find.byKey(Key('busk-group:$g')));
    }
    await tester.pump(const Duration(milliseconds: 300));
    final out = Platform.environment['OUT'] ?? '/tmp/busk-1080p.png';
    await tester.runAsync(() async {
      final ro = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final img = await ro.toImage();
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
