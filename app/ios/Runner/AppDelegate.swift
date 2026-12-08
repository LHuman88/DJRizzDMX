import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let audio = DjrizzAudio()
  private var audioChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DjrizzAudio") {
      let channel = FlutterMethodChannel(
        name: "djrizz/audio", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        self?.audio.handle(call, result: result)
      }
      audioChannel = channel
    }
  }
}

/// Microphone input for beat detection, on the "djrizz/audio" channel (the
/// same methods as the Windows runner: devices, start, read, stop).
/// Samples are mixed to mono floats and buffered until Dart reads them.
final class DjrizzAudio: NSObject {
  private let engine = AVAudioEngine()
  private var buffer: [Float] = []
  private let lock = NSLock()
  private var sampleRate: Double = 0
  private var running = false

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "devices":
      result([["id": "", "name": "Microphone", "kind": "input", "isDefault": true]])
    case "start":
      requestPermission { granted in
        DispatchQueue.main.async {
          guard granted else {
            result(FlutterError(
              code: "audio",
              message: "Microphone access is off. Turn it on in Settings, Privacy, Microphone.",
              details: nil))
            return
          }
          do {
            try self.start()
            result(["sampleRate": Int(self.sampleRate)])
          } catch {
            result(FlutterError(code: "audio", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "read":
      lock.lock()
      let samples = buffer
      buffer.removeAll(keepingCapacity: true)
      lock.unlock()
      let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
      result([
        "samples": FlutterStandardTypedData(float32: data),
        "sampleRate": Int(sampleRate),
        "running": running,
      ])
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestPermission(_ done: @escaping (Bool) -> Void) {
    #if os(iOS)
      AVAudioSession.sharedInstance().requestRecordPermission(done)
    #else
      AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
    #endif
  }

  private func start() throws {
    stop()
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      // Mix with other apps so music playing on the iPad keeps playing.
      try session.setCategory(
        .playAndRecord, mode: .measurement,
        options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
      try session.setActive(true)
    #endif
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    sampleRate = format.sampleRate
    let maxSamples = Int(sampleRate * 4)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
      guard let self = self, let data = buf.floatChannelData else { return }
      let frames = Int(buf.frameLength)
      let channels = Int(buf.format.channelCount)
      var mono = [Float](repeating: 0, count: frames)
      for c in 0..<channels {
        let p = data[c]
        for i in 0..<frames { mono[i] += p[i] }
      }
      if channels > 1 {
        let scale = 1 / Float(channels)
        for i in 0..<frames { mono[i] *= scale }
      }
      self.lock.lock()
      self.buffer.append(contentsOf: mono)
      if self.buffer.count > maxSamples {
        self.buffer.removeFirst(self.buffer.count - maxSamples)
      }
      self.lock.unlock()
    }
    engine.prepare()
    try engine.start()
    running = true
  }

  func stop() {
    guard running else { return }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    running = false
  }
}
