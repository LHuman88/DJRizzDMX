/// The song that is playing, from whichever source knows: the Windows
/// media session (any player, Spotify included), or the Spotify Web API.
class NowPlaying {
  const NowPlaying({
    required this.title,
    required this.artist,
    this.album = '',
    this.source = '',
    this.playlist,
    this.playing = true,
    this.position,
    this.duration,
    this.upNext = const [],
    this.spotifyUri,
    this.positionAt,
  });

  final String title;
  final String artist;
  final String album;

  /// Where this came from, e.g. `Spotify` or the Windows app id.
  final String source;

  /// The playlist (or album/artist context) name, when known.
  final String? playlist;
  final bool playing;
  final Duration? position;

  /// When [position] was true (the player's own time stamp, or the middle
  /// of the request that read it). Null means "when it was read".
  final DateTime? positionAt;
  final Duration? duration;

  /// The next few tracks in the queue, when known (Spotify Web API).
  final List<TrackRef> upNext;
  final String? spotifyUri;

  /// Identifies the song across sources, for caching designs.
  String get key => trackKey(artist, title);

  static String trackKey(String artist, String title) =>
      '${_norm(artist)}|${_norm(title)}';

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(
          RegExp(r'\s*[\(\[].*?(remaster|version|edit|mix|live).*?[\)\]]'), '')
      .replaceAll(RegExp(r'\s+-\s+.*(remaster|version|edit).*$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  bool sameTrack(NowPlaying? other) => other != null && other.key == key;

  /// This, with [position] read at [at].
  NowPlaying withPositionAt(DateTime at) => NowPlaying(
        title: title,
        artist: artist,
        album: album,
        source: source,
        playlist: playlist,
        playing: playing,
        position: position,
        duration: duration,
        upNext: upNext,
        spotifyUri: spotifyUri,
        positionAt: at,
      );

  /// This, with [other]'s position (the same song from a better clock).
  NowPlaying withPositionOf(NowPlaying other) => NowPlaying(
        title: title,
        artist: artist,
        album: album,
        source: source,
        playlist: playlist,
        playing: playing,
        position: other.position,
        duration: duration,
        upNext: upNext,
        spotifyUri: spotifyUri,
        positionAt: other.positionAt,
      );

  /// Seconds into the song at [now], from [position] carried forward
  /// while playing; null without a position.
  double? secondsAt(DateTime now, {DateTime? readAt}) {
    final p = position;
    if (p == null) return null;
    final at = positionAt ?? readAt;
    final s = p.inMicroseconds / 1e6;
    if (at == null || !playing) return s;
    return s + now.difference(at).inMicroseconds / 1e6;
  }

  /// Merges extra details from [other] (same track) into this one.
  NowPlaying mergedWith(NowPlaying other) => NowPlaying(
        title: title,
        artist: artist,
        album: album.isNotEmpty ? album : other.album,
        source: source,
        playlist: playlist ?? other.playlist,
        playing: playing,
        position: position ?? other.position,
        positionAt: position != null ? positionAt : other.positionAt,
        duration: duration ?? other.duration,
        upNext: upNext.isNotEmpty ? upNext : other.upNext,
        spotifyUri: spotifyUri ?? other.spotifyUri,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        if (album.isNotEmpty) 'album': album,
        if (source.isNotEmpty) 'source': source,
        if (playlist != null) 'playlist': playlist,
        'playing': playing,
        if (position != null) 'positionMs': position!.inMilliseconds,
        if (duration != null) 'durationMs': duration!.inMilliseconds,
        if (upNext.isNotEmpty) 'upNext': [for (final t in upNext) t.toJson()],
      };

  /// From the platform channel map sent by the Windows runner.
  static NowPlaying? fromPlatform(Map? m) {
    if (m == null) return null;
    final title = (m['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) return null;
    int? ms(String k) => (m[k] as num?)?.toInt();
    return NowPlaying(
      title: title,
      artist: (m['artist'] as String?)?.trim() ?? '',
      album: (m['album'] as String?)?.trim() ?? '',
      source: _sourceName((m['app'] as String?) ?? ''),
      playing: (m['playing'] as bool?) ?? true,
      position: ms('positionMs') == null
          ? null
          : Duration(milliseconds: ms('positionMs')!),
      duration: ms('durationMs') == null || ms('durationMs') == 0
          ? null
          : Duration(milliseconds: ms('durationMs')!),
    );
  }

  static String _sourceName(String appId) {
    final a = appId.toLowerCase();
    if (a.contains('spotify')) return 'Spotify';
    if (a.contains('chrome')) return 'Chrome';
    if (a.contains('msedge')) return 'Edge';
    if (a.contains('firefox')) return 'Firefox';
    if (a.contains('zune') || a.contains('media')) return 'Media Player';
    return appId;
  }

  @override
  String toString() => '$artist – $title';
}

class TrackRef {
  const TrackRef(this.title, this.artist, {this.duration, this.uri});
  final String title;
  final String artist;

  /// Song length, when the source gives it (Spotify does).
  final Duration? duration;

  /// The Spotify URI, when known.
  final String? uri;

  String get key => NowPlaying.trackKey(artist, title);

  Map<String, dynamic> toJson() => {'title': title, 'artist': artist};

  @override
  String toString() => '$artist – $title';
}
