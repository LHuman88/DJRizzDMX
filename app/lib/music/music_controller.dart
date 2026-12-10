import 'dart:async';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/app_settings.dart';
import 'audio_input.dart';

enum AudioSourceKind { off, input, loopback }

/// Reads what is playing on this PC from the Windows media session
/// ("djrizz/now_playing"). Works with Spotify's desktop app and most other
/// players, with no sign-in. Not available on iPad or Mac.
abstract class SystemNowPlaying {
  Future<NowPlaying?> get();
}

class PlatformNowPlaying implements SystemNowPlaying {
  static const _channel = MethodChannel('djrizz/now_playing');

  @override
  Future<NowPlaying?> get() async {
    if (!Platform.isWindows) return null;
    try {
      final asked = DateTime.now();
      final np = NowPlaying.fromPlatform(
        await _channel.invokeMethod<Map>('get'),
      );
      // The runner carries the position forward to when it answered.
      return np?.withPositionAt(
        asked.add(DateTime.now().difference(asked) ~/ 2),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Live music for the lights: beat and energy from audio input, and the
/// current song from Windows or Spotify.
///
/// Other features hook in here: listen for [beats] (one [BeatEvent] per
/// detected beat, with downbeats marked), read [state] and [beatPosition]
/// for effects, and [onTrackChanged] for AI Busk.
class MusicController extends ChangeNotifier {
  MusicController({
    required this.settings,
    AudioInput? audio,
    SystemNowPlaying? system,
  }) : audio = audio ?? PlatformAudioInput(),
       system = system ?? PlatformNowPlaying();

  final AppSettings settings;
  final AudioInput audio;
  final SystemNowPlaying system;

  BeatTracker? _tracker;
  Timer? _audioTimer;
  Timer? _songTimer;
  bool _reading = false;
  DateTime _lastRead = DateTime.now();

  AudioSourceKind source = AudioSourceKind.off;
  String? audioError;
  MusicState state = const MusicState();

  /// 0.5 (half-time), 1 or 2 (double-time), applied to the beat grid.
  double tempoScale = 1;

  final _beats = StreamController<BeatEvent>.broadcast();
  Stream<BeatEvent> get beats => _beats.stream;

  NowPlaying? nowPlaying;

  /// When [nowPlaying] was read, to carry its position forward.
  DateTime? nowPlayingAt;
  String? songError;
  SpotifyClient? spotify;
  final _trackChanged = StreamController<NowPlaying>.broadcast();

  /// Fires when a different song starts.
  Stream<NowPlaying> get onTrackChanged => _trackChanged.stream;

  bool get listening => source != AudioSourceKind.off && _tracker != null;

  /// Seconds into the song playing now: its last read position carried
  /// forward while it plays. Null when unknown, or when the last read is
  /// too old to trust.
  double? get songSeconds {
    final np = nowPlaying;
    final at = nowPlayingAt;
    if (np == null || at == null) return null;
    if (DateTime.now().difference(at) > const Duration(seconds: 15)) {
      return null;
    }
    final anchor = _clock;
    if (anchor != null && np.playing) {
      return anchor.seconds +
          DateTime.now().difference(anchor.at).inMicroseconds / 1e6;
    }
    return np.secondsAt(DateTime.now(), readAt: at);
  }

  /// The song clock: a song position and when it was true. Kept steady
  /// between polls (each poll's reading jitters by a tenth of a second or
  /// so); moved only when a poll disagrees by more than [_clockSlack].
  ({double seconds, DateTime at})? _clock;
  static const _clockSlack = 0.15;

  void _setClock(NowPlaying? song, DateTime readAt, {required bool newSong}) {
    final now = DateTime.now();
    final s = song?.secondsAt(now, readAt: readAt);
    if (song == null || s == null || !song.playing) {
      _clock = null;
      return;
    }
    final c = _clock;
    if (!newSong && c != null) {
      final ours = c.seconds + now.difference(c.at).inMicroseconds / 1e6;
      if ((ours - s).abs() <= _clockSlack) return;
    }
    _clock = (seconds: s, at: now);
  }

  /// True when the audio tempo is confident: effects can follow it.
  bool get isLocked => listening && state.locked;

  double get bpm => state.bpm * tempoScale;

  /// Beat position now: the tracker's grid, carried forward since the last
  /// audio read and shifted earlier by the latency trim.
  double get beatPosition {
    if (state.bpm <= 0) return 0;
    final since =
        DateTime.now().difference(_lastRead).inMicroseconds / 1e6 +
        settings.latencyMs / 1000;
    return (state.beatPosition + since * state.bpm / 60) * tempoScale;
  }

  /// Starts the saved audio source and song watching.
  Future<void> start() async {
    _startSongWatch();
    final kind = AudioSourceKind.values.firstWhere(
      (k) => k.name == settings.audioKind,
      orElse: () => AudioSourceKind.off,
    );
    if (kind != AudioSourceKind.off) {
      await listen(kind, deviceId: settings.audioDeviceId);
    }
  }

  Future<List<AudioDeviceInfo>> devices() => audio.devices();

  /// Starts listening to [kind]. Remembered for next time.
  Future<void> listen(AudioSourceKind kind, {String deviceId = ''}) async {
    await stopListening(remember: false);
    audioError = null;
    await settings.update((s) {
      s.audioKind = kind.name;
      s.audioDeviceId = deviceId;
    });
    if (kind == AudioSourceKind.off) {
      notifyListeners();
      return;
    }
    try {
      final rate = await audio.start(
        id: deviceId,
        loopback: kind == AudioSourceKind.loopback,
      );
      _tracker = BeatTracker(sampleRate: rate > 0 ? rate.toDouble() : 48000);
      source = kind;
      _lastRead = DateTime.now();
      _audioTimer = Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => _read(),
      );
    } on AudioInputException catch (e) {
      audioError = e.message;
      source = AudioSourceKind.off;
    }
    notifyListeners();
  }

  Future<void> stopListening({bool remember = true}) async {
    _audioTimer?.cancel();
    _audioTimer = null;
    if (_tracker != null) await audio.stop();
    _tracker = null;
    source = AudioSourceKind.off;
    state = const MusicState();
    if (remember) {
      await settings.update((s) => s.audioKind = 'off');
    }
    notifyListeners();
  }

  /// Feeds samples straight in (tests, or another audio source).
  @visibleForTesting
  void feed(List<double> samples) => _process(samples);

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      final chunk = await audio.read();
      if (chunk.error != null) {
        audioError = chunk.error;
        await stopListening(remember: false);
        return;
      }
      if (chunk.samples.isEmpty) return;
      final t = _tracker;
      if (t != null &&
          chunk.sampleRate > 0 &&
          chunk.sampleRate != t.sampleRate.round()) {
        // The device's real rate: tempo and beat timing depend on it.
        _tracker = BeatTracker(sampleRate: chunk.sampleRate.toDouble());
      }
      if (audioError != null) audioError = null;
      _process(chunk.samples);
    } catch (e) {
      audioError = '$e';
      notifyListeners();
    } finally {
      _reading = false;
    }
  }

  void _process(List<double> samples) {
    final t = _tracker ??= BeatTracker();
    final beats = t.addSamples(samples);
    state = t.state;
    _lastRead = DateTime.now();
    for (final b in beats) {
      _beats.add(b);
    }
    notifyListeners();
  }

  /// Half-time (0.5), normal (1) or double-time (2).
  void setHalfDouble(double scale) {
    tempoScale = scale;
    notifyListeners();
  }

  Future<void> setLatency(double ms) =>
      settings.update((s) => s.latencyMs = ms.clamp(0, 300));

  // ---- Now playing ----

  void _startSongWatch() {
    _songTimer?.cancel();
    if (settings.spotifyClientId.isNotEmpty &&
        settings.spotifyRefreshToken.isNotEmpty) {
      _makeSpotify();
    }
    _pollSong(force: true);
    // Windows is asked every 2 s, and every second near a song's end, so
    // the next song (which starts early with a crossfade) is caught within
    // a second. Spotify is asked far less often: see [_spotifyDue].
    var tick = 0;
    _songTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      tick++;
      if (tick.isEven || nearSongEnd) _pollSong();
    });
  }

  static String _limitedText(DateTime until, bool windows) =>
      '${SpotifyRateLimited(until).message}. '
      '${windows ? 'The song comes from Windows until then.' : 'Now playing comes back then.'}';

  /// Spotify's last answer, and when it was asked.
  NowPlaying? _lastSpotify;
  DateTime? _spotifyAskedAt;

  /// Spotify limits each app to a number of calls in a rolling 30 s window
  /// and answers 429 past it. A poll reads the song (and, for a new song,
  /// the queue), so it is asked every 10 s; 5 s after Windows shows a
  /// different song; every 2 s near a song's end when Windows can't see
  /// the song (iPad, or another device playing).
  bool _spotifyDue(DateTime now, NowPlaying? fromSystem) {
    final at = _spotifyAskedAt;
    if (at == null) return true;
    final gap = now.difference(at);
    if (gap >= const Duration(seconds: 10)) return true;
    final last = _lastSpotify;
    if (fromSystem != null &&
        last != null &&
        !_sameSong(fromSystem, last) &&
        gap >= const Duration(seconds: 5)) {
      return true;
    }
    return fromSystem == null &&
        nearSongEnd &&
        gap >= const Duration(seconds: 2);
  }

  void _makeSpotify() {
    spotify = SpotifyClient(
      clientId: settings.spotifyClientId,
      tokens: settings.spotifyRefreshToken.isEmpty
          ? null
          : SpotifyTokens(
              accessToken: '',
              refreshToken: settings.spotifyRefreshToken,
              expiresAt: DateTime(2000),
            ),
      onTokens: (t) {
        if (t.refreshToken != settings.spotifyRefreshToken) {
          settings.update((s) => s.spotifyRefreshToken = t.refreshToken);
        }
      },
    );
  }

  bool _polling = false;

  @visibleForTesting
  Future<void> pollSongForTest() => _pollSong(force: true);

  Future<void> _pollSong({bool force = false}) async {
    if (_polling) return;
    _polling = true;
    try {
      NowPlaying? fromSpotify;
      final fromSystem = await system.get();
      final sp = spotify;
      final now = DateTime.now();
      if (sp != null && sp.signedIn && sp.limited) {
        // Spotify asked the app to wait. The song comes from Windows; the
        // up next already known for it stays (below).
        _lastSpotify = null;
        songError = _limitedText(sp.limitedUntil!, fromSystem != null);
      } else if (sp != null &&
          sp.signedIn &&
          !force &&
          !_spotifyDue(now, fromSystem)) {
        fromSpotify = _lastSpotify;
      } else if (sp != null && sp.signedIn) {
        _spotifyAskedAt = now;
        try {
          fromSpotify = await sp.nowPlaying();
          _lastSpotify = fromSpotify;
          songError = null;
        } on SpotifyRateLimited catch (e) {
          _lastSpotify = null;
          songError = _limitedText(e.until, fromSystem != null);
        } on SpotifyException catch (e) {
          _lastSpotify = null;
          songError = e.message.startsWith('Spotify sign-in failed')
              ? 'Spotify refused the saved sign-in (${e.message}). '
                    'Reconnect Spotify in Settings.'
              : e.message;
        } catch (e) {
          _lastSpotify = null;
          songError = 'Spotify: $e';
        }
      }
      // Spotify knows the playlist and queue; Windows works with no
      // sign-in and with any player. Use both when they agree.
      NowPlaying? song;
      if (fromSpotify != null && fromSystem != null) {
        if (_sameSong(fromSpotify, fromSystem)) {
          // Spotify knows more; Windows' clock is local and exact (no
          // network in between). Use it unless the two disagree, which
          // means Windows' timeline wasn't kept up to date.
          final now = DateTime.now();
          final a = fromSpotify.secondsAt(now);
          final b = fromSystem.secondsAt(now);
          song =
              a != null &&
                  b != null &&
                  fromSystem.playing == fromSpotify.playing &&
                  (a - b).abs() < 3
              ? fromSpotify.withPositionOf(fromSystem)
              : fromSpotify;
        } else {
          song = fromSystem.playing ? fromSystem : fromSpotify;
        }
      } else {
        song = fromSpotify ?? fromSystem;
      }
      // A poll that missed the queue (a failed call, or Spotify a step
      // behind) keeps the up next already known for this song.
      final known = nowPlaying;
      if (song != null &&
          song.upNext.isEmpty &&
          known != null &&
          known.upNext.isNotEmpty &&
          _sameSong(song, known)) {
        song = song.mergedWith(known);
      }
      setNowPlaying(song);
    } finally {
      _polling = false;
    }
  }

  /// Same song from two sources. Windows can name the artists differently
  /// from Spotify (only the first, or another separator), so a matching
  /// title and first artist is enough.
  static bool _sameSong(NowPlaying a, NowPlaying b) {
    if (a.sameTrack(b)) return true;
    String first(String artist) => NowPlaying.trackKey(
      artist.split(RegExp(r',|&|;| feat\.? | x ')).first,
      '',
    );
    return NowPlaying.trackKey('', a.title) ==
            NowPlaying.trackKey('', b.title) &&
        first(a.artist) == first(b.artist);
  }

  /// Sets the current song (also used by tests and manual entry).
  /// The crossfade between songs in seconds: the setting, or as detected.
  double get crossfade => settings.crossfadeSeconds >= 0
      ? settings.crossfadeSeconds
      : settings.detectedCrossfade;

  /// True in the last seconds of a song, when the next one may start.
  bool get nearSongEnd {
    final s = songSeconds;
    final d = nowPlaying?.duration;
    if (s == null || d == null) return false;
    return s > d.inMilliseconds / 1000 - crossfade - 6;
  }

  /// The last change from one song to the next: the song that ended, and
  /// how far into it the next one began (its crossfade start, or where it
  /// was when the change was seen). Null before the first change, or
  /// when it can't be told.
  ({String fromKey, double cutAt})? lastChange;

  /// Crossfades seen at the last few song changes, for detection.
  final List<double> _fades = [];

  /// A song change: when did [next] begin, on [prev]'s clock? With a
  /// crossfade, [prev] still had that many seconds to go.
  void _noteChange(NowPlaying? prev, double? prevNow, NowPlaying next) {
    lastChange = null;
    if (prev == null || prevNow == null) return;
    final nextNow = next.secondsAt(DateTime.now());
    if (nextNow == null || nextNow < 0 || nextNow > 30) return;
    final cutAt = prevNow - nextNow;
    lastChange = (fromKey: prev.key, cutAt: cutAt);
    final d = prev.duration;
    if (d == null) return;
    final fade = d.inMilliseconds / 1000 - cutAt;
    // Only a song that ran to its end tells the crossfade (not a skip).
    if (fade < -1.5 || fade > 13) return;
    _fades.add(fade.clamp(0, 12).toDouble());
    if (_fades.length > 5) _fades.removeAt(0);
    final sorted = List.of(_fades)..sort();
    final median = sorted[sorted.length ~/ 2];
    final rounded = (median * 2).round() / 2;
    if ((rounded - settings.detectedCrossfade).abs() >= 0.5) {
      unawaited(settings.update((s) => s.detectedCrossfade = rounded));
    }
  }

  void setNowPlaying(NowPlaying? song) {
    final changed = song != null && !song.sameTrack(nowPlaying);
    if (changed) _noteChange(nowPlaying, songSeconds, song);
    final readAt = DateTime.now();
    _setClock(
      song,
      readAt,
      newSong: changed || song?.playing != nowPlaying?.playing,
    );
    nowPlaying = song;
    nowPlayingAt = readAt;
    if (changed) _trackChanged.add(song);
    notifyListeners();
  }

  /// Signs in to Spotify in the browser (desktop only) and saves the
  /// refresh token. The Spotify app must list `http://127.0.0.1/callback`
  /// as a redirect URI.
  Future<void> connectSpotify() async {
    if (Platform.isIOS) {
      throw const SpotifyException(
        'Connect Spotify on the PC for now; iPad sign-in is not built yet',
      );
    }
    final clientId = settings.spotifyClientId.trim();
    if (clientId.isEmpty) {
      throw const SpotifyException('Enter your Spotify app Client ID first');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirect = Uri.parse('http://127.0.0.1:${server.port}/callback');
      final pkce = SpotifyPkce.generate();
      final client = SpotifyClient(clientId: clientId);
      final url = client.authorizeUrl(redirectUri: redirect, pkce: pkce);
      await _openBrowser(url);
      final req = await server
          .firstWhere((r) => r.uri.path == '/callback')
          .timeout(const Duration(minutes: 3));
      final q = req.uri.queryParameters;
      final ok = q['state'] == pkce.state && q['code'] != null;
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(
          '<html><body style="font-family:sans-serif;background:#111;color:#eee">'
          '<h2>${ok ? 'DJRizzDMX is connected to Spotify.' : 'Spotify sign-in failed.'}</h2>'
          '<p>You can close this tab.</p></body></html>',
        );
      await req.response.close();
      if (!ok) {
        throw SpotifyException(
          'Spotify sign-in was cancelled (${q['error'] ?? 'no code'})',
        );
      }
      final tokens = await client.exchangeCode(
        code: q['code']!,
        redirectUri: redirect,
        pkce: pkce,
      );
      await settings.update((s) => s.spotifyRefreshToken = tokens.refreshToken);
      _makeSpotify();
      spotify!.tokens = tokens;
      _lastSpotify = null;
      _spotifyAskedAt = null;
      songError = null;
      unawaited(_pollSong(force: true));
    } on TimeoutException {
      throw const SpotifyException('Spotify sign-in timed out');
    } finally {
      await server.close(force: true);
      notifyListeners();
    }
  }

  Future<void> disconnectSpotify() async {
    spotify = null;
    await settings.update((s) => s.spotifyRefreshToken = '');
    notifyListeners();
  }

  static Future<void> _openBrowser(Uri url) async {
    final u = url.toString();
    if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', u]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [u]);
    } else {
      await Process.start('xdg-open', [u]);
    }
  }

  /// Fires only when something other than the live meters changes: the
  /// song, Spotify, the input source, lock or silence, errors. Widgets that
  /// don't show meters listen to this, not to every audio frame.
  Listenable get status => _statusSignal;
  final _statusSignal = _Signal();
  String _status = '';

  String _statusKey() {
    final np = nowPlaying;
    return [
      np?.title,
      np?.artist,
      np?.playing,
      np?.playlist,
      np?.upNext.join('|'),
      np?.source,
      songError,
      spotify?.signedIn,
      listening,
      source,
      isLocked,
      state.silent,
      audioError,
      tempoScale,
    ].join('\u0001');
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    final k = _statusKey();
    if (k != _status) {
      _status = k;
      _statusSignal.fire();
    }
  }

  @override
  void dispose() {
    _statusSignal.dispose();
    _audioTimer?.cancel();
    _songTimer?.cancel();
    if (_tracker != null) audio.stop();
    _beats.close();
    _trackChanged.close();
    super.dispose();
  }
}

class _Signal extends ChangeNotifier {
  void fire() => notifyListeners();
}
