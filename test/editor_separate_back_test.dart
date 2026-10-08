import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';
import 'package:mixroom/widgets/editor_track_ui.dart';
import 'package:mixroom/widgets/editor_left_panel_ui.dart';

import 'support/control_finders.dart';

void main() {
  testWidgets(
    'tablet Back is separate circular glass with independent actions',
    (tester) async {
      for (final scale in [1.0, 2.0]) {
        for (final width in [212.0, 250.0, 350.0]) {
          var backs = 0;
          var settings = 0;
          final height = EditorToolbarStyle.surfaceHeight(
            TextScaler.linear(scale),
            macOS: false,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Scaffold(
                  body: Center(
                    child: EditorProjectHeader(
                      title: 'A long tablet project title that must remain reachable',
                      backLabel: 'Back',
                      settingsLabel: 'Project Settings',
                      onBack: () => backs++,
                      onSettings: () => settings++,
                      width: width,
                      height: height,
                      macOS: false,
                      separateBack: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          final back = tester.getRect(find.byType(EditorToolbarCircle));
          final pill = tester.getRect(find.byType(EditorToolbarSurface));
          expect(back.size, Size.square(height));
          expect(pill.left - back.right, 10);
          expect(pill.center.dy, back.center.dy);
          expect(find.byType(EditorToolbarDivider), findsOneWidget);
          final button = tester.widget<GlassButton>(
            find.descendant(
              of: find.byType(EditorToolbarCircle),
              matching: find.byType(GlassButton),
            ),
          );
          expect(button.shape, isA<LiquidOval>());
          await tester.tap(controlWithLabel('Back'));
          await tester.pumpAndSettle();
          await tester.tap(controlWithLabel('Project Settings'));
          await tester.pumpAndSettle();
          expect(backs, 1);
          expect(settings, 1);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
  testWidgets(
    'Grid value is centered below the Settings gear without arrow overlap',
    (tester) async {
      for (final scale in [1.0, 2.0]) {
        for (final primary in ['1/4', '1/32', '1/128', '1/16T']) {
          for (final secondary in ['Auto', '', 'Beat']) {
            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: SizedBox(
                      width: 272,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          EditorProjectHeader(
                            width: 252,
                            height: 48,
                            macOS: true,
                            separateBack: true,
                            title: 'Project',
                            backLabel: 'Back',
                            settingsLabel: 'Settings',
                            onBack: () {},
                            onSettings: () {},
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: EditorToolbarSegment(
                                label: 'Quantize',
                                onTap: () {},
                                width: 48,
                                height: 35.5,
                                contentInset: 3,
                                child: EditorToolbarGridValue(
                                  primary: primary,
                                  secondary: secondary,
                                ),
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
            // Header uses the same 10px leading inset as the real rail.
            final settings = tester.getRect(controlWithLabel('Settings'));
            final grid = tester.getRect(controlWithLabel('Quantize'));
            // The fixture's header is centered in the 272px Column (252px wide).
            expect(grid.center.dx, closeTo(settings.center.dx, .001));
            expect(
              tester.getCenter(find.text(primary)).dx,
              closeTo(settings.center.dx, .001),
            );
            final arrow = tester.getRect(
              find.descendant(
                of: find.byType(EditorToolbarGridValue),
                matching: find.byType(Icon),
              ),
            );
            for (final value
                in find
                    .descendant(
                      of: find.byType(EditorToolbarGridValue),
                      matching: find.byType(FittedBox),
                    )
                    .evaluate()) {
              expect(
                tester.getRect(find.byWidget(value.widget)).right,
                lessThanOrEqualTo(arrow.left + .001),
              );
            }
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );
  testWidgets(
    'Magnet is centered below Back with equal edge and divider gaps at all text sizes',
    (tester) async {
      for (final scale in [1.0, 2.0]) {
        var magnetTaps = 0;
        final height = EditorToolbarStyle.surfaceHeight(
          TextScaler.linear(scale),
          macOS: true,
        );
        const magnetWidth = EditorToolbarStyle.macEmbeddedMagnetWidth;
        final slotPadding = EditorToolbarStyle.macEmbeddedMagnetSlotPadding(
          toolbarHeight: height,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 272,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: EditorProjectHeader(
                          title: 'Project',
                          backLabel: 'Back',
                          settingsLabel: 'Settings',
                          onBack: () {},
                          onSettings: () {},
                          width: 252,
                          height: height,
                          macOS: true,
                          separateBack: true,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: EditorToolbarStyle.macEmbeddedToolsInset,
                        ),
                        child: Row(
                          children: [
                            Padding(
                              padding: slotPadding,
                              child: EditorToolbarSegment(
                                key: const ValueKey('tool-magnet'),
                                label: 'Snap to grid',
                                onTap: () => magnetTaps++,
                                selected: true,
                                width: magnetWidth,
                                height: 35.5,
                                contentPadding:
                                    EditorToolbarStyle.embeddedMagnetPadding,
                                child: const Icon(Icons.grid_on, size: 17),
                              ),
                            ),
                            const EditorEditingToolsDivider(rowHeight: 35.5),
                            const Expanded(
                              child: SizedBox(
                                key: ValueKey('tool-select'),
                                height: 35.5,
                              ),
                            ),
                            const EditorEditingToolsDivider(rowHeight: 35.5),
                            SizedBox(
                              key: const ValueKey('tool-grid'),
                              width: EditorToolbarStyle.embeddedGridWidth(
                                railWidth: 272,
                                macOS: true,
                              ),
                              height: 35.5,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 272,
                        height: 100,
                        child: Stack(
                          children: [
                            const EditorLeftPanelScrollbar(
                              width: 31,
                              height: 100,
                              centerX: EditorLeftPanelScrollbar.macCenterX,
                              thumbTop: 0,
                              thumbHeight: 80,
                            ),
                            Positioned(
                              left: EditorTrackStyle.macOSCardLeftInset,
                              right: 0,
                              top: 0,
                              height: 80,
                              child: const SizedBox(
                                key: ValueKey('track-card'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final magnet = tester.getRect(
          find.byKey(const ValueKey('tool-magnet')),
        );
        final select = tester.getRect(
          find.byKey(const ValueKey('tool-select')),
        );
        final grid = tester.getRect(find.byKey(const ValueKey('tool-grid')));
        final back = tester.getRect(find.byType(EditorToolbarCircle));
        final divider = tester.getRect(
          find.byType(EditorEditingToolsDivider).first,
        );
        expect(magnet.center.dx, closeTo(back.center.dx, .001));
        expect(magnet.left, closeTo(divider.left - magnet.right, .001));
        expect(magnet.left, closeTo(10 + slotPadding.left, .001));
        expect(272 - grid.right, 10);
        expect(magnet.width, 44);
        expect(grid.width, EditorToolbarStyle.projectActionWidth);
        expect(select.width, 158 - slotPadding.horizontal);
        final settingsDivider = tester.getRect(
          find.byType(EditorToolbarDivider),
        );
        final gridDivider = tester.getRect(
          find.byType(EditorEditingToolsDivider).last,
        );
        expect(gridDivider.center.dx, closeTo(settingsDivider.center.dx, .001));
        final settings = tester.getRect(controlWithLabel('Settings'));
        expect(grid.left, closeTo(settings.left, .001));
        expect(grid.right, closeTo(settings.right, .001));
        expect(select.center.dy, magnet.center.dy);
        expect(grid.center.dy, magnet.center.dy);
        const padding = EditorToolbarStyle.embeddedMagnetPadding;
        final faceWidth = magnetWidth - padding.horizontal;
        final scrollbar = tester.getRect(
          find.byKey(const ValueKey('editor_left_scrollbar_track')),
        );
        expect(
          magnet.left + padding.left + faceWidth / 2,
          closeTo(magnet.center.dx, .001),
        );
        expect(scrollbar.width, 12);
        final face = find.descendant(
          of: find.byKey(const ValueKey('tool-magnet')),
          matching: find.byType(AnimatedContainer),
        );
        expect(tester.getSize(face), magnet.size);
        // Neither balanced gutter should silently extend the action target.
        await tester.tapAt(Offset(magnet.left / 2, magnet.center.dy));
        await tester.pumpAndSettle();
        await tester.tapAt(
          Offset((magnet.right + divider.left) / 2, magnet.center.dy),
        );
        await tester.pumpAndSettle();
        expect(magnetTaps, 0);
        await tester.tapAt(magnet.center);
        await tester.pumpAndSettle();
        expect(magnetTaps, 1);
        expect(tester.takeException(), isNull);
      }
    },
  );

  test(
    'macOS Export matches Back at minimum, normal and fullscreen widths',
    () {
      for (final width in [1180.0, 1360.0, 1512.0, 1900.0, 2560.0]) {
        expect(
          EditorToolbarStyle.exportSize(
            width: width,
            desktop: true,
            macOS: true,
          ),
          EditorToolbarStyle.macHeight,
        );
      }
      expect(
        EditorToolbarStyle.exportSize(
          width: 1024,
          desktop: false,
          macOS: false,
        ),
        46,
      );
      expect(
        EditorToolbarStyle.exportSize(width: 1360, desktop: true, macOS: false),
        closeTo(45.36, .001),
      );
    },
  );

  testWidgets('rail edge, Back-to-project and trailing gaps are equal', (
    tester,
  ) async {
    for (final title in ['Untitled Project', 'Long project name ' * 10]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                key: const ValueKey('rail'),
                width: 272,
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: EditorToolbarStyle.macProjectControlGap,
                  ),
                  child: EditorProjectHeader(
                    title: title,
                    backLabel: 'Back',
                    settingsLabel: 'Project Settings',
                    onBack: () {},
                    onSettings: () {},
                    width: 252,
                    height: 48,
                    macOS: true,
                    separateBack: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final rail = tester.getRect(find.byKey(const ValueKey('rail')));
      final back = tester.getRect(find.byType(EditorToolbarCircle));
      final pill = tester.getRect(find.byType(EditorToolbarSurface));
      expect(back.left - rail.left, 10);
      expect(pill.left - back.right, 10);
      expect(rail.right - pill.right, 10);
      final section = tester.getRect(
        find.byKey(const ValueKey('editor_project_title_section')),
      );
      final text = tester.getRect(find.text(title));
      expect(text.center.dx, closeTo(section.center.dx, .001));
      expect(text.center.dy, closeTo(section.center.dy, .001));
      expect(tester.widget<Text>(find.text(title)).textAlign, TextAlign.center);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'macOS Back is a centered circle outside the project/settings pill',
    (tester) async {
      var backs = 0;
      var settings = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EditorProjectHeader(
                title: 'Untitled Project #005',
                backLabel: 'Back',
                settingsLabel: 'Project Settings',
                onBack: () => backs++,
                onSettings: () => settings++,
                width: 250,
                height: 48,
                macOS: true,
                separateBack: true,
              ),
            ),
          ),
        ),
      );
      final back = tester.getRect(find.byType(EditorToolbarCircle));
      final pill = tester.getRect(find.byType(EditorToolbarSurface));
      expect(back.size, const Size(48, 48));
      expect(pill.size, const Size(192, 48));
      expect(pill.left - back.right, 10);
      expect(back.center.dy, pill.center.dy);
      final iconCenter = tester.getCenter(
        find.byKey(const ValueKey('editor_project_back_icon')),
      );
      expect(iconCenter.dx, closeTo(back.center.dx - 1, .001));
      expect(iconCenter.dy, closeTo(back.center.dy, .001));
      final button = tester.widget<GlassButton>(
        find.descendant(
          of: find.byType(EditorToolbarCircle),
          matching: find.byType(GlassButton),
        ),
      );
      expect(button.shape, isA<LiquidOval>());
      expect(button.settings!.glassColor, EditorToolbarStyle.mainGlassColor);
      expect(find.byType(EditorToolbarDivider), findsOneWidget);
      expect(
        tester.getRect(controlWithLabel('Project Settings')).right,
        pill.right,
      );
      await tester.tap(controlWithLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(controlWithLabel('Project Settings'));
      await tester.pumpAndSettle();
      expect([backs, settings], [1, 1]);
      expect(tester.takeException(), isNull);
    },
  );
}
