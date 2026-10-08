import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  for (final height in [250.0, 700.0]) {
    testWidgets('Master rack keeps both pages reachable at $height px', (
      tester,
    ) async {
      var callbacks = 0;
      Widget page(String name) => SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 480),
            TextButton(
              onPressed: () => callbacks++,
              child: Text('$name final action'),
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 358,
                height: height,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 96),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: DynamicRackContent(
                          volumePage: page('Volume'),
                          effectsPage: page('Effects'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rack = tester.getRect(find.byType(DynamicRackContent));
      expect(rack.bottom, lessThanOrEqualTo(height));
      expect(rack.height, lessThanOrEqualTo(450));
      for (final name in ['Volume', 'Effects']) {
        await tester.tap(
          find.byKey(ValueKey('master_tab_${name.toLowerCase()}')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('$name final action'));
        await tester.pumpAndSettle();
        expect(find.text('$name final action').hitTestable(), findsOneWidget);
        await tester.tap(find.text('$name final action'));
      }
      expect(callbacks, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
