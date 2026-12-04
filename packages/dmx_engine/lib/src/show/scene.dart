import '../fixtures/render.dart';
import '../venue/geometry.dart';

/// What one fixture does in a scene. Null fields are left at default
/// (dark, centred, wheels open) when the scene is recalled.
class FixtureLook {
  const FixtureLook({
    this.intensity,
    this.color,
    this.pan,
    this.tilt,
    this.aimTarget,
    this.channels = const {},
    this.fine = const {},
  });

  final double? intensity;
  final Rgb? color;

  /// Normalised 0–1, as on the control page.
  final double? pan;
  final double? tilt;

  /// A point in the venue to point at. When set, and the fixture has a
  /// placement, recall works out pan/tilt from it, so the look survives the
  /// fixture moving to a new spot. [pan]/[tilt] are the fallback.
  final Vec3? aimTarget;

  /// Raw coarse values by channel key, e.g. `{'Gobo Wheel': 12}`.
  final Map<String, int> channels;

  /// Fine bytes for 16-bit channels in [channels].
  final Map<String, int> fine;

  bool get isEmpty =>
      intensity == null &&
      color == null &&
      pan == null &&
      tilt == null &&
      aimTarget == null &&
      channels.isEmpty;

  Map<String, dynamic> toJson() => {
        if (intensity != null) 'intensity': intensity,
        if (color case final c?) 'color': [c.r, c.g, c.b],
        if (pan != null) 'pan': pan,
        if (tilt != null) 'tilt': tilt,
        if (aimTarget case final a?) 'aimTarget': a.toJson(),
        if (channels.isNotEmpty) 'channels': channels,
        if (fine.isNotEmpty) 'fine': fine,
      };

  factory FixtureLook.fromJson(Map json) {
    final c = json['color'] as List?;
    return FixtureLook(
      intensity: (json['intensity'] as num?)?.toDouble(),
      color: c == null
          ? null
          : Rgb((c[0] as num).toDouble(), (c[1] as num).toDouble(),
              (c[2] as num).toDouble()),
      pan: (json['pan'] as num?)?.toDouble(),
      tilt: (json['tilt'] as num?)?.toDouble(),
      aimTarget:
          json['aimTarget'] == null ? null : Vec3.fromJson(json['aimTarget']),
      channels: _intMap(json['channels']),
      fine: _intMap(json['fine']),
    );
  }
}

/// A stored look for the whole rig, keyed by fixture id.
class Scene {
  const Scene({
    required this.id,
    required this.name,
    this.looks = const {},
    this.fadeSeconds = 0,
  });

  final String id;
  final String name;
  final Map<String, FixtureLook> looks;

  /// Crossfade time on recall. Stored now; the fade engine arrives with
  /// cues (M4).
  final double fadeSeconds;

  Scene copyWith({String? name, Map<String, FixtureLook>? looks}) => Scene(
        id: id,
        name: name ?? this.name,
        looks: looks ?? this.looks,
        fadeSeconds: fadeSeconds,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (fadeSeconds != 0) 'fadeSeconds': fadeSeconds,
        'looks': {
          for (final e in looks.entries) e.key: e.value.toJson(),
        },
      };

  factory Scene.fromJson(Map json) => Scene(
        id: json['id'] as String,
        name: json['name'] as String,
        fadeSeconds: (json['fadeSeconds'] as num? ?? 0).toDouble(),
        looks: {
          for (final e in ((json['looks'] as Map?) ?? const {}).entries)
            e.key as String: FixtureLook.fromJson(e.value as Map),
        },
      );
}

Map<String, int> _intMap(Object? json) => {
      for (final e in ((json as Map?) ?? const {}).entries)
        e.key as String: e.value as int,
    };
