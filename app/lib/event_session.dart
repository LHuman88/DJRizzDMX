import 'dart:async';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'rig_controller.dart';

/// Saving and opening events for the running rig, plus crash-recovery
/// autosave a couple of seconds after every change.
class EventSession extends ChangeNotifier {
  EventSession(
    this.rig,
    this.store, {
    this.autosaveDelay = const Duration(seconds: 2),
  }) {
    _lastRevision = rig.revision;
    rig.addListener(_rigChanged);
  }

  final RigController rig;

  /// Null when there is nowhere to save (some tests).
  final EventStore? store;
  final Duration autosaveDelay;

  /// The file the open event was loaded from or last saved to.
  String? fileName;

  /// Events in the store, newest first.
  List<EventSummary> saved = const [];

  /// Last save/load error, for the Event page.
  String? error;

  bool busy = false;
  Timer? _autosave;
  late int _lastRevision;

  /// Restores the last session from autosave, then lists saved events.
  Future<void> start() async {
    final s = store;
    if (s == null) return;
    final a = await s.readAutosave();
    if (a != null && rig.loadEvent(a.event, dirty: a.dirty).isEmpty) {
      fileName = a.fileName;
      _lastRevision = rig.revision;
    }
    await refresh();
  }

  Future<void> refresh() async {
    final s = store;
    if (s == null) return;
    saved = await s.list();
    notifyListeners();
  }

  void _rigChanged() {
    if (rig.revision == _lastRevision || store == null) return;
    _lastRevision = rig.revision;
    _autosave?.cancel();
    _autosave = Timer(autosaveDelay, () => unawaited(_writeAutosave()));
  }

  /// Writes a pending autosave now (the app is going to the background or
  /// closing).
  Future<void> flush() async {
    if (_autosave?.isActive ?? false) {
      _autosave!.cancel();
      await _writeAutosave();
    }
  }

  Future<void> _writeAutosave() async {
    try {
      await store?.writeAutosave(
        rig.toEvent(),
        fileName: fileName,
        dirty: rig.dirty,
      );
    } catch (e) {
      error = 'Autosave failed: $e';
      notifyListeners();
    }
  }

  Future<T?> _run<T>(Future<T> Function() job) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      return await job();
    } catch (e) {
      error = '$e';
      return null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Saves the event to its file (or a new one named after it).
  Future<void> save() => _run(() async {
    final s = store ?? (throw StateError('Nowhere to save'));
    final (event, file) = await s.save(rig.toEvent(), fileName: fileName);
    fileName = file.uri.pathSegments.last;
    rig.markSaved(event);
    await _writeAutosave();
    saved = await s.list();
  });

  /// Saves a copy under a new name and id, and carries on in the copy.
  Future<void> saveAs(String name) async {
    rig.eventId = ShowEvent.newId();
    rig.eventCreated = DateTime.now().toUtc();
    rig.setEventDetails(name: name);
    fileName = null;
    await save();
  }

  /// Starts a new event with the same fixtures, an empty venue layout and
  /// no scenes.
  void newEvent() {
    rig.loadEvent(
      ShowEvent(
        fixtures: [for (final e in rig.patch) EventFixture(e)],
        output: rig.output,
        venue: Venue.room(width: 10, depth: 12, height: 4),
      ),
    );
    fileName = null;
    notifyListeners();
  }

  /// Opens a saved event. Returns patch problems if its fixtures don't fit
  /// this app's library (the rig is left alone then).
  Future<List<PatchIssue>> open(File file) async {
    final s = store;
    if (s == null) return const [];
    final issues = await _run(() async {
      final event = await s.load(file);
      final issues = rig.loadEvent(event);
      if (issues.isEmpty) {
        fileName = file.uri.pathSegments.last;
        await _writeAutosave();
      }
      return issues;
    });
    if (issues != null && issues.isNotEmpty) {
      error = 'Could not open: ${issues.join('; ')}';
      notifyListeners();
    }
    return issues ?? const [];
  }

  Future<void> delete(File file) => _run(() async {
    final s = store ?? (throw StateError('Nowhere to save'));
    await s.delete(file);
    if (file.uri.pathSegments.last == fileName) fileName = null;
    saved = await s.list();
  });

  @override
  void dispose() {
    _autosave?.cancel();
    rig.removeListener(_rigChanged);
    super.dispose();
  }
}
