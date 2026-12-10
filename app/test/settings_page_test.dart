import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/music/song_prep.dart';
import 'package:djrizzdmx/music/song_prep_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dmx_engine/dmx_engine.dart';

import 'busk_page_test.dart' show openBusk;
import 'event_test.dart' show rigOf;
import 'widget_test.dart' show pumpApp, refresh;

void main() {
  testWidgets('setup lives on the Settings page, not Patch or Busk', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1400, 1000));
    await tester.tap(find.byKey(const Key('nav:Patch')));
    await tester.pump();
    expect(find.byKey(const Key('claude-settings')), findsNothing);

    await tester.tap(find.byKey(const Key('nav:Settings')));
    await tester.pump();
    expect(find.byKey(const Key('settings-page')), findsOneWidget);
    expect(find.byKey(const Key('claude-settings')), findsOneWidget);
    expect(find.text('Spotify (optional)'), findsOneWidget);
    expect(find.text('Beat input'), findsOneWidget);
    expect(find.byKey(const Key('beat-feel')), findsOneWidget);
    expect(find.byKey(const Key('latency')), findsOneWidget);
    expect(find.byKey(const Key('learn-songs')), findsOneWidget);
    expect(find.byKey(const Key('crossfade')), findsOneWidget);

    // A setting changed here sticks.
    final dynamic home = tester.state(find.byType(HomePage));
    final prep = home.prep as SongPrep;
    final learn = find.byKey(const Key('learn-songs'));
    final was = tester.widget<SwitchListTile>(learn).value;
    await tester.ensureVisible(learn);
    await tester.tap(learn);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(learn).value, !was);
    expect(prep.songs, isNotNull);
  });

  testWidgets('song prep stays quick with a big library: rows are paged and '
      'engine frames do not redraw it', (tester) async {
    final fake = await pumpApp(tester, size: const Size(1920, 1080));
    final dynamic home = tester.state(find.byType(HomePage));
    final prep = home.prep as SongPrep;
    for (var i = 0; i < 300; i++) {
      prep.songs.recordFor(title: 'Song $i', artist: 'Band');
    }
    await tester.tap(find.byKey(const Key('nav:Settings')));
    await tester.pump();
    expect(find.text('Song prep'), findsOneWidget);
    final more = find.byKey(const Key('prep-show-all'));
    await tester.ensureVisible(more);
    await tester.pump();
    expect(find.text('Show all 300 songs'), findsOneWidget);

    // An engine frame rebuilds the page, but hands Flutter the same song
    // prep card, so its rows aren't drawn again.
    final card = tester.widget(find.byType(SongPrepCard));
    await refresh(tester, fake);
    await tester.pump();
    expect(identical(tester.widget(find.byType(SongPrepCard)), card), isTrue);

    tester.widget<TextButton>(more).onPressed!();
    await tester.pump();
    expect(more, findsNothing);
  });

  testWidgets('busk centre zone fits a 1080p screen without scrolling, with '
      'biases in it and AI DRIVES under the groups', (tester) async {
    await openBusk(tester, size: const Size(1920, 1080));
    final rig = rigOf(tester);
    // A busy night: a dozen looks and a few AI effects.
    for (var i = 1; i <= 12; i++) {
      rig.captureScene('Look $i');
    }
    for (var i = 0; i < 4; i++) {
      rig.saveSpecialEffect(
        SpecialEffect(
          id: '',
          name: 'Effect $i',
          description: 'x',
          layers: const [EffectSpec(attribute: EffectAttribute.intensity)],
        ),
      );
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final centre = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const Key('busk-content')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(centre.position.maxScrollExtent, 0);
    expect(
      find.descendant(
        of: find.byKey(const Key('busk-content')),
        matching: find.byKey(const Key('bias-strip')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('fold:song-prep')), findsNothing);
    expect(find.byKey(const Key('fold:biases')), findsNothing);
    final groupsRight = tester.getRect(find.byKey(const Key('busk-group:all')));
    final aiChip =
        find.byKey(const Key('ai-group:focus-hybrid')).evaluate().isEmpty
        ? find.byType(FilterChip).first
        : find.byKey(const Key('ai-group:focus-hybrid'));
    expect(
      tester.getRect(aiChip).right,
      lessThanOrEqualTo(groupsRight.right + 1),
    );
  });
}
