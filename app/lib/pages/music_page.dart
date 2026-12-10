import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_busk_controller.dart';
import '../busk/busk_timeline_view.dart';
import '../music/audio_input.dart';
import '../music/music_controller.dart';
import '../music/song_library.dart';
import '../music/song_prep.dart';
import '../settings/app_settings.dart';

/// AI Busk, now playing, song prep and biases, as one column of cards for
/// the busk screen. AI Busk comes first and gets the room; now playing is
/// compact, song prep and biases fold away. The beat input sits in the
/// busk screen's top bar ([BeatInputBar]); setup lives on the Settings
/// page ([BeatSettingsCard], [SpotifySettingsCard], [ClaudeSettingsCard]).
///
/// Each card listens to what it shows, so the busk screen can keep the
/// same card widgets across its own rebuilds (which come with every
/// engine frame) and only the card that changed rebuilds.
class MusicPanel extends StatelessWidget {
  const MusicPanel({
    super.key,
    required this.music,
    required this.busk,
    required this.settings,
    this.prep,
  });

  final MusicController music;
  final AiBuskController busk;
  final AppSettings settings;

  /// Song prep and the song library; the card is left out without it.
  final SongPrep? prep;

  /// The cards, in order, for a list that scrolls them.
  List<Widget> cards() => [
    ListenableBuilder(
      listenable: busk,
      builder: (context, _) => _BuskCard(busk: busk, music: music),
    ),
    ListenableBuilder(
      listenable: Listenable.merge([music.status, settings]),
      builder: (context, _) => _SongCard(music: music, settings: settings),
    ),
  ];

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards());
}

class _Section extends StatelessWidget {
  const _Section({
    super.key,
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

/// The beat input for the busk screen's top bar: where the beat comes from
/// (off, mic / line-in, PC audio) and whether it is locked. Listens to the
/// music's status only, so it doesn't rebuild on every audio frame.
class BeatInputBar extends StatelessWidget {
  const BeatInputBar({super.key, required this.music});
  final MusicController music;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: music.status,
    builder: (context, _) {
      final m = music;
      final scheme = Theme.of(context).colorScheme;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SegmentedButton<AudioSourceKind>(
            key: const Key('audio-source'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              minimumSize: const Size(0, 56),
              visualDensity: VisualDensity.compact,
            ),
            segments: [
              const ButtonSegment(
                value: AudioSourceKind.off,
                icon: Icon(Icons.mic_off),
                tooltip: 'Beat input off',
              ),
              const ButtonSegment(
                value: AudioSourceKind.input,
                label: Text('Mic'),
                icon: Icon(Icons.mic),
                tooltip: 'Mic or line-in',
              ),
              if (Platform.isWindows)
                const ButtonSegment(
                  value: AudioSourceKind.loopback,
                  label: Text('PC'),
                  icon: Icon(Icons.speaker),
                  tooltip: 'PC audio',
                ),
            ],
            selected: {m.source},
            onSelectionChanged: (v) => m.listen(v.first),
          ),
          const SizedBox(width: 6),
          _LockChip(music: m),
          if (m.audioError != null)
            Tooltip(
              message: m.audioError!,
              child: Icon(
                Icons.error_outline,
                key: const Key('audio-error'),
                color: scheme.error,
              ),
            ),
        ],
      );
    },
  );
}

/// Beat input setup for the Settings page: the input device, meters to
/// check the signal, half/double feel and the latency trim.
class BeatSettingsCard extends StatefulWidget {
  const BeatSettingsCard({super.key, required this.music});
  final MusicController music;

  @override
  State<BeatSettingsCard> createState() => _BeatSettingsCardState();
}

class _BeatSettingsCardState extends State<BeatSettingsCard> {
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.music,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final m = widget.music;
    final s = m.state;
    final scheme = Theme.of(context).colorScheme;
    final kind = m.source;
    final devicesForKind = [
      for (final d in _devices)
        if (d.loopback == (kind == AudioSourceKind.loopback)) d,
    ];
    return _Section(
      title: 'Beat input',
      trailing: _LockChip(music: m),
      children: [
        Text(
          'Turn the input on and off from the busk screen\'s top bar. '
          '${Platform.isWindows ? 'PC audio listens to whatever this PC plays (Spotify, DJ software). ' : ''}'
          'Mic / line-in hears the room or a feed from the mixer, the '
          'cleanest beat.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (kind == AudioSourceKind.off)
          const Text('Beat input is off.')
        else if (devicesForKind.length > 1)
          DropdownButton<String>(
            key: const Key('audio-device'),
            isExpanded: true,
            value: devicesForKind.any((d) => d.id == m.settings.audioDeviceId)
                ? m.settings.audioDeviceId
                : '',
            items: [
              const DropdownMenuItem(value: '', child: Text('Default device')),
              for (final d in devicesForKind)
                DropdownMenuItem(value: d.id, child: Text(d.name)),
            ],
            onChanged: (id) => m.listen(kind, deviceId: id ?? ''),
          ),
        if (m.audioError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(m.audioError!, style: TextStyle(color: scheme.error)),
          ),
        if (m.listening && s.bpm > 0)
          Text(
            '${m.bpm.toStringAsFixed(1)} BPM · confidence '
            '${(s.confidence * 100).round()}%',
            key: const Key('beat-confidence'),
          ),
        _Meter(label: 'Energy', value: s.energy, color: scheme.tertiary),
        _Meter(label: 'Bass', value: s.low, color: Colors.redAccent),
        _Meter(label: 'Mids', value: s.mid, color: Colors.amber),
        _Meter(label: 'Highs', value: s.high, color: Colors.lightBlueAccent),
        const SizedBox(height: 8),
        Row(
          children: [
            const Text('Feel'),
            const SizedBox(width: 12),
            SegmentedButton<double>(
              key: const Key('beat-feel'),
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
                key: const Key('latency'),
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

class _SongCard extends StatelessWidget {
  const _SongCard({required this.music, required this.settings});
  final MusicController music;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final m = music;
    final np = m.nowPlaying;
    final theme = Theme.of(context);
    final signedIn = settings.spotifyRefreshToken.isNotEmpty;
    return _Section(
      title: 'Now playing',
      compact: true,
      children: [
        if (np == null)
          Text(
            Platform.isWindows || signedIn
                ? 'Nothing playing yet.'
                : 'Connect Spotify in Settings to see the song on iPad.',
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
      ],
    );
  }
}

/// Spotify sign-in, for the Settings page.
class SpotifySettingsCard extends StatefulWidget {
  const SpotifySettingsCard({
    super.key,
    required this.music,
    required this.settings,
  });
  final MusicController music;
  final AppSettings settings;

  @override
  State<SpotifySettingsCard> createState() => _SpotifySettingsCardState();
}

class _SpotifySettingsCardState extends State<SpotifySettingsCard> {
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.music.status, widget.settings]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final m = widget.music;
    final theme = Theme.of(context);
    final signedIn = widget.settings.spotifyRefreshToken.isNotEmpty;
    return _Section(
      title: signedIn ? 'Spotify: connected' : 'Spotify (optional)',
      children: [
        Text(
          'Adds the playlist name and the next songs in the queue, so AI '
          'Busk can design ahead, and lists playlists for Song prep. '
          'Windows already shows the song without this.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (!signedIn) ...[
          TextField(
            key: const Key('spotify-client-id'),
            controller: _clientId,
            decoration: const InputDecoration(
              labelText: 'Spotify app Client ID',
              helperText: 'From developer.spotify.com. Redirect URI: http://127.0.0.1/callback',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('spotify-connect'),
            onPressed: _connecting ? null : _connect,
            icon: const Icon(Icons.link),
            label: Text(
              _connecting ? 'Waiting for the browser…' : 'Connect Spotify',
            ),
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // Signs in again with the saved Client ID, for when Spotify
              // stops accepting the saved sign-in.
              FilledButton.tonalIcon(
                key: const Key('spotify-reconnect'),
                onPressed: _connecting ? null : _connect,
                icon: const Icon(Icons.refresh),
                label: Text(
                  _connecting ? 'Waiting for the browser…' : 'Reconnect',
                ),
              ),
              OutlinedButton.icon(
                key: const Key('spotify-disconnect'),
                onPressed: m.disconnectSpotify,
                icon: const Icon(Icons.link_off),
                label: const Text('Disconnect Spotify'),
              ),
            ],
          ),
        if (m.songError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              m.songError!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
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
        if (busk.excluded.isNotEmpty)
          Text(
            'By hand: ${busk.excluded.length} '
            'group${busk.excluded.length == 1 ? '' : 's'} (AI DRIVES, in '
            'the groups column).',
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
          music.isLocked ? 'Following the live beat.' : 'No live beat: running at the song\'s tempo. Turn on the beat input in the top bar to lock to the music.',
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

/// Which groups AI Busk drives, for the busk screen's groups column: one
/// small toggle per group. Off hands the group back to the operator live.
class AiDrivesList extends StatelessWidget {
  const AiDrivesList({super.key, required this.busk});
  final AiBuskController busk;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: busk,
    builder: (context, _) {
      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final g in busk.designRig.groups)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: FilterChip(
                key: Key('ai-group:${g.id}'),
                visualDensity: VisualDensity.compact,
                label: SizedBox(
                  width: double.infinity,
                  child: Text(
                    g.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                tooltip: busk.excluded.contains(g.id)
                    ? 'By hand: tap to give it back to AI Busk'
                    : 'AI driven: tap to run it by hand',
                selected: !busk.excluded.contains(g.id),
                onSelected: (on) => busk.setExcluded(g.id, !on),
              ),
            ),
        ],
      );
    },
  );
}

/// AI Busk's biases, compact, for the busk screen's centre zone: six
/// sliders in a grid, then palette, style, event and the note on one row.
class BiasStrip extends StatefulWidget {
  const BiasStrip({super.key, required this.busk});
  final AiBuskController busk;

  @override
  State<BiasStrip> createState() => _BiasStripState();
}

class _BiasStripState extends State<BiasStrip> {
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
    final small = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: Colors.white54);
    return SizedBox(
      key: Key('bias:$label'),
      height: 36,
      child: Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
          SizedBox(width: 44, child: Text(lo, style: small)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: v,
                divisions: 10,
                onChanged: (x) => widget.busk.setBiases(set(x)),
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(hi, style: small, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.busk,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final b = widget.busk.biases;
    final sliders = [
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
      _slider('Strobe', 'None', 'Lots', b.strobe, (v) => b.copyWith(strobe: v)),
      _slider(
        'Change',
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
    ];
    return Column(
      key: const Key('bias-strip'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            // Three columns of two on a wide centre zone, two of three
            // otherwise.
            final cols = box.maxWidth >= 900 ? 3 : 2;
            final rows = (sliders.length / cols).ceil();
            return Row(
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      children: [
                        for (var r = 0; r < rows; r++)
                          if (c * rows + r < sliders.length)
                            sliders[c * rows + r],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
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
            if (b.palette == PaletteLean.brand)
              SizedBox(
                width: 170,
                child: TextField(
                  controller: _brand,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Brand #ffd700 #f4c2c2',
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
              ),
            SizedBox(
              width: 360,
              child: TextField(
                key: const Key('bias-note'),
                controller: _note,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Note for Claude, e.g. "first dance: soft pinks"',
                ),
                onSubmitted: (text) =>
                    widget.busk.setBiases(b.copyWith(note: text.trim())),
              ),
            ),
          ],
        ),
      ],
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

/// The Claude API key and design settings (on the Settings page).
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final s = widget.settings;
    return _Section(
      key: const Key('claude-settings'),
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
