import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../net/http_transport.dart';
import 'now_playing.dart';

/// Spotify login tokens. The refresh token is long-lived and is what the
/// app stores; access tokens last an hour.
class SpotifyTokens {
  const SpotifyTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  bool get expired =>
      DateTime.now().isAfter(expiresAt.subtract(const Duration(minutes: 1)));
}

/// PKCE helpers (RFC 7636) for Spotify's Authorization Code with PKCE flow,
/// the one Spotify recommends for apps that can't keep a client secret.
class SpotifyPkce {
  SpotifyPkce._(this.verifier, this.challenge, this.state);

  factory SpotifyPkce.generate([Random? random]) {
    final rnd = random ?? Random.secure();
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    String token(int n) =>
        List.generate(n, (_) => chars[rnd.nextInt(chars.length)]).join();
    final verifier = token(64);
    return SpotifyPkce._(verifier, challengeFor(verifier), token(16));
  }

  final String verifier;
  final String challenge;

  /// Anti-forgery value echoed back on the redirect.
  final String state;

  static String challengeFor(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');
}

/// Reads what is playing from the Spotify Web API.
///
/// Needs a Spotify app (client id) registered by the user at
/// developer.spotify.com with the redirect URI `http://127.0.0.1/callback`
/// (Spotify allows any port on a loopback IP literal; `localhost` is not
/// allowed). Since February 2026, development-mode apps need the owner to
/// have Spotify Premium and allow 5 users. Spotify's audio features and
/// audio analysis endpoints are not available to new apps, so tempo and
/// energy come from the local beat tracker instead.
class SpotifyClient {
  SpotifyClient({
    required this.clientId,
    this.tokens,
    HttpTransport? transport,
    this.onTokens,
    this.queueEvery = const Duration(seconds: 30),
  }) : _http = transport ?? ioTransport;

  static const scopes = [
    'user-read-currently-playing',
    'user-read-playback-state',
    'playlist-read-private',
    'playlist-read-collaborative',
  ];

  final String clientId;
  SpotifyTokens? tokens;
  final HttpTransport _http;

  /// Called whenever tokens change, so the app can save the refresh token.
  final void Function(SpotifyTokens tokens)? onTokens;

  final Map<String, String?> _contextNames = {};

  /// How long the up next list for one song is reused before the queue is
  /// read again. A new song always reads it at once. Spotify limits how
  /// many calls an app makes in a rolling 30 s window, so now playing
  /// reads only what it needs.
  final Duration queueEvery;

  ({String track, int n, DateTime at, List<TrackRef> next})? _upNext;

  /// Set when Spotify answers 429 (too many requests): no call is made
  /// before this time. Calling anyway only makes Spotify wait longer.
  DateTime? limitedUntil;
  int _strikes = 0;

  /// True while Spotify has asked the app to wait.
  bool get limited =>
      limitedUntil != null && DateTime.now().isBefore(limitedUntil!);

  void _checkLimit() {
    if (limited) throw SpotifyRateLimited(limitedUntil!);
  }

  /// Notes a 429: waits as long as Retry-After says, or 30 s, then twice as
  /// long each time after that (at most 10 minutes) when it doesn't say.
  SpotifyRateLimited _limitedBy(HttpResult res) {
    _strikes++;
    final secs = int.tryParse((res.headers['retry-after'] ?? '').trim());
    final wait = secs != null && secs >= 0
        ? Duration(seconds: secs + 1)
        : Duration(seconds: min(600, 30 << min(_strikes - 1, 5)));
    limitedUntil = DateTime.now().add(wait);
    return SpotifyRateLimited(limitedUntil!);
  }

  /// Track lists of albums and own playlists, by context URI, for when the
  /// queue comes back empty.
  final Map<String, List<({String uri, TrackRef ref})>> _contextTracks = {};

  bool get signedIn => tokens != null;

  /// The page to open in a browser to sign in.
  Uri authorizeUrl({required Uri redirectUri, required SpotifyPkce pkce}) =>
      Uri.https('accounts.spotify.com', '/authorize', {
        'client_id': clientId,
        'response_type': 'code',
        'redirect_uri': redirectUri.toString(),
        'code_challenge_method': 'S256',
        'code_challenge': pkce.challenge,
        'state': pkce.state,
        'scope': scopes.join(' '),
      });

  /// Swaps the code from the redirect for tokens.
  Future<SpotifyTokens> exchangeCode({
    required String code,
    required Uri redirectUri,
    required SpotifyPkce pkce,
  }) =>
      _token({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirectUri.toString(),
        'client_id': clientId,
        'code_verifier': pkce.verifier,
      });

  /// Signs in from a stored refresh token. Calls that overlap share one
  /// request: Spotify replaces the refresh token on use, so a second
  /// refresh with the same old token could be refused.
  Future<SpotifyTokens> refresh([String? refreshToken]) {
    if (refreshToken != null) return _refresh(refreshToken);
    return _refreshing ??=
        _refresh(tokens!.refreshToken).whenComplete(() => _refreshing = null);
  }

  Future<SpotifyTokens>? _refreshing;

  Future<SpotifyTokens> _refresh(String refreshToken) => _token({
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
        'client_id': clientId,
      });

  Future<SpotifyTokens> _token(Map<String, String> form) async {
    _checkLimit();
    final res = await _http(
      'POST',
      Uri.https('accounts.spotify.com', '/api/token'),
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: form.entries
          .map((e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&'),
      timeout: const Duration(seconds: 15),
    );
    if (res.status == 429) throw _limitedBy(res);
    if (!res.ok) {
      throw SpotifyException(
          'Spotify sign-in failed (${res.status})', res.body);
    }
    final j = res.json as Map;
    final t = SpotifyTokens(
      accessToken: j['access_token'] as String,
      // Spotify may not return a new refresh token on refresh; keep the old.
      refreshToken: (j['refresh_token'] as String?) ??
          form['refresh_token'] ??
          tokens?.refreshToken ??
          '',
      expiresAt: DateTime.now()
          .add(Duration(seconds: (j['expires_in'] as num? ?? 3600).toInt())),
    );
    tokens = t;
    onTokens?.call(t);
    return t;
  }

  Future<HttpResult> _get(String path, [Map<String, String>? query]) async {
    var t = tokens;
    if (t == null) throw const SpotifyException('Not signed in to Spotify');
    _checkLimit();
    if (t.expired) t = await refresh();
    var res = await _http(
      'GET',
      Uri.https('api.spotify.com', '/v1$path', query),
      headers: {'authorization': 'Bearer ${t.accessToken}'},
      timeout: const Duration(seconds: 10),
    );
    if (res.status == 401) {
      t = await refresh();
      res = await _http(
        'GET',
        Uri.https('api.spotify.com', '/v1$path', query),
        headers: {'authorization': 'Bearer ${t.accessToken}'},
        timeout: const Duration(seconds: 10),
      );
    }
    if (res.status == 429) throw _limitedBy(res);
    _strikes = 0;
    return res;
  }

  /// What is playing on the user's account (any device), with the playlist
  /// name and the next tracks in the queue. Null when nothing is playing.
  Future<NowPlaying?> nowPlaying({int upNext = 3}) async {
    // The position is the player's at about the middle of this request.
    final asked = DateTime.now();
    final res = await _get('/me/player/currently-playing');
    final positionAt = asked.add(DateTime.now().difference(asked) ~/ 2);
    if (res.status == 204 || res.body.isEmpty) return null;
    if (!res.ok) {
      throw SpotifyException(
          'Spotify now playing failed (${res.status})', res.body);
    }
    final j = res.json as Map;
    final item = j['item'] as Map?;
    if (item == null) return null; // e.g. an ad
    final track = _track(item);
    String? contextName;
    final context = j['context'] as Map?;
    if (context != null) contextName = await _contextName(context, item);

    var next = <TrackRef>[];
    final uri = item['uri'] as String?;
    final cached = _upNext;
    if (upNext > 0 &&
        cached != null &&
        uri != null &&
        cached.track == uri &&
        cached.n >= upNext &&
        DateTime.now().difference(cached.at) < queueEvery) {
      next = cached.next.take(upNext).toList();
    } else if (upNext > 0) {
      try {
        next = await _readUpNext(item, context, upNext);
      } on SpotifyRateLimited {
        // The song is known; up next waits for Spotify.
      }
    }
    return NowPlaying(
      title: track.title,
      artist: track.artist,
      album: ((item['album'] as Map?)?['name'] as String?) ?? '',
      source: 'Spotify',
      playlist: contextName,
      playing: (j['is_playing'] as bool?) ?? true,
      position: j['progress_ms'] == null
          ? null
          : Duration(milliseconds: (j['progress_ms'] as num).toInt()),
      duration: item['duration_ms'] == null
          ? null
          : Duration(milliseconds: (item['duration_ms'] as num).toInt()),
      upNext: next,
      spotifyUri: item['uri'] as String?,
      positionAt: positionAt,
    );
  }

  /// The next songs from the queue, or from the album or playlist when the
  /// queue is empty. Kept for [queueEvery] when Spotify gave a clean answer.
  Future<List<TrackRef>> _readUpNext(Map item, Map? context, int upNext) async {
    var next = <TrackRef>[];
    // A failed queue call is kept too (asking again each poll is what
    // runs into Spotify's limit); a queue for another song is not.
    var clean = true;
    final q = await _get('/me/player/queue');
    if (q.ok && q.body.isNotEmpty) {
      final qj = q.json as Map;
      // Two separate calls: if the song changed in between, this queue
      // starts after a different song. Skip it; the next poll is fresh.
      final qNow = qj['currently_playing'] as Map?;
      final sameSong = qNow == null ||
          qNow['uri'] == null ||
          item['uri'] == null ||
          qNow['uri'] == item['uri'];
      clean = sameSong;
      if (sameSong) {
        final items = [
          for (final i in (qj['queue'] as List? ?? const []))
            if (i is Map && i['type'] != 'episode') i,
        ];
        // Spotify sometimes lists the playing song at the front of its
        // own queue (often several times); that is not what's next.
        while (items.isNotEmpty &&
            items.first['uri'] != null &&
            items.first['uri'] == item['uri']) {
          items.removeAt(0);
        }
        next = [for (final i in items.take(upNext)) _ref(i)];
      }
    }
    // Spotify can report an empty queue for playback that was already
    // running (for example resumed from the last session) until the
    // next song starts. Fall back to the album or playlist order.
    if (next.isEmpty && context != null) {
      next = await _nextInContext(context, item, upNext);
    }
    final uri = item['uri'] as String?;
    if (clean && uri != null) {
      _upNext = (track: uri, n: upNext, at: DateTime.now(), next: next);
    }
    return next;
  }

  TrackRef _ref(Map item) => _track(item);

  /// The songs after [item] in its album or playlist, when shuffle is off.
  /// Playlists only list their songs for the playlist's owner (Spotify
  /// rules since February 2026); others give nothing.
  Future<List<TrackRef>> _nextInContext(Map context, Map item, int n) async {
    final uri = context['uri'] as String?;
    final type = context['type'] as String?;
    final current = item['uri'] as String?;
    if (uri == null || current == null) return const [];
    if (type != 'album' && type != 'playlist') return const [];
    var tracks = _contextTracks[uri];
    if (tracks == null) {
      tracks = await _loadContext(type!, uri.split(':').last);
      _contextTracks[uri] = tracks;
    }
    final at = tracks.indexWhere((t) => t.uri == current);
    if (at < 0) return const [];
    // With shuffle on, the album or playlist order isn't what plays next.
    final player = await _get('/me/player');
    if (!player.ok || player.body.isEmpty) return const [];
    if ((player.json as Map)['shuffle_state'] != false) return const [];
    return [for (final t in tracks.skip(at + 1).take(n)) t.ref];
  }

  Future<List<({String uri, TrackRef ref})>> _loadContext(
      String type, String id) async {
    final out = <({String uri, TrackRef ref})>[];
    const page = 50;
    for (var offset = 0; offset < 500; offset += page) {
      final res = await _get(
        type == 'album' ? '/albums/$id/tracks' : '/playlists/$id/items',
        {'limit': '$page', 'offset': '$offset'},
      );
      if (!res.ok || res.body.isEmpty) break;
      final items = (res.json as Map)['items'] as List? ?? const [];
      for (final e in items) {
        if (e is! Map) continue;
        // Playlist entries wrap the song in `item` (`track` before 2026).
        final t = type == 'album' ? e : (e['item'] ?? e['track']);
        if (t is! Map || t['type'] == 'episode' || t['uri'] == null) continue;
        out.add((uri: t['uri'] as String, ref: _track(t)));
      }
      if (items.length < page) break;
    }
    return out;
  }

  /// The user's playlists (own and followed), by name. Spotify only lists
  /// the songs of playlists the user owns or collaborates on (rules since
  /// February 2026).
  Future<List<({String id, String name, int tracks, bool own})>>
      myPlaylists() async {
    final out = <({String id, String name, int tracks, bool own})>[];
    String? me;
    final meRes = await _get('/me');
    if (meRes.ok && meRes.body.isNotEmpty) {
      me = (meRes.json as Map)['id'] as String?;
    }
    for (var offset = 0; offset < 500; offset += 50) {
      final res = await _get('/me/playlists', {
        'limit': '50',
        'offset': '$offset',
      });
      if (!res.ok) {
        throw SpotifyException(
            'Spotify playlists failed (${res.status})', res.body);
      }
      final items = (res.json as Map)['items'] as List? ?? const [];
      for (final p in items) {
        if (p is! Map || p['id'] == null) continue;
        final owner = (p['owner'] as Map?)?['id'];
        final count = ((p['items'] ?? p['tracks']) as Map?)?['total'];
        out.add((
          id: p['id'] as String,
          name: (p['name'] as String?) ?? 'Playlist',
          tracks: (count as num?)?.toInt() ?? 0,
          own: me != null && owner == me || p['collaborative'] == true,
        ));
      }
      if (items.length < 50) break;
    }
    return out;
  }

  /// The songs of a playlist, in order (up to 500).
  Future<List<TrackRef>> playlistTracks(String playlistId) async {
    final t = await _loadContext('playlist', playlistId);
    return [
      for (final e in t)
        TrackRef(e.ref.title, e.ref.artist,
            duration: e.ref.duration, uri: e.uri),
    ];
  }

  TrackRef _track(Map item) => TrackRef(
        (item['name'] as String?) ?? '',
        [
          for (final a in (item['artists'] as List? ?? const []))
            if (a is Map) a['name'] as String? ?? '',
        ].where((s) => s.isNotEmpty).join(', '),
        duration: item['duration_ms'] is num
            ? Duration(milliseconds: (item['duration_ms'] as num).toInt())
            : null,
      );

  Future<String?> _contextName(Map context, Map item) async {
    final type = context['type'] as String?;
    final uri = context['uri'] as String?;
    if (uri == null) return null;
    if (_contextNames.containsKey(uri)) return _contextNames[uri];
    String? name;
    switch (type) {
      case 'album':
        name = (item['album'] as Map?)?['name'] as String?;
      case 'artist':
        name = _track(item).artist;
      case 'playlist':
        final id = uri.split(':').last;
        final res = await _get('/playlists/$id', {'fields': 'name'});
        if (res.ok) name = (res.json as Map)['name'] as String?;
      default:
        name = null;
    }
    // Kept even when Spotify won't say (a playlist the user doesn't own
    // can answer 403), so it isn't asked again on every poll.
    _contextNames[uri] = name;
    return name;
  }
}

class SpotifyException implements Exception {
  const SpotifyException(this.message, [this.details]);
  final String message;
  final String? details;

  @override
  String toString() => message;
}

/// Spotify answered 429: the app made too many calls. Nothing is sent
/// before [until].
class SpotifyRateLimited extends SpotifyException {
  SpotifyRateLimited(this.until)
      : super('Spotify is limiting requests until ${clock(until)}');

  final DateTime until;

  /// A local time like 9:41 PM.
  static String clock(DateTime t) {
    final l = t.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final m = l.minute.toString().padLeft(2, '0');
    final s = l.second.toString().padLeft(2, '0');
    return '$h:$m:$s ${l.hour < 12 ? 'AM' : 'PM'}';
  }
}
