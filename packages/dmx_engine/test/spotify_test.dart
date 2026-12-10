import 'dart:convert';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

void main() {
  test('PKCE challenge matches the RFC 7636 example', () {
    expect(
        SpotifyPkce.challengeFor('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
    final p = SpotifyPkce.generate();
    expect(p.verifier.length, inInclusiveRange(43, 128));
  });

  test('authorize URL has the PKCE fields and scopes', () {
    final c = SpotifyClient(clientId: 'abc');
    final u = c.authorizeUrl(
        redirectUri: Uri.parse('http://127.0.0.1:43821/callback'),
        pkce: SpotifyPkce.generate());
    expect(u.host, 'accounts.spotify.com');
    expect(u.queryParameters['code_challenge_method'], 'S256');
    expect(
        u.queryParameters['redirect_uri'], 'http://127.0.0.1:43821/callback');
    expect(u.queryParameters['scope'], contains('user-read-currently-playing'));
  });

  test('reads now playing, playlist name and queue; refreshes on 401',
      () async {
    final calls = <String>[];
    var first = true;
    Future<HttpResult> fake(String method, Uri url,
        {Map<String, String> headers = const {},
        String? body,
        Duration timeout = const Duration(seconds: 30)}) async {
      calls.add('$method ${url.path}');
      if (url.path == '/api/token') {
        expect(body, contains('grant_type=refresh_token'));
        return HttpResult(
            200, jsonEncode({'access_token': 'new', 'expires_in': 3600}));
      }
      if (first) {
        first = false;
        return const HttpResult(401, '');
      }
      expect(headers['authorization'], 'Bearer new');
      switch (url.path) {
        case '/v1/me/player/currently-playing':
          return HttpResult(
              200,
              jsonEncode({
                'is_playing': true,
                'progress_ms': 61000,
                'context': {'type': 'playlist', 'uri': 'spotify:playlist:pl1'},
                'item': {
                  'name': 'Levels',
                  'uri': 'spotify:track:1',
                  'duration_ms': 200000,
                  'artists': [
                    {'name': 'Avicii'},
                  ],
                  'album': {'name': 'Levels'},
                },
              }));
        case '/v1/playlists/pl1':
          return HttpResult(200, jsonEncode({'name': 'Wedding bangers'}));
        case '/v1/me/player/queue':
          return HttpResult(
              200,
              jsonEncode({
                'queue': [
                  {
                    'type': 'track',
                    'name': 'Titanium',
                    'artists': [
                      {'name': 'David Guetta'},
                      {'name': 'Sia'},
                    ],
                  },
                ],
              }));
      }
      return const HttpResult(404, '');
    }

    String? saved;
    final c = SpotifyClient(
      clientId: 'abc',
      transport: fake,
      tokens: SpotifyTokens(
          accessToken: 'old',
          refreshToken: 'r1',
          expiresAt: DateTime.now().add(const Duration(hours: 1))),
      onTokens: (t) => saved = t.refreshToken,
    );
    final np = (await c.nowPlaying())!;
    expect(np.title, 'Levels');
    expect(np.artist, 'Avicii');
    expect(np.playlist, 'Wedding bangers');
    expect(np.position, const Duration(seconds: 61));
    expect(np.upNext.single.artist, 'David Guetta, Sia');
    expect(saved, 'r1'); // Spotify didn't send a new refresh token.
    expect(calls, contains('POST /api/token'));
  });

  test(
      'up next skips episodes, and is dropped if the song changed between '
      'the two calls', () async {
    var queueNow = 'spotify:track:1';
    Future<HttpResult> fake(String method, Uri url,
        {Map<String, String> headers = const {},
        String? body,
        Duration timeout = const Duration(seconds: 30)}) async {
      Map t(String name, String uri, [String type = 'track']) => {
            'type': type,
            'name': name,
            'uri': uri,
            'artists': [
              {'name': 'A'},
            ],
          };
      switch (url.path) {
        case '/v1/me/player/currently-playing':
          return HttpResult(
              200, jsonEncode({'item': t('One', 'spotify:track:1')}));
        case '/v1/me/player/queue':
          return HttpResult(
              200,
              jsonEncode({
                'currently_playing': t('Now', queueNow),
                'queue': [
                  t('Pod', 'spotify:episode:9', 'episode'),
                  t('Two', 'spotify:track:2'),
                  t('Three', 'spotify:track:3'),
                ],
              }));
      }
      return const HttpResult(404, '');
    }

    final c = SpotifyClient(
      clientId: 'abc',
      transport: fake,
      queueEvery: Duration.zero,
      tokens: SpotifyTokens(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAt: DateTime.now().add(const Duration(hours: 1))),
    );
    var np = (await c.nowPlaying(upNext: 1))!;
    expect(np.upNext.single.title, 'Two');

    queueNow = 'spotify:track:2'; // Spotify moved on between the calls.
    np = (await c.nowPlaying())!;
    expect(np.title, 'One');
    expect(np.upNext, isEmpty);
  });

  group('up next when the queue is no help', () {
    Map t(String name, String uri) => {
          'type': 'track',
          'name': name,
          'uri': uri,
          'artists': [
            {'name': 'A'},
          ],
        };
    SpotifyClient client(Map<String, Object> routes, List<String> calls) =>
        SpotifyClient(
          clientId: 'abc',
          queueEvery: Duration.zero,
          tokens: SpotifyTokens(
              accessToken: 'a',
              refreshToken: 'r',
              expiresAt: DateTime.now().add(const Duration(hours: 1))),
          transport: (method, url,
              {headers = const {},
              body,
              timeout = const Duration(seconds: 30)}) async {
            calls.add(url.path);
            final r = routes[url.path];
            return r == null
                ? const HttpResult(404, '')
                : HttpResult(200, jsonEncode(r));
          },
        );

    test('skips the playing song listed at the front of the queue', () async {
      final calls = <String>[];
      final c = client({
        '/v1/me/player/currently-playing': {'item': t('One', 'u:1')},
        '/v1/me/player/queue': {
          'currently_playing': t('One', 'u:1'),
          'queue': [t('One', 'u:1'), t('One', 'u:1'), t('Two', 'u:2')],
        },
      }, calls);
      final np = (await c.nowPlaying())!;
      expect(np.upNext.map((r) => r.title), ['Two']);
    });

    test('an empty queue falls back to the album or own playlist order',
        () async {
      final calls = <String>[];
      final routes = <String, Object>{
        '/v1/me/player/currently-playing': {
          'item': t('Two', 'u:2'),
          'context': {'type': 'playlist', 'uri': 'spotify:playlist:pl'},
        },
        '/v1/me/player/queue': {
          'currently_playing': t('Two', 'u:2'),
          'queue': <Object>[],
        },
        '/v1/playlists/pl': {'name': 'Mine'},
        '/v1/playlists/pl/items': {
          'items': [
            {'item': t('One', 'u:1')},
            {'item': t('Two', 'u:2')},
            {'item': t('Three', 'u:3')},
            {'item': t('Four', 'u:4')},
          ],
        },
        '/v1/me/player': {'shuffle_state': false},
      };
      final c = client(routes, calls);
      var np = (await c.nowPlaying(upNext: 2))!;
      expect(np.playlist, 'Mine');
      expect(np.upNext.map((r) => r.title), ['Three', 'Four']);

      // The playlist is read once, not on every poll.
      calls.clear();
      await c.nowPlaying();
      expect(calls.where((p) => p.endsWith('/items')), isEmpty);

      // With shuffle on, the playlist order isn't what's next.
      routes['/v1/me/player'] = {'shuffle_state': true};
      np = (await c.nowPlaying())!;
      expect(np.upNext, isEmpty);
    });
  });

  test('track keys ignore remaster and version tags', () {
    expect(NowPlaying.trackKey('Queen', "Don't Stop Me Now - Remastered 2011"),
        NowPlaying.trackKey('queen', "Don't Stop Me Now"));
    expect(NowPlaying.trackKey('Avicii', 'Levels (Radio Edit)'),
        NowPlaying.trackKey('Avicii', 'Levels'));
  });

  test('Windows media session data becomes NowPlaying', () {
    final np = NowPlaying.fromPlatform({
      'title': 'Levels',
      'artist': 'Avicii',
      'app': 'Spotify.exe',
      'playing': true,
      'positionMs': 1000,
      'durationMs': 0,
    })!;
    expect(np.source, 'Spotify');
    expect(np.duration, isNull);
    expect(NowPlaying.fromPlatform({'title': ''}), isNull);
  });

  test('overlapping refreshes share one token request', () async {
    var tokenCalls = 0;
    final c = SpotifyClient(
      clientId: 'id',
      tokens: SpotifyTokens(
        accessToken: '',
        refreshToken: 'old',
        expiresAt: DateTime(2000),
      ),
      transport: (method, url,
          {headers = const {}, body, timeout = Duration.zero}) async {
        if (url.host == 'accounts.spotify.com') {
          tokenCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return HttpResult(
              200,
              jsonEncode({
                'access_token': 'a$tokenCalls',
                'refresh_token': 'new$tokenCalls',
                'expires_in': 3600,
              }));
        }
        return const HttpResult(204, '');
      },
    );
    final both = await Future.wait([c.refresh(), c.refresh()]);
    expect(tokenCalls, 1);
    expect(both[0].refreshToken, 'new1');
    expect(identical(both[0], both[1]), isTrue);
    // Done: the next one asks again.
    await c.refresh();
    expect(tokenCalls, 2);
  });

  group('Spotify rate limit', () {
    Map t(String name, String uri) => {
          'type': 'track',
          'name': name,
          'uri': uri,
          'artists': [
            {'name': 'A'},
          ],
        };
    SpotifyTokens tokens() => SpotifyTokens(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1)));

    test('the queue and a refused playlist name are read once per song',
        () async {
      final calls = <String>[];
      var playing = 'u:1';
      final c = SpotifyClient(
        clientId: 'abc',
        tokens: tokens(),
        transport: (method, url,
            {headers = const {},
            body,
            timeout = const Duration(seconds: 30)}) async {
          calls.add(url.path);
          switch (url.path) {
            case '/v1/me/player/currently-playing':
              return HttpResult(
                  200,
                  jsonEncode({
                    'item': t('Song $playing', playing),
                    'context': {
                      'type': 'playlist',
                      'uri': 'spotify:playlist:theirs',
                    },
                  }));
            case '/v1/me/player/queue':
              return HttpResult(
                  200,
                  jsonEncode({
                    'currently_playing': t('Song $playing', playing),
                    'queue': [t('Next', 'u:9')],
                  }));
          }
          return const HttpResult(403, ''); // not the user's playlist
        },
      );
      for (var i = 0; i < 5; i++) {
        final np = (await c.nowPlaying())!;
        expect(np.upNext.single.title, 'Next');
      }
      expect(calls.where((p) => p.endsWith('/queue')).length, 1);
      expect(calls.where((p) => p == '/v1/playlists/theirs').length, 1);

      // A new song reads the queue at once.
      playing = 'u:2';
      await c.nowPlaying();
      expect(calls.where((p) => p.endsWith('/queue')).length, 2);
    });

    test('429 waits for Retry-After and sends nothing until then', () async {
      final calls = <String>[];
      var limit = true;
      final c = SpotifyClient(
        clientId: 'abc',
        tokens: tokens(),
        transport: (method, url,
            {headers = const {},
            body,
            timeout = const Duration(seconds: 30)}) async {
          calls.add(url.path);
          if (limit) {
            return const HttpResult(429, '', {'retry-after': '120'});
          }
          return HttpResult(200, jsonEncode({'item': t('One', 'u:1')}));
        },
      );
      await expectLater(c.nowPlaying(), throwsA(isA<SpotifyRateLimited>()));
      expect(c.limited, isTrue);
      final wait = c.limitedUntil!.difference(DateTime.now()).inSeconds;
      expect(wait, inInclusiveRange(115, 121));

      limit = false;
      calls.clear();
      await expectLater(c.nowPlaying(), throwsA(isA<SpotifyRateLimited>()));
      await expectLater(
          c.playlistTracks('pl'), throwsA(isA<SpotifyRateLimited>()));
      expect(calls, isEmpty);
      expect('${SpotifyRateLimited(c.limitedUntil!)}', contains('limiting'));

      // Once the time has passed, calls go through again.
      c.limitedUntil = DateTime.now().subtract(const Duration(seconds: 1));
      expect((await c.nowPlaying(upNext: 0))!.title, 'One');
    });

    test('429 with no Retry-After backs off longer each time', () async {
      final c = SpotifyClient(
        clientId: 'abc',
        tokens: tokens(),
        transport: (method, url,
                {headers = const {},
                body,
                timeout = const Duration(seconds: 30)}) async =>
            const HttpResult(429, ''),
      );
      final waits = <int>[];
      for (var i = 0; i < 3; i++) {
        c.limitedUntil = null;
        await expectLater(c.nowPlaying(), throwsA(isA<SpotifyRateLimited>()));
        waits.add(c.limitedUntil!.difference(DateTime.now()).inSeconds);
      }
      expect(waits[0], inInclusiveRange(28, 30));
      expect(waits[1], inInclusiveRange(58, 60));
      expect(waits[2], inInclusiveRange(118, 120));
    });
  });
}
