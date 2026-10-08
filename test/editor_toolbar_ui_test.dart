import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'support/control_finders.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/tablet_daw_panel_layout.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';

void main() {
  testWidgets(
    'Magnet selected face matches its hover and action target with a centered icon',
    (tester) async {
      var taps = 0;
      const iconKey = ValueKey('aligned-magnet-icon');
      for (final height in [
        TabletDawPanelLayout.desktopEditingToolsRowHeight,
        48.0,
        72.0,
      ]) {
        for (final selected in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: EditorToolbarSegment(
                    label: 'Snap to grid',
                    onTap: () => taps++,
                    width: EditorToolbarStyle.macEmbeddedMagnetWidth,
                    height: height,
                    selected: selected,
                    radius: BorderRadius.circular(
                      EditorToolbarStyle.embeddedMagnetRadius,
                    ),
                    interactionRadius: EditorToolbarStyle.embeddedMagnetRadius,
                    contentInset: 3,
                    contentPadding: EditorToolbarStyle.embeddedMagnetPadding,
                    child: SvgPicture.asset(
                      EditorToolbarStyle.magnetAsset,
                      key: iconKey,
                      width: EditorToolbarStyle.magnetIconSize,
                      height: EditorToolbarStyle.magnetIconSize,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final segment = tester.getRect(find.byType(EditorToolbarSegment));
          final surface = find.descendant(
            of: find.descendant(
              of: find.byType(EditorToolbarSegment),
              matching: find.byType(AnimatedContainer),
            ),
            matching: find.byType(DecoratedBox),
          );
          for (final target in [find.byKey(iconKey), surface]) {
            expect(
              tester.getCenter(target).dx - segment.left,
              closeTo(segment.width / 2, .001),
            );
          }
          expect(segment.width, EditorToolbarStyle.macEmbeddedMagnetWidth);
          expect(segment.width, 44);
          final face = tester.getRect(surface);
          expect((face.topLeft - segment.topLeft).distance, lessThan(.001));
          expect(
            (face.bottomRight - segment.bottomRight).distance,
            lessThan(.001),
          );
          final button = tester.widget<GlassButton>(find.byType(GlassButton));
          expect(button.width, closeTo(face.width, .001));
          expect(button.height, closeTo(face.height, .001));
          expect(
            (button.shape as LiquidRoundedRectangle).borderRadius,
            EditorToolbarStyle.embeddedMagnetRadius,
          );
          expect(tester.getSize(find.byKey(iconKey)), const Size(17, 17));
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: segment.center);
          await mouse.moveTo(segment.center);
          await tester.pumpAndSettle();
          final hoveredFace = tester.getRect(surface);
          expect(
            (hoveredFace.topLeft - segment.topLeft).distance,
            lessThan(.001),
          );
          expect(
            (hoveredFace.bottomRight - segment.bottomRight).distance,
            lessThan(.001),
          );
          await mouse.removePointer();
          await tester.pumpAndSettle();
          for (final point in [
            Offset(segment.left + 1, segment.center.dy),
            Offset(segment.right - 1, segment.center.dy),
            Offset(segment.center.dx, segment.top + 1),
            Offset(segment.center.dx, segment.bottom - 1),
            segment.center,
          ]) {
            final before = taps;
            await tester.tapAt(point);
            await tester.pumpAndSettle();
            expect(taps, before + 1);
          }
          final before = taps;
          await tester.tapAt(Offset(segment.right + 1, segment.center.dy));
          await tester.pumpAndSettle();
          expect(taps, before);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('Magnet divider separates its aligned target from Select', (
    tester,
  ) async {
    var magnetTaps = 0;
    var selectTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Row(
              children: [
                EditorToolbarSegment(
                  label: 'Snap to grid',
                  onTap: () => magnetTaps++,
                  width: EditorToolbarStyle.macEmbeddedMagnetWidth,
                  height: 35.5,
                  selected: true,
                  radius: BorderRadius.circular(
                    EditorToolbarStyle.embeddedMagnetRadius,
                  ),
                  interactionRadius: EditorToolbarStyle.embeddedMagnetRadius,
                  contentPadding: EditorToolbarStyle.embeddedMagnetPadding,
                  child: const Icon(Icons.grid_on, size: 17),
                ),
                const EditorEditingToolsDivider(rowHeight: 35.5),
                EditorToolbarSegment(
                  label: 'Timeline tool',
                  onTap: () => selectTaps++,
                  width: 179,
                  height: 35.5,
                  child: const Text('Select'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final divider = tester.getRect(find.byType(EditorEditingToolsDivider));
    expect(divider.left, 44);
    await tester.tapAt(Offset(divider.left - 1, divider.center.dy));
    await tester.pumpAndSettle();
    expect(magnetTaps, 1);
    expect(selectTaps, 0);
    await tester.tapAt(Offset(divider.right + 1, divider.center.dy));
    await tester.pumpAndSettle();
    expect(magnetTaps, 1);
    expect(selectTaps, 1);
    expect(tester.takeException(), isNull);
  });

  test('Magnet selection keeps matching its target when the row grows', () {
    for (final height in [35.5, 48.0, 72.0]) {
      const padding = EditorToolbarStyle.embeddedMagnetPadding;
      final width =
          EditorToolbarStyle.macEmbeddedMagnetWidth - padding.horizontal;
      expect(width, EditorToolbarStyle.macEmbeddedMagnetWidth);
      expect(height - padding.vertical, height);
      expect(padding, EdgeInsets.zero);
    }
  });

  test(
    'Export highlight follows visible UI rather than remembered export state',
    () {
      for (final sheetOpen in [false, true]) {
        for (final panelVisible in [false, true]) {
          for (final exportPanelSelected in [false, true]) {
            for (final exporting in [false, true]) {
              expect(
                EditorToolbarStyle.exportControlSelected(
                  sheetOpen: sheetOpen,
                  panelVisible: panelVisible,
                  exportPanelSelected: exportPanelSelected,
                  exporting: exporting,
                ),
                sheetOpen ||
                    (panelVisible && (exportPanelSelected || exporting)),
              );
            }
          }
        }
      }
    },
  );
  testWidgets('closing Export restores its neutral glass and icon', (
    tester,
  ) async {
    var open = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                EditorToolbarCircle(
                  label: 'Export',
                  identifier: 'daw.export',
                  selected: EditorToolbarStyle.exportControlSelected(
                    sheetOpen: false,
                    panelVisible: open,
                    exportPanelSelected: true,
                    exporting: false,
                  ),
                  onTap: () => setState(() => open = !open),
                  child: const Icon(Icons.ios_share),
                ),
                if (open)
                  TextButton(
                    onPressed: () => setState(() => open = false),
                    child: const Text('Close export'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditorToolbarCircle>(find.byType(EditorToolbarCircle))
          .selected,
      isTrue,
    );
    expect(find.byType(ColorFiltered), findsOneWidget);
    final selectedFace = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(EditorToolbarCircle),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (selectedFace.decoration! as BoxDecoration).color,
      EditorToolbarStyle.foreground.withValues(
        alpha: EditorToolbarStyle.selectedTint,
      ),
    );
    expect((selectedFace.decoration! as BoxDecoration).shape, BoxShape.circle);
    await tester.tap(find.text('Close export'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditorToolbarCircle>(find.byType(EditorToolbarCircle))
          .selected,
      isFalse,
    );
    expect(find.byType(ColorFiltered), findsNothing);
    expect(
      (tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: find.byType(EditorToolbarCircle),
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration)
          .color,
      Colors.transparent,
    );
    expect(
      tester.widget<GlassButton>(find.byType(GlassButton)).settings!.glassColor,
      EditorToolbarStyle.mainGlassColor,
    );
  });
  testWidgets(
    'Tools keep balanced insets and readable grid space across rail sizes',
    (tester) async {
      for (final macOS in [true, false]) {
        for (final railWidth in [272.0, 212.0]) {
          for (final fullscreen in [false, true]) {
            final leadingInset = macOS ? 2.0 : 12.0;
            final nativeSlot = macOS && !fullscreen
                ? EditorToolbarStyle.macNativeControlSlotWidth
                : 0.0;
            final availableHeaderWidth = railWidth - 12 - nativeSlot;
            final trailingInset = !macOS && availableHeaderWidth >= 236
                ? 10.0
                : 0.0;
            final gridWidth = EditorToolbarStyle.embeddedGridWidth(
              railWidth: railWidth,
              macOS: macOS,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: railWidth,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              SizedBox(width: leadingInset + nativeSlot),
                              EditorProjectHeader(
                                title: 'Project',
                                backLabel: 'Back',
                                settingsLabel: 'Settings',
                                onBack: () {},
                                onSettings: () {},
                                width: availableHeaderWidth - trailingInset,
                                height: 48,
                                macOS: macOS,
                              ),
                            ],
                          ),
                          SizedBox(
                            height: 35.5,
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: macOS
                                    ? EditorToolbarStyle.macEmbeddedToolsInset
                                    : 0,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: macOS
                                        ? EditorToolbarStyle
                                              .macEmbeddedMagnetWidth
                                        : 44,
                                  ),
                                  const EditorEditingToolsDivider(
                                    rowHeight: 35.5,
                                  ),
                                  const Expanded(child: SizedBox()),
                                  const EditorEditingToolsDivider(
                                    rowHeight: 35.5,
                                  ),
                                  SizedBox(width: gridWidth),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            final settingsDivider = find
                .descendant(
                  of: find.byType(EditorProjectHeader),
                  matching: find.byType(EditorToolbarDivider),
                )
                .last;
            final gridDivider = find.byType(EditorEditingToolsDivider).last;
            if (macOS) {
              expect(gridWidth, EditorToolbarStyle.projectActionWidth);
              expect(
                tester.getRect(gridDivider).right + gridWidth,
                closeTo(
                  railWidth - EditorToolbarStyle.macEmbeddedToolsInset,
                  .001,
                ),
              );
            } else {
              expect(
                tester.getCenter(gridDivider).dx,
                closeTo(tester.getCenter(settingsDivider).dx, .001),
              );
            }
            if (macOS && !fullscreen) {
              final header = tester.getRect(find.byType(EditorProjectHeader));
              final magnetDivider = find
                  .byType(EditorEditingToolsDivider)
                  .first;
              expect(
                tester.getTopLeft(magnetDivider).dx,
                EditorToolbarStyle.macEmbeddedToolsInset +
                    EditorToolbarStyle.macEmbeddedMagnetWidth,
              );
              // Native buttons occupy x=12..28; both outer clearances are 10px.
              expect(header.left - 28, 10);
              expect(railWidth - header.right, 10);
            }
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );

  testWidgets(
    'visualizer uses one Standard glass surface without changing geometry',
    (tester) async {
      for (final width in [24.0, 72.0, 350.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  height: 48,
                  child: const EditorVisualizerSurface(child: CustomPaint()),
                ),
              ),
            ),
          ),
        );
        final surface = find.byType(EditorVisualizerSurface);
        final glass = tester.widget<GlassContainer>(
          find.descendant(of: surface, matching: find.byType(GlassContainer)),
        );
        expect(glass.quality, GlassQuality.standard);
        expect(glass.settings!.glassColor, EditorToolbarStyle.mainGlassColor);
        expect(
          tester
              .widget<EditorToolbarSurface>(
                find.descendant(
                  of: surface,
                  matching: find.byType(EditorToolbarSurface),
                ),
              )
              .radius,
          14,
        );
        expect(tester.getSize(surface), Size(width, 48));
        expect(tester.getSize(find.byType(CustomPaint).last), Size(width, 48));
        expect(
          find.descendant(of: surface, matching: find.byType(RepaintBoundary)),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'visualizer glass preserves tap hold and secondary-click targets',
    (tester) async {
      var taps = 0;
      var holds = 0;
      var secondary = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 48,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                  onLongPress: () => holds++,
                  onSecondaryTap: () => secondary++,
                  child: const EditorVisualizerSurface(child: CustomPaint()),
                ),
              ),
            ),
          ),
        ),
      );
      final surface = find.byType(EditorVisualizerSurface);
      final center = tester.getCenter(surface);
      await tester.tapAt(center);
      await tester.longPressAt(center);
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect([taps, holds, secondary], [1, 1, 1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tempo and analyzer fill the toolbar at responsive widths', (
    tester,
  ) async {
    for (final width in [730.0, 571.0, 520.0, 438.0, 350.0, 200.0]) {
      var analyzerTaps = 0;
      var tempoTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: EditorToolbarMonitorGroup(
                compactTablet: false,
                height: 48,
                analyzer: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => analyzerTaps++,
                  child: const CustomPaint(),
                ),
                tempoBuilder: (_, w) => SizedBox(
                  width: w,
                  height: 48,
                  child: TextButton(
                    onPressed: () => tempoTaps++,
                    child: const Text('BPM / Time / Key'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final analyzer = find.byKey(const ValueKey('editor_top_analyzer_slot'));
      final tempo = find.byKey(const ValueKey('editor_top_tempo_slot'));
      final compact = width < 376;
      final tempoWidth = width < 220
          ? width
          : compact
          ? 220.0
          : 292.0;
      expect(tester.getSize(tempo), Size(tempoWidth, 48));
      if (width >= 250) {
        final gap = compact ? 6.0 : 12.0;
        expect(tester.getSize(analyzer), Size(width - tempoWidth - gap, 48));
        expect(tester.getRect(analyzer).right, width);
        expect(
          tester.getRect(analyzer).left - tester.getRect(tempo).right,
          gap,
        );
        expect(tester.getCenter(analyzer).dy, tester.getCenter(tempo).dy);
        expect(tester.getSize(find.byType(CustomPaint).last).height, 48);
        await tester.tapAt(tester.getCenter(analyzer));
        expect(analyzerTaps, 1);
      } else {
        expect(analyzer, findsNothing);
      }
      await tester.tap(find.text('BPM / Time / Key'));
      expect(tempoTaps, 1);
      expect(tester.takeException(), isNull);
    }
  });

  test('Export preserves pre-branch responsive dimensions', () {
    for (final entry in <double, double>{
      1180: 42,
      1360: 45.36,
      1600: 48.72,
      1900: 52.92,
    }.entries) {
      expect(
        EditorToolbarStyle.actionSize(width: entry.key, desktop: true),
        closeTo(entry.value, .001),
      );
    }
    expect(EditorToolbarStyle.actionSize(width: 1024, desktop: false), 46);
    expect(EditorToolbarStyle.exportIconSize, 16);
  });

  testWidgets('Export glass does not enlarge its original footprint', (
    tester,
  ) async {
    for (final size in [42.0, 45.36, 48.0, 52.92]) {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EditorToolbarCircle(
                label: 'Export',
                size: size,
                hitSize: size,
                onTap: () => taps++,
                child: const Icon(
                  Icons.ios_share,
                  size: EditorToolbarStyle.exportIconSize,
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(EditorToolbarCircle)),
        Size(size, size),
      );
      expect(tester.getSize(find.byType(GlassButton)), Size(size, size));
      expect(
        (tester.getCenter(find.byType(GlassButton)) -
                tester.getCenter(find.byType(Icon)))
            .distance,
        lessThan(.001),
      );
      await tester.tap(find.byType(GlassButton));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'embedded tools share the rail backdrop and remain aligned and actionable',
    (tester) async {
      for (final size in [
        const Size(272, TabletDawPanelLayout.desktopEditingToolsRowHeight),
        const Size(212, 40),
      ]) {
        final inset = size.width == 272
            ? EditorToolbarStyle.macEmbeddedToolsInset
            : 0.0;
        final widths = [
          size.width == 272
              ? EditorToolbarStyle.macEmbeddedMagnetWidth
              : TabletDawPanelLayout.topControlMagnetWidth(size.width - 2),
          size.width -
              inset * 2 -
              2 -
              (size.width == 272
                  ? EditorToolbarStyle.macEmbeddedMagnetWidth
                  : TabletDawPanelLayout.topControlMagnetWidth(
                      size.width - 2,
                    )) -
              EditorToolbarStyle.embeddedGridWidth(
                railWidth: size.width,
                macOS: size.width == 272,
              ),
          EditorToolbarStyle.embeddedGridWidth(
            railWidth: size.width,
            macOS: size.width == 272,
          ),
        ];
        final taps = [0, 0, 0];
        expect(widths[2], 48);
        expect(
          widths[0],
          size.width == 272
              ? EditorToolbarStyle.macEmbeddedMagnetWidth
              : closeTo((size.width - 4) * .16, .001),
        );
        expect(widths[2], greaterThanOrEqualTo(48));
        expect(widths[1], greaterThanOrEqualTo(100));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: EditorEditingToolsSurface(
                    embedded: true,
                    height: size.height,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      child: Row(
                        children: [
                          for (var i = 0; i < 3; i++) ...[
                            if (i != 0)
                              EditorEditingToolsDivider(rowHeight: size.height),
                            EditorToolbarSegment(
                              key: ValueKey('tool-$i'),
                              label: [
                                'Snap to grid',
                                'Timeline tool',
                                'Quantize',
                              ][i],
                              onTap: () => taps[i]++,
                              width: widths[i],
                              height: size.height,
                              selected: i == 0,
                              radius: BorderRadius.circular(3),
                              interactionRadius: 0,
                              contentInset: 3,
                              child: Text(['Magnet', 'Select', '1/4'][i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(EditorToolbarSurface), findsNothing);
        expect(find.byType(GlassContainer), findsNothing);
        expect(find.byType(ClipRect), findsWidgets);
        expect(tester.getSize(find.byType(EditorEditingToolsSurface)), size);
        expect(find.byType(EditorEditingToolsDivider), findsNWidgets(2));
        for (final element
            in find.byType(EditorEditingToolsDivider).evaluate()) {
          final divider = find.byWidget(element.widget);
          expect(tester.getSize(divider).width, 1);
          expect(tester.getSize(divider).height, lessThan(size.height));
          expect(
            tester.getCenter(divider).dy,
            tester.getCenter(find.byType(EditorEditingToolsSurface)).dy,
          );
        }
        // Only the two internal segment separators remain; no outer boundary
        // may add a divider before Magnet or after Grid.
        for (final decoration in tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(EditorEditingToolsSurface),
            matching: find.byType(DecoratedBox),
          ),
        )) {
          final style = decoration.decoration;
          if (style is BoxDecoration) expect(style.border, isNull);
        }
        final fills = tester
            .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
            .toList();
        expect(
          (fills.first.decoration as BoxDecoration).color,
          const Color.fromRGBO(244, 244, 244, .80),
        );
        for (var i = 0; i < 3; i++) {
          final target = find.byKey(ValueKey('tool-$i'));
          expect(tester.getSize(target), Size(widths[i], size.height));
          expect(
            tester.getCenter(target).dy,
            tester.getCenter(find.byType(EditorEditingToolsSurface)).dy,
          );
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
        expect(taps, [1, 1, 1]);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets('Magnet has no individual boundary in either toggle state', (
    tester,
  ) async {
    var taps = 0;
    for (final selected in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EditorToolbarSegment(
                label: 'Snap to grid',
                onTap: () => taps++,
                width: 43,
                height: 46,
                selected: selected,
                radius: BorderRadius.circular(3),
                interactionRadius: 0,
                contentInset: 3,
                child: const Icon(Icons.grid_on, size: 17),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fill = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      final decoration = fill.decoration as BoxDecoration;
      expect(
        decoration.color,
        selected
            ? const Color.fromRGBO(244, 244, 244, .80)
            : Colors.transparent,
      );
      expect(decoration.border, isNull);
      expect(fill.margin, const EdgeInsets.all(3));
      expect(
        tester.getSize(find.byType(EditorToolbarSegment)),
        const Size(43, 46),
      );
      expect(find.byType(GlassContainer), findsNothing);
      await tester.tap(controlWithLabel('Snap to grid'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(taps, 2);
  });

  testWidgets('tempo keeps pre-branch dimensions and typography with glass', (
    tester,
  ) async {
    for (final compact in [false, true]) {
      final width = TabletDawPanelLayout.topBarTempoPillWidth(
        compactTablet: compact,
      );
      final widths = compact ? [56.0, 94.0, 68.0] : [78.0, 118.0, 84.0];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EditorToolbarAction(
                label: 'Tempo and time settings',
                onTap: () {},
                width: width,
                height: 48,
                radius: 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i != 0) const SizedBox(width: 1, height: 34),
                      EditorToolbarValue(
                        primary: ['120', '00:00:00', 'No key'][i],
                        secondary: ['BPM', '00:09:00', '4/4'][i],
                        width: widths[i],
                        primarySize: i == 1 ? 17 : 16,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(EditorToolbarAction)),
        Size(compact ? 220 : 292, 48),
      );
      final values = find.byType(EditorToolbarValue);
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(values.at(i)), Size(widths[i], 48));
      }
      expect(tester.widget<Text>(find.text('120')).style!.fontSize, 16);
      expect(tester.widget<Text>(find.text('00:00:00')).style!.fontSize, 17);
      expect(tester.widget<Text>(find.text('BPM')).style!.fontSize, 10.5);
      expect(
        tester.widget<Text>(find.text('120')).style!.fontWeight,
        FontWeight.w800,
      );
      expect(
        tester.widget<Text>(find.text('BPM')).style!.fontWeight,
        FontWeight.w600,
      );
      expect(
        tester.widget<GlassButton>(find.byType(GlassButton)).quality,
        GlassQuality.standard,
      );
      expect(tester.takeException(), isNull);
    }
  });

  test('panel tabs keep pre-branch responsive width and gaps', () {
    expect(
      TabletDawPanelLayout.rightPanelHeaderSelectorWidth(
        panelWidth: 326,
        compact: false,
      ),
      248,
    );
    expect(
      TabletDawPanelLayout.rightPanelHeaderSelectorWidth(
        panelWidth: 156,
        compact: true,
      ),
      82,
    );
    expect(TabletDawPanelLayout.rightPanelHeaderGap(compact: false), 10);
    expect(TabletDawPanelLayout.rightPanelHeaderGap(compact: true), 6);
    expect(TabletDawPanelLayout.topBarProjectGap, 10);
    expect(TabletDawPanelLayout.topBarTrailingGap, 6.4);
  });
  testWidgets(
    'project header groups Back, title and Settings in one glass pill',
    (tester) async {
      var backs = 0;
      var settings = 0;
      const title = 'Untitled Project #164';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EditorProjectHeader(
                title: title,
                backLabel: 'Back',
                settingsLabel: 'Project Settings',
                onBack: () => backs++,
                onSettings: () => settings++,
                width: 224,
                height: 48,
                macOS: true,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(EditorToolbarSurface), findsOneWidget);
      expect(find.byType(EditorToolbarDivider), findsNWidgets(2));
      final buttons = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .toList();
      expect(buttons.map((button) => button.label), [
        'Back',
        'Project Settings',
      ]);
      expect(
        buttons.every((button) => button.style == GlassButtonStyle.transparent),
        isTrue,
      );
      expect(buttons.every((button) => button.width == 48), isTrue);
      expect(
        tester.getSize(find.byType(EditorProjectHeader)),
        const Size(224, 48),
      );
      final backRect = tester.getRect(controlWithLabel('Back'));
      final titleRect = tester.getRect(find.text(title));
      final settingsRect = tester.getRect(controlWithLabel('Project Settings'));
      expect(backRect.size, const Size(48, 48));
      expect(settingsRect.size, backRect.size);
      final pillRect = tester.getRect(find.byType(EditorProjectHeader));
      expect(backRect.left, pillRect.left);
      expect(settingsRect.right, pillRect.right);
      expect(backRect.right, lessThan(titleRect.left));
      expect(titleRect.right, lessThan(settingsRect.left));
      expect(backRect.center.dy, settingsRect.center.dy);
      final backIcon = tester.getRect(
        find.byKey(const ValueKey('editor_project_back_icon')),
      );
      expect(backIcon.size, const Size(10, 18));
      expect(backIcon.center.dx, closeTo(backRect.center.dx - 4, .001));
      expect(backIcon.center.dy, closeTo(backRect.center.dy, .001));
      expect(controlWithLabel(title), findsOneWidget);
      await tester.tap(controlWithLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(controlWithLabel('Project Settings'));
      await tester.pumpAndSettle();
      expect([backs, settings], [1, 1]);
      // Both end sections respond beyond the narrower icon bounds.
      await tester.tapAt(backRect.centerLeft + const Offset(3, 0));
      await tester.pumpAndSettle();
      await tester.tapAt(settingsRect.centerRight - const Offset(3, 0));
      await tester.pumpAndSettle();
      expect([backs, settings], [2, 2]);
      expect(tester.takeException(), isNull);
    },
  );

  test('scaled toolbar keeps its existing geometry', () {
    expect(
      EditorToolbarStyle.surfaceHeight(TextScaler.noScaling, macOS: true),
      48,
    );
    expect(
      EditorToolbarStyle.surfaceHeight(const TextScaler.linear(2), macOS: true),
      75,
    );
  });

  testWidgets('value pairs remain aligned and unclipped at 200% text scaling', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Row(
              children: [
                EditorToolbarValue(primary: '120', secondary: 'BPM', width: 83),
                EditorToolbarValue(
                  primary: '00:00:00',
                  secondary: '00:09:00',
                  width: 123,
                ),
                EditorToolbarValue(
                  primary: 'No key',
                  secondary: '4/4',
                  width: 83,
                  primarySize: 15,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(EditorToolbarValue).first),
      const Size(83, 48),
    );
    expect(tester.takeException(), isNull);
    expect(tester.widget<Text>(find.text('120')).style!.fontSize, 16);
    expect(tester.widget<Text>(find.text('BPM')).style!.fontSize, 10.5);
  });

  testWidgets(
    'group surfaces use Standard glass and Figma material hierarchy',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                EditorToolbarSurface(child: SizedBox(width: 192, height: 48)),
                EditorToolbarSurface(
                  tint: .10,
                  child: SizedBox(width: 256, height: 48),
                ),
              ],
            ),
          ),
        ),
      );
      final groups = tester
          .widgetList<GlassContainer>(find.byType(GlassContainer))
          .toList();
      expect(
        groups.every((group) => group.quality == GlassQuality.standard),
        isTrue,
      );
      expect(
        groups[0].settings!.glassColor,
        const Color.fromRGBO(244, 244, 244, .20),
      );
      expect(
        groups[1].settings!.glassColor,
        const Color.fromRGBO(244, 244, 244, .10),
      );
      expect(
        groups.every((group) => group.clipBehavior == Clip.antiAlias),
        isTrue,
      );
    },
  );

  testWidgets('selected segments keep pointer and keyboard activation', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorToolbarSurface(
              child: EditorToolbarSegment(
                label: 'Snap to grid',
                onTap: () => taps++,
                width: 46,
                selected: true,
                child: const Icon(Icons.grid_on, size: 20),
              ),
            ),
          ),
        ),
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.style, GlassButtonStyle.transparent);
    expect(button.quality, GlassQuality.standard);
    expect(
      tester.getSize(find.byType(EditorToolbarSegment)),
      const Size(46, 48),
    );
    expect(controlWithLabel('Snap to grid'), findsOneWidget);
    final fill = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer).first,
    );
    expect(
      (fill.decoration as BoxDecoration).color,
      const Color.fromRGBO(244, 244, 244, .80),
    );
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reduced motion disables segment movement and selection animation',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: EditorToolbarSegment(
              label: 'Track',
              onTap: () {},
              width: 64,
              child: const Text('Track'),
            ),
          ),
        ),
      );
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.stretch, 0);
      expect(button.interactionScale, 1);
      expect(
        tester
            .widget<AnimatedContainer>(find.byType(AnimatedContainer).first)
            .duration,
        Duration.zero,
      );
    },
  );

  testWidgets('circular Export retains a 48px target and disabled behavior', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorToolbarCircle(
              label: 'Export',
              identifier: 'daw.export',
              onTap: null,
              child: Icon(Icons.ios_share),
            ),
          ),
        ),
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.enabled, isFalse);
    expect(button.shape, isA<LiquidOval>());
    expect(
      tester.getSize(find.byType(EditorToolbarCircle)),
      const Size(48, 48),
    );
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tempo tap, long press and keyboard fire exactly once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    var holds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorToolbarAction(
              label: 'Tempo',
              width: 244,
              height: 40,
              onTap: () => taps++,
              onLongPress: () => holds++,
              child: const Text('120 BPM'),
            ),
          ),
        ),
      ),
    );
    final glass = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(glass.quality, GlassQuality.standard);
    expect(glass.style, GlassButtonStyle.filled);
    expect(glass.stretch, .15);
    expect(find.bySemanticsLabel('Tempo'), findsOneWidget);
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect([taps, holds], [1, 0]);
    await tester.longPress(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect([taps, holds], [1, 1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect([taps, holds], [2, 1]);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(GlassButton)));
    await tester.pump(const Duration(milliseconds: 180));
    expect([taps, holds], [2, 1]);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets(
    'Settings uses transparent library feedback; disabled and reduced motion',
    (tester) async {
      var taps = 0;
      for (final enabled in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                disableAnimations: true,
                highContrast: true,
              ),
              child: Scaffold(
                body: Center(
                  child: EditorToolbarSurface(
                    radius: 20,
                    child: EditorToolbarAction(
                      label: 'Settings',
                      width: 44,
                      height: 40,
                      transparent: true,
                      onTap: enabled ? () => taps++ : null,
                      child: const Icon(Icons.settings, size: 18),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final button = tester.widget<GlassButton>(find.byType(GlassButton));
        expect(button.style, GlassButtonStyle.transparent);
        expect(button.useOwnLayer, isFalse);
        expect(button.enabled, enabled);
        expect(button.stretch, 0);
        expect(button.interactionScale, 1);
        expect(find.byType(InkWell), findsNothing);
        await tester.tap(find.byType(GlassButton));
        await tester.pumpAndSettle();
      }
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('40px Export stays centered in a 48px hit target', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorToolbarCircle(
              label: 'Export',
              size: 40,
              hitSize: 48,
              onTap: () => taps++,
              child: const Icon(Icons.ios_share, size: 20),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(EditorToolbarCircle)),
      const Size(48, 48),
    );
    expect(
      tester.getCenter(find.byType(EditorToolbarCircle)),
      tester.getCenter(find.byType(GlassButton)),
    );
    await tester.tapAt(
      tester.getTopLeft(find.byType(EditorToolbarCircle)) + const Offset(1, 24),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(taps, 2);
  });
}
