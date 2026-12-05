import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'home_page.dart';

class DJRizzApp extends StatelessWidget {
  const DJRizzApp({
    super.key,
    required this.connect,
    this.openStore,
    this.settingsDir,
  });

  /// Starts the engine. The real app spawns it in its own isolate; tests
  /// pass a fake.
  final Future<EngineConnection> Function() connect;

  /// Where events are saved. Null means saving is unavailable (tests).
  final Future<EventStore> Function()? openStore;

  /// Where this computer's settings live. Null keeps them in memory.
  final Directory? settingsDir;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DJRizzDMX',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFB04BFF),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E0E12),
        useMaterial3: true,
      ),
      home: HomePage(
        connect: connect,
        openStore: openStore,
        settingsDir: settingsDir,
      ),
    );
  }
}
