import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/system_safe_viewport.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

void main() {
  Future<void> mount(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.iOS,
    Size size = const Size(1024, 768),
    EdgeInsets padding = const EdgeInsets.only(top: 24, bottom: 20),
    EdgeInsets keyboard = EdgeInsets.zero,
    required Widget home,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQueryData(
            size: size,
            padding: padding,
            viewPadding: const EdgeInsets.only(top: 24, bottom: 20),
            viewInsets: keyboard,
          ),
          child: MixroomSystemSafeViewport(child: child!),
        ),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('iOS system chrome shows the app backdrop without a navy strip', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(390, 844),
      home: const Scaffold(body: SizedBox.expand(key: ValueKey('page'))),
    );
    expect(
      tester.getRect(find.byType(MixroomFigmaHomeBackground)),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    expect(tester.getTopLeft(find.byKey(const ValueKey('page'))).dy, 24);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox && widget.color == const Color(0xFF070B1C),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1024, 768), const Size(390, 844)]) {
    testWidgets('all iOS routes consume system top inset once at $size', (
      tester,
    ) async {
      final nav = GlobalKey<NavigatorState>();
      MediaQueryData? pageMedia;
      Widget page(String name) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Builder(
            builder: (context) {
              pageMedia = MediaQuery.of(context);
              return SizedBox.expand(key: ValueKey(name));
            },
          ),
        ),
      );
      await mount(
        tester,
        size: size,
        home: Navigator(
          key: nav,
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => page('library')),
        ),
      );
      expect(tester.getTopLeft(find.byKey(const ValueKey('library'))).dy, 24);
      expect(pageMedia!.padding.top, 0);
      expect(pageMedia!.viewPadding.top, 0);
      expect(pageMedia!.padding.bottom, 20);
      expect(pageMedia!.size, Size(size.width, size.height - 24));
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => page('editor')),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('editor'))).dy, 24);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('library'))).dy, 24);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('side cutouts and keyboard retain local overlay coordinates', (
    tester,
  ) async {
    MediaQueryData? pageMedia;
    Rect? anchor;
    const anchorKey = ValueKey('anchor');
    await mount(
      tester,
      padding: const EdgeInsets.fromLTRB(30, 24, 30, 0),
      keyboard: const EdgeInsets.only(bottom: 300),
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Builder(
          builder: (context) {
            pageMedia = MediaQuery.of(context);
            return Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                key: anchorKey,
                width: 48,
                height: 48,
                child: TextButton(
                  onPressed: () {
                    final overlay = Overlay.of(context);
                    final box = tester.renderObject<RenderBox>(
                      find.byKey(anchorKey),
                    );
                    final origin = box.localToGlobal(
                      Offset.zero,
                      ancestor: overlay.context.findRenderObject(),
                    );
                    anchor = origin & box.size;
                    late OverlayEntry entry;
                    entry = OverlayEntry(
                      builder: (_) => Positioned(
                        left: anchor!.left,
                        top: anchor!.bottom,
                        child: TextButton(
                          key: const ValueKey('menu'),
                          onPressed: () {
                            entry.remove();
                            entry.dispose();
                          },
                          child: const Text('Close'),
                        ),
                      ),
                    );
                    overlay.insert(entry);
                  },
                  child: const Text('Open'),
                ),
              ),
            );
          },
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(anchorKey));
    expect(rect.topLeft, const Offset(30, 24));
    expect(pageMedia!.size, const Size(964, 744));
    expect(pageMedia!.padding, EdgeInsets.zero);
    expect(pageMedia!.viewInsets.bottom, 300);
    expect(pageMedia!.viewPadding.bottom, 20);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.byKey(const ValueKey('menu')));
    expect(menu.left, rect.left);
    expect(menu.top, rect.bottom);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('status inset changes do not leave stale viewport geometry', (
    tester,
  ) async {
    final inset = ValueNotifier<double>(24);
    addTearDown(inset.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: inset,
          builder: (context, value, _) => MediaQuery(
            data: MediaQueryData(
              size: const Size(800, 600),
              padding: EdgeInsets.only(top: value),
              viewPadding: EdgeInsets.only(top: value),
            ),
            child: MixroomSystemSafeViewport(child: child!),
          ),
        ),
        home: const SizedBox.expand(key: ValueKey('page')),
      ),
    );
    for (final value in [24.0, 44.0, 0.0]) {
      inset.value = value;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('page'))).dy, value);
    }
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('non-iOS geometry is unchanged on $platform', (tester) async {
      await mount(
        tester,
        platform: platform,
        home: const SizedBox.expand(key: ValueKey('page')),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('page'))),
        const Rect.fromLTWH(0, 0, 1024, 768),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
