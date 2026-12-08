import '../net/http_transport.dart';
import 'song_map.dart';

/// What a lyrics lookup found.
class LyricsResult {
  const LyricsResult(this.status, {this.lines = const [], this.duration});
  final LyricsStatus status;
  final List<LyricLine> lines;

  /// The length of the recording the lyrics were timed to, when given.
  final double? duration;
}

/// Looks up synced (timed) lyrics on LRCLIB (lrclib.net), a free, open
/// lyrics database that needs no key. Only the timing is used: the app
/// turns it into the song's sung form ([lyricSections]) and keeps no
/// lyric text.
class LyricsClient {
  LyricsClient({HttpTransport? transport}) : _http = transport ?? ioTransport;

  final HttpTransport _http;

  static const _host = 'lrclib.net';

  /// LRCLIB asks clients to name themselves.
  static const userAgent = 'DJRizzDMX (DMX lighting controller)';

  /// Timed lyrics for a track. [duration] picks the right recording when
  /// there are several. Throws [LyricsException] when LRCLIB can't be
  /// reached, so the caller can try again later rather than record "none".
  Future<LyricsResult> find({
    required String title,
    required String artist,
    String album = '',
    Duration? duration,
  }) async {
    final t = cleanTitle(title);
    final a = artist.split(RegExp(r',|&| feat\.? | x ')).first.trim();
    final secs = duration?.inSeconds;
    final got = await _get('/api/get', {
      'track_name': t,
      'artist_name': a,
      if (album.isNotEmpty) 'album_name': album,
      if (secs != null && secs > 0) 'duration': '$secs',
    });
    if (got.ok && got.json is Map) {
      final r = _result(got.json as Map);
      if (r.status != LyricsStatus.notFound) return r;
    } else if (got.status != 404 && got.status != 400) {
      throw LyricsException('Lyrics lookup failed (${got.status})');
    }
    // No exact match (album or length differ): search, and take the
    // closest-length result with timed lyrics.
    final res = await _get('/api/search', {'track_name': t, 'artist_name': a});
    if (!res.ok) {
      if (res.status == 404) return const LyricsResult(LyricsStatus.notFound);
      throw LyricsException('Lyrics search failed (${res.status})');
    }
    final list = res.json is List ? res.json as List : const [];
    Map? best;
    double bestDiff = double.infinity;
    for (final e in list) {
      if (e is! Map) continue;
      final d = (e['duration'] as num?)?.toDouble();
      final diff = secs == null || d == null ? 0.0 : (d - secs).abs();
      if (diff > 4) continue;
      final usable = e['instrumental'] == true ||
          ((e['syncedLyrics'] as String?)?.isNotEmpty ?? false);
      if (usable && diff < bestDiff) {
        best = e;
        bestDiff = diff;
      }
    }
    return best == null
        ? const LyricsResult(LyricsStatus.notFound)
        : _result(best);
  }

  LyricsResult _result(Map j) {
    final d = (j['duration'] as num?)?.toDouble();
    if (j['instrumental'] == true) {
      return LyricsResult(LyricsStatus.instrumental, duration: d);
    }
    final synced = j['syncedLyrics'] as String?;
    if (synced == null || synced.trim().isEmpty) {
      return LyricsResult(LyricsStatus.notFound, duration: d);
    }
    final lines = parseLrc(synced);
    return lines.isEmpty
        ? LyricsResult(LyricsStatus.notFound, duration: d)
        : LyricsResult(LyricsStatus.found, lines: lines, duration: d);
  }

  Future<HttpResult> _get(String path, Map<String, String> q) async {
    try {
      return await _http(
        'GET',
        Uri.https(_host, path, q),
        headers: {'user-agent': userAgent},
        timeout: const Duration(seconds: 10),
      );
    } catch (e) {
      throw LyricsException('Could not reach the lyrics database: $e');
    }
  }

  /// The title without "- Remastered 2011", "(feat. X)", "(Radio Edit)".
  static String cleanTitle(String title) => title
      .replaceAll(
          RegExp(
              r'\s*[\(\[][^\)\]]*(feat|remaster|version|edit|live|mono|stereo)[^\)\]]*[\)\]]',
              caseSensitive: false),
          '')
      .replaceAll(
          RegExp(r'\s+-\s+.*(remaster|version|edit|live|mono|stereo).*$',
              caseSensitive: false),
          '')
      .trim();
}

class LyricsException implements Exception {
  const LyricsException(this.message);
  final String message;

  @override
  String toString() => message;
}
