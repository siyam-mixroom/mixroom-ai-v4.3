import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const String kDesktopDisplayRecoveryChannelName = 'mixroom/display_recovery';
const String kDesktopDisplayRecoveryRequestFrameMethod = 'requestFrame';

/// macOS and Windows can keep a live window after a monitor is unplugged
/// while Flutter's last frame stays blank. A later frame paints the existing
/// scene again. This does not reload a project or touch playback.
bool shouldRecoverDesktopFrameAfterMetricsChange({
  required TargetPlatform targetPlatform,
  required bool isWeb,
}) {
  if (isWeb) {
    return false;
  }
  switch (targetPlatform) {
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      return true;
    case TargetPlatform.android:
    case TargetPlatform.fuchsia:
    case TargetPlatform.iOS:
    case TargetPlatform.linux:
      return false;
  }
}

Timer? _desktopDisplayRecoveryDebounce;

@visibleForTesting
VoidCallback? debugDesktopDisplayRecoveryOnFrame;

@visibleForTesting
void debugResetDesktopDisplayRecovery() {
  _desktopDisplayRecoveryDebounce?.cancel();
  _desktopDisplayRecoveryDebounce = null;
  debugDesktopDisplayRecoveryOnFrame = null;
}

void recoverDesktopFrameAfterDisplayChange({
  TargetPlatform? targetPlatform,
  bool? isWeb,
  VoidCallback? scheduleForcedFrame,
  VoidCallback? ensureVisualUpdate,
}) {
  if (!shouldRecoverDesktopFrameAfterMetricsChange(
    targetPlatform: targetPlatform ?? defaultTargetPlatform,
    isWeb: isWeb ?? kIsWeb,
  )) {
    return;
  }
  final binding = WidgetsBinding.instance;
  (scheduleForcedFrame ?? binding.scheduleForcedFrame)();
  (ensureVisualUpdate ?? binding.ensureVisualUpdate)();
}

/// Coalesce the burst of metrics and native notifications that one unplug
/// produces, then ask for a frame once the geometry has settled.
void scheduleDesktopDisplayRecoveryFrame({VoidCallback? onRecover}) {
  if (!shouldRecoverDesktopFrameAfterMetricsChange(
    targetPlatform: defaultTargetPlatform,
    isWeb: kIsWeb,
  )) {
    return;
  }
  _desktopDisplayRecoveryDebounce?.cancel();
  _desktopDisplayRecoveryDebounce = Timer(const Duration(milliseconds: 80), () {
    final callback = onRecover ?? debugDesktopDisplayRecoveryOnFrame;
    if (callback != null) {
      callback();
      return;
    }
    recoverDesktopFrameAfterDisplayChange();
  });
}

void installDesktopDisplayRecoveryHandler() {
  if (!shouldRecoverDesktopFrameAfterMetricsChange(
    targetPlatform: defaultTargetPlatform,
    isWeb: kIsWeb,
  )) {
    return;
  }
  const MethodChannel(kDesktopDisplayRecoveryChannelName)
      .setMethodCallHandler((call) async {
        if (call.method == kDesktopDisplayRecoveryRequestFrameMethod) {
          scheduleDesktopDisplayRecoveryFrame();
        }
      });
}
