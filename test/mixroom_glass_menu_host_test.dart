import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';

void main() {
  testWidgets('custom menu trigger participates in native drag exclusions', (
    tester,
  ) async {
    const channel = MethodChannel('mixroom/editor_window_controls');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Positioned(
              left: 150,
              top: 10,
              child: MixroomGlassMenuHost(
                builder: (context, controller, reduceMotion) => GlassMenu(
                  controller: controller,
                  triggerBuilder: (context, toggle) => SizedBox(
                    width: 48,
                    height: 48,
                    child: TextButton(
                      onPressed: toggle,
                      child: const Text('Open'),
                    ),
                  ),
                  items: [GlassMenuItem(title: 'Choice', onTap: () {})],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls.last.method, 'dragExclusions');
    expect(calls.last.arguments, [
      {'x': 150.0, 'y': 10.0, 'width': 48.0, 'height': 48.0},
    ]);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'replacing an open keyed host removes its overlay and detaches controller',
    (tester) async {
      var first = true;
      late StateSetter update;
      late GlassMenuController firstController;
      late GlassMenuController secondController;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                final menuKey = ValueKey(first ? 'first-menu' : 'second-menu');
                return MixroomGlassMenuHost(
                  key: ValueKey<Key>(menuKey),
                  builder: (context, controller, reduceMotion) {
                    if (first) {
                      firstController = controller;
                    } else {
                      secondController = controller;
                    }
                    return GlassMenu(
                      key: menuKey,
                      controller: controller,
                      triggerBuilder: (context, toggle) => TextButton(
                        onPressed: toggle,
                        child: Text(first ? 'Open first' : 'Open second'),
                      ),
                      items: [
                        GlassMenuItem(
                          title: first ? 'First choice' : 'Second choice',
                          onTap: () {},
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open first'));
      await tester.pumpAndSettle();
      expect(firstController.isOpen, isTrue);
      expect(find.text('First choice'), findsOneWidget);
      update(() => first = false);
      await tester.pumpAndSettle();
      expect(firstController.isOpen, isFalse);
      expect(find.text('First choice'), findsNothing);
      expect(secondController.isOpen, isFalse);
      await tester.tap(find.text('Open second'));
      await tester.pumpAndSettle();
      expect(secondController.isOpen, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(secondController.isOpen, isFalse);
      expect(find.text('Second choice'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
