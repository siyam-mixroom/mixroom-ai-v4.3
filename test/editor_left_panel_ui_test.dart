import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_left_panel_ui.dart';

void main() {
  testWidgets('tablet scrollbar is clearer without enlarging its drag region', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: EditorLeftPanelScrollbar(
            width: 31,
            height: 500,
            centerX: EditorLeftPanelScrollbar.tabletCenterX,
            thumbTop: 10,
            thumbHeight: 100,
            trackWidth: EditorLeftPanelScrollbar.tabletVisualWidth,
            handleDiameter: EditorLeftPanelScrollbar.tabletVisualWidth,
          ),
        ),
      ),
    );
    final rail = tester.getRect(find.byType(EditorLeftPanelScrollbar));
    expect(rail.size, const Size(31, 500));
    for (final key in [
      'editor_left_scrollbar_track',
      'editor_left_scrollbar_thumb',
      'editor_left_scrollbar_top',
      'editor_left_scrollbar_bottom',
    ]) {
      final rect = tester.getRect(find.byKey(ValueKey(key)));
      expect(rect.width, 16);
      expect(rect.center.dx - rail.left, 16);
      expect(rect.left, greaterThanOrEqualTo(rail.left));
      expect(rect.right, lessThanOrEqualTo(rail.right));
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets('scrollbar has balanced lane padding and clears the loop ruler', (
    tester,
  ) async {
    const visualizerBottom = 60.0;
    const timelineTop =
        visualizerBottom + EditorTimelineScrollbar.desktopLaneHeight;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned(
                left: 272,
                right: 0,
                top: 12,
                height: 48,
                child: SizedBox(key: ValueKey('spacing-visualizer')),
              ),
              Positioned(
                left: 320,
                width: 12,
                height: 19,
                top:
                    timelineTop + EditorTimelineScrollbar.rulerPlayheadTopInset,
                child: const SizedBox(key: ValueKey('spacing-playhead')),
              ),
              Positioned(
                left: 272,
                right: 0,
                top: EditorTimelineScrollbar.overlayTop(timelineTop),
                height: EditorTimelineScrollbar.overlayHitHeight(22),
                child: EditorTimelineScrollbar(
                  thumbLeft: 10,
                  thumbWidth: 120,
                  endInset: 10,
                  hitHeight: EditorTimelineScrollbar.overlayHitHeight(22),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final bar = tester.getRect(
      find.byKey(const ValueKey('editor_horizontal_scrollbar_thumb')),
    );
    final visualizer = tester.getRect(
      find.byKey(const ValueKey('spacing-visualizer')),
    );
    final playhead = tester.getRect(
      find.byKey(const ValueKey('spacing-playhead')),
    );
    expect(bar.top - visualizer.bottom, 6);
    expect(timelineTop - bar.bottom, 6);
    expect(
      playhead.top - bar.bottom,
      EditorTimelineScrollbar.playheadClearance,
    );
    expect(bar.bottom, lessThan(timelineTop));
    expect(tester.takeException(), isNull);
  });
  testWidgets('scrollbar drag target does not intercept the playhead', (
    tester,
  ) async {
    var scrollbarDrags = 0;
    var playheadTaps = 0;
    const timelineTop = 72.0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 320,
                top:
                    timelineTop + EditorTimelineScrollbar.rulerPlayheadTopInset,
                width: 24,
                height: 20,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => playheadTaps++,
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: 272,
                right: 0,
                top: EditorTimelineScrollbar.overlayTop(timelineTop),
                height: EditorTimelineScrollbar.overlayHitHeight(22),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (_) => scrollbarDrags++,
                  child: EditorTimelineScrollbar(
                    thumbLeft: 10,
                    thumbWidth: 120,
                    endInset: 10,
                    hitHeight: EditorTimelineScrollbar.overlayHitHeight(22),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final bounds = tester.getRect(find.byType(EditorTimelineScrollbar));
    expect(
      bounds.bottom,
      lessThanOrEqualTo(
        timelineTop + EditorTimelineScrollbar.rulerPlayheadTopInset,
      ),
    );
    await tester.tapAt(
      Offset(
        332,
        timelineTop + EditorTimelineScrollbar.rulerPlayheadTopInset + 1,
      ),
    );
    expect(playheadTaps, 1);
    await tester.dragFrom(Offset(320, bounds.top + 4), const Offset(40, 0));
    expect(scrollbarDrags, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'horizontal scrollbar aligns with tempo and export inside its separate lane',
    (tester) async {
      for (final active in [false, true]) {
        for (final thumbWidth in [36.0, 120.0]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: [
                    Positioned(
                      left: 272,
                      right: 0,
                      top: EditorTimelineScrollbar.overlayTop(72),
                      child: EditorTimelineScrollbar(
                        thumbLeft: EditorTimelineScrollbar.endPadding,
                        thumbWidth: thumbWidth,
                        endInset: EditorTimelineScrollbar.endPadding,
                        trailingInset: EditorTimelineScrollbar.trailingPadding,
                        hitHeight: EditorTimelineScrollbar.overlayHitHeight(22),
                        active: active,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final track = find.byKey(
            const ValueKey('editor_horizontal_scrollbar_track'),
          );
          final thumb = find.byKey(
            const ValueKey('editor_horizontal_scrollbar_thumb'),
          );
          final start = find.byKey(
            const ValueKey('editor_horizontal_scrollbar_start'),
          );
          final end = find.byKey(
            const ValueKey('editor_horizontal_scrollbar_end'),
          );
          expect(tester.getSize(track), const Size(502, 10));
          expect(tester.getSize(thumb), Size(thumbWidth, 10));
          expect(tester.getRect(track).top, 56);
          expect(tester.getCenter(track).dy, 61);
          expect(tester.getCenter(thumb).dy, 61);
          expect(
            72 +
                EditorTimelineScrollbar.rulerPlayheadTopInset -
                tester.getRect(track).bottom,
            EditorTimelineScrollbar.playheadClearance,
          );
          expect(
            tester.getRect(find.byType(EditorTimelineScrollbar)).bottom,
            lessThanOrEqualTo(
              72 + EditorTimelineScrollbar.rulerPlayheadTopInset,
            ),
          );
          expect(tester.getRect(thumb).left, 282);
          expect(tester.getRect(track).left, 282);
          expect(tester.getRect(track).right, 784);
          expect(tester.getRect(find.byType(EditorTimelineScrollbar)).top, 50);
          expect(
            tester.getRect(find.byType(EditorTimelineScrollbar)).bottom,
            72,
          );
          expect(tester.getSize(start), const Size(10, 10));
          expect(tester.getSize(end), const Size(10, 10));
          expect(tester.getRect(start).left, tester.getRect(thumb).left);
          expect(tester.getRect(end).right, tester.getRect(thumb).right);
          final style =
              tester.widget<AnimatedContainer>(thumb).decoration
                  as BoxDecoration;
          expect(
            style.color,
            Color.fromRGBO(244, 244, 244, active ? .60 : .50),
          );
          expect(style.border, isNull);
          expect(style.boxShadow, isNull);
          expect(
            (tester.widget<DecoratedBox>(track).decoration as BoxDecoration)
                .color,
            EditorTimelineScrollbar.trackColor,
          );
          expect(
            (tester.widget<DecoratedBox>(track).decoration as BoxDecoration)
                .border,
            isNull,
          );
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('scrollbar upper hit area cannot start a toolbar drag', (
    tester,
  ) async {
    var toolbarDrags = 0;
    var scrollbarDrags = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 72 - EditorTimelineScrollbar.desktopLaneHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (_) => toolbarDrags++,
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: 272,
                right: 0,
                top: EditorTimelineScrollbar.overlayTop(72),
                height: 22,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (_) => scrollbarDrags++,
                  child: const EditorTimelineScrollbar(
                    thumbLeft: 10,
                    thumbWidth: 120,
                    endInset: 10,
                    hitHeight: 22,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final bounds = tester.getRect(find.byType(EditorTimelineScrollbar));
    // Exercise the invisible padding above the thumb, not only its center.
    await tester.dragFrom(
      Offset(bounds.left + 40, bounds.top + 1),
      const Offset(80, 0),
    );
    expect(scrollbarDrags, greaterThan(0));
    expect(toolbarDrags, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('horizontal rail disables animation for reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: SizedBox(
            width: 500,
            child: EditorTimelineScrollbar(
              thumbLeft: 10,
              thumbWidth: 36,
              endInset: 10,
              hitHeight: 22,
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<AnimatedContainer>(
            find.byKey(const ValueKey('editor_horizontal_scrollbar_thumb')),
          )
          .duration,
      Duration.zero,
    );
  });

  testWidgets('compact scrollbar keeps neutral tones and full drag area', (
    tester,
  ) async {
    for (final thumbHeight in [44.0, 320.0]) {
      for (final active in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: EditorLeftPanelScrollbar(
                  width: 31,
                  height: 500,
                  centerX: 13.5,
                  thumbTop: 40,
                  thumbHeight: thumbHeight,
                  active: active,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final track = find.byKey(const ValueKey('editor_left_scrollbar_track'));
        final thumb = find.byKey(const ValueKey('editor_left_scrollbar_thumb'));
        final top = find.byKey(const ValueKey('editor_left_scrollbar_top'));
        final bottom = find.byKey(
          const ValueKey('editor_left_scrollbar_bottom'),
        );
        expect(
          tester.getSize(find.byType(EditorLeftPanelScrollbar)),
          const Size(31, 500),
        );
        expect(tester.getSize(track), const Size(12, 500));
        expect(tester.getSize(thumb), Size(12, thumbHeight));
        expect(tester.getSize(top), const Size(12, 12));
        expect(tester.getSize(bottom), const Size(12, 12));
        expect(tester.getCenter(track).dx, tester.getCenter(thumb).dx);
        expect(tester.getTopLeft(thumb).dy - tester.getTopLeft(track).dy, 40);
        expect(tester.getTopLeft(top).dy, tester.getTopLeft(thumb).dy);
        expect(tester.getBottomLeft(bottom).dy, tester.getBottomLeft(thumb).dy);
        final trackStyle =
            tester.widget<DecoratedBox>(track).decoration as BoxDecoration;
        final thumbStyle =
            tester.widget<AnimatedContainer>(thumb).decoration as BoxDecoration;
        expect(trackStyle.color, const Color.fromRGBO(9, 9, 9, .30));
        expect(
          thumbStyle.color,
          Color.fromRGBO(244, 244, 244, active ? .60 : .50),
        );
        expect(thumbStyle.border, isNull);
        expect(thumbStyle.boxShadow, isNull);
        final handleStyle =
            tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: top,
                        matching: find.byType(DecoratedBox),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        expect(handleStyle.color, const Color(0xFFF4F4F4));
        expect(handleStyle.shape, BoxShape.circle);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
    'macOS scrollbar caps match its 12px shaft; horizontal stays 10px',
    (tester) async {
      for (final thumbHeight in [44.0, 320.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: EditorLeftPanelScrollbar(
                width: 31,
                height: 500,
                centerX: EditorLeftPanelScrollbar.macCenterX,
                thumbTop: 40,
                thumbHeight: thumbHeight,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rail = tester.getRect(find.byType(EditorLeftPanelScrollbar));
        final thumb = tester.getRect(
          find.byKey(const ValueKey('editor_left_scrollbar_thumb')),
        );
        expect(rail.size, const Size(31, 500));
        expect(thumb.size, Size(12, thumbHeight));
        expect(EditorTimelineScrollbar.visualHeight, 10);
        for (final edge in ['top', 'bottom']) {
          final cap = tester.getRect(
            find.byKey(ValueKey('editor_left_scrollbar_$edge')),
          );
          expect(cap.size, const Size(12, 12));
          expect(cap.width, EditorLeftPanelScrollbar.visualWidth);
          expect(
            cap.center.dx - rail.left,
            EditorLeftPanelScrollbar.macCenterX,
          );
          expect(cap.left, thumb.left);
          expect(cap.right, thumb.right);
          expect(cap.left, greaterThanOrEqualTo(rail.left));
          expect(cap.right, lessThanOrEqualTo(rail.right));
          expect(
            edge == 'top' ? cap.top : cap.bottom,
            edge == 'top' ? thumb.top : thumb.bottom,
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('scrollbar respects reduced motion', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: EditorLeftPanelScrollbar(
            width: 31,
            height: 500,
            centerX: 13.5,
            thumbTop: 0,
            thumbHeight: 100,
            active: true,
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<AnimatedContainer>(
            find.byKey(const ValueKey('editor_left_scrollbar_thumb')),
          )
          .duration,
      Duration.zero,
    );
  });

  test(
    'panel preserves Figma colors, effective opacity and gradient range',
    () {
      const gradient = EditorLeftPanelStyle.gradient;
      expect(gradient.colors, const [
        Color.fromRGBO(25, 94, 160, .40),
        Color.fromRGBO(244, 244, 244, .40),
      ]);
      expect((gradient.begin as Alignment).y, closeTo(2 * .48766 - 1, .00001));
      expect((gradient.end as Alignment).y, closeTo(2 * 1.3616 - 1, .00001));
      expect(EditorLeftPanelStyle.corners.topLeft, Radius.zero);
      expect(EditorLeftPanelStyle.corners.bottomLeft, Radius.zero);
      expect(EditorLeftPanelStyle.corners.topRight, const Radius.circular(34));
      expect(
        EditorLeftPanelStyle.corners.bottomRight,
        const Radius.circular(34),
      );
    },
  );

  testWidgets(
    'one static Standard glass backdrop keeps rail bounds and hit testing',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final size in [const Size(272, 720), const Size(156, 500)]) {
        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => taps++,
                          child: const ColoredBox(color: Colors.black),
                        ),
                      ),
                      EditorLeftPanelBackdrop(width: size.width),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final panel = find.byType(EditorLeftPanelBackdrop);
        expect(tester.getSize(panel), size);
        expect(find.byType(GlassContainer), findsOneWidget);
        final glass = tester.widget<GlassContainer>(
          find.byType(GlassContainer),
        );
        expect(glass.quality, GlassQuality.standard);
        expect(glass.useOwnLayer, isTrue);
        expect(glass.settings!.blur, 10);
        expect(glass.settings!.thickness, 20);
        expect(glass.settings!.lightIntensity, .80);
        expect(glass.settings!.glassColor, Colors.transparent);
        expect((glass.shape as LiquidRoundedRectangle).borderRadius, 34);
        final clip = tester.widget<ClipRRect>(find.byType(ClipRRect).first);
        expect(clip.borderRadius, EditorLeftPanelStyle.corners);
        await tester.tapAt(tester.getCenter(panel));
        await tester.pump();
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
