import 'package:material_ui/material_ui.dart';

import '../music/music_controller.dart';
import '../music/song_prep.dart';
import '../music/song_prep_card.dart';
import '../settings/app_settings.dart';
import 'music_page.dart';

/// This computer's setup, the things not changed during a show: the
/// Claude key and design settings, Spotify, the beat input device and
/// trims, and song learning. Stored on the device, not in the event.
class SettingsPage extends StatefulWidget {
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
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// Made once and kept: the app rebuilds pages with every engine frame,
  /// and handing Flutter the same cards lets it skip them (Song prep's list
  /// can be long). Each card listens to what it shows.
  List<Widget>? _cards;

  @override
  void didUpdateWidget(SettingsPage old) {
    super.didUpdateWidget(old);
    final w = widget;
    if (old.music != w.music ||
        old.settings != w.settings ||
        old.prep != w.prep ||
        old.songsFolder != w.songsFolder) {
      _cards = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final cards = _cards ??= [
      ClaudeSettingsCard(settings: w.settings),
      SpotifySettingsCard(music: w.music, settings: w.settings),
      BeatSettingsCard(music: w.music),
      if (w.prep != null) SongPrepCard(prep: w.prep!, settings: w.settings),
      if (w.prep != null)
        SongLearningCard(
          prep: w.prep!,
          settings: w.settings,
          folder: w.songsFolder,
        ),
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
