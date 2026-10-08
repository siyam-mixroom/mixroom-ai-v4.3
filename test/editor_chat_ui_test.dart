import 'package:flutter/material.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_chat_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

Widget host(
  Widget child, {
  TargetPlatform platform = TargetPlatform.macOS,
  double scale = 1,
  bool reduced = false,
}) => MaterialApp(
  theme: ThemeData(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(scale),
      disableAnimations: reduced,
      highContrast: true,
    ),
    child: child!,
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('chat uses one shared Standard material with original corners', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const SizedBox(
          width: 500,
          height: 300,
          child: EditorChatSurface(child: Text('Project Chat')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(find.byType(GlassContainer), findsOneWidget);
    // Standard glass owns its blur/color-filter fallback. There must be no
    // additional manually stacked backdrop outside that one library surface.
    expect(
      find.byType(BackdropFilter).evaluate().length,
      find
          .descendant(
            of: find.byType(GlassContainer),
            matching: find.byType(BackdropFilter),
          )
          .evaluate()
          .length,
    );
    expect(glass.quality, PopupGlassMaterial.quality);
    expect(glass.settings!.glassColor, EditorPopupStyle.panelTint);
    expect(glass.settings!.backerColor, EditorPopupStyle.backer);
    expect(
      glass.settings!.blur,
      const LiquidGlassSettings().blur,
    );
    expect(glass.settings!.thickness, const LiquidGlassSettings().thickness);
    expect(
      tester.widget<EditorPopupSurface>(find.byType(EditorPopupSurface)).radius,
      29,
    );
    expect(tester.takeException(), isNull);
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '$platform chat actions retain compact icons and touch targets',
      (tester) async {
        await tester.pumpWidget(
          host(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                EditorChatHeaderAction(
                  label: 'Feedback',
                  icon: Icons.feedback_outlined,
                  onPressed: () {},
                  iconOnly: true,
                ),
                EditorChatHeaderAction(
                  label: 'Close',
                  icon: Icons.close,
                  onPressed: () {},
                ),
              ],
            ),
            platform: platform,
            reduced: true,
          ),
        );
        await tester.pumpAndSettle();
        final actions = find.byType(EditorChatHeaderAction);
        final height = platform == TargetPlatform.macOS ? 34.0 : 44.0;
        expect(tester.getSize(actions.first), Size(height, height));
        expect(tester.getSize(actions.last).height, height);
        expect(
          tester.widget<Icon>(find.byIcon(Icons.feedback_outlined)).size,
          16,
        );
        expect(tester.widget<Icon>(find.byIcon(Icons.close)).size, 15);
        final labelContext = tester.element(find.text('Close'));
        expect(
          DefaultTextStyle.of(labelContext).style.color,
          EditorPanelStyle.foreground,
        );
        for (final button in tester.widgetList<GlassButton>(
          find.byType(GlassButton),
        )) {
          expect(button.quality, GlassQuality.standard);
          expect(button.style, GlassButtonStyle.transparent);
          expect(button.stretch, 0);
          expect(button.interactionScale, 1);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'header actions preserve callback counts, tooltips and disabled semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var callbacks = 0;
        await tester.pumpWidget(
          host(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                EditorChatHeaderAction(
                  label: 'Close',
                  icon: Icons.close,
                  onPressed: () => callbacks++,
                ),
                const EditorChatHeaderAction(
                  label: 'Copy',
                  icon: Icons.copy,
                  onPressed: null,
                  iconOnly: true,
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<Tooltip>(find.byType(Tooltip))
              .map((t) => t.message),
          containsAll(['Close', 'Copy']),
        );
        expect(
          tester.getSemantics(find.byType(GlassButton).last),
          matchesSemantics(
            label: 'Copy',
            isButton: true,
            hasEnabledState: true,
            hasSelectedState: true,
            isEnabled: false,
            isSelected: false,
          ),
        );
        await tester.tap(find.byIcon(Icons.copy));
        await tester.pumpAndSettle();
        expect(callbacks, 0);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(callbacks, 1);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(callbacks, 2);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.text('Close')));
        await tester.pumpAndSettle();
        expect(callbacks, 2);
        await mouse.removePointer();
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'narrow and enlarged headers remain aligned without losing actions',
    (tester) async {
      for (final width in [320.0, 430.0, 640.0]) {
        for (final scale in [1.0, 2.0]) {
          final compact = width < 480 || scale > 1.5;
          await tester.pumpWidget(
            host(
              SizedBox(
                width: width,
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Project Chat — localized title',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final (label, icon) in [
                      ('Feedback', Icons.feedback_outlined),
                      ('Copy', Icons.copy),
                      ('Clear', Icons.delete_outline),
                      ('Close', Icons.close),
                    ]) ...[
                      const SizedBox(width: 5),
                      EditorChatHeaderAction(
                        label: label,
                        icon: icon,
                        onPressed: () {},
                        iconOnly: label == 'Feedback' || compact,
                      ),
                    ],
                  ],
                ),
              ),
              scale: scale,
              reduced: true,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(EditorChatHeaderAction), findsNWidgets(4));
          final buttons = tester.getRect(
            find.byType(EditorChatHeaderAction).first,
          );
          for (var i = 1; i < 4; i++) {
            expect(
              tester
                  .getRect(find.byType(EditorChatHeaderAction).at(i))
                  .center
                  .dy,
              closeTo(buttons.center.dy, .01),
            );
          }
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
