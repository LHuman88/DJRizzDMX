import 'package:material_ui/material_ui.dart';

import '../music/music_controller.dart';
import '../music/song_prep.dart';
import '../music/song_prep_card.dart';
import '../settings/app_settings.dart';
import 'music_page.dart';

/// This computer's setup, the things not changed during a show: the
/// Claude key and design settings, Spotify, the beat input device and
/// trims, and song learning. Stored on the device, not in the event.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.music,
    required this.settings,
    this.prep,
    this.songsFolder,
  });

  final MusicController music;
  final AppSettings settings;
  final SongPrep? prep;
  final String? songsFolder;

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      ClaudeSettingsCard(settings: settings),
      SpotifySettingsCard(music: music, settings: settings),
      BeatSettingsCard(music: music),
      if (prep != null)
        SongLearningCard(prep: prep!, settings: settings, folder: songsFolder),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        // Two columns on a wide screen, one otherwise.
        final two = box.maxWidth >= 1100;
        if (!two) {
          return ListView(
            key: const Key('settings-page'),
            padding: const EdgeInsets.all(16),
            children: cards,
          );
        }
        return SingleChildScrollView(
          key: const Key('settings-page'),
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cards.length; i += 2) cards[i],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 1; i < cards.length; i += 2) cards[i],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
