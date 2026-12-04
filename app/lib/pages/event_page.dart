import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../event_session.dart';
import '../rig_controller.dart';

/// The event: its name, saving and opening, and its scenes.
class EventPage extends StatefulWidget {
  const EventPage({super.key, required this.rig, required this.session});

  final RigController rig;
  final EventSession session;

  @override
  State<EventPage> createState() => _EventPageState();
}

class _EventPageState extends State<EventPage> {
  late final _name = TextEditingController(text: widget.rig.eventName);
  late final _notes = TextEditingController(text: widget.rig.eventNotes);
  final _sceneName = TextEditingController();
  String _shownId = '';

  RigController get rig => widget.rig;
  EventSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _shownId = rig.eventId;
    session.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    _syncText();
    setState(() {});
  }

  /// Another event was opened (or a new one started): show its name and
  /// notes.
  void _syncText() {
    if (rig.eventId != _shownId) {
      _shownId = rig.eventId;
      _name.text = rig.eventName;
      _notes.text = rig.eventNotes;
    }
  }

  @override
  void didUpdateWidget(EventPage old) {
    super.didUpdateWidget(old);
    _syncText();
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    _name.dispose();
    _notes.dispose();
    _sceneName.dispose();
    super.dispose();
  }

  Future<String?> _askName(String title, String initial) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('name-dialog-field'),
          controller: ctl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('name-dialog-ok'),
            onPressed: () => Navigator.pop(context, ctl.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    ).whenComplete(ctl.dispose);
  }

  Future<bool> _confirm(String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-ok'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('OK'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _open(EventSummary s) async {
    if (rig.dirty &&
        !await _confirm(
          '"${rig.eventName}" has unsaved changes. Open "${s.name}" anyway?',
        )) {
      return;
    }
    await session.open(s.file);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final canSave = session.store != null && !session.busy;
    final status = session.store == null
        ? 'Saving is not available here.'
        : rig.dirty
        ? 'Unsaved changes'
        : session.fileName == null
        ? 'Not saved yet'
        : 'Saved as ${session.fileName}';

    final details = [
      Text('Event', style: text.titleMedium),
      const SizedBox(height: 8),
      TextField(
        key: const Key('event-name'),
        controller: _name,
        decoration: const InputDecoration(labelText: 'Event name'),
        onChanged: (v) => rig.setEventDetails(name: v),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const Key('event-notes'),
        controller: _notes,
        maxLines: 3,
        minLines: 1,
        decoration: const InputDecoration(
          labelText: 'Notes (load-in time, contacts, power)',
        ),
        onChanged: (v) => rig.setEventDetails(notes: v),
      ),
      const SizedBox(height: 8),
      Text(
        status,
        key: const Key('event-status'),
        style: text.bodySmall?.copyWith(
          color: rig.dirty ? Colors.amberAccent : null,
        ),
      ),
      if (session.error != null)
        Text(
          session.error!,
          style: text.bodySmall?.copyWith(color: Colors.redAccent),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const Key('event-save'),
            onPressed: canSave ? session.save : null,
            icon: const Icon(Icons.save),
            label: const Text('Save'),
          ),
          OutlinedButton.icon(
            key: const Key('event-save-as'),
            onPressed: canSave
                ? () async {
                    final name = await _askName(
                      'Save as a new event',
                      '${rig.eventName} copy',
                    );
                    if (name != null && name.isNotEmpty) {
                      await session.saveAs(name);
                    }
                  }
                : null,
            icon: const Icon(Icons.copy),
            label: const Text('Save as new'),
          ),
          OutlinedButton.icon(
            key: const Key('event-new'),
            onPressed: () async {
              if (rig.dirty &&
                  !await _confirm(
                    'Start a new event? Unsaved changes to '
                    '"${rig.eventName}" stay in autosave only until the next '
                    'change.',
                  )) {
                return;
              }
              session.newEvent();
            },
            icon: const Icon(Icons.add),
            label: const Text('New event'),
          ),
        ],
      ),
      const Text(
        'An event file holds the patch, where each fixture sits in the venue, '
        'the venue layout, output settings and scenes.',
      ),
    ];

    final scenes = [
      Text('Scenes', style: text.titleMedium),
      const SizedBox(height: 4),
      const Text(
        'A scene stores what every fixture is doing on the Control page.',
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('scene-name'),
              controller: _sceneName,
              decoration: const InputDecoration(labelText: 'New scene name'),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('scene-capture'),
            onPressed: () {
              final name = _sceneName.text.trim();
              rig.captureScene(
                name.isEmpty ? 'Scene ${rig.scenes.length + 1}' : name,
              );
              _sceneName.clear();
            },
            child: const Text('Save current look'),
          ),
        ],
      ),
      for (final s in rig.scenes)
        ListTile(
          key: Key('scene:${s.name}'),
          contentPadding: EdgeInsets.zero,
          title: Text(s.name),
          subtitle: Text(
            '${s.looks.length} fixture${s.looks.length == 1 ? '' : 's'}',
          ),
          trailing: Wrap(
            spacing: 4,
            children: [
              FilledButton.tonal(
                key: Key('scene-recall:${s.name}'),
                onPressed: () => rig.recallScene(s.id),
                child: const Text('Recall'),
              ),
              IconButton(
                tooltip: 'Replace with the current look',
                onPressed: () => rig.updateScene(s.id),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Rename',
                onPressed: () async {
                  final n = await _askName('Rename scene', s.name);
                  if (n != null && n.isNotEmpty) rig.renameScene(s.id, n);
                },
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                tooltip: 'Delete',
                onPressed: () async {
                  if (await _confirm('Delete scene "${s.name}"?')) {
                    rig.deleteScene(s.id);
                  }
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
    ];

    final files = [
      Row(
        children: [
          Expanded(child: Text('Saved events', style: text.titleMedium)),
          IconButton(
            tooltip: 'Refresh',
            onPressed: session.refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      if (session.saved.isEmpty)
        const Text('No saved events yet.')
      else
        for (final s in session.saved)
          ListTile(
            key: Key('saved:${s.name}'),
            contentPadding: EdgeInsets.zero,
            selected: s.file.uri.pathSegments.last == session.fileName,
            title: Text(s.name),
            subtitle: Text(
              s.error ??
                  '${_date(s.modifiedAt)} · ${s.fixtureCount} fixtures · '
                      '${s.sceneCount} scenes',
            ),
            trailing: Wrap(
              spacing: 4,
              children: [
                TextButton(
                  key: Key('open:${s.name}'),
                  onPressed: s.error == null && !session.busy
                      ? () => _open(s)
                      : null,
                  child: const Text('Open'),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () async {
                    if (await _confirm(
                      'Delete "${s.name}"? This removes the file and its '
                      'backup.',
                    )) {
                      await session.delete(s.file);
                    }
                  },
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        Widget column(List<Widget> c) =>
            ListView(padding: const EdgeInsets.all(16), children: c);
        if (box.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: column([
                  ...details,
                  const Divider(height: 32),
                  ...files,
                ]),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: column(scenes)),
            ],
          );
        }
        return column([
          ...details,
          const Divider(height: 32),
          ...scenes,
          const Divider(height: 32),
          ...files,
        ]);
      },
    );
  }
}

String _date(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} '
      '${two(l.hour)}:${two(l.minute)}';
}
