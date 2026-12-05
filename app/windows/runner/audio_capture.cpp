#include "audio_capture.h"

#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <propidl.h>
#include <wrl/client.h>

#include <chrono>
#include <cstdint>

using Microsoft::WRL::ComPtr;

namespace {

// PKEY_Device_FriendlyName, defined here to avoid needing INITGUID.
const PROPERTYKEY kFriendlyName = {
    {0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50,
                                  0xe0}},
    14};

// Keep at most this many seconds of unread audio.
constexpr size_t kMaxBufferedSeconds = 4;

std::string Hr(const char* what, HRESULT hr) {
  char buf[96];
  snprintf(buf, sizeof(buf), "%s failed (0x%08lx)", what,
           static_cast<unsigned long>(hr));
  return buf;
}

std::wstring DeviceName(IMMDevice* device) {
  ComPtr<IPropertyStore> props;
  std::wstring name;
  if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &props))) {
    PROPVARIANT pv;
    PropVariantInit(&pv);
    if (SUCCEEDED(props->GetValue(kFriendlyName, &pv)) && pv.vt == VT_LPWSTR) {
      name = pv.pwszVal;
    }
    PropVariantClear(&pv);
  }
  return name;
}

std::wstring DeviceId(IMMDevice* device) {
  LPWSTR id = nullptr;
  std::wstring out;
  if (SUCCEEDED(device->GetId(&id)) && id != nullptr) {
    out = id;
    CoTaskMemFree(id);
  }
  return out;
}

enum class SampleFormat { kFloat32, kInt16, kInt32, kUnsupported };

SampleFormat FormatOf(const WAVEFORMATEX* wfx) {
  WORD tag = wfx->wFormatTag;
  if (tag == WAVE_FORMAT_EXTENSIBLE &&
      wfx->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX)) {
    const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(wfx);
    // The sub-format GUIDs share a base; Data1 is the old format tag.
    tag = static_cast<WORD>(ext->SubFormat.Data1);
  }
  if (tag == WAVE_FORMAT_IEEE_FLOAT && wfx->wBitsPerSample == 32) {
    return SampleFormat::kFloat32;
  }
  if (tag == WAVE_FORMAT_PCM && wfx->wBitsPerSample == 16) {
    return SampleFormat::kInt16;
  }
  if (tag == WAVE_FORMAT_PCM && wfx->wBitsPerSample == 32) {
    return SampleFormat::kInt32;
  }
  return SampleFormat::kUnsupported;
}

}  // namespace

AudioCapture::~AudioCapture() { Stop(); }

std::vector<AudioDevice> AudioCapture::ListDevices() {
  std::vector<AudioDevice> out;
  ComPtr<IMMDeviceEnumerator> enumerator;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                              CLSCTX_ALL, IID_PPV_ARGS(&enumerator)))) {
    return out;
  }
  for (EDataFlow flow : {eCapture, eRender}) {
    std::wstring default_id;
    ComPtr<IMMDevice> def;
    if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(flow, eConsole, &def))) {
      default_id = DeviceId(def.Get());
    }
    ComPtr<IMMDeviceCollection> devices;
    if (FAILED(enumerator->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE,
                                              &devices))) {
      continue;
    }
    UINT count = 0;
    devices->GetCount(&count);
    for (UINT i = 0; i < count; i++) {
      ComPtr<IMMDevice> device;
      if (FAILED(devices->Item(i, &device))) continue;
      AudioDevice d;
      d.id = DeviceId(device.Get());
      d.name = DeviceName(device.Get());
      d.loopback = flow == eRender;
      d.is_default = d.id == default_id;
      out.push_back(d);
    }
  }
  return out;
}

bool AudioCapture::Start(const std::wstring& id, bool loopback,
                         std::string* error) {
  Stop();
  {
    std::lock_guard<std::mutex> lock(start_mutex_);
    start_done_ = false;
    start_ok_ = false;
    start_error_.clear();
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    buffer_.clear();
    error_.clear();
  }
  running_ = true;
  thread_ = std::thread(&AudioCapture::Run, this, id, loopback);
  // Wait up to 3 s for the device to open.
  for (int i = 0; i < 300; i++) {
    {
      std::lock_guard<std::mutex> lock(start_mutex_);
      if (start_done_) {
        if (!start_ok_ && error != nullptr) *error = start_error_;
        if (!start_ok_) {
          running_ = false;
        }
        break;
      }
    }
    Sleep(10);
  }
  bool ok;
  {
    std::lock_guard<std::mutex> lock(start_mutex_);
    ok = start_done_ && start_ok_;
    if (!start_done_ && error != nullptr) {
      *error = "The audio device did not respond";
    }
  }
  if (!ok) Stop();
  return ok;
}

void AudioCapture::Stop() {
  running_ = false;
  if (thread_.joinable()) thread_.join();
}

std::vector<float> AudioCapture::Read() {
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<float> out;
  out.swap(buffer_);
  return out;
}

std::string AudioCapture::TakeError() {
  std::lock_guard<std::mutex> lock(mutex_);
  std::string e;
  e.swap(error_);
  return e;
}

void AudioCapture::Run(std::wstring id, bool loopback) {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool com = SUCCEEDED(hr);
  std::string err;
  ComPtr<IMMDeviceEnumerator> enumerator;
  ComPtr<IMMDevice> device;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioCaptureClient> capture;
  WAVEFORMATEX* wfx = nullptr;
  SampleFormat format = SampleFormat::kUnsupported;
  int channels = 0;

  auto report = [this](bool ok, const std::string& e) {
    std::lock_guard<std::mutex> lock(start_mutex_);
    start_done_ = true;
    start_ok_ = ok;
    start_error_ = e;
  };

  hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                        IID_PPV_ARGS(&enumerator));
  if (FAILED(hr)) err = Hr("Opening the audio system", hr);
  if (err.empty()) {
    hr = id.empty() ? enumerator->GetDefaultAudioEndpoint(
                          loopback ? eRender : eCapture, eConsole, &device)
                    : enumerator->GetDevice(id.c_str(), &device);
    if (FAILED(hr)) err = Hr("Finding the audio device", hr);
  }
  if (err.empty()) {
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(client.GetAddressOf()));
    if (FAILED(hr)) err = Hr("Opening the audio device", hr);
  }
  if (err.empty()) {
    hr = client->GetMixFormat(&wfx);
    if (FAILED(hr)) err = Hr("Reading the audio format", hr);
  }
  if (err.empty()) {
    format = FormatOf(wfx);
    channels = wfx->nChannels;
    if (format == SampleFormat::kUnsupported || channels < 1) {
      err = "Unsupported audio format";
    }
  }
  if (err.empty()) {
    // 200 ms shared-mode buffer, in 100 ns units.
    const REFERENCE_TIME buffer = 2000000;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0,
                            buffer, 0, wfx, nullptr);
    if (FAILED(hr)) err = Hr("Starting the audio stream", hr);
  }
  if (err.empty()) {
    hr = client->GetService(IID_PPV_ARGS(&capture));
    if (FAILED(hr)) err = Hr("Opening the capture stream", hr);
  }
  if (err.empty()) {
    hr = client->Start();
    if (FAILED(hr)) err = Hr("Starting capture", hr);
  }

  if (!err.empty()) {
    report(false, err);
    if (wfx != nullptr) CoTaskMemFree(wfx);
    if (com) CoUninitialize();
    return;
  }
  sample_rate_ = static_cast<int>(wfx->nSamplesPerSec);
  const size_t max_samples =
      static_cast<size_t>(wfx->nSamplesPerSec) * kMaxBufferedSeconds;
  report(true, "");

  std::vector<float> mono;
  while (running_) {
    Sleep(10);
    UINT32 packet = 0;
    hr = capture->GetNextPacketSize(&packet);
    if (FAILED(hr)) {
      std::lock_guard<std::mutex> lock(mutex_);
      error_ = Hr("Audio capture", hr);
      break;
    }
    while (packet > 0 && running_) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      hr = capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
      if (FAILED(hr)) break;
      mono.assign(frames, 0.0f);
      if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) == 0 && data != nullptr) {
        const float scale = 1.0f / static_cast<float>(channels);
        for (UINT32 f = 0; f < frames; f++) {
          float sum = 0.0f;
          for (int c = 0; c < channels; c++) {
            const size_t i = static_cast<size_t>(f) * channels + c;
            switch (format) {
              case SampleFormat::kFloat32:
                sum += reinterpret_cast<const float*>(data)[i];
                break;
              case SampleFormat::kInt16:
                sum += static_cast<float>(
                           reinterpret_cast<const int16_t*>(data)[i]) /
                       32768.0f;
                break;
              case SampleFormat::kInt32:
                sum += static_cast<float>(
                    static_cast<double>(
                        reinterpret_cast<const int32_t*>(data)[i]) /
                    2147483648.0);
                break;
              default:
                break;
            }
          }
          mono[f] = sum * scale;
        }
      }
      capture->ReleaseBuffer(frames);
      {
        std::lock_guard<std::mutex> lock(mutex_);
        buffer_.insert(buffer_.end(), mono.begin(), mono.end());
        if (buffer_.size() > max_samples) {
          buffer_.erase(buffer_.begin(),
                        buffer_.begin() + (buffer_.size() - max_samples));
        }
      }
      hr = capture->GetNextPacketSize(&packet);
      if (FAILED(hr)) break;
    }
  }
  client->Stop();
  CoTaskMemFree(wfx);
  running_ = false;
  if (com) CoUninitialize();
}
