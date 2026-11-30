import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';

void main() {
  runApp(DJRizzApp(connect: () => EngineHost.spawn()));
}
