import 'dart:convert';

import 'package:djrizzdmx/ai/ai_busk_controller.dart';
import 'package:djrizzdmx/ai/special_effect_studio.dart';
import 'package:djrizzdmx/busk/busk_controller.dart';
import 'package:djrizzdmx/music/music_controller.dart';
import 'package:djrizzdmx/rig_controller.dart';
import 'package:djrizzdmx/settings/app_settings.dart';
import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'busk_page_test.dart' show buskOf, openBusk;
import 'event_test.dart' show rigOf;
import 'music_test.dart' show FakeAudio, NoSong, designReply;
import 'widget_test.dart' show FakeConnection;

/// A Claude reply with one special effect in it.
String effectReply(String name, {double cycleBeats = 4}) => jsonEncode({
  'stop_reason': 'end_turn',
  'content': [
    {
      'type': 'text',
      'text': jsonEncode({
        'name': name,
        'summary': 'A test effect',
        'layers': [
          {
            'attribute': 'intensity',
            'waveform': 'sine',
            'cycleBeats': cycleBeats,
          },
          {
            'attribute': 'color',
            'palette': ['#FF0000', '#00FF00'],
            'cycleBeats': 8,
          },
        ],
      }),
    },
  ],
});

void main() {
  group('AI Busk', () {
    late FakeConnection fake;
    late RigController rig;
    late MusicController music;
    late AiBuskController busk;
    late int requests;

    setUp(() {
      fake = FakeConnection();
      rig = RigController(fake);
      final settings = AppSettings()..claudeApiKey = 'k';
      music = MusicController(
        settings: settings,
        audio: FakeAudio(),
        system: NoSong(),
      );
      requests = 0;
      busk = AiBuskController(
        rig: rig,
        music: music,
        settings: settings,
        designer: (key, effort) => BuskDesigner(
          apiKey: key,
          effort: effort,
          transport:
              (
                method,
                url, {
                headers = const {},
                body,
                timeout = const Duration(seconds: 30),
              }) async {
                requests++;
                return HttpResult(200, designReply());
              },
        ),
      );
      music.setNowPlaying(const NowPlaying(title: 'Song', artist: 'Band'));
    });

    tearDown(() {
      busk.stop();
      busk.dispose();
      music.dispose();
      rig.dispose();
    });

    test('a patch, venue or limits change makes a saved design out of '
        'date, and it still plays while Claude redesigns', () async {
      await busk.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(requests, 1);
      final first = busk.design!;
      expect(first.source, isNot('fallback'));
      busk.stop();

      // Nothing changed: the saved design is used, no new call.
      await busk.start();
      expect(requests, 1);
      busk.stop();

      // Limits changed: out of date. The old design plays at once and
      // Claude is asked again.
      rig.setLimits('focus-1', const PanTiltLimits(tiltMin: 0.2));
      await busk.start();
      expect(requests, 2);
      expect(busk.design!.source, isNot('fallback'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      busk.stop();

      // A venue change too.
      rig.setVenue(
        rig.venue.copyWith(
          points: [
            ...rig.venue.points,
            const VenuePoint(id: 'p-bar', name: 'Bar', point: Vec3(3, 4, 1)),
          ],
        ),
      );
      await busk.start();
      expect(requests, 3);
    });

    test('groups can be taken off AI Busk live', () async {
      await busk.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final groups = busk.designRig.groups;
      expect(groups.length, greaterThan(1));
      final off = groups.first;
      final kept = groups.firstWhere(
        (g) => g.fixtureIds.any((id) => !off.fixtureIds.contains(id)),
      );
      final keptId = kept.fixtureIds.firstWhere(
        (id) => !off.fixtureIds.contains(id),
      );
      for (final id in off.fixtureIds) {
        expect(rig.driversOf(id), contains('AI Busk'));
      }

      busk.setExcluded(off.id, true);
      expect(busk.excluded, {off.id});
      expect(busk.excludedFixtures, containsAll(off.fixtureIds));
      for (final id in off.fixtureIds) {
        expect(rig.driversOf(id), isNot(contains('AI Busk')));
      }
      expect(rig.driversOf(keptId), contains('AI Busk'));

      // Given back.
      busk.setExcluded(off.id, false);
      for (final id in off.fixtureIds) {
        expect(rig.driversOf(id), contains('AI Busk'));
      }
    });
  });

  testWidgets('looks rename with a long press', (tester) async {
    await openBusk(tester);
    final rig = rigOf(tester);
    rig.captureScene('Look 1');
    await tester.pump();
    final id = rig.scenes.single.id;
    await tester.longPress(find.byKey(Key('busk-look:$id')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('look-menu:rename')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byKey(const Key('name-field')), 'Chorus');
    await tester.tap(find.byKey(const Key('name-ok')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(rig.scenes.single.name, 'Chorus');
    expect(
      find.descendant(
        of: find.byKey(Key('busk-look:$id')),
        matching: find.text('Chorus'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('looks delete from the long-press menu, after asking', (
    tester,
  ) async {
    await openBusk(tester);
    final rig = rigOf(tester);
    rig.captureScene('Look 1');
    rig.captureScene('Look 2');
    await tester.pump();
    final id = rig.scenes.first.id;
    Future<void> hold() async {
      await tester.longPress(find.byKey(Key('busk-look:$id')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('look-menu:delete')));
      await tester.pump(const Duration(milliseconds: 500));
    }

    // Cancel keeps it.
    await hold();
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(rig.scenes, hasLength(2));

    await hold();
    await tester.tap(find.byKey(const Key('look-delete-ok')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(rig.scenes.map((s) => s.name), ['Look 2']);
    expect(find.byKey(Key('busk-look:$id')), findsNothing);
  });

  testWidgets('venue points get pads that aim the selected movers', (
    tester,
  ) async {
    await openBusk(tester);
    final rig = rigOf(tester);
    rig.setPlacement(
      'focus-1',
      const FixturePlacement(position: Vec3(0, 0, 4)),
    );
    rig.setVenue(
      rig.venue.copyWith(
        points: [
          const VenuePoint(id: 'p-dj', name: 'DJ booth', point: Vec3(0, 4, 1)),
        ],
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('busk-group:movers')));
    await tester.pump();
    final before = (rig.manual('focus-1').pan, rig.manual('focus-1').tilt);
    final pad = find.byKey(const Key('busk-room:p-dj'));
    expect(find.text('DJ booth'), findsOneWidget);
    await tester.ensureVisible(pad);
    await tester.tap(pad);
    await tester.pump();
    final after = rig.manual('focus-1');
    expect((after.pan, after.tilt), isNot(before));
    // Straight ahead and down to 1 m: pan 270° of 540°, tilt 135+90+36.9°.
    expect(after.pan, closeTo(0.5, 1e-6));
    expect(after.tilt, closeTo((225 + 36.87) / 270, 1e-3));
  });

  testWidgets('colour chase uses the colours picked', (tester) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    await tester.tap(find.byKey(const Key('busk-group:all')));
    await tester.pump();
    final pick = find.byKey(const Key('busk-chase-colors'));
    await tester.ensureVisible(pick);
    await tester.tap(pick);
    await tester.pump(const Duration(milliseconds: 500));
    // Starts from red and blue: drop blue, add green and white.
    await tester.tap(find.byKey(const Key('chase-chosen:1')));
    await tester.tap(find.byKey(const Key('chase-pick:Green')));
    await tester.tap(find.byKey(const Key('chase-pick:White')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('chase-ok')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(busk.chaseColors, const [Rgb(1, 0, 0), Rgb(0, 1, 0), Rgb(1, 1, 1)]);

    final chase = find.byKey(const Key('busk-fx:colorChase'));
    await tester.ensureVisible(chase);
    await tester.tap(chase);
    await tester.pump();
    final start = fake.sent.whereType<StartEffect>().last;
    expect(start.spec.palette, busk.chaseColors);
  });

  testWidgets('intensity effects have their own speed', (tester) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    await tester.tap(find.byKey(const Key('busk-group:all')));
    await tester.pump();
    final pulse = find.byKey(const Key('busk-fx:pulse'));
    await tester.ensureVisible(pulse);
    await tester.tap(pulse);
    await tester.pump();
    final at1 = fake.sent.whereType<StartEffect>().last.spec.cycleBeats;

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('busk-int-speed')),
        matching: find.text('×2'),
      ),
    );
    await tester.pump();
    expect(busk.intensitySpeed, 2);
    final at2 = fake.sent.whereType<StartEffect>().last.spec.cycleBeats;
    expect(at2, closeTo(at1 / 2, 1e-9));

    // Movement is not sped up by it.
    final circle = find.byKey(const Key('busk-fx:circle'));
    await tester.ensureVisible(circle);
    await tester.tap(circle);
    await tester.pump();
    final move = fake.sent.whereType<StartEffect>().last.spec;
    expect(
      move.cycleBeats,
      closeTo(BuskEffectKind.circle.baseSpec.cycleBeats * busk.speed, 1e-6),
    );
  });

  testWidgets('special effects: describe, test, refine, undo and save', (
    tester,
  ) async {
    final fake = await openBusk(tester);
    final busk = buskOf(tester);
    final rig = rigOf(tester);
    await tester.tap(find.byKey(const Key('busk-group:all')));
    await tester.pump();

    final asked = <Map>[];
    var name = 'Red wave';
    final studio = SpecialEffectStudio(
      busk: busk,
      settings: AppSettings()..claudeApiKey = 'k',
      designer: (key, effort) => SpecialEffectDesigner(
        apiKey: key,
        effort: effort,
        transport:
            (
              method,
              url, {
              headers = const {},
              body,
              timeout = const Duration(seconds: 30),
            }) async {
              asked.add(jsonDecode(body!) as Map);
              return HttpResult(200, effectReply(name));
            },
      ),
    );
    addTearDown(studio.dispose);

    await tester.runAsync(() => studio.generate('a slow red wave'));
    expect(studio.error, isNull);
    expect(studio.draft!.name, 'Red wave');
    expect(studio.draft!.layers, hasLength(2));

    // Test it on the selection.
    studio.test();
    expect(studio.testing, isTrue);
    final ids = fake.sent
        .whereType<StartEffect>()
        .map((s) => s.id)
        .where((id) => id.contains(SpecialEffectStudio.testId))
        .toSet();
    expect(ids, hasLength(2));

    // Refine: Claude sees the current effect and the feedback.
    name = 'Faster red wave';
    await tester.runAsync(() => studio.refine('faster'));
    expect(studio.draft!.name, 'Faster red wave');
    expect(studio.history, hasLength(1));
    expect(jsonEncode(asked.last), contains('faster'));
    expect(jsonEncode(asked.last), contains('Red wave'));
    studio.undo();
    expect(studio.draft!.name, 'Red wave');

    final saved = studio.save('My wave')!;
    expect(rig.specialEffects.single.name, 'My wave');
    studio.stopTest();
    await tester.pump();

    // A pad on the busk screen runs it.
    final pad = find.byKey(Key('busk-sfx:${saved.id}'));
    await tester.ensureVisible(pad);
    await tester.tap(pad);
    await tester.pump();
    expect(busk.specialRunning(saved.id), isTrue);
    // Saved with the event.
    expect(rig.toEvent().specialEffects.single.name, 'My wave');
  });
}
