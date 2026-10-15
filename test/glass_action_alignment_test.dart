import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';

void main() {
  setUpAll(() async {
    await (FontLoader('Pretendard')
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
          ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf')))
        .load();
  });

  for (final kind in ['account', 'feedback', 'editor', 'panel']) {
    Widget action(Widget label) => switch (kind) {
      'account' => AccountGlassAction(onPressed: () {}, child: label),
      'feedback' => MixroomFeedbackAction(onPressed: () {}, child: label),
      'panel' => EditorPanelAction(label: 'Action', onTap: () {}, child: label),
      _ => EditorPopupButton(onPressed: () {}, child: label),
    };
    testWidgets('$kind centers non-text content in a taller action', (
      tester,
    ) async {
      const contentKey = Key('button-content');
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 240,
              height: 64,
              child: action(
                const SizedBox(key: contentKey, width: 20, height: 20),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        (tester.getCenter(find.byKey(contentKey)) - const Offset(400, 300))
            .distance,
        lessThan(.01),
      );
      expect(tester.takeException(), isNull);
    });
    for (final scale in [1.0, 1.6, 2.0]) {
      testWidgets('$kind centers font metrics at $scale text scale', (
        tester,
      ) async {
        final capture = GlobalKey();
        await tester.binding.setSurfaceSize(const Size(600, 560));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                backgroundColor: const Color(0xFF172534),
                body: Center(
                  child: SizedBox(
                    width: 280,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final label in ['Cancel', 'Approve', '취소', '승인'])
                          Padding(
                            padding: const EdgeInsets.all(4),
                            child: action(Text(label)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final label in ['Cancel', 'Approve', '취소', '승인']) {
          final text = find.text(label);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final button = find.ancestor(
            of: text,
            matching: find.byWidgetPredicate(
              (widget) => switch (kind) {
                'account' => widget is AccountGlassAction,
                'feedback' => widget is MixroomFeedbackAction,
                'panel' => widget is EditorPanelAction,
                _ => widget is EditorPopupButton,
              },
            ),
          );
          final bounds = tester.getRect(button);
          // Compare the actual baseline with the font's natural line box,
          // independent of the extra leading used for body copy.
          final natural = TextPainter(
            text: TextSpan(
              text: label,
              style: TextStyle(
                fontFamily: 'Pretendard',
                fontSize: kind == 'panel'
                    ? 12
                    : kind == 'editor'
                    ? 14
                    : 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            textDirection: TextDirection.ltr,
            textScaler: TextScaler.linear(scale),
          )..layout();
          final expectedBaseline =
              bounds.center.dy -
              natural.height / 2 +
              natural.computeLineMetrics().single.baseline;
          final baseline =
              paragraph.localToGlobal(Offset.zero).dy +
              paragraph.getDryBaseline(
                paragraph.constraints,
                TextBaseline.alphabetic,
              )!;
          expect(
            baseline,
            closeTo(expectedBaseline, .5),
            reason: '$kind $label',
          );
          expect(
            bounds.height,
            greaterThanOrEqualTo({'editor', 'panel'}.contains(kind) ? 44 : 48),
          );
          natural.dispose();
        }
        expect(tester.takeException(), isNull);
        final output = Platform.environment['GLASS_ACTION_ALIGNMENT_ARTIFACTS'];
        if (output != null) {
          await tester.runAsync(() async {
            final image =
                await (capture.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 2);
            try {
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory(output).create(recursive: true);
              await File('$output/$kind-$scale.png')
                  .writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
      });
    }
  }
}
