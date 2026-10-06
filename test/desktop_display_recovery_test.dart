import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/desktop_display_recovery.dart';

void main() {
  tearDown(() {
    debugResetDesktopDisplayRecovery();
    debugDefaultTargetPlatformOverride = null;
  });

  group('shouldRecoverDesktopFrameAfterMetricsChange', () {
    test('recovers on macOS and Windows desktop', () {
      expect(
        shouldRecoverDesktopFrameAfterMetricsChange(
          targetPlatform: TargetPlatform.macOS,
          isWeb: false,
        ),
        isTrue,
      );
      expect(
        shouldRecoverDesktopFrameAfterMetricsChange(
          targetPlatform: TargetPlatform.windows,
          isWeb: false,
        ),
        isTrue,
      );
    });

    test('leaves phones, tablets, Linux, and web alone', () {
      for (final platform in <TargetPlatform>[
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.linux,
        TargetPlatform.fuchsia,
      ]) {
        expect(
          shouldRecoverDesktopFrameAfterMetricsChange(
            targetPlatform: platform,
            isWeb: false,
          ),
          isFalse,
          reason: platform.name,
        );
      }
      expect(
        shouldRecoverDesktopFrameAfterMetricsChange(
          targetPlatform: TargetPlatform.macOS,
          isWeb: true,
        ),
        isFalse,
      );
    });
  });

  group('recoverDesktopFrameAfterDisplayChange', () {
    test('asks for a frame without any other work on desktop', () {
      var forcedFrames = 0;
      var visualUpdates = 0;
      recoverDesktopFrameAfterDisplayChange(
        targetPlatform: TargetPlatform.macOS,
        isWeb: false,
        scheduleForcedFrame: () => forcedFrames += 1,
        ensureVisualUpdate: () => visualUpdates += 1,
      );
      expect(forcedFrames, 1);
      expect(visualUpdates, 1);
    });

    test('does not schedule a frame on iOS', () {
      var forcedFrames = 0;
      recoverDesktopFrameAfterDisplayChange(
        targetPlatform: TargetPlatform.iOS,
        isWeb: false,
        scheduleForcedFrame: () => forcedFrames += 1,
        ensureVisualUpdate: () {},
      );
      expect(forcedFrames, 0);
    });
  });

  testWidgets('debounces a burst of desktop recovery requests into one frame', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      var frames = 0;
      scheduleDesktopDisplayRecoveryFrame(onRecover: () => frames += 1);
      scheduleDesktopDisplayRecoveryFrame(onRecover: () => frames += 1);
      await tester.pump(const Duration(milliseconds: 79));
      expect(frames, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(frames, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('does not schedule a recovery frame on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      var frames = 0;
      scheduleDesktopDisplayRecoveryFrame(onRecover: () => frames += 1);
      await tester.pump(const Duration(milliseconds: 200));
      expect(frames, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('native requestFrame schedules one recovery frame', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    var frames = 0;
    debugDesktopDisplayRecoveryOnFrame = () => frames += 1;
    installDesktopDisplayRecoveryHandler();

    final codec = const StandardMethodCodec();
    Future<void> deliver(String method) {
      return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        kDesktopDisplayRecoveryChannelName,
        codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );
    }

    try {
      await deliver('somethingElse');
      await tester.pump(const Duration(milliseconds: 200));
      expect(frames, 0);

      await deliver(kDesktopDisplayRecoveryRequestFrameMethod);
      await tester.pump(const Duration(milliseconds: 79));
      expect(frames, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(frames, 1);
      await tester.pump(const Duration(milliseconds: 500));
      expect(frames, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      const MethodChannel(kDesktopDisplayRecoveryChannelName)
          .setMethodCallHandler(null);
    }
  });
}
