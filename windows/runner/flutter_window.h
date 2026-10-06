#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         std::string initial_mixroom_path = {});
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void ScheduleDisplayRecovery();
  void OnDisplayRecoveryTimer();
  void NotifyDisplayRecoveryFrame();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      open_file_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      display_recovery_channel_;
  std::string initial_mixroom_path_;
  // Two passes: an immediate redraw after the display settles, then one more
  // in case the first vsync was still attached to the display that left.
  int display_recovery_passes_remaining_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
