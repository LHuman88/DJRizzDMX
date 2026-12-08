import 'dart:io';
import 'dart:ui' as ui;

import 'package:djrizzdmx/ai/ai_busk_controller.dart';
import 'package:djrizzdmx/busk/busk_timeline_view.dart';
import 'package:djrizzdmx/music/music_controller.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:djrizzdmx/settings/app_settings.dart';
import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'music_test.dart' show FakeAudio, NoSong;
import 'widget_test.dart' show FakeConnection;

GroupLook look(String group, List<int> colours, MoveShape shape) =>
    GroupLook(group: group, colours: colours, shape: shape);

void main() {
  testWidgets('shows now, a countdown to next, the strip and what is coming', (
    tester,
  ) async {
    // Real fonts when making the screenshot for the PR.
    final shot = Platform.environment['TIMELINE_SHOT'];
    if (shot != null) {
      await tester.runAsync(() async {
        final dir =
            '${Platform.environment['FLUTTER_ROOT']}'
            '/bin/cache/artifacts/material_fonts';
        final loader = FontLoader('Roboto');
        for (final f in [
          'Roboto-Regular.ttf',
          'Roboto-Medium.ttf',
          'Roboto-Bold.ttf',
        ]) {
          final bytes = await File('$dir/$f').readAsBytes();
          loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        }
        await loader.load();
      });
    }
    final rig = RigController(FakeConnection());
    final settings = AppSettings();
    final music = MusicController(
      settings: settings,
      audio: FakeAudio(),
      system: NoSong(),
    );
    final busk = AiBuskController(rig: rig, music: music, settings: settings);
    final busRig = BuskRig.byModel(rig.resolvedPatch());
    final sections = [
      BuskSection(
        name: 'intro',
        energy: 2,
        looks: [
          look('all', [0], MoveShape.panSweep),
        ],
      ),
      BuskSection(
        name: 'verse',
        energy: 3,
        looks: [
          look('all', [0, 1], MoveShape.circle),
        ],
      ),
      BuskSection(
        name: 'chorus',
        energy: 4,
        looks: [
          look('all', [1, 2], MoveShape.fan),
        ],
      ),
      BuskSection(
        name: 'build',
        energy: 4,
        looks: [
          look('all', [2], MoveShape.figure8),
        ],
      ),
      BuskSection(
        name: 'drop',
        energy: 5,
        looks: [
          look('all', [2, 3], MoveShape.fan),
        ],
      ),
    ];
    final design = BuskDesign(
      summary: 'Deep blue verses, magenta and white fans on the drops',
      palette: [
        Rgb.hex('0030ff'),
        Rgb.hex('ff00c8'),
        Rgb.hex('ffffff'),
        Rgb.hex('00c8ff'),
      ],
      sections: sections,
      bpm: 124,
      timeline: const [
        BuskPart(0, 8, label: 'intro', level: 0.6),
        BuskPart(1, 16, label: 'verse 1', level: 0.7),
        BuskPart(3, 8, label: 'build', ramp: Ramp.up),
        BuskPart(2, 16, label: 'chorus 1', accent: Accent.flash),
        BuskPart(1, 16, label: 'verse 2', level: 0.8, colourShift: 1),
        BuskPart(3, 8, label: 'build 2', ramp: Ramp.up),
        BuskPart(4, 16, label: 'drop', accent: Accent.strobe),
        BuskPart(0, 8, label: 'outro', ramp: Ramp.down, level: 0.5),
      ],
    );
    final player = BuskPlayer(busRig, design)..load(design);
    // 124 BPM: a bar is about 1.94 s. 58 s in is bar 31, in the build.
    player.syncSong(58.1);
    busk
      ..design = design
      ..player = player
      ..running = true;

    tester.view.physicalSize = const Size(900, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: shot != null ? 'Roboto' : null,
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: Container(
              color: const Color(0xFF1B1D24),
              padding: const EdgeInsets.all(16),
              child: BuskTimelineView(busk: busk),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('NOW'), findsOneWidget);
    expect(find.text('build'), findsWidgets);
    expect(find.text('bar 31 of 96'), findsOneWidget);
    expect(find.byKey(const Key('busk-next')), findsOneWidget);
    expect(find.text('chorus 1'), findsWidgets);
    expect(find.textContaining('in 2 bars'), findsOneWidget);
    expect(find.byKey(const Key('busk-strip')), findsOneWidget);
    expect(find.text('Coming up'), findsOneWidget);
    expect(find.textContaining('strobe hit on entry'), findsNothing);
    expect(find.textContaining('flash on entry'), findsOneWidget);

    // The playhead moves with the song.
    player.syncSong(62);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('NOW'), findsOneWidget);
    expect(find.textContaining('bar 33 of 96'), findsOneWidget);

    if (shot != null) {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(shot).writeAsBytes(png!.buffer.asUint8List());
      });
    }
    // A design with no timeline says why instead of leaving a gap.
    busk.design = BuskDesign(
      summary: '',
      palette: design.palette,
      sections: sections,
      source: 'cache',
    );
    busk.player = BuskPlayer(busRig, busk.design!)..load(busk.design!);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('busk-timeline-none')), findsOneWidget);
    expect(find.textContaining('Redesign this song'), findsOneWidget);

    busk.running = false;
    await tester.pumpWidget(const SizedBox());
    busk.dispose();
    music.dispose();
    rig.dispose();
  });
}
