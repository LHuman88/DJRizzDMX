import 'dart:typed_data';

import 'package:flutter/services.dart';

/// An audio device the app can listen to.
class AudioDeviceInfo {
  const AudioDeviceInfo({
    required this.id,
    required this.name,
    required this.loopback,
    this.isDefault = false,
  });

  final String id;
  final String name;

  /// True for "what the PC plays" (Windows loopback of an output device).
  final bool loopback;
  final bool isDefault;
}

/// A chunk of captured audio, mono.
class AudioChunk {
  const AudioChunk(this.samples, this.sampleRate, {this.error});
  final Float32List samples;
  final int sampleRate;
  final String? error;
}

/// Audio capture, from the native side of the app ("djrizz/audio"):
/// WASAPI on Windows (inputs and loopback of outputs), AVAudioEngine on
/// iPad and Mac (microphone or line-in only; iPadOS can't capture other
/// apps' audio).
abstract class AudioInput {
  Future<List<AudioDeviceInfo>> devices();

  /// Starts capturing and returns the sample rate.
  Future<int> start({String id = '', bool loopback = false});
  Future<AudioChunk> read();
  Future<void> stop();
}

class PlatformAudioInput implements AudioInput {
  static const _channel = MethodChannel('djrizz/audio');

  @override
  Future<List<AudioDeviceInfo>> devices() async {
    try {
      final list = await _channel.invokeListMethod<Map>('devices') ?? [];
      return [
        for (final m in list)
          AudioDeviceInfo(
            id: (m['id'] as String?) ?? '',
            name: (m['name'] as String?) ?? 'Audio device',
            loopback: m['kind'] == 'loopback',
            isDefault: (m['isDefault'] as bool?) ?? false,
          ),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<int> start({String id = '', bool loopback = false}) async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('start', {
        'id': id,
        'kind': loopback ? 'loopback' : 'input',
      });
      return ((r?['sampleRate'] as num?) ?? 48000).toInt();
    } on MissingPluginException {
      throw const AudioInputException(
        'Audio input is not available on this device',
      );
    } on PlatformException catch (e) {
      throw AudioInputException(e.message ?? 'Could not open the audio device');
    }
  }

  @override
  Future<AudioChunk> read() async {
    final r = await _channel.invokeMapMethod<String, Object?>('read');
    final s = r?['samples'];
    return AudioChunk(
      s is Float32List ? s : Float32List(0),
      ((r?['sampleRate'] as num?) ?? 0).toInt(),
      error: r?['error'] as String?,
    );
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod('stop');
    } on MissingPluginException {
      // Nothing to stop.
    }
  }
}

class AudioInputException implements Exception {
  const AudioInputException(this.message);
  final String message;

  @override
  String toString() => message;
}
