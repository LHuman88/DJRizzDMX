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

  final Map<String, String> _contextNames = {};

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

  /// Signs in from a stored refresh token.
  Future<SpotifyTokens> refresh([String? refreshToken]) => _token({
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken ?? tokens!.refreshToken,
        'client_id': clientId,
      });

  Future<SpotifyTokens> _token(Map<String, String> form) async {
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
    return res;
  }

  /// What is playing on the user's account (any device), with the playlist
  /// name and the next tracks in the queue. Null when nothing is playing.
  Future<NowPlaying?> nowPlaying({int upNext = 3}) async {
    final res = await _get('/me/player/currently-playing');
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
    if (upNext > 0) {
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
        if (sameSong) {
          next = [
            for (final i in (qj['queue'] as List? ?? const []))
              if (i is Map && i['type'] != 'episode') _ref(i),
          ].take(upNext).toList();
        }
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
    );
  }

  TrackRef _ref(Map item) => _track(item);

  TrackRef _track(Map item) => TrackRef(
        (item['name'] as String?) ?? '',
        [
          for (final a in (item['artists'] as List? ?? const []))
            if (a is Map) a['name'] as String? ?? '',
        ].where((s) => s.isNotEmpty).join(', '),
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
    if (name != null) _contextNames[uri] = name;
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
