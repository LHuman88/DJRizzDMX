import 'package:djrizzdmx/home_page.dart';
import 'package:djrizzdmx/music/song_prep.dart';
import 'package:djrizzdmx/music/song_prep_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'busk_page_test.dart' show openBusk;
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
    final fake = await openBusk(tester);
    final dynamic home = tester.state(find.byType(HomePage));
    final prep = home.prep as SongPrep;
    for (var i = 0; i < 300; i++) {
      prep.songs.recordFor(title: 'Song $i', artist: 'Band');
    }
    final scroll = find
        .descendant(
          of: find.byKey(const Key('music-panel')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('fold:song-prep')),
      200,
      scrollable: scroll,
    );
    await tester.tap(find.byKey(const Key('fold:song-prep')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.scrollUntilVisible(
      find.byKey(const Key('prep-show-all')),
      300,
      scrollable: scroll,
    );
    expect(find.text('Show all 300 songs'), findsOneWidget);

    // An engine frame rebuilds the busk page, but hands Flutter the same
    // song prep card, so its rows aren't drawn again.
    final card = tester.widget(find.byType(SongPrepCard));
    await refresh(tester, fake);
    await tester.pump();
    expect(identical(tester.widget(find.byType(SongPrepCard)), card), isTrue);

    tester
        .widget<TextButton>(find.byKey(const Key('prep-show-all')))
        .onPressed!();
    await tester.pump();
    expect(find.byKey(const Key('prep-show-all')), findsNothing);
  });
}
