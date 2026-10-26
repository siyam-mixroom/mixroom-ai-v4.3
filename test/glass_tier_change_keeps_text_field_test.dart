import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  testWidgets('a glass quality change keeps the focused field and keyboard', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final quality = ValueNotifier(GlassQuality.standard);
    addTearDown(quality.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder<GlassQuality>(
              valueListenable: quality,
              builder: (context, value, _) => SizedBox(
                width: 300,
                height: 60,
                child: AdaptiveGlass(
                  shape: const LiquidRoundedRectangle(borderRadius: 24),
                  settings: const LiquidGlassSettings(),
                  quality: value,
                  child: TextField(focusNode: focusNode),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.showKeyboard(find.byType(TextField));
    final before = tester.state<EditableTextState>(find.byType(EditableText));
    expect(tester.testTextInput.isVisible, isTrue);

    for (final next in [GlassQuality.minimal, GlassQuality.standard]) {
      quality.value = next;
      await tester.pump();
      await tester.pump();

      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(before),
      );
      expect(focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    }
  });
}
