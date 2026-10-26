#ifndef FLUTTER_PLUGIN_JUCE_AUDIO_ENGINE_PLUGIN_H_
#define FLUTTER_PLUGIN_JUCE_AUDIO_ENGINE_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>
#include <functional>
#include <cstdint>
#include <flutter/event_sink.h>

namespace juce_audio_engine {

class JuceAudioEnginePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  explicit JuceAudioEnginePlugin(flutter::PluginRegistrarWindows* registrar);
  ~JuceAudioEnginePlugin() override;

  JuceAudioEnginePlugin(const JuceAudioEnginePlugin&) = delete;
  JuceAudioEnginePlugin& operator=(const JuceAudioEnginePlugin&) = delete;

  void SetRecordingEventSink(std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink);

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
 private:
  struct RecordingTasks;
  std::unique_ptr<RecordingTasks> recording_tasks_;
  flutter::PluginRegistrarWindows* registrar_;
  int window_delegate_ = -1;
  std::uintptr_t recording_health_timer_ = 0;
  std::uint64_t last_recording_device_epoch_ = 0;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> recording_events_;
  void CheckRecordingReadiness();
  void RunRecordingTask(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
                       std::function<flutter::EncodableValue()> operation,
                       std::function<void(flutter::EncodableValue&)> after = {});
};

}  // namespace juce_audio_engine

#endif  // FLUTTER_PLUGIN_JUCE_AUDIO_ENGINE_PLUGIN_H_
