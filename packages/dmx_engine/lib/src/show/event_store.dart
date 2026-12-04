import 'dart:convert';
import 'dart:io';

import 'event.dart';

/// A saved event as listed in a folder, without loading it into the rig.
class EventSummary {
  const EventSummary({
    required this.file,
    required this.id,
    required this.name,
    required this.modifiedAt,
    required this.fixtureCount,
    required this.sceneCount,
    this.error,
  });

  final File file;
  final String id;
  final String name;
  final DateTime modifiedAt;
  final int fixtureCount;
  final int sceneCount;

  /// Set when the file could not be read (corrupt, or from a newer app).
  final String? error;
}

/// What the autosave holds: the event as it was in the app, which file it
/// came from, and whether it had unsaved changes.
class Autosave {
  const Autosave(this.event, {this.fileName, required this.dirty});
  final ShowEvent event;
  final String? fileName;
  final bool dirty;
}

/// Event files in one folder (the app's documents folder on iPad, or any
/// folder on PC). Saves are atomic: the new file is written next to the
/// old one and renamed over it, and the previous version is kept as
/// `<name>.djevent.bak`, so a crash or full disk mid-save never leaves a
/// broken event.
class EventStore {
  EventStore(this.directory, {this.codec = const EventCodec()});

  static const extension = '.djevent';
  static const _autosaveName = '.autosave.djevent.json';

  final Directory directory;
  final EventCodec codec;

  File fileFor(String fileName) =>
      File('${directory.path}${Platform.pathSeparator}$fileName');

  /// A file name for [event]: its name made filesystem-safe, plus the
  /// start of its id so two events with the same name don't collide.
  static String fileNameFor(ShowEvent event) {
    var slug = event.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.isEmpty) slug = 'event';
    if (slug.length > 48) slug = slug.substring(0, 48);
    return '$slug-${event.id.substring(0, 6)}$extension';
  }

  /// Every `.djevent` in the folder, newest first. Unreadable files are
  /// listed with [EventSummary.error] set rather than hidden.
  Future<List<EventSummary>> list() async {
    if (!await directory.exists()) return [];
    final out = <EventSummary>[];
    await for (final f in directory.list()) {
      if (f is! File || !f.path.endsWith(extension)) continue;
      try {
        final e = codec.decode(await f.readAsString());
        out.add(EventSummary(
          file: f,
          id: e.id,
          name: e.name,
          modifiedAt: e.modifiedAt,
          fixtureCount: e.fixtures.length,
          sceneCount: e.scenes.length,
        ));
      } catch (err) {
        out.add(EventSummary(
          file: f,
          id: '',
          name: f.uri.pathSegments.last,
          modifiedAt: (await f.lastModified()).toUtc(),
          fixtureCount: 0,
          sceneCount: 0,
          error: '$err',
        ));
      }
    }
    out.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return out;
  }

  Future<ShowEvent> load(File file) async =>
      codec.decode(await file.readAsString());

  /// Saves [event] as [fileName] (default [fileNameFor]) with its
  /// modified time set to now. Returns the saved event and its file.
  Future<(ShowEvent, File)> save(ShowEvent event, {String? fileName}) async {
    await directory.create(recursive: true);
    final saved = event.copyWith(modifiedAt: DateTime.now());
    final file = fileFor(fileName ?? fileNameFor(saved));
    await _writeAtomic(file, codec.encode(saved), keepBackup: true);
    return (saved, file);
  }

  Future<void> delete(File file) async {
    if (await file.exists()) await file.delete();
    final bak = File('${file.path}.bak');
    if (await bak.exists()) await bak.delete();
  }

  /// Writes the crash-recovery copy. Cheap enough to call a couple of
  /// seconds after every change.
  Future<void> writeAutosave(ShowEvent event,
      {String? fileName, required bool dirty}) async {
    await directory.create(recursive: true);
    final body = jsonEncode({
      'format': 'djrizzdmx.autosave',
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'fileName': fileName,
      'dirty': dirty,
      'event': codec.toJson(event),
    });
    await _writeAtomic(fileFor(_autosaveName), body, keepBackup: false);
  }

  /// The last autosave, or null if there is none or it can't be read.
  Future<Autosave?> readAutosave() async {
    final f = fileFor(_autosaveName);
    if (!await f.exists()) return null;
    try {
      final json = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return Autosave(
        codec.fromJson(json['event'] as Map<String, dynamic>),
        fileName: json['fileName'] as String?,
        dirty: json['dirty'] as bool? ?? true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeAtomic(File file, String text,
      {required bool keepBackup}) async {
    final tmp = File('${file.path}.tmp');
    final raf = await tmp.open(mode: FileMode.writeOnly);
    try {
      await raf.writeFrom(utf8.encode(text));
      await raf.flush();
    } finally {
      await raf.close();
    }
    if (keepBackup && await file.exists()) {
      await file.copy('${file.path}.bak');
    }
    await tmp.rename(file.path);
  }
}
