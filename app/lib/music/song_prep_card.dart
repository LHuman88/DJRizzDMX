import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/app_settings.dart';
import 'song_library.dart';
import 'song_prep.dart';

/// The Song prep card on the busk screen: what is being learned now, and
/// a list (playlist, queue or saved songs) showing where each song
/// stands, with prep for the whole list and a reset per song. Learning
/// and crossfade settings are on the Settings page ([SongLearningCard]).
class SongPrepCard extends StatefulWidget {
  const SongPrepCard({super.key, required this.prep, required this.settings});

  final SongPrep prep;
  final AppSettings settings;

  /// Rows shown before "Show all": a long library stays quick to draw.
  static const pageSize = 25;

  @override
  State<SongPrepCard> createState() => _SongPrepCardState();
}

class _SongPrepCardState extends State<SongPrepCard> {
  bool _all = false;

  SongPrep get prep => widget.prep;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([prep, prep.songs, prep.busk]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final songs = prep.songs;
    final tracks = prep.tracks;
    final rig = prep.busk.designRig;
    final learning = songs.learningTrack;
    final why = songs.whyNotLearning();
    var learned = 0, lyrics = 0, ready = 0;
    for (final t in tracks) {
      final s = songs.stateOf(t.key);
      if (s == SongState.learned) learned++;
      if (songs.mapFor(t.key)?.hasLyricForm ?? false) lyrics++;
      if (prep.busk.designState(t.key, rig).fresh) ready++;
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Song prep', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Prep looks up every song\'s lyrics timing and has Claude '
              'design it now. Songs not learned are still designed live '
              'when they play. Learning settings are on the Settings page.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            _LearningNow(
              learning: learning,
              coverage: songs.learningCoverage,
              why: why,
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('Saved songs'),
                  selected: prep.source == 'Saved songs',
                  onSelected: prep.running ? null : (_) => prep.showSaved(),
                ),
                ChoiceChip(
                  label: const Text('Playing and up next'),
                  selected: prep.source == 'Playing and up next',
                  onSelected: prep.running ? null : (_) => prep.showUpNext(),
                ),
                if (prep.playlists == null)
                  OutlinedButton.icon(
                    key: const Key('load-playlists'),
                    onPressed: prep.running || prep.loading
                        ? null
                        : prep.loadPlaylists,
                    icon: const Icon(Icons.queue_music),
                    label: const Text('Spotify playlists'),
                  )
                else
                  DropdownButton<String>(
                    key: const Key('playlist-picker'),
                    hint: const Text('Pick a playlist'),
                    value: prep.playlists!.any((p) => p.name == prep.source)
                        ? prep.playlists!
                              .firstWhere((p) => p.name == prep.source)
                              .id
                        : null,
                    items: [
                      for (final p in prep.playlists!)
                        DropdownMenuItem(
                          value: p.id,
                          child: Text(
                            '${p.name} (${p.tracks})${p.own ? '' : ' · not yours'}',
                          ),
                        ),
                    ],
                    onChanged: prep.running
                        ? null
                        : (id) {
                            if (id == null) return;
                            final p = prep.playlists!.firstWhere(
                              (p) => p.id == id,
                            );
                            prep.showPlaylist(p.id, p.name);
                          },
                  ),
              ],
            ),
            if (prep.loading) const LinearProgressIndicator(),
            if (prep.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  prep.error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              '${prep.source}: ${tracks.length} songs · $learned learned · '
              '$lyrics with lyrics timing · $ready designs ready',
              key: const Key('prep-summary'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            if (prep.running) ...[
              LinearProgressIndicator(
                value: prep.total == 0 ? null : prep.done / prep.total,
              ),
              const SizedBox(height: 4),
              Text(
                'Prepping ${prep.done + 1} of ${prep.total}'
                '${prep.currentKey == null ? '' : ': ${_name(prep, prep.currentKey!)}'}',
                key: const Key('prep-progress'),
              ),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (prep.running)
                  FilledButton.icon(
                    onPressed: prep.stop,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop prep'),
                  )
                else ...[
                  FilledButton.icon(
                    key: const Key('prep-all'),
                    onPressed: tracks.isEmpty ? null : prep.prepareAll,
                    icon: const Icon(Icons.playlist_add_check),
                    label: const Text('Prep all songs'),
                  ),
                  OutlinedButton.icon(
                    onPressed: tracks.isEmpty
                        ? null
                        : () => prep.prepareAll(redesign: true),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Redesign all'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            for (final t in _all ? tracks : tracks.take(SongPrepCard.pageSize))
              _SongRow(track: t, prep: prep, rig: rig, learning: learning),
            if (!_all && tracks.length > SongPrepCard.pageSize)
              TextButton(
                key: const Key('prep-show-all'),
                onPressed: () => setState(() => _all = true),
                child: Text('Show all ${tracks.length} songs'),
              ),
            if (tracks.isEmpty)
              Text(
                'No songs yet. Play songs with Beat input on, or pick a '
                'playlist and press Prep all songs.',
                style: theme.textTheme.bodySmall,
              ),
            if (songs.unreadable.isNotEmpty)
              Text(
                '${songs.unreadable.length} song file(s) could not be read: '
                '${songs.unreadable.values.first}',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (songs.error != null)
              Text(
                songs.error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  static String _name(SongPrep prep, String key) {
    for (final t in prep.tracks) {
      if (t.key == key) return '$t';
    }
    return key;
  }
}

/// Song learning settings, for the Settings page: learn as songs play,
/// the Spotify crossfade, and where song files are kept.
class SongLearningCard extends StatelessWidget {
  const SongLearningCard({
    super.key,
    required this.prep,
    required this.settings,
    this.folder,
  });

  final SongPrep prep;
  final AppSettings settings;

  /// Where song files are saved, shown to the operator.
  final String? folder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([settings, prep.music.status]),
    builder: (context, _) {
      final theme = Theme.of(context);
      return Card(
        key: const Key('song-learning'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Song learning', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Songs are learned as they play: tempo, beat grid and '
                'energy, saved in each song\'s file. To learn a playlist '
                'before the show, play it through with the beat input on '
                '(Spotify only plays in real time, so each song takes its '
                'own length).',
                style: theme.textTheme.bodySmall,
              ),
              SwitchListTile(
                key: const Key('learn-songs'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Learn songs as they play'),
                value: settings.learnSongs,
                onChanged: (v) => settings.update((s) => s.learnSongs = v),
              ),
              _CrossfadeRow(settings: settings, fade: prep.music.crossfade),
              if (folder != null)
                Text(
                  'Song files: $folder (one .djsong per song; rename them or '
                  'sort them into folders as you like)',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _LearningNow extends StatelessWidget {
  const _LearningNow({
    required this.learning,
    required this.coverage,
    required this.why,
  });

  final NowPlaying? learning;
  final double coverage;
  final String? why;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = learning;
    if (l == null || why != null) {
      return Text(
        'Not learning: ${why ?? 'waiting for a song'}',
        key: const Key('learning-now'),
        style: theme.textTheme.bodySmall,
      );
    }
    final pct = (coverage * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          coverage >= SongMap.learnedCoverage
              ? 'Learned: $l ($pct% heard)'
              : 'Learning now: $l · $pct% heard',
          key: const Key('learning-now'),
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: coverage),
      ],
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow({
    required this.track,
    required this.prep,
    required this.rig,
    required this.learning,
  });

  final TrackRef track;
  final SongPrep prep;
  final BuskRig rig;
  final NowPlaying? learning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final songs = prep.songs;
    final key = track.key;
    final map = songs.mapFor(key);
    final state = songs.stateOf(key);
    final nowLearning = learning != null && learning!.key == key;
    final pct =
        ((nowLearning ? songs.learningCoverage : map?.coverage ?? 0) * 100)
            .round();
    final (label, colour, icon) = switch (state) {
      _ when nowLearning && state != SongState.learned => (
        'Learning $pct%',
        theme.colorScheme.primary,
        Icons.hearing,
      ),
      SongState.learned => ('Learned', Colors.green, Icons.check_circle),
      SongState.partial => ('Heard $pct%', Colors.amber, Icons.timelapse),
      SongState.lyrics => ('Lyrics timing', Colors.lightBlue, Icons.lyrics),
      SongState.checked => (
        map?.lyrics == LyricsStatus.instrumental
            ? 'Instrumental'
            : 'No lyrics found',
        Colors.grey,
        Icons.music_note,
      ),
      SongState.notLearned => (
        'Not learned',
        Colors.grey,
        Icons.radio_button_unchecked,
      ),
    };
    final ds = prep.busk.designState(key, rig);
    final working = prep.currentKey == key;
    final fail = prep.failed[key];
    final design = fail != null
        ? 'Design failed: $fail'
        : working || ds.designing
        ? 'Designing…'
        : ds.fresh
        ? 'Design ready${_basis(ds.basis)}'
        : ds.outOfDate
        ? 'Design out of date: the patch, venue, limits or groups changed. '
              'Designed again when it is queued'
        : ds.ready
        ? 'Design ready, but made before what is known now${_basis(ds.basis)}'
        : 'No design yet: designed live when it plays';
    final extra = [
      if (map != null && map.bpm > 0) '${map.bpm.toStringAsFixed(1)} BPM',
      if (map != null && map.hasLyricForm)
        '${map.lyricParts.where((p) => p.kind == 'chorus').length} choruses',
    ];
    return Padding(
      key: Key('song-$key'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  style: theme.textTheme.bodyLarge,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  [track.artist, ...extra, design].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fail != null ? theme.colorScheme.error : null,
                  ),
                ),
              ],
            ),
          ),
          if (working) ...[
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
          ],
          Chip(
            avatar: Icon(icon, size: 18, color: colour),
            label: Text(label, key: Key('state-$key')),
          ),
          IconButton(
            tooltip: 'Reset this song',
            onPressed: map == null || (map.isEmpty && !ds.ready)
                ? null
                : () => _confirmReset(context),
            icon: const Icon(Icons.restart_alt),
          ),
        ],
      ),
    );
  }

  static String _basis(String b) => switch (b) {
    'none' => ' (from Claude\'s knowledge)',
    _ =>
      ' (from ${b.split('+').map((p) => switch (p) {
        'lyrics' => 'lyrics timing',
        'learned' => 'a full listen',
        'heard' => 'a partial listen',
        _ => p,
      }).join(' and ')})',
  };

  Future<void> _confirmReset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Reset $track?'),
        content: const Text(
          'Forgets what was learned about this song (lyrics timing, tempo, '
          'beat grid and energy) and its saved designs. It is learned again '
          'the next time it plays or is prepped. The song file stays where '
          'it is.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-reset'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (ok == true) await prep.reset(track.key);
  }
}

/// The player's crossfade: detected, or set by hand; and the advice to
/// learn with it off.
class _CrossfadeRow extends StatelessWidget {
  const _CrossfadeRow({required this.settings, required this.fade});

  final AppSettings settings;

  /// The crossfade in use (setting or detected), seconds.
  final double fade;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String secs(double v) =>
        '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} s';
    final detected = settings.detectedCrossfade;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('Spotify crossfade')),
            DropdownButton<double>(
              key: const Key('crossfade'),
              value: settings.crossfadeSeconds,
              items: [
                DropdownMenuItem(
                  value: -1,
                  child: Text(
                    detected > 0
                        ? 'Detect (${secs(detected)} now)'
                        : 'Detect (none seen)',
                  ),
                ),
                const DropdownMenuItem(value: 0, child: Text('Off')),
                for (final v in const [2.0, 3, 4, 5, 6, 8, 10, 12])
                  DropdownMenuItem(
                    value: v.toDouble(),
                    child: Text(secs(v.toDouble())),
                  ),
              ],
              onChanged: (v) {
                if (v != null) settings.update((s) => s.crossfadeSeconds = v);
              },
            ),
          ],
        ),
        if (fade > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Crossfade is on (${secs(fade)}): live, the lights move to '
              'the next song as the crossfade starts. For learning, the '
              'first ${secs(fade + 0.5)} of each song is skipped, because '
              'it plays over the song before. To learn intros fully, turn '
              'Crossfade off in Spotify (Settings > Playback) for a '
              'learning run, then back on for the show.',
              key: const Key('crossfade-hint'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.tertiary,
              ),
            ),
          ),
      ],
    );
  }
}
