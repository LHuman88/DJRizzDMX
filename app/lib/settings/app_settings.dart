import 'dart:convert';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

/// Settings that belong to this computer rather than to an event: the
/// Claude API key, the Spotify app and sign-in, audio input, and the AI
/// Busk biases. Saved as JSON in the app's private settings folder (not in
/// the Events folder, which is shared on iPad).
class AppSettings extends ChangeNotifier {
  AppSettings({this.file});

  /// Null keeps settings in memory only (tests).
  final File? file;

  String claudeApiKey = '';

  /// `low` (fast) or `medium` (more thought).
  String claudeEffort = 'low';
  String spotifyClientId = '';
  String spotifyRefreshToken = '';

  /// `off`, `input` or `loopback`, and the device id ('' = default).
  String audioKind = 'off';
  String audioDeviceId = '';

  /// Shifts the beat grid earlier, to cover audio and fixture latency.
  double latencyMs = 60;
  BuskBiases biases = const BuskBiases();

  /// Design the next song in the Spotify queue ahead of time.
  bool lookAhead = true;

  /// Learn each song's tempo, beat grid and energy while it plays, and
  /// save it in the song's file.
  bool learnSongs = true;

  /// The player's crossfade between songs in seconds (Spotify: Settings >
  /// Playback > Crossfade songs), or -1 to detect it at each song change.
  double crossfadeSeconds = -1;

  /// The crossfade last detected, kept for next time.
  double detectedCrossfade = 0;

  /// Uses ANTHROPIC_API_KEY from the environment when no key is saved.
  String get effectiveClaudeKey {
    if (claudeApiKey.isNotEmpty) return claudeApiKey;
    try {
      return Platform.environment['ANTHROPIC_API_KEY'] ?? '';
    } catch (_) {
      return '';
    }
  }

  Map<String, dynamic> toJson() => {
    'claudeApiKey': claudeApiKey,
    'claudeEffort': claudeEffort,
    'spotifyClientId': spotifyClientId,
    'spotifyRefreshToken': spotifyRefreshToken,
    'audioKind': audioKind,
    'audioDeviceId': audioDeviceId,
    'latencyMs': latencyMs,
    'biases': biases.toJson(),
    'lookAhead': lookAhead,
    'learnSongs': learnSongs,
    'crossfadeSeconds': crossfadeSeconds,
    'detectedCrossfade': detectedCrossfade,
  };

  void _fromJson(Map j) {
    claudeApiKey = (j['claudeApiKey'] as String?) ?? '';
    claudeEffort = (j['claudeEffort'] as String?) ?? 'low';
    spotifyClientId = (j['spotifyClientId'] as String?) ?? '';
    spotifyRefreshToken = (j['spotifyRefreshToken'] as String?) ?? '';
    audioKind = (j['audioKind'] as String?) ?? 'off';
    audioDeviceId = (j['audioDeviceId'] as String?) ?? '';
    latencyMs = ((j['latencyMs'] as num?) ?? 60).toDouble().clamp(0, 300);
    if (j['biases'] is Map) biases = BuskBiases.fromJson(j['biases'] as Map);
    lookAhead = (j['lookAhead'] as bool?) ?? true;
    learnSongs = (j['learnSongs'] as bool?) ?? true;
    crossfadeSeconds = ((j['crossfadeSeconds'] as num?) ?? -1).toDouble().clamp(
      -1,
      12,
    );
    detectedCrossfade = ((j['detectedCrossfade'] as num?) ?? 0)
        .toDouble()
        .clamp(0, 12);
  }

  Future<void> load() async {
    final f = file;
    if (f == null || !await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is Map) _fromJson(j);
    } catch (_) {
      // A damaged settings file just means defaults.
    }
    notifyListeners();
  }

  /// Applies [change] and saves.
  Future<void> update(void Function(AppSettings s) change) async {
    change(this);
    notifyListeners();
    await save();
  }

  /// Saves run one after another: two at once used to write the same
  /// temporary file, and on Windows the second could fail (the file in
  /// use) or land last with older contents. A dropped save could lose the
  /// Spotify refresh token that Spotify had just replaced, leaving the app
  /// signed in with a token Spotify no longer accepts.
  Future<void> save() {
    final next = _saving.then((_) => _write());
    _saving = next;
    return next;
  }

  Future<void> _saving = Future.value();

  Future<void> _write() async {
    final f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      // Serialised now, so the newest settings are what lands.
      await tmp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(toJson()),
        flush: true,
      );
      try {
        await tmp.rename(f.path);
      } on FileSystemException {
        // Windows can refuse to replace a file another program (a virus
        // scanner, a backup tool) has open; try once more after removing
        // it.
        if (await f.exists()) await f.delete();
        await tmp.rename(f.path);
      }
    } catch (_) {
      // Settings are a convenience; never crash the show over them.
    }
  }
}

/// The app's private settings folder.
Directory settingsDirectory() {
  final sep = Platform.pathSeparator;
  if (Platform.isWindows) {
    final base =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return Directory('$base${sep}DJRizzDMX');
  }
  final home = Platform.environment['HOME'] ?? '.';
  return Directory(
    '$home${sep}Library${sep}Application Support${sep}DJRizzDMX',
  );
}
