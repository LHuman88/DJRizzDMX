import 'dart:convert';
import 'dart:math';

import '../engine/commands.dart';
import '../ai/special_effect.dart';
import '../effects/effect_library.dart';
import '../engine/engine_host.dart';
import '../groups/group.dart';
import '../venue/venue.dart';
import 'scene.dart';

/// One patched fixture plus, optionally, where it sits in the venue.
class EventFixture {
  const EventFixture(this.patch, {this.placement});

  final FixturePatchEntry patch;
  final FixturePlacement? placement;

  String get id => patch.id;

  Map<String, dynamic> toJson() => {
        ...patch.toJson(),
        if (placement case final p?) 'placement': p.toJson(),
      };

  factory EventFixture.fromJson(Map json) => EventFixture(
        FixturePatchEntry.fromJson(json),
        placement: json['placement'] == null
            ? null
            : FixturePlacement.fromJson(json['placement'] as Map),
      );
}

enum OutputProtocol { simulator, artNet, sacn }

/// Where DMX goes at this venue.
class OutputSettings {
  const OutputSettings({
    this.protocol = OutputProtocol.simulator,
    this.host = '192.168.0.10',
    this.artNetPortAddresses = const {1: 0, 2: 1},
    this.sacnUniverses = const {1: 1, 2: 2},
  });

  final OutputProtocol protocol;

  /// Node IP (the ODE Mk3).
  final String host;

  /// App universe → Art-Net port-address.
  final Map<int, int> artNetPortAddresses;

  /// App universe → sACN universe.
  final Map<int, int> sacnUniverses;

  /// The engine outputs these settings describe. Loopback always runs so
  /// the on-screen monitor works.
  List<OutputConfig> get configs => [
        const LoopbackOutput(),
        if (protocol == OutputProtocol.artNet)
          ArtNetOutput(host: host, portAddresses: artNetPortAddresses),
        if (protocol == OutputProtocol.sacn)
          SacnOutput(host: host, universeMap: sacnUniverses),
      ];

  OutputSettings copyWith({OutputProtocol? protocol, String? host}) =>
      OutputSettings(
        protocol: protocol ?? this.protocol,
        host: host ?? this.host,
        artNetPortAddresses: artNetPortAddresses,
        sacnUniverses: sacnUniverses,
      );

  Map<String, dynamic> toJson() => {
        'protocol': protocol.name,
        'host': host,
        'artNetPortAddresses': {
          for (final e in artNetPortAddresses.entries) '${e.key}': e.value,
        },
        'sacnUniverses': {
          for (final e in sacnUniverses.entries) '${e.key}': e.value,
        },
      };

  factory OutputSettings.fromJson(Map json) {
    Map<int, int>? intKeys(Object? m) => m == null
        ? null
        : {
            for (final e in (m as Map).entries)
              int.parse(e.key as String): e.value as int,
          };
    final protocol = OutputProtocol.values
        .where((p) => p.name == json['protocol'])
        .firstOrNull;
    return OutputSettings(
      protocol: protocol ?? OutputProtocol.simulator,
      host: json['host'] as String? ?? '192.168.0.10',
      artNetPortAddresses:
          intKeys(json['artNetPortAddresses']) ?? const {1: 0, 2: 1},
      sacnUniverses: intKeys(json['sacnUniverses']) ?? const {1: 1, 2: 2},
    );
  }
}

/// Everything about one gig: the rig as patched and placed, the venue, how
/// to reach the DMX node, and the scenes. Saved as one `.djevent` file
/// (UTF-8 JSON) that opens on PC and iPad alike.
class ShowEvent {
  ShowEvent({
    String? id,
    this.name = 'Untitled event',
    this.notes = '',
    DateTime? createdAt,
    DateTime? modifiedAt,
    this.fixtures = const [],
    this.output = const OutputSettings(),
    this.venue = const Venue(),
    this.scenes = const [],
    this.groups = const [],
    this.effects = const [],
    this.specialEffects = const [],
    this.extensions = const {},
  })  : id = id ?? newId(),
        createdAt = (createdAt ?? DateTime.now()).toUtc(),
        modifiedAt = (modifiedAt ?? createdAt ?? DateTime.now()).toUtc();

  final String id;
  final String name;
  final String notes;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final List<EventFixture> fixtures;
  final OutputSettings output;
  final Venue venue;
  final List<Scene> scenes;

  /// Fixture groups, in the order they are shown.
  final List<FixtureGroup> groups;

  /// Saved group effects (the event's own presets; built-ins are not
  /// saved).
  final List<EffectPreset> effects;

  /// Special effects made with the AI effect generator, by name.
  final List<SpecialEffect> specialEffects;

  /// Data this version doesn't understand, kept as-is so saving a file
  /// from a newer minor version (or a plug-in) doesn't lose it.
  final Map<String, dynamic> extensions;

  List<FixturePatchEntry> get patch => [for (final f in fixtures) f.patch];

  ShowEvent copyWith({
    String? id,
    String? name,
    String? notes,
    DateTime? createdAt,
    DateTime? modifiedAt,
    List<EventFixture>? fixtures,
    OutputSettings? output,
    Venue? venue,
    List<Scene>? scenes,
    List<FixtureGroup>? groups,
    List<EffectPreset>? effects,
    List<SpecialEffect>? specialEffects,
  }) =>
      ShowEvent(
        id: id ?? this.id,
        name: name ?? this.name,
        notes: notes ?? this.notes,
        createdAt: createdAt ?? this.createdAt,
        modifiedAt: modifiedAt ?? this.modifiedAt,
        fixtures: fixtures ?? this.fixtures,
        output: output ?? this.output,
        venue: venue ?? this.venue,
        scenes: scenes ?? this.scenes,
        groups: groups ?? this.groups,
        effects: effects ?? this.effects,
        specialEffects: specialEffects ?? this.specialEffects,
        extensions: extensions,
      );

  /// A random 128-bit id, as 32 hex digits.
  static String newId() {
    final r = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0')
    ].join();
  }
}

/// The file's `format` tag.
const eventFileFormat = 'djrizzdmx.event';

/// The schema version this build writes. Bump it for any change an older
/// build would misread, and add a step to [EventCodec.migrations].
///
/// History:
/// * 1: first release.
/// * 2: fixtures may carry pan/tilt `limits`. Nothing else changed, so
///   schema 1 files upgrade as they are; the bump makes an older app refuse
///   a file with limits rather than drop them without a word.
/// * 3: limits may carry a `tiltCurve` (tilt limits that depend on pan).
///   Schema 2 files upgrade as they are; the bump makes an older app refuse
///   a file rather than drop the curve and let a head tilt into the crowd.
const eventSchemaVersion = 3;

/// Something wrong with an event file. [path] points at the bad field.
class EventFileException implements Exception {
  const EventFileException(this.message, {this.path = ''});
  final String message;
  final String path;

  @override
  String toString() => path.isEmpty ? message : '$message (at $path)';
}

/// A file written by a newer DJRizzDMX than this one.
class EventFileTooNew extends EventFileException {
  const EventFileTooNew(this.fileVersion)
      : super('This event was saved by a newer version of DJRizzDMX '
            '(schema $fileVersion; this app reads up to $eventSchemaVersion). '
            'Update the app to open it.');
  final int fileVersion;
}

/// Upgrades raw JSON from schema `n` to `n + 1`.
typedef EventMigration = Map<String, dynamic> Function(
    Map<String, dynamic> json);

/// Reads and writes event files, upgrading old ones on the way in.
class EventCodec {
  const EventCodec({
    this.appVersion = '0.1.0',
    this.migrations = defaultMigrations,
    this.currentVersion = eventSchemaVersion,
  });

  /// Migration steps by the version they upgrade from.
  static const Map<int, EventMigration> defaultMigrations = {
    1: _from1,
    2: _from2,
  };

  /// Schema 1 → 2: limits are new and optional, so nothing to convert.
  static Map<String, dynamic> _from1(Map<String, dynamic> json) =>
      {...json, 'schemaVersion': 2};

  /// Schema 2 → 3: tilt curves are new and optional, so nothing to convert.
  static Map<String, dynamic> _from2(Map<String, dynamic> json) =>
      {...json, 'schemaVersion': 3};

  final String appVersion;
  final Map<int, EventMigration> migrations;
  final int currentVersion;

  String encode(ShowEvent e) =>
      const JsonEncoder.withIndent('  ').convert(toJson(e));

  Map<String, dynamic> toJson(ShowEvent e) => {
        ...e.extensions,
        'format': eventFileFormat,
        'schemaVersion': currentVersion,
        'savedBy': {'app': 'DJRizzDMX', 'version': appVersion},
        'id': e.id,
        'name': e.name,
        if (e.notes.isNotEmpty) 'notes': e.notes,
        'createdAt': e.createdAt.toIso8601String(),
        'modifiedAt': e.modifiedAt.toIso8601String(),
        'fixtures': [for (final f in e.fixtures) f.toJson()],
        'output': e.output.toJson(),
        'venue': e.venue.toJson(),
        'scenes': [for (final s in e.scenes) s.toJson()],
        if (e.groups.isNotEmpty)
          'groups': [for (final g in e.groups) g.toJson()],
        if (e.effects.isNotEmpty)
          'effects': [for (final p in e.effects) p.toJson()],
        if (e.specialEffects.isNotEmpty)
          'specialEffects': [for (final s in e.specialEffects) s.toJson()],
      };

  ShowEvent decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      throw EventFileException('Not a valid event file: ${e.message}');
    }
    if (json is! Map<String, dynamic>) {
      throw const EventFileException('Not a valid event file');
    }
    return fromJson(json);
  }

  /// Brings [json] up to [currentVersion]. Throws [EventFileTooNew] for
  /// files from a newer schema.
  Map<String, dynamic> migrate(Map<String, dynamic> json) {
    if (json['format'] != eventFileFormat) {
      throw const EventFileException('Not a DJRizzDMX event file',
          path: 'format');
    }
    final v = json['schemaVersion'];
    if (v is! int || v < 1) {
      throw const EventFileException('Missing or bad schema version',
          path: 'schemaVersion');
    }
    if (v > currentVersion) throw EventFileTooNew(v);
    var out = json;
    for (var from = v; from < currentVersion; from++) {
      final step = migrations[from] ??
          (throw EventFileException(
              'No upgrade from schema $from to ${from + 1}'));
      out = step(out);
      if (out['schemaVersion'] != from + 1) {
        throw StateError('Migration from $from did not set schemaVersion');
      }
    }
    return out;
  }

  static const _known = {
    'format',
    'schemaVersion',
    'savedBy',
    'id',
    'name',
    'notes',
    'createdAt',
    'modifiedAt',
    'fixtures',
    'output',
    'venue',
    'scenes',
    'groups',
    'effects',
    'specialEffects',
  };

  ShowEvent fromJson(Map<String, dynamic> raw) {
    final json = migrate(raw);
    T field<T>(String path, T Function() read) {
      try {
        return read();
      } on EventFileException {
        rethrow;
      } catch (e) {
        throw EventFileException('Bad or missing data: $e', path: path);
      }
    }

    final fixtures = <EventFixture>[];
    final rawFixtures = field('fixtures', () => json['fixtures'] as List);
    for (var i = 0; i < rawFixtures.length; i++) {
      fixtures.add(field(
          'fixtures[$i]', () => EventFixture.fromJson(rawFixtures[i] as Map)));
    }
    final scenes = <Scene>[];
    final rawScenes = field('scenes', () => (json['scenes'] as List?) ?? []);
    for (var i = 0; i < rawScenes.length; i++) {
      scenes
          .add(field('scenes[$i]', () => Scene.fromJson(rawScenes[i] as Map)));
    }
    final patchIds = {for (final f in fixtures) f.id};
    final groups = <FixtureGroup>[];
    final rawGroups = field('groups', () => (json['groups'] as List?) ?? []);
    for (var i = 0; i < rawGroups.length; i++) {
      groups.add(field('groups[$i]',
          () => FixtureGroup.fromJson(rawGroups[i] as Map).prunedTo(patchIds)));
    }
    final effects = <EffectPreset>[];
    final rawEffects = field('effects', () => (json['effects'] as List?) ?? []);
    for (var i = 0; i < rawEffects.length; i++) {
      effects.add(field(
          'effects[$i]', () => EffectPreset.fromJson(rawEffects[i] as Map)));
    }
    final special = <SpecialEffect>[];
    final rawSpecial =
        field('specialEffects', () => (json['specialEffects'] as List?) ?? []);
    for (var i = 0; i < rawSpecial.length; i++) {
      special.add(field('specialEffects[$i]',
          () => SpecialEffect.fromJson(rawSpecial[i] as Map)));
    }
    return ShowEvent(
      id: field('id', () => json['id'] as String),
      name: field('name', () => json['name'] as String),
      notes: field('notes', () => json['notes'] as String? ?? ''),
      createdAt:
          field('createdAt', () => DateTime.parse(json['createdAt'] as String)),
      modifiedAt: field(
          'modifiedAt', () => DateTime.parse(json['modifiedAt'] as String)),
      fixtures: fixtures,
      output: field(
          'output',
          () => json['output'] == null
              ? const OutputSettings()
              : OutputSettings.fromJson(json['output'] as Map)),
      venue: field(
          'venue',
          () => json['venue'] == null
              ? const Venue()
              : Venue.fromJson(json['venue'] as Map)),
      scenes: scenes,
      groups: groups,
      effects: effects,
      specialEffects: special,
      extensions: {
        for (final e in json.entries)
          if (!_known.contains(e.key)) e.key: e.value,
      },
    );
  }
}
