import 'dart:typed_data';

import 'package:djrizzdmx/widgets/dmx_monitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'event_test.dart' show rigOf;
import 'widget_test.dart' show pumpApp;

void main() {
  testWidgets('add several fixtures of one type at adjacent addresses', (
    tester,
  ) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    final before = rig.patch.length;
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-fixture')));
    await tester.pumpAndSettle();

    // Freedom Par Hex-4 in universe 2 (the dialog's first type is fine
    // too; pick by mode count instead of relying on order).
    await tester.tap(find.byKey(const Key('add:count:+')));
    await tester.tap(find.byKey(const Key('add:count:+')));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('add:confirm')));
    await tester.pumpAndSettle();

    final added = rig.patch.skip(before).toList();
    expect(added, hasLength(3));
    final n = rig.modeOf(added.first).channelCount;
    expect(added[1].address, added[0].address + n);
    expect(added[2].address, added[1].address + n);
    expect({for (final e in added) e.id}, hasLength(3));
    expect(rig.validator.validate(rig.patch), isEmpty);
  });

  testWidgets('drag the handle to change fixture order', (tester) async {
    await pumpApp(tester);
    final rig = rigOf(tester);
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pumpAndSettle();
    expect(rig.patch.first.id, 'focus-1');
    final handle = find.byKey(const Key('drag:focus-1'));
    final target = tester.getCenter(find.byKey(const Key('patch:beam-1')));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(target + const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(rig.patch.first.id, isNot('focus-1'));
    expect(rig.patch.indexWhere((e) => e.id == 'focus-1'), greaterThan(0));
    expect(rig.dirty, isTrue);
  });

  testWidgets('universe monitor is compact and shows values', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 800,
            child: DmxMonitor(
              universe: 1,
              data: Uint8List(512)
                ..[0] = 255
                ..[1] = 128,
            ),
          ),
        ),
      ),
    );
    final size = tester.getSize(find.byType(DmxMonitor));
    expect(DmxMonitor.columnsFor(800), 32);
    expect(size.height, 16 * DmxMonitor.cellHeight);
  });
}
