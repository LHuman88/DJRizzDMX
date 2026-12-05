import 'dart:convert';
import 'dart:io';

import 'focus_model.dart';

/// What the app remembers about one physical fixture, whatever venue or
/// event it is used in: its focus model and auto focus settings.
class FixtureCalibration {
  const FixtureCalibration({
    required this.focus,
    this.autoFocus = true,
    this.trim = 0,
  });

  final FocusModel focus;

  /// Whether the app drives focus from [focus].
  final bool autoFocus;

  /// Added to the model's focus, 0–1 of the channel.
  final double trim;

  String get profileKey => focus.profileKey;

  FixtureCalibration copyWith({
    FocusModel? focus,
    bool? autoFocus,
    double? trim,
  }) =>
      FixtureCalibration(
        focus: focus ?? this.focus,
        autoFocus: autoFocus ?? this.autoFocus,
        trim: trim ?? this.trim,
      );

  Map<String, dynamic> toJson() => {
        'focus': focus.toJson(),
        'autoFocus': autoFocus,
        if (trim != 0) 'trim': trim,
      };

  factory FixtureCalibration.fromJson(Map json) => FixtureCalibration(
        focus: FocusModel.fromJson(json['focus'] as Map),
        autoFocus: json['autoFocus'] as bool? ?? true,
        trim: (json['trim'] as num? ?? 0).toDouble(),
      );
}

/// Every fixture's calibration, keyed by fixture id (the id on the Patch
/// page, e.g. `beam-1`, which names the physical unit). Lives in the app's
/// own settings folder, not in an event, so a fixture calibrated once is
/// calibrated at every venue. Events also carry a copy (see
/// [FixtureCalibrationBook.toEventJson]) so a file opened on another
/// computer brings its calibration with it.
class FixtureCalibrationBook {
  FixtureCalibrationBook([Map<String, FixtureCalibration>? fixtures])
      : fixtures = fixtures ?? {};

  static const format = 'djrizzdmx.fixture-calibration';
  static const version = 1;

  /// The key events use for their copy.
  static const eventKey = 'fixtureCalibration';

  final Map<String, FixtureCalibration> fixtures;

  /// [id]'s calibration if it was made on [profileKey].
  FixtureCalibration? of(String id, String profileKey) {
    final c = fixtures[id];
    return c != null && c.profileKey == profileKey ? c : null;
  }

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': version,
        'fixtures': {
          for (final e in fixtures.entries) e.key: e.value.toJson(),
        },
      };

  /// Reads [json], skipping any fixture entry it can't understand.
  factory FixtureCalibrationBook.fromJson(Map json) {
    final out = <String, FixtureCalibration>{};
    final raw = json['fixtures'];
    if (raw is Map) {
      for (final e in raw.entries) {
        try {
          out[e.key as String] = FixtureCalibration.fromJson(e.value as Map);
        } catch (_) {
          // One bad entry shouldn't cost the others.
        }
      }
    }
    return FixtureCalibrationBook(out);
  }

  /// The copy saved inside an event: only the fixtures in [ids].
  Map<String, dynamic> toEventJson(Iterable<String> ids) => {
        for (final id in ids)
          if (fixtures[id] case final c? when !c.focus.isEmpty) id: c.toJson(),
      };

  /// Adds fixtures from an event's copy that this book doesn't have. The
  /// book on this computer always wins over a file.
  bool adoptMissing(Object? eventJson) {
    if (eventJson is! Map) return false;
    var changed = false;
    for (final e in eventJson.entries) {
      final id = e.key;
      if (id is! String || fixtures.containsKey(id)) continue;
      try {
        fixtures[id] = FixtureCalibration.fromJson(e.value as Map);
        changed = true;
      } catch (_) {}
    }
    return changed;
  }

  /// Loads [file]; an absent or damaged file is an empty book.
  static Future<FixtureCalibrationBook> load(File file) async {
    try {
      if (!await file.exists()) return FixtureCalibrationBook();
      final json = jsonDecode(await file.readAsString());
      if (json is Map && json['format'] == format) {
        return FixtureCalibrationBook.fromJson(json);
      }
    } catch (_) {}
    return FixtureCalibrationBook();
  }

  /// Saves to [file] atomically, keeping the previous one as `.bak`.
  Future<void> save(File file) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp
        .writeAsString(const JsonEncoder.withIndent('  ').convert(toJson()));
    if (await file.exists()) await file.copy('${file.path}.bak');
    await tmp.rename(file.path);
  }
}
