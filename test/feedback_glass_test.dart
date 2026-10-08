import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/screens/projects.dart' show showLoadingDialog;
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';

Future<BuildContext> host(
  WidgetTester tester, {
  Size size = const Size(1000, 800),
  double scale = 1,
  bool reduced = false,
  bool contrast = false,
  double keyboard = 0,
  bool resize = true,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
          highContrast: contrast,
          viewInsets: EdgeInsets.only(bottom: keyboard),
        ),
        child: child!,
      ),
      home: Scaffold(
        resizeToAvoidBottomInset: resize,
        body: Builder(
          builder: (ctx) {
            context = ctx;
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  return context;
}

void main() {
  testWidgets('upgrade dialog closes root popup from a nested navigator', (
    tester,
  ) async {
    final nestedKey = GlobalKey<NavigatorState>();
    late BuildContext nestedContext;
    var upgrades = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          key: nestedKey,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) {
              nestedContext = context;
              return const Scaffold(body: Text('Nested page'));
            },
          ),
        ),
      ),
    );
    final result = showAppUpgradeDialog(
      context: nestedContext,
      title: 'Upgrade',
      message: 'Choose a plan.',
      onUpgrade: () => upgrades++,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('View plans'));
    await tester.pumpAndSettle();
    await result;
    expect(upgrades, 1);
    expect(find.byType(MixroomShellDialog), findsNothing);
    expect(find.text('Nested page'), findsOneWidget);
    expect(nestedKey.currentState!.canPop(), isFalse);
  });

  setUpAll(() async {
    final fonts = FontLoader('Pretendard')
      ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
      ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
    await fonts.load();
  });
  testWidgets('render shared feedback on dark and blue backgrounds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final color in [const Color(0xFF090909), const Color(0xFF195EA0)]) {
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: boundaryKey,
            child: Scaffold(
              backgroundColor: color,
              body: Center(
                child: SizedBox(
                  width: 390,
                  child: MixroomFeedbackSurface(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Delete project?',
                          style: TextStyle(
                            fontFamily: 'Pretendard',
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFF4F4F4),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'This action cannot be undone.',
                          style: kMixroomFeedbackBodyStyle,
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: MixroomFeedbackAction(
                                onPressed: () {},
                                child: const Text('Cancel'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: MixroomFeedbackAction(
                                onPressed: () {},
                                color: kMixroomFeedbackDangerTint,
                                child: const Text('Delete'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final frame = await boundary.toImage();
        final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '/private/tmp/mixroom-feedback-${color == const Color(0xFF090909) ? 'dark' : 'blue'}.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        frame.dispose();
      });
    }
  });
  for (final tone in AppPopupTone.values) {
    testWidgets('toast $tone is glass, announces status and closes', (
      tester,
    ) async {
      final context = await host(tester);
      showAppSnackBar(
        context,
        'Status message',
        tone: tone,
        bottomClearance: 100,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final snack = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snack.duration, const Duration(seconds: 3));
      expect(snack.backgroundColor, Colors.transparent);
      expect((snack.shape! as OutlinedBorder).side, BorderSide.none);
      expect(snack.showCloseIcon, isFalse);
      expect((snack.margin! as EdgeInsets).bottom, 112);
      expect(
        tester.getSize(find.byType(MixroomFeedbackSurface)).width,
        lessThanOrEqualTo(420),
      );
      final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
      expect(glass.quality, PopupGlassMaterial.quality);
      expect(glass.settings!.glassColor, kMixroomFeedbackTint);
      expect(
        tester
            .widgetList<Semantics>(find.byType(Semantics))
            .any((widget) => widget.properties.liveRegion == true),
        isTrue,
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  testWidgets('toast respects keyboard in a non-resizing library', (
    tester,
  ) async {
    final context = await host(
      tester,
      size: const Size(390, 844),
      keyboard: 300,
      resize: false,
      scale: 2,
    );
    showAppSnackBar(
      context,
      'A longer message that wraps on a small display.',
      bottomClearance: 150,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      (tester.widget<SnackBar>(find.byType(SnackBar)).margin! as EdgeInsets)
          .bottom,
      316,
    );
    expect(tester.takeException(), isNull);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await tester.pumpAndSettle();
  });

  testWidgets('toast retains auto-dismiss duration', (tester) async {
    final context = await host(tester);
    showAppSnackBar(context, 'Done', duration: const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'shared notice body wraps at 200% text with one accessible close target',
    (tester) async {
      var dismissals = 0;
      await host(
        tester,
        size: const Size(390, 844),
        scale: 2,
        reduced: true,
        contrast: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(2),
              disableAnimations: true,
              highContrast: true,
            ),
            child: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: AppSnackBarContent(
                    message: 'Choose an available input device and channel before recording or monitoring.',
                    onClose: () => dismissals++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = tester.widget<Text>(
        find.text(
          'Choose an available input device and channel before recording or monitoring.',
        ),
      );
      expect(text.maxLines, isNull);
      expect(
        tester.getSize(find.byType(MixroomFeedbackSurface)).width,
        lessThanOrEqualTo(358),
      );
      expect(find.byType(IconButton), findsOneWidget);
      final close = find.byType(IconButton);
      expect(tester.getSize(close).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(close).height, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
      await tester.tap(close);
      expect(dismissals, 1);
    },
  );

  for (final size in [
    const Size(390, 844),
    const Size(800, 600),
    const Size(1194, 834),
  ]) {
    testWidgets('confirmation fits $size at 200% text and preserves result', (
      tester,
    ) async {
      final context = await host(
        tester,
        size: size,
        scale: 2,
        reduced: true,
        contrast: true,
      );
      final result = showAppConfirmDialog(
        context: context,
        title: 'Confirm action',
        message: 'A longer explanation of this action that must wrap clearly.',
        confirmLabel: 'Confirm',
        cancelLabel: 'Cancel',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      final buttons = tester.widgetList<GlassButton>(find.byType(GlassButton));
      expect(
        buttons.every((button) => button.quality == GlassQuality.standard),
        isTrue,
      );
      expect(buttons.every((button) => button.interactionScale == 1), isTrue);
      await tester.ensureVisible(find.text('Confirm'));
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(await result, isTrue);
    });
  }

  testWidgets('dialog cancellation and keyboard activation work', (
    tester,
  ) async {
    final context = await host(tester, reduced: true);
    final result = showAppConfirmDialog(
      context: context,
      title: 'Confirm',
      message: 'Continue?',
      cancelLabel: 'Cancel',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: MixroomFeedbackAction(
              onPressed: () => calls++,
              child: const Text('Action'),
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, 1);
  });

  testWidgets('blocking progress wraps and preserves dismissal rules', (
    tester,
  ) async {
    final context = await host(
      tester,
      size: const Size(390, 500),
      scale: 2,
      reduced: true,
    );
    final result = showLoadingDialog(
      context,
      message: 'Syncing a long project name to cloud…',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.getSize(find.byType(MixroomFeedbackSurface)).width,
      lessThanOrEqualTo(320),
    );
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pump();
    await result;
  });
}
