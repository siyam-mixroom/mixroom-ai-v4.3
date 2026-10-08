import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/widgets/remote_welcome_onboarding_screen.dart';

void main() {
  testWidgets(
    'reduced motion stops decoration and advances pages immediately',
    (tester) async {
      var reduced = false;
      late StateSetter updateMotion;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateMotion = setState;
              return MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduced),
                child: const RemoteWelcomeOnboardingScreen(onCompleted: _noop),
              );
            },
          ),
        ),
      );
      await tester.pump();
      final wave =
          tester
                  .widget<AnimatedBuilder>(
                    find
                        .descendant(
                          of: find.byType(PageView),
                          matching: find.byWidgetPredicate(
                            (widget) =>
                                widget is AnimatedBuilder &&
                                widget.animation is AnimationController,
                          ),
                        )
                        .first,
                  )
                  .animation
              as AnimationController;
      expect(wave.isAnimating, isTrue);
      updateMotion(() => reduced = true);
      await tester.pump();
      expect(wave.isAnimating, isFalse);
      expect(wave.value, 0);
      await tester.tap(find.byKey(const ValueKey('onboarding-primary-button')));
      await tester.pump();
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(tester.takeException(), isNull);
      updateMotion(() => reduced = false);
      await tester.pump();
      expect(wave.isAnimating, isTrue);
    },
  );

  testWidgets('onboarding pages use the full safe width while swiping', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(),
          child: RemoteWelcomeOnboardingScreen(onCompleted: _noop),
        ),
      ),
    );
    await tester.pump();

    final pageViewRect = tester.getRect(find.byType(PageView));
    expect(pageViewRect.left, 0);
    expect(pageViewRect.right, 390);
  });

  testWidgets('onboarding uses the start button only on the fourth page', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(),
          child: RemoteWelcomeOnboardingScreen(onCompleted: _noop),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Next'), findsOneWidget);
    expect(find.text('Get Started!'), findsNothing);
    var primaryButton = tester.widget<MixroomGlassPillButton>(
      find.byKey(const ValueKey('onboarding-primary-button')),
    );
    expect(primaryButton.width, 164);
    expect(primaryButton.settings, same(kMixroomAuthButtonGlassSettings));

    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }

    expect(find.text('Next'), findsNothing);
    expect(find.text('Get Started!'), findsOneWidget);
    primaryButton = tester.widget<MixroomGlassPillButton>(
      find.byKey(const ValueKey('onboarding-primary-button')),
    );
    expect(primaryButton.settings, same(kMixroomCreateAccountGlassSettings));
  });
}

void _noop() {}
