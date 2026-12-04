import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'settings/app_settings.dart';

void main() {
  runApp(
    DJRizzApp(
      connect: () => EngineHost.spawn(),
      openStore: _openStore,
      settingsDir: settingsDirectory(),
    ),
  );
}

/// Events live in Documents/DJRizzDMX/Events on PC and Mac, and in the
/// app's own Documents folder on iPad (shown in the Files app, so events
/// can be copied between devices). On iOS and sandboxed macOS, HOME is the
/// app's container.
Future<EventStore> _openStore() async {
  final sep = Platform.pathSeparator;
  final home = Platform.isWindows
      ? Platform.environment['USERPROFILE']
      : Platform.environment['HOME'];
  if (home == null) throw StateError('Cannot find the home folder');
  final docs = '$home${sep}Documents';
  return EventStore(
    Directory(
      Platform.isIOS ? '$docs${sep}Events' : '$docs${sep}DJRizzDMX${sep}Events',
    ),
  );
}
