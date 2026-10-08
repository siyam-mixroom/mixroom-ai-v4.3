import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/control_finders.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';

Widget harness(Widget child, {bool reducedMotion = false}) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
    child: child!,
  ),
);

void main() {
  test('expanded chat fills free dock space without overlapping controls', () {
    for (final width in [850.0, 1024.0, 1180.0, 1360.0, 1920.0, 3024.0]) {
      for (final rightPanel in [0.0, 272.0]) {
        final mixLeft = width - rightPanel - 122;
        final base = Rect.fromLTWH(
          398,
          696,
          (mixLeft - 408).clamp(40.0, 760.0),
          48,
        );
        final expanded = editorExpandedChatBarRect(
          baseRect: base,
          availableRight: mixLeft - 10,
          maxWidth: width,
        );
        expect(expanded.right, lessThanOrEqualTo(mixLeft - 10));
        expect(expanded.right, mixLeft - 10);
        expect(expanded.left, base.left);
        expect(expanded.top, base.top);
        expect(expanded.height, 48);
        expect(expanded.width, greaterThanOrEqualTo(base.width));
        expect(expanded.width, lessThanOrEqualTo(width));
        // When the dock already fills its slot, the history uses exactly the
        // same edges, not a second independently centered or capped width.
        expect(editorExpandedChatBarRect(
          baseRect: expanded,
          availableRight: mixLeft - 10,
          maxWidth: width,
        ), expanded);
      }
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'shared bottom glass and icons work on $platform at phone/tablet widths',
      (tester) async {
        for (final size in [
          const Size(360, 800),
          const Size(430, 932),
          const Size(1024, 768),
        ]) {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          var taps = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform),
              home: Scaffold(
                body: SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 168,
                            height: 48,
                            child: EditorBottomGlassSurface(
                              child: Row(
                                children: [
                                  for (final glyph in [
                                    Icons.skip_previous,
                                    Icons.play_arrow,
                                    Icons.fiber_manual_record,
                                  ])
                                    Expanded(
                                      child: EditorBottomGlassControl(
                                        label: 'Transport',
                                        onTap: () => taps++,
                                        width: null,
                                        surface: false,
                                        child: Center(
                                          child: EditorTransportIcon(
                                            glyph,
                                            size:
                                                glyph ==
                                                    Icons.fiber_manual_record
                                                ? 19
                                                : 21,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          EditorBottomGlassControl(
                            label: 'Metronome',
                            onTap: () => taps++,
                            child: const Center(
                              child: EditorBottomIcon(
                                EditorBottomIconKind.metronome,
                              ),
                            ),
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
          for (final button in tester.widgetList<GlassButton>(
            find.byType(GlassButton),
          )) {
            expect(button.quality, GlassQuality.standard);
          }
          for (final target
              in find.byType(EditorBottomGlassControl).evaluate()) {
            await tester.tap(find.byWidget(target.widget));
          }
          await tester.pumpAndSettle();
          expect(taps, 4);
          expect(tester.takeException(), isNull);
        }
      },
      variant: TargetPlatformVariant({platform}),
    );
  }

  testWidgets('transport keeps the original glyphs sizes colors and centers', (
    tester,
  ) async {
    const states = <(IconData, double, Color)>[
      (Icons.undo, 20, Colors.white),
      (Icons.redo, 20, Colors.white),
      (Icons.skip_previous, 21, Colors.white),
      (Icons.play_arrow, 21, Colors.white),
      (Icons.pause, 21, Colors.white),
      (Icons.fiber_manual_record, 19, Color(0xFFE53C31)),
      (Icons.stop_circle, 19, Colors.white),
    ];
    for (final (glyph, size, color) in states) {
      await tester.pumpWidget(
        harness(
          EditorBottomGlassControl(
            label: 'Transport',
            onTap: () {},
            surface: false,
            child: Center(
              child: EditorTransportIcon(glyph, size: size, color: color),
            ),
          ),
        ),
      );
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.icon, glyph);
      expect(icon.size, size);
      expect(icon.color, color);
      expect(
        (tester.getCenter(find.byType(Icon)) -
                tester.getCenter(find.byType(EditorBottomGlassControl)))
            .distance,
        closeTo(0, .01),
      );
      expect(
        tester.getSize(find.byType(EditorBottomGlassControl)),
        const Size(48, 48),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'metronome optical adjustment leaves its button centered and unchanged',
    (tester) async {
      await tester.pumpWidget(
        harness(
          EditorBottomGlassControl(
            label: 'Metronome',
            onTap: () {},
            child: const Center(
              child: EditorBottomIcon(EditorBottomIconKind.metronome),
            ),
          ),
        ),
      );
      final translation = tester
          .widget<Transform>(
            find
                .descendant(
                  of: find.byType(EditorBottomIcon),
                  matching: find.byType(Transform),
                )
                .first,
          )
          .transform
          .getTranslation();
      expect(translation.x, 2);
      expect(translation.y, 0);
      expect(
        (tester.getCenter(find.byType(EditorBottomIcon)) -
                tester.getCenter(find.byType(EditorBottomGlassControl)))
            .distance,
        closeTo(0, .01),
      );
      expect(
        tester.getSize(find.byType(EditorBottomGlassControl)),
        const Size(48, 48),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('floating pills use one Standard surface and default optics', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 144,
          height: 48,
          child: EditorBottomGlassSurface(
            child: Row(
              children: [
                for (final label in ['Restart', 'Play', 'Record'])
                  Expanded(
                    child: EditorBottomGlassControl(
                      label: label,
                      onTap: () {},
                      width: null,
                      surface: false,
                      child: const Icon(Icons.play_arrow),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(glass.quality, GlassQuality.standard);
    expect(glass.settings!.glassColor, EditorBottomStyle.transportColor);
    const defaults = LiquidGlassSettings();
    expect(glass.settings!.blur, defaults.blur);
    expect(glass.settings!.thickness, defaults.thickness);
    expect(glass.settings!.refractiveIndex, defaults.refractiveIndex);
    expect(glass.settings!.lightIntensity, defaults.lightIntensity);
    for (final button in tester.widgetList<GlassButton>(
      find.byType(GlassButton),
    )) {
      expect(button.style, GlassButtonStyle.transparent);
      expect(button.quality, GlassQuality.standard);
      expect(button.useOwnLayer, isFalse);
    }
    expect(
      tester.getSize(find.byType(EditorBottomGlassSurface)),
      const Size(144, 48),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tap hold and secondary click retain independent callbacks', (
    tester,
  ) async {
    var tap = 0, hold = 0, secondary = 0;
    await tester.pumpWidget(
      harness(
        EditorBottomGlassControl(
          label: 'Undo',
          onTap: () => tap++,
          onLongPress: () => hold++,
          onSecondaryTap: () => secondary++,
          child: const Icon(Icons.undo),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(EditorBottomGlassControl));
    await tester.tapAt(center);
    await tester.longPressAt(center);
    await tester.tapAt(center, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect([tap, hold, secondary], [1, 1, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled controls keep history actions disabled', (
    tester,
  ) async {
    var callbacks = 0;
    await tester.pumpWidget(
      harness(
        EditorBottomGlassControl(
          label: 'Redo',
          onTap: null,
          onLongPress: () => callbacks++,
          onSecondaryTap: () => callbacks++,
          child: const Icon(Icons.redo),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(EditorBottomGlassControl));
    await tester.tapAt(center);
    await tester.longPressAt(center);
    await tester.tapAt(center, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(callbacks, 0);
    expect(
      tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
      isFalse,
    );
  });

  testWidgets('keyboard activation and reduced-motion library feedback', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      harness(
        EditorBottomGlassControl(
          label: 'Play',
          onTap: () => taps++,
          child: const Icon(Icons.play_arrow),
        ),
        reducedMotion: true,
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.stretch, 0);
    expect(button.interactionScale, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(controlWithLabel('Play'), findsOneWidget);
    expect(
      tester.getSize(find.byType(EditorBottomGlassControl)),
      const Size(48, 48),
    );
  });

  testWidgets(
    'active utility controls use blue while inactive controls stay neutral',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        harness(
          EditorBottomGlassControl(
            label: 'Loop',
            onTap: () {},
            selected: true,
            color: EditorBottomStyle.primaryColor,
            child: const Icon(Icons.repeat),
          ),
        ),
      );
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.settings!.glassColor, EditorBottomStyle.primaryColor);
      expect(button.quality, GlassQuality.standard);
      semantics.dispose();
    },
  );

  testWidgets('exact reference icons load without asset errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final kind in EditorBottomIconKind.values)
              SizedBox(
                width: 48,
                height: 48,
                child: Center(child: EditorBottomIcon(kind)),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EditorBottomIcon), findsNWidgets(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty dock space remains transparent and pointer-pass-through', (
    tester,
  ) async {
    var backgroundTaps = 0;
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 240,
          height: 100,
          child: Stack(
            key: const ValueKey('floating_controls_test'),
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => backgroundTaps++,
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: 0,
                bottom: 10,
                child: EditorBottomGlassControl(
                  label: 'Metronome',
                  onTap: () {},
                  child: const Icon(Icons.music_note),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 10,
                child: EditorBottomGlassControl(
                  label: 'Add',
                  onTap: () {},
                  child: const Icon(Icons.add),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('floating_controls_test'))),
    );
    expect(backgroundTaps, 1);
  });
}
