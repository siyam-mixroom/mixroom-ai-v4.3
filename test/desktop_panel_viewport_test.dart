import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/desktop_editor_prefs.dart';
import 'package:mixroom/widgets/desktop_panel_shell.dart';
import 'package:mixroom/widgets/editor_back_button.dart';

void main() {
  testWidgets('compact panel close target clears the corner resize handle', (
    tester,
  ) async {
    const layout = DesktopEditorWindowLayout(
      leftFraction: 0,
      topFraction: 0,
      widthFraction: 1,
      heightFraction: 1,
    );
    var closeCalls = 0;
    var resizeCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            DesktopPanelShell(
              availableBounds: const Rect.fromLTWH(40, 40, 520, 400),
              layout: layout,
              fullscreen: false,
              dragHandleHeight: 30,
              dragHandleRightInset: 260,
              // The compact Piano Roll header puts its close action here.
              // Match the production handle size rather than moving the icon.
              resizeCornerHandleSize: 20,
              onFullscreenChanged: (_) {},
              onLayoutChanged: (_) => resizeCalls++,
              child: SizedBox.expand(
                key: const ValueKey('compact-panel'),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                      child: Row(
                        children: [
                          const Spacer(),
                          GestureDetector(
                            key: const ValueKey('compact-close'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => closeCalls++,
                            child: const SizedBox(
                              width: 28,
                              height: 28,
                              child: Icon(Icons.close, size: 16),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Expanded(child: ColoredBox(color: Colors.blue)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final closeCenter = tester.getCenter(
      find.byKey(const ValueKey('compact-close')),
    );
    await tester.tapAt(closeCenter + const Offset(1, -1));
    expect(closeCalls, 1);
    expect(resizeCalls, 0);
    final before = tester.getRect(find.byKey(const ValueKey('compact-panel')));
    // The outer top-right corner must still resize in both dimensions.
    await tester.dragFrom(
      before.topRight + const Offset(3, -3),
      const Offset(-40, 30),
    );
    await tester.pump();
    final after = tester.getRect(find.byKey(const ValueKey('compact-panel')));
    expect(resizeCalls, 1);
    expect(after.width, lessThan(before.width));
    expect(after.height, lessThan(before.height));
    expect(closeCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'floating panels fit below the title strip after window resizing',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => false,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const layout = DesktopEditorWindowLayout(
        leftFraction: 1,
        topFraction: 1,
        widthFraction: .32,
        heightFraction: 1,
      );
      var layoutChanges = 0;
      var fullscreenChanges = 0;

      Future<void> show(Size size, {bool fullscreen = false}) async {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            home: EditorMacTitleBar(
              enabled: true,
              projectName: 'Viewport regression',
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final viewport = constraints.biggest;
                  return Stack(
                    children: [
                      const Positioned.fill(
                        child: SizedBox(key: ValueKey('panel-host')),
                      ),
                      DesktopPanelShell(
                        availableBounds: Rect.fromLTWH(
                          8,
                          8,
                          viewport.width - 16,
                          viewport.height - 16,
                        ),
                        layout: layout,
                        fullscreen: fullscreen,
                        minWidth: 360,
                        minHeight: 320,
                        onLayoutChanged: (_) => layoutChanges++,
                        onFullscreenChanged: (_) => fullscreenChanges++,
                        child: const SizedBox.expand(
                          key: ValueKey('panel-content'),
                          child: ColoredBox(color: Colors.blue),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
      }

      for (final size in [const Size(1360, 788), const Size(1180, 720)]) {
        await show(size);
        final host = tester.getRect(find.byKey(const ValueKey('panel-host')));
        final panel = tester.getRect(
          find.byKey(const ValueKey('panel-content')),
        );
        expect(host.top, EditorMacTitleBar.height);
        expect(host.bottom, size.height);
        expect(panel.left, greaterThanOrEqualTo(host.left + 8));
        expect(panel.right, lessThanOrEqualTo(host.right - 8));
        expect(panel.top, greaterThanOrEqualTo(host.top + 8));
        expect(panel.bottom, lessThanOrEqualTo(host.bottom - 8));
        expect(tester.takeException(), isNull);
      }
      await show(const Size(1180, 720), fullscreen: true);
      final host = tester.getRect(find.byKey(const ValueKey('panel-host')));
      final panel = tester.getRect(find.byKey(const ValueKey('panel-content')));
      expect(panel, host.deflate(8));
      // Window changes only reflow the saved layout, not overwrite it.
      expect(layoutChanges, 0);
      expect(fullscreenChanges, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
