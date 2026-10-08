import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_control_density.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

Widget host(
  WidgetBuilder builder, {
  TargetPlatform platform = TargetPlatform.macOS,
  double scale = 1,
}) => MaterialApp(
  theme: ThemeData(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: true,
      highContrast: true,
      textScaler: TextScaler.linear(scale),
    ),
    child: child!,
  ),
  home: Scaffold(
    body: Center(child: Builder(builder: builder)),
  ),
);

void main() {
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets('$platform keeps compact desktop geometry and touch targets', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final size in [28.0, 30.0, 32.0])
                EditorPanelAction(
                  key: ValueKey('icon-$size'),
                  label: 'Icon $size',
                  onTap: () {},
                  width: EditorControlDensity.extent(context, size),
                  height: EditorControlDensity.extent(context, size),
                  child: const Icon(Icons.close, size: 16),
                ),
              for (final (size, font) in [
                (33.0, 11.5),
                (34.0, 11.0),
                (38.0, 12.5),
              ])
                EditorPanelAction(
                  key: ValueKey('text-$size'),
                  label: 'Action $size',
                  onTap: () {},
                  width: 160,
                  height: EditorControlDensity.textHeight(
                    context,
                    size,
                    fontSize: EditorControlDensity.fontSize(context, font),
                  ),
                  child: Text(
                    'Action $size',
                    style: TextStyle(
                      fontSize: EditorControlDensity.fontSize(context, font),
                      height: 1,
                    ),
                  ),
                ),
              EditorPopupButton(
                key: const ValueKey('piano-close'),
                onPressed: () {},
                width: EditorControlDensity.extent(context, 28),
                height: EditorControlDensity.extent(context, 28),
                padding: EdgeInsets.zero,
                transparent: true,
                child: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
          platform: platform,
        ),
      );
      await tester.pumpAndSettle();
      final desktop = [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ].contains(platform);
      for (final size in [28.0, 30.0, 32.0]) {
        final extent = desktop ? size : 44.0;
        expect(
          tester.getSize(find.byKey(ValueKey('icon-$size'))),
          Size(extent, extent),
        );
      }
      for (final size in [33.0, 34.0, 38.0]) {
        expect(
          tester.getSize(find.byKey(ValueKey('text-$size'))).height,
          desktop ? size : 44.0,
        );
      }
      final closeExtent = desktop ? 28.0 : 44.0;
      expect(
        tester.getSize(find.byKey(const ValueKey('piano-close'))),
        Size(closeExtent, closeExtent),
      );
      for (final button in tester.widgetList<GlassButton>(
        find.byType(GlassButton),
      )) {
        expect(button.quality, GlassQuality.standard);
        expect(button.stretch, 0);
        expect(button.interactionScale, 1);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('compact text grows at 200 percent without clipping', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        (context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (size, font) in [
              (33.0, 11.5),
              (34.0, 11.0),
              (38.0, 12.5),
            ])
              EditorPanelAction(
                key: ValueKey(size),
                label: 'Action $size',
                onTap: () {},
                width: 220,
                height: EditorControlDensity.textHeight(
                  context,
                  size,
                  fontSize: font,
                ),
                child: Text(
                  'Action $size',
                  style: TextStyle(fontSize: font, height: 1),
                ),
              ),
          ],
        ),
        scale: 2,
      ),
    );
    await tester.pumpAndSettle();
    for (final size in [33.0, 34.0, 38.0]) {
      final outer = tester.getRect(find.byKey(ValueKey(size)));
      final text = tester.getRect(find.text('Action $size'));
      expect(outer.height, greaterThanOrEqualTo(size));
      // Render transforms can differ by floating-point epsilon at an edge.
      expect(text.left, greaterThanOrEqualTo(outer.left - .01));
      expect(text.top, greaterThanOrEqualTo(outer.top - .01));
      expect(text.right, lessThanOrEqualTo(outer.right + .01));
      expect(text.bottom, lessThanOrEqualTo(outer.bottom + .01));
      expect((outer.center - text.center).distance, closeTo(0, .01));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact icon retains pointer, keyboard, disabled and tooltip behavior',
    (tester) async {
      var calls = 0;
      final focus = FocusNode();
      await tester.pumpWidget(
        host(
          (context) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              EditorPanelAction(
                label: 'Back',
                onTap: () => calls++,
                width: EditorControlDensity.extent(context, 30),
                height: EditorControlDensity.extent(context, 30),
                child: const Icon(Icons.arrow_back, size: 18),
              ),
              const EditorPanelAction(
                label: 'Disabled',
                onTap: null,
                width: 30,
                height: 30,
                child: Icon(Icons.remove),
              ),
              EditorPopupButton(
                onPressed: () => calls++,
                focusNode: focus,
                width: EditorControlDensity.extent(context, 28),
                height: EditorControlDensity.extent(context, 28),
                transparent: true,
                padding: EdgeInsets.zero,
                child: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Tooltip>(find.byType(Tooltip)).map((t) => t.message),
        contains('Back'),
      );
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pumpAndSettle();
      expect(calls, 1);
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
    },
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform FX-sized menu retains selection and dismissal', (
      tester,
    ) async {
      String? selection;
      var calls = 0;
      await tester.pumpWidget(
        host(
          (context) => TextButton(
            onPressed: () async {
              final height = EditorControlDensity.textHeight(
                context,
                36,
                fontSize: 12.2,
              );
              selection = await showEditorGlassMenu<String>(
                context: context,
                position: const RelativeRect.fromLTRB(100, 100, 100, 100),
                items: [
                  for (final value in ['One', 'Two'])
                    PopupMenuItem(
                      value: value,
                      height: height,
                      onTap: () => calls++,
                      child: SizedBox(
                        height: height,
                        child: Center(child: Text(value)),
                      ),
                    ),
                ],
              );
            },
            child: const Text('Open'),
          ),
          platform: platform,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .getSize(find.widgetWithText(PopupMenuItem<String>, 'One'))
            .height,
        platform == TargetPlatform.macOS ? 36 : 44,
      );
      await tester.tap(find.text('Two'));
      await tester.pumpAndSettle();
      expect(selection, 'Two');
      expect(calls, 1);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(selection, isNull);
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
