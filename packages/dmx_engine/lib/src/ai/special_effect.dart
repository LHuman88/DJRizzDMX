import 'dart:convert';

import '../effects/effect.dart';
import '../fixtures/render.dart';
import '../net/http_transport.dart';
import 'busk_ai.dart' show BuskDesignException, BuskDesigner;

/// A named effect made of up to [maxLayers] group effects that run together
/// on the same fixtures: for example a custom movement path, a colour chase
/// and an intensity pulse, interlocked by their offsets. Written by Claude
/// from the operator's description (see [SpecialEffectDesigner]), tested
/// live, refined and saved in the event.
class SpecialEffect {
  SpecialEffect({
    required this.id,
    required this.name,
    this.description = '',
    this.summary = '',
    required List<EffectSpec> layers,
  }) : layers = List.unmodifiable(layers.take(maxLayers));

  static const maxLayers = 4;

  final String id;
  final String name;

  /// What the operator asked for, in their words (and any refinements),
  /// so a later refinement knows where it started.
  final String description;

  /// One line from Claude on what it does.
  final String summary;
  final List<EffectSpec> layers;

  bool get moves => layers.any((l) => l.attribute == EffectAttribute.position);

  SpecialEffect copyWith({
    String? id,
    String? name,
    String? description,
    String? summary,
    List<EffectSpec>? layers,
  }) =>
      SpecialEffect(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        summary: summary ?? this.summary,
        layers: layers ?? this.layers,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (description.isNotEmpty) 'description': description,
        if (summary.isNotEmpty) 'summary': summary,
        'layers': [for (final l in layers) l.toJson()],
      };

  /// Reads a saved effect. Layers are made safe on the way in (see
  /// [safeLayer]), so a hand-edited file can't break the strobe cap.
  factory SpecialEffect.fromJson(Map json) => SpecialEffect(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Special effect',
        description: json['description'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        layers: [
          for (final l in (json['layers'] as List? ?? const []))
            safeLayer(EffectSpec.fromJson(l as Map)),
        ],
      );

  /// [s] within the rig's safety rules: intensity layers that flash (square
  /// or random) take at least half a beat per cycle, the same as the
  /// built-in Sparkle, and movement stays within 180° pan and 120° tilt.
  static EffectSpec safeLayer(EffectSpec s) {
    var out = s;
    if (s.attribute == EffectAttribute.intensity &&
        (s.waveform == Waveform.square || s.waveform == Waveform.random) &&
        s.cycleBeats < 0.5) {
      out = out.copyWith(cycleBeats: 0.5);
    }
    if (s.attribute == EffectAttribute.position) {
      out = out.copyWith(
        panSizeDeg: s.panSizeDeg.clamp(0, 180).toDouble(),
        tiltSizeDeg: s.tiltSizeDeg.clamp(0, 120).toDouble(),
      );
    }
    return out;
  }
}

/// What the special effect generator tells Claude.
class SpecialEffectRequest {
  const SpecialEffectRequest({
    required this.description,
    required this.fixtures,
    this.bpm = 120,
    this.current,
    this.feedback = '',
  });

  /// What the operator wants, in their words.
  final String description;

  /// The fixtures it will run on, in order: label, model, and whether each
  /// can move and mix colour.
  final List<Map<String, dynamic>> fixtures;
  final double bpm;

  /// The version being refined, if any.
  final SpecialEffect? current;

  /// What to change about [current].
  final String feedback;
}

/// Asks Claude to write a [SpecialEffect] from a description, or to refine
/// one from feedback. Same request shape as [BuskDesigner]: the Messages
/// API over HTTPS with a JSON schema, so the reply is the effect's layers
/// in the engine's own effect vocabulary ([EffectSpec]). Claude never
/// writes DMX.
class SpecialEffectDesigner {
  SpecialEffectDesigner({
    required this.apiKey,
    this.model = BuskDesigner.defaultModel,
    this.effort = 'low',
    HttpTransport? transport,
  }) : _http = transport ?? ioTransport;

  final String apiKey;
  final String model;
  final String effort;
  final HttpTransport _http;

  static const system = '''
You design special lighting effects for a mobile DJ rig. The operator describes an effect; you build it from up to 4 layers that run together on the same fixtures, locked to the music's beat. The app runs the layers through its effect engine; you never write DMX.

Each layer drives one attribute:
- intensity: the dimmer moves between low and high (0-1) in a waveform (sine, triangle, rampUp, rampDown, square = on for "width" of the cycle, random = a new level each cycle).
- color: the colour moves through "palette" (hex colours, in order) with blend "step" (hard cuts) or "fade".
- position: pan and tilt trace "shape" around each head's current position: circle, figure8, panSweep, tiltSweep, or path. With "path", give 3 to 32 points [pan, tilt], each -0.5 to 0.5 of the full swing, visited in order over one cycle and back to the first: draw any custom movement this way (a square, a zigzag, a star, a wave, a ballyhoo). panSizeDeg and tiltSizeDeg are the full swing in degrees (pan up to 180, tilt up to 120).

Timing and spread, on every layer:
- cycleBeats: one cycle in beats (0.25 to 64; 4 is one bar). Flashing intensity layers (square or random) are capped at half a beat.
- spreadEven true spreads one cycle evenly across the fixtures (a chase or wave); otherwise spreadDeg is the phase step between neighbouring fixtures (0 unison, 180 alternate).
- offsetDeg shifts a layer's phase, to interlock layers (e.g. colour changes while the dimmer is at its low point).
- wings mirrors the fixture order (2 runs out from the middle), blocks groups neighbours that move as one, order is forward, reverse, centerOut, outsideIn or random.

Use only the attributes the fixtures have: pars can't move; leave position out if no fixture moves. Fields a layer's attribute doesn't use are ignored; fill them with defaults. When refining, keep everything the operator didn't ask to change. Give the effect a short name (2-4 words) and a one-line summary the operator reads on a touch screen.
''';

  static Map<String, dynamic> schema() {
    Map<String, dynamic> obj(Map<String, dynamic> props) => {
          'type': 'object',
          'properties': props,
          'required': props.keys.toList(),
          'additionalProperties': false,
        };
    Map<String, dynamic> en(List<Enum> v) => {
          'type': 'string',
          'enum': [for (final e in v) e.name],
        };
    const num = {'type': 'number'};
    const int = {'type': 'integer'};
    return obj({
      'name': {'type': 'string'},
      'summary': {'type': 'string'},
      'layers': {
        'type': 'array',
        'items': obj({
          'attribute': en(EffectAttribute.values),
          'waveform': en(Waveform.values),
          'shape': en(MotionShape.values),
          'cycleBeats': num,
          'low': num,
          'high': num,
          'width': num,
          'panSizeDeg': num,
          'tiltSizeDeg': num,
          'palette': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'blend': en(ColorBlend.values),
          'spreadEven': {'type': 'boolean'},
          'spreadDeg': num,
          'offsetDeg': num,
          'wings': int,
          'blocks': int,
          'order': en(EffectOrder.values),
          'path': {
            'type': 'array',
            'items': {
              'type': 'array',
              'items': num,
            },
          },
        }),
      },
    });
  }

  /// The user message for [r].
  static String prompt(SpecialEffectRequest r) {
    final ctx = {
      'fixtures': r.fixtures,
      'bpm': double.parse(r.bpm.toStringAsFixed(1)),
      if (r.current != null)
        'currentEffect': {
          'name': r.current!.name,
          'summary': r.current!.summary,
          'layers': [for (final l in r.current!.layers) l.toJson()],
        },
    };
    final ask = r.current == null
        ? 'Design this effect: ${r.description}'
        : 'Refine the current effect (originally: ${r.description}). '
            'Change: ${r.feedback}';
    return '$ask\n\n${const JsonEncoder.withIndent('  ').convert(ctx)}';
  }

  Map<String, dynamic> body(SpecialEffectRequest r) => {
        'model': model,
        'max_tokens': 16000,
        'system': system,
        'output_config': {
          'effort': effort,
          'format': {'type': 'json_schema', 'schema': schema()},
        },
        'fallbacks': 'default',
        'messages': [
          {'role': 'user', 'content': prompt(r)},
        ],
      };

  /// Asks Claude for the effect. Throws [BuskDesignException] with a
  /// readable message on failure.
  Future<SpecialEffect> design(SpecialEffectRequest r, {String? id}) async {
    final HttpResult res;
    try {
      res = await _http(
        'POST',
        Uri.https('api.anthropic.com', '/v1/messages'),
        headers: {
          'content-type': 'application/json',
          'x-api-key': apiKey,
          'anthropic-version': '2026-10-21',
          'anthropic-beta': 'server-side-fallback-2026-07-01',
        },
        body: jsonEncode(body(r)),
        timeout: const Duration(seconds: 90),
      );
    } catch (e) {
      throw BuskDesignException('Could not reach Claude: $e');
    }
    if (!res.ok) {
      var msg = 'Claude returned ${res.status}';
      try {
        final err = ((res.json as Map)['error'] as Map?)?['message'];
        if (err != null) msg += ': $err';
      } catch (_) {}
      if (res.status == 401) msg = 'Claude API key was rejected';
      if (res.status == 429) {
        msg = 'Claude rate limit reached; try again shortly';
      }
      throw BuskDesignException(msg, status: res.status);
    }
    final j = res.json as Map;
    final stop = j['stop_reason'];
    if (stop == 'refusal') {
      throw const BuskDesignException('Claude declined this request');
    }
    if (stop == 'max_tokens') {
      throw const BuskDesignException('Claude ran out of room for the effect');
    }
    final text = [
      for (final c in (j['content'] as List? ?? const []))
        if (c is Map && c['type'] == 'text') c['text'] as String,
    ].join();
    try {
      final parsed = jsonDecode(text);
      if (parsed is! Map) throw const FormatException('not an object');
      return parse(parsed,
          id: id ?? r.current?.id ?? '',
          description: r.current == null
              ? r.description
              : '${r.description}; ${r.feedback}');
    } on FormatException catch (e) {
      throw BuskDesignException('Claude\'s effect was unusable: ${e.message}');
    }
  }

  /// Turns Claude's JSON into a safe [SpecialEffect]. Layers it couldn't
  /// read are skipped; with none left it throws [FormatException].
  static SpecialEffect parse(Map json,
      {required String id, String description = ''}) {
    final layers = <EffectSpec>[];
    for (final l in (json['layers'] as List? ?? const [])) {
      if (l is! Map) continue;
      try {
        final m = Map<String, dynamic>.from(l);
        // Unused fields arrive filled in; drop the ones that would change
        // meaning when present.
        if (m['attribute'] != 'intensity' || m['waveform'] != 'square') {
          m.remove('width');
        }
        if (m['spreadEven'] == true) m.remove('spreadDeg');
        final palette = <Rgb>[];
        for (final c in (m['palette'] as List? ?? const [])) {
          final hex = '$c'.replaceAll('#', '');
          if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) {
            palette.add(Rgb.hex(hex));
          }
        }
        m['palette'] = [
          for (final c in palette) [c.r, c.g, c.b]
        ];
        layers.add(SpecialEffect.safeLayer(EffectSpec.fromJson(m)));
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    if (layers.isEmpty) throw const FormatException('no usable layers');
    final name = '${json['name'] ?? ''}'.trim();
    return SpecialEffect(
      id: id,
      name: name.isEmpty ? 'Special effect' : name,
      description: description,
      summary: '${json['summary'] ?? ''}'.trim(),
      layers: layers,
    );
  }
}
