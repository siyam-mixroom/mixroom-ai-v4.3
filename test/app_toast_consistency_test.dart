import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

Future<BuildContext> host(
  WidgetTester tester, {
  double scale = 1,
  double keyboard = 0,
  Size size = const Size(1000, 800),
  bool resize = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late BuildContext result;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        snackBarTheme: kAppSnackBarTheme,
      ),
      builder: (_, child) => MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
          highContrast: true,
          viewInsets: EdgeInsets.only(bottom: keyboard),
        ),
        child: child!,
      ),
      home: Theme(
        data: ThemeData(
          brightness: Brightness.dark,
          snackBarTheme: kAppSnackBarTheme.copyWith(
            insetPadding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              resize ? 112 : keyboard + 112,
            ),
          ),
        ),
        child: Scaffold(
          resizeToAvoidBottomInset: resize,
          body: Builder(
            builder: (context) {
              result = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    ),
  );
  return result;
}

void main() {
  test('all app toast constructors use the shared factory', () {
    final raw = RegExp(r'(?<!\w)SnackBar\s*\(');
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      if (file.path == 'lib/helpers/app_popup.dart') continue;
      final source = file.readAsStringSync().replaceAll(
        RegExp(r'//[^\n]*'),
        '',
      );
      expect(raw.hasMatch(source), isFalse, reason: file.path);
    }
  });
  testWidgets(
    'AI-style reply is one shared glass surface above the editor dock',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final context = await host(tester);
      final controller = ScaffoldMessenger.of(context).showSnackBar(
        buildAppSnackBar(
          content: const Text(
            'Applied verified changes. Open chat for details.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(bar.duration, const Duration(seconds: 4));
      expect(bar.persist, isFalse);
      expect(bar.backgroundColor, Colors.transparent);
      expect(bar.showCloseIcon, isFalse);
      expect(find.byType(MixroomFeedbackSurface), findsOneWidget);
      final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
      expect(glass.quality, PopupGlassMaterial.quality);
      expect(glass.settings!.glassColor, kMixroomFeedbackTint);
      final rect = tester.getRect(find.byType(MixroomFeedbackSurface));
      expect(rect.width, lessThanOrEqualTo(420));
      expect(rect.bottom, lessThanOrEqualTo(800 - 112));
      expect(
        tester.getSemantics(find.byType(IconButton)).getSemanticsData().tooltip,
        'Close',
      );
      semantics.dispose();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(await controller.closed, SnackBarClosedReason.hide);
    },
  );
  for (final resize in [false, true]) {
    testWidgets(
      'long toast scrolls without clipping close/action above keyboard (resize=$resize)',
      (tester) async {
        final context = await host(
          tester,
          size: const Size(390, 844),
          scale: 2,
          keyboard: 280,
          resize: resize,
        );
        var calls = 0;
        ScaffoldMessenger.of(context).showSnackBar(
          buildAppSnackBar(
            content: Text(
              List.filled(40, 'Detailed status remains readable.').join(' '),
            ),
            action: SnackBarAction(label: 'Open', onPressed: () => calls++),
          ),
        );
        await tester.pumpAndSettle();
        final surface = tester.getRect(find.byType(MixroomFeedbackSurface));
        expect(surface.left, greaterThanOrEqualTo(16));
        expect(surface.right, lessThanOrEqualTo(390 - 16));
        expect(surface.bottom, lessThanOrEqualTo(844 - 280));
        final close = tester.getRect(find.byIcon(Icons.close_rounded));
        final action = tester.getRect(find.text('Open'));
        expect(surface.contains(close.center), isTrue);
        expect(surface.contains(action.center), isTrue);
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -200),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('queued durations and onVisible callbacks remain native', (
    tester,
  ) async {
    final context = await host(tester);
    var visible = 0;
    final messenger = ScaffoldMessenger.of(context);
    final first = messenger.showSnackBar(
      buildAppSnackBar(
        content: const Text('First'),
        duration: const Duration(milliseconds: 200),
        onVisible: () => visible++,
      ),
    );
    final second = messenger.showSnackBar(
      buildAppSnackBar(
        content: const Text('Second'),
        duration: const Duration(milliseconds: 300),
        onVisible: () => visible++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(await first.closed, SnackBarClosedReason.timeout);
    expect(find.text('Second'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(await second.closed, SnackBarClosedReason.timeout);
    expect(visible, 2);
  });
  testWidgets('action remains persistent and receives one native callback', (
    tester,
  ) async {
    final context = await host(tester);
    var calls = 0;
    final controller = ScaffoldMessenger.of(context).showSnackBar(
      buildAppSnackBar(
        content: const Text('Saved export'),
        duration: const Duration(milliseconds: 200),
        action: SnackBarAction(label: 'Open', onPressed: () => calls++),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Saved export'), findsOneWidget);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).persist, isTrue);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(await controller.closed, SnackBarClosedReason.action);
  });
}
