import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/ai_chat_connection.dart';
import 'package:mixroom/widgets/ai_chat_request_feedback.dart';

void main() {
  for (final language in ['en', 'ko', 'ja']) {
    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets(
        '$language feedback fits $width at 2x text and invokes only chosen actions',
        (tester) async {
          tester.view.physicalSize = Size(width, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var retries = 0, waits = 0, stops = 0;
          Future<void> show(
            AiChatRequestFailure? failure, {
            bool waiting = false,
          }) => tester.pumpWidget(
            MaterialApp(
              locale: Locale(language),
              supportedLocales: const [
                Locale('en'),
                Locale('ko'),
                Locale('ja'),
              ],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(
                backgroundColor: Colors.black,
                body: SingleChildScrollView(
                  child: AiChatRequestFeedback(
                    failure: failure,
                    waiting: waiting,
                    onRetry: () => retries++,
                    onKeepWaiting: () => waits++,
                    onStop: () => stops++,
                  ),
                ),
              ),
            ),
          );
          await show(null);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.byIcon(Icons.hourglass_empty_rounded));
          expect(waits, 1);
          expect(stops, 0);
          await tester.tap(find.byIcon(Icons.stop_rounded));
          expect(stops, 1);
          await show(null, waiting: true);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.hourglass_empty_rounded), findsNothing);
          expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
          await tester.tap(find.byIcon(Icons.stop_rounded));
          expect(stops, 2);
          for (final failure in AiChatRequestFailure.values) {
            await show(failure);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.tap(find.byIcon(Icons.refresh_rounded));
          }
          expect(retries, AiChatRequestFailure.values.length);
        },
      );
    }
  }
}
