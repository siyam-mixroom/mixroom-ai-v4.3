import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  testWidgets(
    'audio status keeps text but stops decorative motion on request',
    (tester) async {
      final reducedMotion = ValueNotifier<bool>(true);
      addTearDown(reducedMotion.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: reducedMotion,
            builder: (context, reduced, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: const Scaffold(body: DotsLoader()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Syncing Audio'), findsOneWidget);
      expect(find.text('...'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      reducedMotion.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, isTrue);
      reducedMotion.value = true;
      await tester.pumpAndSettle();
      expect(find.text('...'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
