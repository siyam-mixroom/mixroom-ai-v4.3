import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/tablet_daw_panel_layout.dart';
import 'package:mixroom/widgets/editor_track_ui.dart';

void main() {
  testWidgets('grouping counts share white-blue styling and reduced motion', (
    tester,
  ) async {
    for (final label in ['1', '2', '12', '999']) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              disableAnimations: true,
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: Center(child: EditorGroupingCountBadge(label: label)),
            ),
          ),
        ),
      );
      final surface = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(
        (surface.decoration! as BoxDecoration).color,
        const Color.fromRGBO(244, 244, 244, .80),
      );
      expect(
        tester.widget<Text>(find.text(label)).style!.color,
        EditorTrackStyle.selectedForeground,
      );
      expect(surface.duration, Duration.zero);
      expect(tester.takeException(), isNull);
    }
  });

  test('compact desktop tools preserve the scrollbar-side clearance', () {
    expect(
      EditorTrackStyle.desktopCardLeftInset - 18.5,
      TabletDawPanelLayout.desktopTrackClearance,
    );
    expect(TabletDawPanelLayout.desktopEditingToolsRowHeight, 35.5);
  });

  test('tablet gutter keeps a small clear gap after the scrollbar', () {
    expect(EditorTrackStyle.tabletCardLeftInset - 24, 8);
    expect(EditorTrackStyle.compactTabletCardLeftInset - 24, 4);
  });

  Widget host(Widget child, {bool reduced = false, bool contrast = false}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            disableAnimations: reduced,
            highContrast: contrast,
            textScaler: const TextScaler.linear(2),
          ),
          child: Scaffold(body: Center(child: child)),
        ),
      );

  test('Figma material hierarchy retains track and group selection', () {
    Color card({
      bool instrument = false,
      bool group = false,
      bool selected = false,
      bool grouping = false,
    }) => EditorTrackStyle.cardColor(
      instrumentLane: instrument,
      group: group,
      selected: selected,
      groupingSelected: grouping,
    );
    expect(card(), const Color.fromRGBO(22, 64, 105, .80));
    expect(card(instrument: true), const Color.fromRGBO(22, 97, 105, .80));
    expect(card(group: true), EditorTrackStyle.instrument);
    expect(card(selected: true), isNot(card()));
    expect(
      card(instrument: true, selected: true),
      isNot(card(instrument: true)),
    );
    expect(card(grouping: true), EditorTrackStyle.groupingSelection);
    expect(card(grouping: true, selected: true), card(grouping: true));
    for (final background in [Colors.black, EditorTrackStyle.instrument]) {
      final fill = Color.alphaBlend(card(grouping: true), background);
      final contrast =
          (EditorTrackStyle.foreground.computeLuminance() + .05) /
          (fill.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('Figma track fills have no glass, rims, gradients, or shadows', (
    tester,
  ) async {
    for (final contrast in [false, true]) {
      await tester.pumpWidget(
        host(
          const SizedBox(
            width: 210,
            height: 84,
            child: EditorTrackSurface(
              color: EditorTrackStyle.audio,
              child: Padding(padding: EdgeInsets.all(9), child: Text('Track')),
            ),
          ),
          contrast: contrast,
        ),
      );
      expect(find.byType(GlassContainer), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      final surface = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      final decoration = surface.decoration! as BoxDecoration;
      expect(surface.clipBehavior, Clip.antiAlias);
      expect(decoration.color, EditorTrackStyle.audio);
      expect(decoration.border, isNull);
      expect(decoration.boxShadow, isNull);
      expect(decoration.gradient, isNull);
      expect(
        decoration.borderRadius,
        const BorderRadius.only(
          topLeft: Radius.circular(10),
          bottomLeft: Radius.circular(10),
        ),
      );
      expect(
        tester.getSize(find.byType(EditorTrackSurface)),
        const Size(210, 84),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Mute/Solo visuals match selection and provide hover feedback', (
    tester,
  ) async {
    for (final active in [false, true]) {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 31,
            height: 42,
            child: EditorTrackToggleFace(
              label: 'M',
              active: active,
              fontSize: 15,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.widget<Text>(find.text('M'));
      expect(label.style!.fontWeight, FontWeight.w600);
      expect(
        label.style!.color,
        active
            ? EditorTrackStyle.selectedForeground
            : EditorTrackStyle.foreground,
      );
      final face = find.byType(AnimatedContainer);
      BoxDecoration decoration() =>
          tester.widget<AnimatedContainer>(face).decoration! as BoxDecoration;
      expect(
        decoration().color,
        active
            ? EditorTrackStyle.foreground
            : Colors.white.withValues(alpha: 0),
      );
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(tester.getCenter(face));
      await tester.pumpAndSettle();
      expect(
        decoration().color,
        active
            ? EditorTrackStyle.foreground
            : Colors.white.withValues(alpha: .10),
      );
      expect(decoration().border, isNull);
      expect(decoration().boxShadow, isNull);
      await pointer.removePointer();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('divided mix controls avoid a second glass layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const SizedBox(
          width: 31,
          height: 74,
          child: EditorTrackMixControls(child: Text('M')),
        ),
      ),
    );
    expect(find.byType(GlassContainer), findsNothing);
    expect(
      tester.getSize(find.byType(EditorTrackMixControls)),
      const Size(31, 74),
    );
    final clip = tester.widget<ClipRRect>(
      find.descendant(
        of: find.byType(EditorTrackMixControls),
        matching: find.byType(ClipRRect),
      ),
    );
    expect(clip.borderRadius, BorderRadius.circular(5));
    final fill = tester.widget<ColoredBox>(
      find.descendant(
        of: find.byType(EditorTrackMixControls),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(fill.color, EditorTrackStyle.controls);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion disables surface and selection animations', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 31,
          height: 42,
          child: EditorTrackSurface(
            color: EditorTrackStyle.controls,
            radius: 5,
            child: EditorTrackToggleFace(
              label: 'S',
              active: true,
              fontSize: 15,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
        reduced: true,
      ),
    );
    for (final animation in tester.widgetList<AnimatedContainer>(
      find.byType(AnimatedContainer),
    )) {
      expect(animation.duration, Duration.zero);
    }
    expect(tester.takeException(), isNull);
  });
}
