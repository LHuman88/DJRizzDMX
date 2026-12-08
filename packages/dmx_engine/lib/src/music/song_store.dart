import 'dart:convert';
import 'dart:io';

import 'now_playing.dart';
import 'song_map.dart';

/// Everything the app keeps about one song: who it is, its measured form
/// ([SongMap]) and the lighting designs made for it (one per rig and set
/// of biases). Saved as one `.djsong` file per song.
class SongRecord {
  SongRecord({
    required this.title,
    required this.artist,
    this.album = '',
    this.duration,
    this.spotifyUri,
    SongMap? map,
    Map<String, Map<String, dynamic>>? designs,
    DateTime? updatedAt,
    this.file,
  })  : map = map ?? SongMap(),
        designs = designs ?? {},
        updatedAt = updatedAt ?? DateTime.now();

  final String title;
  final String artist;
  final String album;
  final Duration? duration;
  final String? spotifyUri;
  SongMap map;

  /// Designs by AI Busk cache key (track, biases and rig).
  final Map<String, Map<String, dynamic>> designs;
  DateTime updatedAt;

  /// Where it is saved; null until first saved.
  File? file;

  String get key => NowPlaying.trackKey(artist, title);

  static const format = 'djrizzdmx.song';
  static const version = 1;

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': version,
        'title': title,
        'artist': artist,
        if (album.isNotEmpty) 'album': album,
        if (duration != null) 'durationMs': duration!.inMilliseconds,
        if (spotifyUri != null) 'spotifyUri': spotifyUri,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'map': map.toJson(),
        'designs': designs,
      };

  /// Reads a song file. Throws [FormatException] for something that isn't
  /// one, or one from a newer version of the app.
  factory SongRecord.fromJson(Map j, {File? file}) {
    if (j['format'] != format) {
      throw const FormatException('Not a DJRizzDMX song file');
    }
    final v = (j['version'] as num?)?.toInt() ?? 0;
    if (v > version) {
      throw FormatException(
          'Saved by a newer version of DJRizzDMX (song file v$v)');
    }
    final title = (j['title'] as String?) ?? '';
    if (title.isEmpty) throw const FormatException('Song file has no title');
    final ms = (j['durationMs'] as num?)?.toInt();
    return SongRecord(
      title: title,
      artist: (j['artist'] as String?) ?? '',
      album: (j['album'] as String?) ?? '',
      duration: ms == null ? null : Duration(milliseconds: ms),
      spotifyUri: j['spotifyUri'] as String?,
      map: j['map'] is Map ? SongMap.fromJson(j['map'] as Map) : null,
      designs: {
        for (final e in ((j['designs'] as Map?) ?? const {}).entries)
          if (e.value is Map)
            e.key as String: (e.value as Map).cast<String, dynamic>(),
      },
      updatedAt: DateTime.tryParse((j['updatedAt'] as String?) ?? ''),
      file: file,
    );
  }

  @override
  String toString() => '$artist – $title';
}

/// A folder of song files, one `.djsong` (JSON) per song.
///
/// Files are found by what is inside them, not by name or place: they can
/// be renamed, sorted into sub-folders, or copied from another computer,
/// and the app still finds them (sub-folders are searched too). A song
/// already on disk is always saved back to its own file. Saves are atomic
/// (written next to the file, then renamed over it), so a crash mid-save
/// never leaves a broken song.
class SongStore {
  SongStore(this.directory);

  static const extension = '.djsong';

  final Directory directory;

  /// Every readable song in the folder and its sub-folders. When two files
  /// hold the same song (a copy), the most recently updated wins. Files
  /// that can't be read are listed in [errors].
  Future<Map<String, SongRecord>> load() async {
    errors.clear();
    final out = <String, SongRecord>{};
    if (!await directory.exists()) return out;
    await for (final f in directory.list(recursive: true, followLinks: false)) {
      if (f is! File || !f.path.toLowerCase().endsWith(extension)) continue;
      try {
        final j = jsonDecode(await f.readAsString());
        if (j is! Map) throw const FormatException('Not a song file');
        final r = SongRecord.fromJson(j, file: f);
        final had = out[r.key];
        if (had == null || r.updatedAt.isAfter(had.updatedAt)) out[r.key] = r;
      } catch (e) {
        errors[f.path] = e is FormatException ? e.message : '$e';
      }
    }
    return out;
  }

  /// Files that could not be read in the last [load], with why.
  final Map<String, String> errors = {};

  /// A file name for a song: "Artist - Title.djsong", made safe for
  /// Windows, macOS and iPad.
  static String fileNameFor(SongRecord r) {
    var name = '${r.artist.isEmpty ? 'Unknown artist' : r.artist} - ${r.title}'
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    name = name.replaceAll(RegExp(r'[. ]+$'), '');
    if (name.length > 100) name = name.substring(0, 100).trim();
    if (name.isEmpty) name = 'Song';
    return '$name$extension';
  }

  /// Saves [r] to its own file, or a new one named after the song.
  Future<void> save(SongRecord r) async {
    r.updatedAt = DateTime.now();
    var f = r.file;
    if (f == null) {
      await directory.create(recursive: true);
      final sep = Platform.pathSeparator;
      final base = fileNameFor(r);
      f = File('${directory.path}$sep$base');
      // Another song with the same file name: number this one.
      for (var n = 2; await f!.exists(); n++) {
        f = File('${directory.path}$sep'
            '${base.substring(0, base.length - extension.length)} ($n)$extension');
      }
    }
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent(' ').convert(r.toJson()),
      flush: true,
    );
    await tmp.rename(f.path);
    r.file = f;
  }
}
