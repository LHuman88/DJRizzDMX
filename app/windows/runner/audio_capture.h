#ifndef RUNNER_AUDIO_CAPTURE_H_
#define RUNNER_AUDIO_CAPTURE_H_

#include <atomic>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// An audio endpoint the app can listen to.
struct AudioDevice {
  std::wstring id;
  std::wstring name;
  // True for an output device captured as loopback ("what the PC plays").
  bool loopback;
  bool is_default;
};

// Captures audio with WASAPI on a background thread, from a microphone or
// line-in, or from an output device in loopback mode (system audio, e.g.
// Spotify or DJ software on the same PC). Samples are mixed to mono floats
// and buffered until Read() collects them.
class AudioCapture {
 public:
  AudioCapture() = default;
  ~AudioCapture();

  AudioCapture(const AudioCapture&) = delete;
  AudioCapture& operator=(const AudioCapture&) = delete;

  static std::vector<AudioDevice> ListDevices();

  // Starts capturing from device |id| (empty: the default input, or the
  // default output when |loopback| is true). Returns false and sets
  // |error| if the device can't be opened.
  bool Start(const std::wstring& id, bool loopback, std::string* error);
  void Stop();

  // Returns the mono samples captured since the last call.
  std::vector<float> Read();

  int sample_rate() const { return sample_rate_.load(); }
  bool running() const { return running_.load(); }

  // Set when the capture thread stopped on its own (device unplugged).
  std::string TakeError();

 private:
  void Run(std::wstring id, bool loopback);

  std::thread thread_;
  std::atomic<bool> running_{false};
  std::atomic<int> sample_rate_{0};
  std::mutex mutex_;
  std::vector<float> buffer_;
  std::string error_;

  // Start() waits for the thread to report whether the device opened.
  std::mutex start_mutex_;
  bool start_done_ = false;
  bool start_ok_ = false;
  std::string start_error_;
};

#endif  // RUNNER_AUDIO_CAPTURE_H_
