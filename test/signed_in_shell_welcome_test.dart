import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/widgets/remote_welcome_onboarding_screen.dart';

void main() {
  for (final size in [const Size(320, 568), const Size(360, 640)]) {
    testWidgets('current onboarding fits $size and completes exactly once', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var completed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RemoteWelcomeOnboardingScreen(onCompleted: () => completed++),
        ),
      );
      await tester.pump();
      for (var page = 0; page < 4; page++) {
        final primary = find.byKey(const ValueKey('onboarding-primary-button'));
        expect(tester.getRect(primary).bottom, lessThanOrEqualTo(size.height));
        expect(tester.getRect(primary).left, greaterThanOrEqualTo(0));
        expect(tester.getRect(primary).right, lessThanOrEqualTo(size.width));
        expect(
          tester.widget<MixroomGlassPillButton>(primary).label,
          page < 3 ? 'Next' : 'Get Started!',
        );
        expect(completed, 0);
        expect(tester.takeException(), isNull);
        await tester.tap(primary);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
      }
      expect(completed, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
