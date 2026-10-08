import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/src/renderer/glass_materialize_scope.dart';

int submittedImageFilters(WidgetTester tester) {
  var count = 0;
  void visit(Layer layer) {
    if (layer is ImageFilterLayer) count++;
    if (layer is ContainerLayer) {
      for (
        var child = layer.firstChild;
        child != null;
        child = child.nextSibling
      ) {
        visit(child);
      }
    }
  }

  // Inspect submitted layers as well as the widget's enabled flag.
  // ignore: invalid_use_of_protected_member
  final layer = tester.binding.renderViews.first.layer;
  if (layer != null) visit(layer);
  return count;
}

Widget host(double sigma, {Widget child = const Text('Popup content')}) =>
    MaterialApp(
      home: GlassMaterializeScope(
        glassProgress: .6,
        contentOpacity: .5,
        contentSigma: sigma,
        child: Builder(
          builder: (context) =>
              GlassMaterializeScope.wrapContent(context, child),
        ),
      ),
    );

void main() {
  testWidgets('zero content blur does not submit an image-filter layer', (
    tester,
  ) async {
    await tester.pumpWidget(host(0));
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      false,
    );
    expect(submittedImageFilters(tester), 0);
    expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, .5);
    expect(find.text('Popup content'), findsOneWidget);
  });

  testWidgets('nonzero materialization blur remains active', (tester) async {
    await tester.pumpWidget(host(4));
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      true,
    );
    expect(submittedImageFilters(tester), 1);
  });

  testWidgets(
    'nested Minimal controls receive one content fade and blur per scope',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: GlassMaterializeScope(
            glassProgress: .6,
            contentOpacity: .5,
            contentSigma: 4,
            child: GlassContainer(
              quality: GlassQuality.minimal,
              useOwnLayer: true,
              settings: LiquidGlassSettings(blur: 0, saturation: 1),
              child: GlassContainer(
                quality: GlassQuality.minimal,
                useOwnLayer: true,
                settings: LiquidGlassSettings(blur: 0, saturation: 1),
                child: Opacity(
                  opacity: .35,
                  child: Text('Nested control'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(submittedImageFilters(tester), 1);
      expect(
        find.byWidgetPredicate((w) => w is Opacity && w.opacity == .5),
        findsOneWidget,
      );
      // Only the duplicated transition is removed, not a control's separate
      // disabled-state opacity.
      expect(
        find.byWidgetPredicate((w) => w is Opacity && w.opacity == .35),
        findsOneWidget,
      );
      expect(find.text('Nested control'), findsOneWidget);
    },
  );

  testWidgets(
    'independent nested materialization still owns its content effect',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: GlassMaterializeScope(
            glassProgress: .6,
            contentOpacity: .5,
            contentSigma: 4,
            child: GlassContainer(
              quality: GlassQuality.minimal,
              useOwnLayer: true,
              settings: LiquidGlassSettings(blur: 0, saturation: 1),
              child: GlassMaterializeScope(
                glassProgress: .8,
                contentOpacity: .7,
                contentSigma: 2,
                child: GlassContainer(
                  quality: GlassQuality.minimal,
                  useOwnLayer: true,
                  settings: LiquidGlassSettings(blur: 0, saturation: 1),
                  child: Text('Independent control'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ImageFiltered), findsNWidgets(2));
      expect(submittedImageFilters(tester), 2);
      expect(
        find.byWidgetPredicate((w) => w is Opacity && w.opacity == .5),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) => w is Opacity && w.opacity == .7),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'bypassing identity blur preserves rendered colors and clipping',
    (tester) async {
      final key = GlobalKey();
      Future<List<int>> pixels(bool enabled) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: const Color(0xFF195EA0),
                  child: SizedBox(
                    width: 160,
                    height: 100,
                    child: Opacity(
                      opacity: .5,
                      child: ImageFiltered(
                        enabled: enabled,
                        imageFilter: ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: const ColoredBox(
                            color: Color.fromRGBO(244, 244, 244, .20),
                            child: Center(
                              child: Icon(Icons.settings, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return bytes!.buffer.asUint8List().toList();
          } finally {
            image.dispose();
          }
        }))!;
      }

      expect(await pixels(false), await pixels(true));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('toggling blur preserves child state and the wrapper hierarchy', (
    tester,
  ) async {
    final key = GlobalKey<_MountProbeState>();
    final child = _MountProbe(key: key);
    await tester.pumpWidget(host(0, child: child));
    final state = key.currentState;
    await tester.pumpWidget(host(4, child: child));
    expect(key.currentState, same(state));
    expect(submittedImageFilters(tester), 1);
    await tester.pumpWidget(host(0, child: child));
    expect(key.currentState, same(state));
    expect(submittedImageFilters(tester), 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact popup fade retains visibility without filter passes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: GlassMaterializeTransition(
          animation: AlwaysStoppedAnimation(.6),
          scaleFrom: 1,
          contentSigma: 0,
          child: GlassContainer(
            quality: GlassQuality.minimal,
            useOwnLayer: true,
            settings: LiquidGlassSettings(blur: 0, saturation: 1),
            child: Text('Compact popup'),
          ),
        ),
      ),
    );
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      false,
    );
    expect(submittedImageFilters(tester), 0);
    final scope = tester.widget<GlassMaterializeScope>(
      find.byType(GlassMaterializeScope),
    );
    expect(scope.glassProgress, greaterThan(0));
    expect(scope.contentOpacity, greaterThan(0));
    expect(scope.contentOpacity, lessThan(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'blur enablement changes retain keyboard focus and field drafts',
    (tester) async {
      final controller = TextEditingController(text: 'Draft');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      final child = Material(
        child: TextField(controller: controller, focusNode: focus),
      );
      await tester.pumpWidget(host(0, child: child));
      focus.requestFocus();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Retained draft');
      await tester.pumpWidget(host(4, child: child));
      expect(focus.hasFocus, true);
      expect(controller.text, 'Retained draft');
      await tester.pumpWidget(host(0, child: child));
      expect(focus.hasFocus, true);
      expect(controller.text, 'Retained draft');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('reduced-motion fade avoids a zero-radius blur layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: GlassAccessibilityScope(
          reduceMotion: true,
          child: GlassMaterializeTransition(
            animation: AlwaysStoppedAnimation(.6),
            contentSigma: 8,
            child: GlassContainer(
              quality: GlassQuality.minimal,
              useOwnLayer: true,
              settings: LiquidGlassSettings(blur: 0, saturation: 1),
              child: Text('Reduced motion'),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      false,
    );
    expect(submittedImageFilters(tester), 0);
    final scope = tester.widget<GlassMaterializeScope>(
      find.byType(GlassMaterializeScope),
    );
    expect(scope.contentSigma, 0);
    expect(scope.contentOpacity, .6);
    expect(scope.glassProgress, .6);
    expect(tester.takeException(), isNull);
  });
}

class _MountProbe extends StatefulWidget {
  const _MountProbe({super.key});
  @override
  State<_MountProbe> createState() => _MountProbeState();
}

class _MountProbeState extends State<_MountProbe> {
  @override
  Widget build(BuildContext context) => const Text('Retained state');
}
