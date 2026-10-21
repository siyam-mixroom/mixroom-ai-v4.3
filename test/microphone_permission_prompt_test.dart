import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mixroom/helpers/microphone_permission_prompt.dart';

void main() {
  Future<BuildContext> mountPromptHost(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    return tester.element(find.byType(Scaffold));
  }

  testWidgets('Close leaves recording blocked without opening Settings', (
    tester,
  ) async {
    final context = await mountPromptHost(tester);
    var opened = 0;
    final pending = promptMicrophonePermissionSettings(
      context: context,
      openSettings: () async => opened++,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'To record audio, please allow microphone access for Mixroom in Settings.',
      ),
      findsOneWidget,
    );
    expect(opened, 0);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await pending;
    expect(opened, 0);
  });

  testWidgets('only Open Settings opens Settings, once after closing dialog', (
    tester,
  ) async {
    final context = await mountPromptHost(tester);
    var opened = 0;
    final pending = promptMicrophonePermissionSettings(
      context: context,
      openSettings: () async => opened++,
    );
    await tester.pumpAndSettle();
    expect(opened, 0);
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    await pending;
    expect(opened, 1);
    expect(find.text('Microphone access'), findsNothing);
  });

  for (final dismissWithBack in [false, true]) {
    testWidgets('dismissal does not open Settings (back=$dismissWithBack)', (
      tester,
    ) async {
      final context = await mountPromptHost(tester);
      var opened = 0;
      final pending = promptMicrophonePermissionSettings(
        context: context,
        openSettings: () async => opened++,
      );
      await tester.pumpAndSettle();
      if (dismissWithBack) {
        await Navigator.of(context).maybePop();
      } else {
        await tester.tapAt(const Offset(8, 8));
      }
      await tester.pumpAndSettle();
      await pending;
      expect(opened, 0);
    });
  }

  for (final size in [const Size(320, 568), const Size(1024, 768)]) {
    for (final locale in ['en', 'ko', 'ja']) {
      testWidgets('localized dialog fits $locale at $size', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(locale),
            supportedLocales: [Locale(locale)],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const Scaffold(body: SizedBox.expand()),
          ),
        );
        var opened = 0;
        final pending = promptMicrophonePermissionSettings(
          context: tester.element(find.byType(Scaffold)),
          openSettings: () async => opened++,
        );
        await tester.pumpAndSettle();
        final label = switch (locale) {
          'ko' => '설정 열기',
          'ja' => '設定を開く',
          _ => 'Open Settings',
        };
        expect(find.text(label), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        await pending;
        expect(opened, 1);
      });
    }
  }
}
