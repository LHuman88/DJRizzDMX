import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_busk_controller.dart';
import '../busk/busk_timeline_view.dart';
import '../music/audio_input.dart';
import '../music/music_controller.dart';
import '../music/song_library.dart';
import '../music/song_prep.dart';
import '../music/song_prep_card.dart';
import '../settings/app_settings.dart';

/// AI Busk, beat sync, now playing, song prep and biases, as one column
/// of cards for the busk screen. AI Busk comes first and gets the room;
/// beat, now playing and song prep are compact, with their settings folded
/// away.
class MusicPanel extends StatelessWidget {
  const MusicPanel({
    super.key,
    required this.music,
    required this.busk,
    required this.settings,
    this.prep,
    this.songsFolder,
  });

  final MusicController music;
  final AiBuskController busk;
  final AppSettings settings;

  /// Song prep and the song library; the card is left out without it.
  final SongPrep? prep;
  final String? songsFolder;

  /// The cards, in order, for a list that scrolls them.
  List<Widget> cards() => [
    _BuskCard(busk: busk, music: music),
    _BeatCard(music: music),
    _SongCard(music: music, settings: settings),
    if (prep != null)
      _Fold(
        key: const Key('fold:song-prep'),
        title: 'Song prep',
        child: SongPrepCard(
          prep: prep!,
          settings: settings,
          folder: songsFolder,
        ),
      ),
    _Fold(
      key: const Key('fold:biases'),
      title: 'Biases',
      child: _BiasCard(busk: busk),
    ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([music, busk, settings]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: cards(),
    ),
  );
}

/// A card that folds away, closed to start with.
class _Fold extends StatelessWidget {
  const _Fold({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      dense: true,
      childrenPadding: EdgeInsets.zero,
      children: [child],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.children,
    this.trailing,
    this.compact = false,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  /// Less padding and a smaller title, for the secondary cards.
  final bool compact;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.only(bottom: compact ? 8 : 12),
    child: Padding(
      padding: EdgeInsets.all(compact ? 10 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: compact
                      ? Theme.of(context).textTheme.titleMedium
                      : Theme.of(context).textTheme.titleLarge,
                ),
              ),
              ?trailing,
            ],
          ),
          SizedBox(height: compact ? 6 : 12),
          ...children,
        ],
      ),
    ),
  );
}

// ---- Beat ----

class _BeatCard extends StatefulWidget {
  const _BeatCard({required this.music});
  final MusicController music;

  @override
  State<_BeatCard> createState() => _BeatCardState();
}

class _BeatCardState extends State<_BeatCard> {
  List<AudioDeviceInfo> _devices = const [];

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    final d = await widget.music.devices();
    if (mounted) setState(() => _devices = d);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.music;
    final s = m.state;
    final scheme = Theme.of(context).colorScheme;
    final kind = m.source;
    final devicesForKind = [
      for (final d in _devices)
        if (d.loopback == (kind == AudioSourceKind.loopback)) d,
    ];
    return _Section(
      title: 'Beat',
      compact: true,
      trailing: _LockChip(music: m),
      children: [
        Row(
          children: [
            Text(
              s.bpm > 0 ? m.bpm.toStringAsFixed(1) : '—',
              key: const Key('bpm'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('BPM'),
                if (m.listening && s.bpm > 0)
                  Text(
                    'Confidence ${(s.confidence * 100).round()}%',
                    key: const Key('beat-confidence'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
            const Spacer(),
            for (var i = 0; i < 4; i++)
              Container(
                width: 16,
                height: 16,
                margin: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: m.isLocked && s.beatInBar == i
                      ? (i == 0 ? scheme.primary : scheme.secondary)
                      : scheme.surfaceContainerHighest,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SegmentedButton<AudioSourceKind>(
          key: const Key('audio-source'),
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
          ),
          segments: [
            const ButtonSegment(
              value: AudioSourceKind.off,
              label: Text('Off'),
              icon: Icon(Icons.mic_off),
            ),
            const ButtonSegment(
              value: AudioSourceKind.input,
              label: Text('Mic / line-in'),
              icon: Icon(Icons.mic),
            ),
            if (Platform.isWindows)
              const ButtonSegment(
                value: AudioSourceKind.loopback,
                label: Text('PC audio'),
                icon: Icon(Icons.speaker),
              ),
          ],
          selected: {kind},
          onSelectionChanged: (v) => m.listen(v.first),
        ),
        if (m.audioError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(m.audioError!, style: TextStyle(color: scheme.error)),
          ),
        ExpansionTile(
          key: const Key('beat-settings'),
          tilePadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Meters and beat settings'),
          children: [
            if (kind != AudioSourceKind.off && devicesForKind.length > 1)
              DropdownButton<String>(
                isExpanded: true,
                value:
                    devicesForKind.any((d) => d.id == m.settings.audioDeviceId)
                    ? m.settings.audioDeviceId
                    : '',
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Default device'),
                  ),
                  for (final d in devicesForKind)
                    DropdownMenuItem(value: d.id, child: Text(d.name)),
                ],
                onChanged: (id) => m.listen(kind, deviceId: id ?? ''),
              ),
            _Meter(label: 'Energy', value: s.energy, color: scheme.tertiary),
            _Meter(label: 'Bass', value: s.low, color: Colors.redAccent),
            _Meter(label: 'Mids', value: s.mid, color: Colors.amber),
            _Meter(
              label: 'Highs',
              value: s.high,
              color: Colors.lightBlueAccent,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Feel'),
                const SizedBox(width: 12),
                SegmentedButton<double>(
                  segments: const [
                    ButtonSegment(value: 0.5, label: Text('Half')),
                    ButtonSegment(value: 1, label: Text('Normal')),
                    ButtonSegment(value: 2, label: Text('Double')),
                  ],
                  selected: {m.tempoScale},
                  onSelectionChanged: (v) => m.setHalfDouble(v.first),
                ),
              ],
            ),
            Row(
              children: [
                const SizedBox(width: 110, child: Text('Latency trim')),
                Expanded(
                  child: Slider(
                    value: m.settings.latencyMs,
                    max: 300,
                    divisions: 30,
                    label: '${m.settings.latencyMs.round()} ms',
                    onChanged: m.setLatency,
                  ),
                ),
                SizedBox(
                  width: 60,
                  child: Text('${m.settings.latencyMs.round()} ms'),
                ),
              ],
            ),
            Text(
              Platform.isWindows
                  ? 'PC audio listens to whatever this PC plays (Spotify, DJ '
                        'software). Mic / line-in hears the room or a feed '
                        'from the mixer.'
                  : 'Plug a feed from the mixer into the line-in for the '
                        'cleanest beat, or use the microphone.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ],
    );
  }
}

class _LockChip extends StatelessWidget {
  const _LockChip({required this.music});
  final MusicController music;

  @override
  Widget build(BuildContext context) {
    final (label, color) = !music.listening
        ? ('Not listening', Colors.grey)
        : music.state.silent
        ? ('Silence', Colors.orange)
        : music.isLocked
        ? ('Locked', Colors.green)
        : ('Finding the beat', Colors.amber);
    return Chip(
      key: const Key('lock'),
      label: Text(label),
      avatar: Icon(Icons.graphic_eq, color: color),
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(width: 70, child: Text(label)),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 12,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
}

// ---- Now playing ----

class _SongCard extends StatefulWidget {
  const _SongCard({required this.music, required this.settings});
  final MusicController music;
  final AppSettings settings;

  @override
  State<_SongCard> createState() => _SongCardState();
}

class _SongCardState extends State<_SongCard> {
  late final _clientId = TextEditingController(
    text: widget.settings.spotifyClientId,
  );
  bool _connecting = false;
  String? _connectError;

  @override
  void dispose() {
    _clientId.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _connectError = null;
    });
    await widget.settings.update(
      (s) => s.spotifyClientId = _clientId.text.trim(),
    );
    try {
      await widget.music.connectSpotify();
    } catch (e) {
      _connectError = '$e';
    }
    if (mounted) setState(() => _connecting = false);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.music;
    final np = m.nowPlaying;
    final theme = Theme.of(context);
    final signedIn = widget.settings.spotifyRefreshToken.isNotEmpty;
    return _Section(
      title: 'Now playing',
      compact: true,
      children: [
        if (np == null)
          Text(
            Platform.isWindows || signedIn
                ? 'Nothing playing yet.'
                : 'Connect Spotify below to see the song on iPad.',
          )
        else ...[
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: np.title, style: theme.textTheme.titleMedium),
                TextSpan(text: '  ${np.artist}'),
              ],
            ),
            key: const Key('song'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            [
              if (np.source.isNotEmpty) np.source,
              if (np.playlist != null) 'Playlist: ${np.playlist}',
              if (!np.playing) 'Paused',
              if (np.upNext.isNotEmpty)
                'Next: ${np.upNext.take(2).join(', ')}'
                    '${np.upNext.length > 2 ? ' +${np.upNext.length - 2}' : ''}',
            ].join(' · '),
            style: theme.textTheme.bodySmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        if (m.songError != null)
          Text(m.songError!, style: TextStyle(color: theme.colorScheme.error)),
        ExpansionTile(
          key: const Key('spotify-settings'),
          tilePadding: EdgeInsets.zero,
          dense: true,
          title: Text(signedIn ? 'Spotify: connected' : 'Spotify (optional)'),
          children: [
            Text(
              'Adds the playlist name and the next songs in the queue, so AI '
              'Busk can design ahead. Windows already shows the song without '
              'this.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (!signedIn) ...[
              TextField(
                controller: _clientId,
                decoration: const InputDecoration(
                  labelText: 'Spotify app Client ID',
                  helperText: 'From developer.spotify.com. Redirect URI: http://127.0.0.1/callback',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _connecting ? null : _connect,
                icon: const Icon(Icons.link),
                label: Text(
                  _connecting ? 'Waiting for the browser…' : 'Connect Spotify',
                ),
              ),
            ] else
              OutlinedButton.icon(
                onPressed: m.disconnectSpotify,
                icon: const Icon(Icons.link_off),
                label: const Text('Disconnect Spotify'),
              ),
            if (_connectError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _connectError!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// ---- AI Busk ----

class _BuskCard extends StatelessWidget {
  const _BuskCard({required this.busk, required this.music});
  final AiBuskController busk;
  final MusicController music;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = busk.design;
    final p = busk.player;
    return _Section(
      title: 'AI Busk',
      trailing: FilledButton.icon(
        key: const Key('busk-start'),
        style: FilledButton.styleFrom(
          minimumSize: const Size(140, 52),
          backgroundColor: busk.running ? Colors.red.shade700 : null,
        ),
        onPressed: busk.running ? busk.stop : busk.start,
        icon: Icon(busk.running ? Icons.stop : Icons.auto_awesome),
        label: Text(busk.running ? 'Stop' : 'Start'),
      ),
      children: [
        Text(busk.status, key: const Key('busk-status')),
        if (busk.songs != null && music.nowPlaying != null)
          Text(
            _songStateLine(busk.songs!, music.nowPlaying!),
            key: const Key('busk-song-state'),
            style: theme.textTheme.bodySmall,
          ),
        if (busk.designing) const LinearProgressIndicator(),
        if (busk.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              busk.error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (d != null) ...[
          const SizedBox(height: 12),
          Text(
            d.summary.isEmpty ? 'Design ready' : d.summary,
            style: theme.textTheme.titleMedium,
          ),
          Text(
            [
              switch (d.source) {
                'claude' => 'Designed by Claude',
                'cache' => 'Saved design',
                _ => 'Built-in looks',
              },
              if (d.source != 'fallback') _basisLine(d.basis),
              if (d.genre.isNotEmpty) d.genre,
              if (d.mood.isNotEmpty) d.mood,
            ].join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (var i = 0; i < d.palette.length; i++)
                Tooltip(
                  message: i < d.paletteNames.length ? d.paletteNames[i] : '',
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color.from(
                        alpha: 1,
                        red: d.palette[i].r,
                        green: d.palette[i].g,
                        blue: d.palette[i].b,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
            ],
          ),
          BuskTimelineView(busk: busk),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Auto'),
                selected: p != null && !p.held,
                onSelected: (_) => busk.releaseSection(),
              ),
              for (var i = 0; i < d.sections.length; i++)
                ChoiceChip(
                  label: Text(
                    '${d.sections[i].name} · ${d.sections[i].energy}',
                  ),
                  selected: p?.sectionIndex == i,
                  onSelected: busk.running ? (_) => busk.holdSection(i) : null,
                ),
              ActionChip(
                avatar: const Icon(Icons.skip_next),
                label: const Text('Next'),
                onPressed: busk.running ? busk.nextSection : null,
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          children: [
            FilterChip(
              label: const Text('No strobe'),
              selected: busk.noStrobe,
              onSelected: (v) => busk.setLiveToggles(noStrobe: v),
            ),
            FilterChip(
              label: const Text('No movement'),
              selected: busk.noMovement,
              onSelected: (v) => busk.setLiveToggles(noMovement: v),
            ),
            OutlinedButton.icon(
              onPressed: busk.running && !busk.designing ? busk.redesign : null,
              icon: const Icon(Icons.refresh),
              label: const Text('Redesign this song'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text('AI drives', style: theme.textTheme.labelLarge),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final g in busk.designRig.groups)
              FilterChip(
                key: Key('ai-group:${g.id}'),
                label: Text(g.label),
                selected: !busk.excluded.contains(g.id),
                onSelected: (on) => busk.setExcluded(g.id, !on),
              ),
          ],
        ),
        Text(
          busk.excluded.isEmpty
              ? 'Untick a group to run it by hand (looks, effects, special '
                    'effects) while AI Busk keeps the rest.'
              : 'By hand: ${busk.excluded.length} '
                    'group${busk.excluded.length == 1 ? '' : 's'}. Their '
                    'fixtures follow the busk pads and Control page.',
          style: theme.textTheme.bodySmall,
        ),
        Row(
          children: [
            const SizedBox(width: 110, child: Text('AI master')),
            Expanded(
              child: Slider(
                value: busk.master,
                onChanged: (v) => busk.setLiveToggles(master: v),
              ),
            ),
          ],
        ),
        Text(
          music.isLocked ? 'Following the live beat.' : 'No live beat: running at the song\'s tempo. Turn on Beat input above to lock to the music.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// This song's learning state, for the AI Busk card.
String _songStateLine(SongLibrary songs, NowPlaying np) {
  final pct =
      (songs.learningTrack?.key == np.key
          ? songs.learningCoverage
          : songs.mapFor(np.key)?.coverage ?? 0) *
      100;
  final lyrics = songs.mapFor(np.key)?.hasLyricForm ?? false;
  return switch (songs.stateOf(np.key)) {
    SongState.learned => 'This song is learned: playing to its measured form',
    SongState.partial =>
      'This song is partly learned (${pct.round()}% heard)'
          '${lyrics ? ', with lyrics timing' : ''}',
    SongState.lyrics => 'This song has lyrics timing; not learned by ear yet',
    _ => 'This song is not learned: designing live from the beat',
  };
}

String _basisLine(String basis) => switch (basis) {
  'none' => 'from Claude\'s knowledge',
  _ =>
    'from ${basis.split('+').map((p) => switch (p) {
      'lyrics' => 'lyrics timing',
      'learned' => 'a full listen',
      'heard' => 'a partial listen',
      _ => p,
    }).join(' + ')}',
};

class _BiasCard extends StatefulWidget {
  const _BiasCard({required this.busk});
  final AiBuskController busk;

  @override
  State<_BiasCard> createState() => _BiasCardState();
}

class _BiasCardState extends State<_BiasCard> {
  late final _note = TextEditingController(text: widget.busk.biases.note);
  late final _brand = TextEditingController(
    text: ((widget.busk.biases.toJson()['brandColours'] as List?) ?? const [])
        .join(' '),
  );

  @override
  void dispose() {
    _note.dispose();
    _brand.dispose();
    super.dispose();
  }

  Widget _slider(
    String label,
    String lo,
    String hi,
    double v,
    BuskBiases Function(double) set,
  ) {
    return Row(
      children: [
        SizedBox(width: 120, child: Text(label)),
        SizedBox(
          width: 64,
          child: Text(lo, style: const TextStyle(fontSize: 12)),
        ),
        Expanded(
          child: Slider(
            value: v,
            divisions: 10,
            onChanged: (x) => widget.busk.setBiases(set(x)),
          ),
        ),
        SizedBox(
          width: 64,
          child: Text(hi, style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.busk.biases;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slider(
            'Energy',
            'Chill',
            'Intense',
            b.energy,
            (v) => b.copyWith(energy: v),
          ),
          _slider(
            'Movement',
            'Still',
            'Busy',
            b.movement,
            (v) => b.copyWith(movement: v),
          ),
          _slider(
            'Colours',
            'One',
            'Rainbow',
            b.colourVariety,
            (v) => b.copyWith(colourVariety: v),
          ),
          _slider(
            'Strobe',
            'None',
            'Lots',
            b.strobe,
            (v) => b.copyWith(strobe: v),
          ),
          _slider(
            'Change rate',
            'Slow',
            'Often',
            b.changeRate,
            (v) => b.copyWith(changeRate: v),
          ),
          _slider(
            'Beams',
            'Texture',
            'Beams',
            b.beams,
            (v) => b.copyWith(beams: v),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Pick<PaletteLean>(
                label: 'Palette',
                value: b.palette,
                values: PaletteLean.values,
                onChanged: (v) => widget.busk.setBiases(b.copyWith(palette: v)),
              ),
              _Pick<BuskStyle>(
                label: 'Style',
                value: b.style,
                values: BuskStyle.values,
                onChanged: (v) => widget.busk.setBiases(b.copyWith(style: v)),
              ),
              _Pick<EventKind>(
                label: 'Event',
                value: b.event,
                values: EventKind.values,
                onChanged: (v) => widget.busk.setBiases(b.copyWith(event: v)),
              ),
            ],
          ),
          if (b.palette == PaletteLean.brand)
            TextField(
              controller: _brand,
              decoration: const InputDecoration(
                labelText: 'Brand colours',
                helperText: 'Hex colours, e.g. #ffd700 #f4c2c2',
              ),
              onSubmitted: (text) => widget.busk.setBiases(
                b.copyWith(
                  brandColours: [
                    for (final m in RegExp(
                      r'#?([0-9a-fA-F]{6})',
                    ).allMatches(text))
                      Rgb.hex(m[1]!),
                  ],
                ),
              ),
            ),
          TextField(
            controller: _note,
            decoration: const InputDecoration(
              labelText: 'Note for Claude',
              helperText: 'e.g. "first dance: slow and romantic, soft pinks"',
            ),
            onSubmitted: (text) =>
                widget.busk.setBiases(b.copyWith(note: text.trim())),
          ),
          const SizedBox(height: 4),
          Text(
            'Biases are saved and used for the next design; press Redesign to apply them to this song.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Pick<T extends Enum> extends StatelessWidget {
  const _Pick({
    required this.label,
    required this.value,
    required this.values,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<T> values;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('$label  '),
      DropdownButton<T>(
        value: value,
        items: [
          for (final v in values)
            DropdownMenuItem(
              value: v,
              child: Text(v.name[0].toUpperCase() + v.name.substring(1)),
            ),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    ],
  );
}

/// The Claude API key and design settings (on the Patch page).
class ClaudeSettingsCard extends StatefulWidget {
  const ClaudeSettingsCard({super.key, required this.settings});
  final AppSettings settings;

  @override
  State<ClaudeSettingsCard> createState() => _ClaudeCardState();
}

class _ClaudeCardState extends State<ClaudeSettingsCard> {
  late final _key = TextEditingController(text: widget.settings.claudeApiKey);
  bool _show = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return _Section(
      title: 'Claude',
      children: [
        TextField(
          controller: _key,
          obscureText: !_show,
          decoration: InputDecoration(
            labelText: 'Claude API key',
            helperText: s.effectiveClaudeKey.isEmpty
                ? 'From console.anthropic.com. Used by AI Busk and the AI '
                      'special effect generator; without it AI Busk uses its '
                      'built-in looks.'
                : 'Key saved on this device only.',
            suffixIcon: IconButton(
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
          onSubmitted: (v) => s.update((x) => x.claudeApiKey = v.trim()),
          onEditingComplete: () =>
              s.update((x) => x.claudeApiKey = _key.text.trim()),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('Design speed  '),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'low', label: Text('Fast')),
                ButtonSegment(value: 'medium', label: Text('Thorough')),
              ],
              selected: {s.claudeEffort},
              onSelectionChanged: (v) =>
                  s.update((x) => x.claudeEffort = v.first),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Design the next song ahead of time'),
          subtitle: const Text('Needs Spotify connected (reads the queue)'),
          value: s.lookAhead,
          onChanged: (v) => s.update((x) => x.lookAhead = v),
        ),
      ],
    );
  }
}
