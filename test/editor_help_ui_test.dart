import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/control_finders.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/editor_help_content.dart';
import 'package:mixroom/widgets/editor_help_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';

typedef HelpBuilder = Widget Function(BuildContext, VoidCallback);

final guides = <(String, HelpBuilder)>[
  ('browser', buildFileBrowserHelp),
  ('piano', buildPianoRollHelp),
  ('tempo', buildTempoModeHelp),
  ('chat', buildChatCapabilitiesHelp),
  ('compatibility', buildCompatibilityHelp),
];

Widget host(
  HelpBuilder build, {
  double scale = 1,
  double keyboard = 0,
  Locale locale = const Locale('en'),
  bool reduced = true,
  VoidCallback? close,
}) => MaterialApp(
  locale: locale,
  supportedLocales: L10n.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: ThemeData(platform: TargetPlatform.macOS),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: reduced,
      highContrast: true,
      textScaler: TextScaler.linear(scale),
      viewInsets: EdgeInsets.only(bottom: keyboard),
    ),
    child: child!,
  ),
  home: Scaffold(
    body: Builder(builder: (context) => build(context, close ?? () {})),
  ),
);

void main() {
  for (final width in [292.0, 240.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'anchored help aligns and scrolls at $width width / ${scale}x',
        (tester) async {
          var closes = 0;
          const title = 'Pitch Lab';
          const body =
              'Drag notes to change pitch or timing. Drag empty space to move around. Pinch to zoom. Save when the melody feels right.';
          await tester.pumpWidget(
            host(
              (_, close) => Center(
                child: SizedBox(
                  width: width,
                  height: 180,
                  child: EditorHelpPopover(
                    title: title,
                    body: body,
                    closeLabel: 'Close',
                    onClose: close,
                  ),
                ),
              ),
              scale: scale,
              close: () => closes++,
            ),
          );
          await tester.pumpAndSettle();
          final heading = tester.getRect(find.text(title));
          final text = tester.getRect(find.text(body));
          final action = tester.getRect(find.byType(EditorPopupButton));
          final panel = tester.getRect(find.byType(EditorHelpPopover));
          expect(text.left, closeTo(heading.left, .01));
          expect(action.width, 44);
          expect(action.height, 44);
          expect(action.right, lessThanOrEqualTo(panel.right - 14));
          expect(action.bottom, lessThanOrEqualTo(panel.bottom - 14));
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, -250),
          );
          await tester.pumpAndSettle();
          expect(tester.getRect(find.text(title)), heading);
          expect(tester.getRect(find.byType(EditorPopupButton)), action);
          await tester.tap(controlWithLabel('Close'));
          await tester.pumpAndSettle();
          expect(closes, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final (name, build) in guides) {
    for (final size in [
      const Size(1360, 788),
      const Size(1180, 720),
      const Size(1024, 768),
      const Size(360, 640),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          '$name keeps header, body and action inside $size at ${scale}x',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            var calls = 0;
            await tester.pumpWidget(
              host(
                build,
                scale: scale,
                keyboard: size.width < 400 ? 180 : 0,
                close: () => calls++,
              ),
            );
            await tester.pumpAndSettle();
            final panel = tester.getRect(find.byType(GlassContainer).first);
            final title = tester.getRect(
              find
                  .descendant(
                    of: find.byType(EditorHelpDialog),
                    matching: find.byType(Text),
                  )
                  .first,
            );
            final action = tester.getRect(find.byType(EditorPopupButton));
            final scroll = tester.getRect(find.byType(SingleChildScrollView));
            expect(panel.width, lessThanOrEqualTo(name == 'tempo' ? 340 : 420));
            expect(panel.left, greaterThanOrEqualTo(20));
            expect(panel.right, lessThanOrEqualTo(size.width - 20));
            expect(title.top - panel.top, greaterThanOrEqualTo(18));
            expect(panel.bottom - action.bottom, closeTo(18, .01));
            expect(action.height, greaterThanOrEqualTo(44));
            expect(
              panel.bottom,
              lessThanOrEqualTo(
                size.height - (size.width < 400 ? 180 : 0) - 24,
              ),
            );
            expect(scroll.top, greaterThanOrEqualTo(title.bottom));
            expect(scroll.bottom, lessThanOrEqualTo(action.top));
            final glass = tester.widget<GlassContainer>(
              find.byType(GlassContainer).first,
            );
            expect(glass.quality, PopupGlassMaterial.quality);
            expect(
              glass.settings!.glassColor,
              const Color.fromRGBO(244, 244, 244, .30),
            );
            expect(
              glass.settings!.blur,
              const LiquidGlassSettings().blur,
            );
            final headerBefore = title;
            final actionBefore = action;
            await tester.drag(
              find.byType(SingleChildScrollView),
              const Offset(0, -1200),
            );
            await tester.pumpAndSettle();
            expect(
              tester.getRect(find.byType(EditorPopupButton)),
              actionBefore,
            );
            expect(
              tester.getRect(
                find
                    .descendant(
                      of: find.byType(EditorHelpDialog),
                      matching: find.byType(Text),
                    )
                    .first,
              ),
              headerBefore,
            );
            await tester.tap(find.byType(EditorPopupButton));
            await tester.pumpAndSettle();
            expect(calls, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'guide title, paragraphs, rows and dividers share one text column',
    (tester) async {
      await tester.pumpWidget(host(buildFileBrowserHelp));
      await tester.pumpAndSettle();
      final title = tester.getRect(find.text('File Browser Help'));
      for (final text in [
        'A few gestures that make browsing samples faster.',
        'Add folders',
        'Load a folder into the browser.',
        'Switch folder roots',
        'Tap a folder button to switch the current folder.',
        'Scrub preview',
      ]) {
        expect(tester.getRect(find.text(text)).left, closeTo(title.left, .01));
      }
      final dividers = find.byType(Divider);
      for (var index = 0; index < dividers.evaluate().length; index++) {
        expect(
          tester.getRect(dividers.at(index)).left,
          closeTo(title.left, .01),
        );
      }
      final helpIcons = find.descendant(
        of: find.byType(EditorHelpDialog),
        matching: find.byType(Icon),
      );
      final positions = helpIcons
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .toList();
      for (final rect in positions) {
        expect(rect.center.dx, closeTo(positions.first.center.dx, .01));
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in [
    const Locale('ko'),
    const Locale('ja'),
    const Locale('zh'),
  ]) {
    testWidgets('localized guides wrap rather than truncate ($locale)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final (_, build) in guides) {
        await tester.pumpWidget(host(build, locale: locale, scale: 2));
        await tester.pumpAndSettle();
        final labels = tester.widgetList<Text>(
          find.descendant(
            of: find.byType(EditorHelpDialog),
            matching: find.byType(Text),
          ),
        );
        for (final text in labels) {
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          expect(text.maxLines, isNull);
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  for (final reduced in [true, false]) {
    testWidgets(
      'help route dismisses with keyboard, outside click and action (reduced=$reduced)',
      (tester) async {
        var completes = 0;
        await tester.pumpWidget(
          host(
            (context, _) => Center(
              child: TextButton(
                onPressed: () async {
                  await showEditorGlassDialog<void>(
                    context: context,
                    builder: (ctx) =>
                        buildPianoRollHelp(ctx, () => Navigator.pop(ctx)),
                  );
                  completes++;
                },
                child: const Text('Open guide'),
              ),
            ),
            reduced: reduced,
          ),
        );
        for (final method in ['keyboard', 'outside', 'action']) {
          await tester.tap(find.text('Open guide'));
          await tester.pumpAndSettle();
          expect(find.byType(EditorHelpDialog), findsOneWidget);
          if (method == 'keyboard') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else if (method == 'outside') {
            await tester.tapAt(const Offset(5, 5));
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          }
          await tester.pumpAndSettle();
          expect(find.byType(EditorHelpDialog), findsNothing);
        }
        expect(completes, 3);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
