#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr UINT_PTR kDisplayRecoveryTimerId = 0x4D5252;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             std::string initial_mixroom_path)
    : project_(project),
      initial_mixroom_path_(std::move(initial_mixroom_path)) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  open_file_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "mixroom/open_file",
          &flutter::StandardMethodCodec::GetInstance());
  open_file_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "getInitialMixroomPath") {
          if (initial_mixroom_path_.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(initial_mixroom_path_));
            initial_mixroom_path_.clear();
          }
          return;
        }
        result->NotImplemented();
      });

  display_recovery_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "mixroom/display_recovery",
          &flutter::StandardMethodCodec::GetInstance());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) {
    KillTimer(GetHandle(), kDisplayRecoveryTimerId);
  }
  display_recovery_passes_remaining_ = 0;
  display_recovery_channel_.reset();
  open_file_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::ScheduleDisplayRecovery() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  display_recovery_passes_remaining_ = 2;
  SetTimer(hwnd, kDisplayRecoveryTimerId, 80, nullptr);
}

void FlutterWindow::NotifyDisplayRecoveryFrame() {
  if (!display_recovery_channel_) {
    return;
  }
  display_recovery_channel_->InvokeMethod("requestFrame", nullptr);
}

void FlutterWindow::OnDisplayRecoveryTimer() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    KillTimer(hwnd, kDisplayRecoveryTimerId);
  }
  if (display_recovery_passes_remaining_ <= 0) {
    return;
  }
  const bool first_pass = display_recovery_passes_remaining_ == 2;
  display_recovery_passes_remaining_ -= 1;
  if (first_pass) {
    // Move first so the redraw lands on a monitor that still exists.
    // Does not recreate the Flutter view or engine.
    ClampToVisibleWorkAreaIfNeeded();
    NotifyDisplayRecoveryFrame();
  }
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
  if (display_recovery_passes_remaining_ > 0 && hwnd) {
    SetTimer(hwnd, kDisplayRecoveryTimerId, 250, nullptr);
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Run before Flutter handles the message. A display change can leave the
  // window on a dead monitor with a blank surface until something paints.
  // Our timer id has to be consumed here: Flutter may also observe WM_TIMER.
  if (message == WM_TIMER && wparam == kDisplayRecoveryTimerId) {
    OnDisplayRecoveryTimer();
    return 0;
  }
  if (message == WM_DISPLAYCHANGE) {
    ScheduleDisplayRecovery();
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
