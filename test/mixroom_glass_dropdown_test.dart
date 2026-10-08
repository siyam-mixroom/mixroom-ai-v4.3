import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/mixroom_glass_dropdown.dart';

void main() {
  testWidgets(
    'open dropdown avoids an appearing keyboard on a non-resizing page',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final keyboard = ValueNotifier<double>(0);
      addTearDown(keyboard.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: keyboard,
            builder: (context, inset, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                viewInsets: EdgeInsets.only(bottom: inset),
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Stack(
              children: [
                Positioned(
                  left: 24,
                  top: 400,
                  child: Builder(
                    builder: (anchor) => TextButton(
                      onPressed: () => showMixroomGlassDropdown<void>(
                        anchorContext: anchor,
                        minWidth: 200,
                        preferredHeight: 180,
                        child: const SizedBox(height: 180, child: Text('Menu')),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GlassContainer)).bottom, 628);
      keyboard.value = 300;
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(GlassContainer)).bottom,
        lessThanOrEqualTo(538),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('open dropdown follows anchor when window narrows', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Builder(
                builder: (anchor) => TextButton(
                  onPressed: () => showMixroomGlassDropdown<void>(
                    anchorContext: anchor,
                    minWidth: 200,
                    preferredHeight: 180,
                    child: const SizedBox(height: 180, child: Text('Menu')),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(390, 600));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(GlassContainer)).right,
      lessThanOrEqualTo(378),
    );
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  for (final reducedMotion in [false, true]) {
    testWidgets('anchored glass dropdown, reduced motion $reducedMotion', (
      tester,
    ) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reducedMotion),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Builder(
                  builder: (anchor) => TextButton(
                    onPressed: () async {
                      result = await showMixroomGlassDropdown<String>(
                        anchorContext: anchor,
                        minWidth: 200,
                        preferredHeight: 180,
                        child: Builder(
                          builder: (menu) => ListView(
                            shrinkWrap: true,
                            children: [
                              for (var i = 0; i < 12; i++)
                                TextButton(
                                  onPressed: () => Navigator.pop(menu, '$i'),
                                  child: Text('Choice $i'),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final anchor = tester.getRect(find.byType(TextButton));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final glassFinder = find.byType(GlassContainer);
      final glass = tester.widget<GlassContainer>(glassFinder);
      expect(glass.quality, GlassQuality.standard);
      expect(
        glass.settings!.glassColor,
        const Color.fromRGBO(244, 244, 244, .5),
      );
      expect(tester.getRect(glassFinder).left, anchor.left);
      expect(tester.getRect(glassFinder).top, anchor.bottom);
      expect(tester.getSize(glassFinder).height, lessThanOrEqualTo(180));
      expect(
        find.byType(GlassMaterializeTransition),
        reducedMotion ? findsNothing : findsOneWidget,
      );
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choice 11'));
      await tester.pumpAndSettle();
      expect(result, '11');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(glassFinder, findsNothing);
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
