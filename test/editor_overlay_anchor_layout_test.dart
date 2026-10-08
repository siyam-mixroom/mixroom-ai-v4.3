import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_overlay_anchor_layout.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

void main() {
  testWidgets('anchor refresh preserves reveal animation and keyboard focus', (
    tester,
  ) async {
    final anchor = GlobalKey();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    late StateSetter update;
    var width = 700.0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: 400,
                  child: Stack(
                    children: [
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: SizedBox(key: anchor, width: 40, height: 40),
                      ),
                      EditorOverlayAnchorLayout(
                        anchors: [anchor],
                        builder: (_) => Positioned(
                          right: 0,
                          top: 100,
                          width: 200,
                          child: EditorPopupReveal(
                            compactMotion: true,
                            child: TextField(focusNode: focus),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    focus.requestFocus();
    await tester.pump(const Duration(milliseconds: 80));
    final animation = tester
        .widget<GlassMaterializeTransition>(
          find.byType(GlassMaterializeTransition),
        )
        .animation;
    expect(animation.value, closeTo(0.5, 0.01));
    update(() => width = 360);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final refreshed = tester
        .widget<GlassMaterializeTransition>(
          find.byType(GlassMaterializeTransition),
        )
        .animation;
    expect(identical(animation, refreshed), isTrue);
    expect(refreshed.value, greaterThan(0.5));
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'Still focused');
    await tester.pump(const Duration(milliseconds: 80));
    expect(refreshed.value, 1);
    expect(find.text('Still focused'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('popup follows current anchor after resize and panel movement', (
    tester,
  ) async {
    final anchor = GlobalKey();
    late StateSetter update;
    var width = 700.0;
    var rightInset = 0.0;
    var active = true;
    var builds = 0;
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SizedBox(
                  width: width,
                  height: 400,
                  child: Stack(
                    children: [
                      Positioned(
                        right: rightInset,
                        bottom: 0,
                        child: SizedBox(key: anchor, width: 40, height: 40),
                      ),
                      EditorOverlayAnchorLayout(
                        anchors: [anchor],
                        active: active,
                        builder: (_) {
                          builds++;
                          final box = anchor.currentContext?.findRenderObject();
                          final right = box is RenderBox && box.hasSize
                              ? box.localToGlobal(Offset(box.size.width, 0)).dx
                              : width;
                          return Positioned(
                            left: right - 200,
                            top: 100,
                            child: SizedBox(
                              key: const ValueKey('popup'),
                              width: 200,
                              child: TextButton(
                                onPressed: () => calls++,
                                child: const Text('Close'),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    void aligned() => expect(
      tester.getRect(find.byKey(const ValueKey('popup'))).right,
      tester.getRect(find.byKey(anchor)).right,
    );
    aligned();
    update(() => width = 360);
    await tester.pumpAndSettle();
    aligned();
    update(() => rightInset = 80);
    await tester.pumpAndSettle();
    aligned();
    await tester.tap(find.text('Close'));
    expect(calls, 1);
    final settled = builds;
    await tester.pump(const Duration(seconds: 1));
    expect(builds, settled, reason: 'Anchors must not poll while idle');
    update(() => active = false);
    await tester.pumpAndSettle();
    update(() {
      active = true;
      width = 650;
    });
    await tester.pumpAndSettle();
    aligned();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing an overlay with a pending anchor refresh is safe', (
    tester,
  ) async {
    final anchor = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: EditorOverlayAnchorLayout(
          anchors: [anchor],
          builder: (_) => SizedBox(key: anchor, width: 40, height: 40),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
