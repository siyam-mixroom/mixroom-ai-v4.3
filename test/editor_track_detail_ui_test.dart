import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';

Widget harness(Widget child, {bool reduced = false, double scale = 1}) =>
    MaterialApp(
      home: Scaffold(body: Center(child: child)),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduced,
          highContrast: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
    );

void main() {
  testWidgets('inline working surface has one Standard default-optics layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const SizedBox(
          width: 600,
          height: 280,
          child: EditorTrackDetailSurface(child: Text('Automation graph')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(glass.quality, GlassQuality.standard);
    expect(glass.settings!.glassColor, EditorTrackDetailStyle.surface);
    expect(glass.settings!.blur, const LiquidGlassSettings().blur);
    expect(glass.settings!.thickness, const LiquidGlassSettings().thickness);
    expect(find.byType(GlassContainer), findsOneWidget);
    // Changing audio data is outside the optical layer.
    expect(
      find.descendant(
        of: find.byType(GlassContainer),
        matching: find.text('Automation graph'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('all tabs retain order, selected semantics, taps and keyboard', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var selected = 0;
      final calls = <int>[];
      await tester.pumpWidget(
        harness(
          StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 180,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < 3; index++)
                    EditorTrackDetailTab(
                      label: ['Volume', 'Effects', 'Automation'][index],
                      selected: selected == index,
                      height: 38,
                      onTap: () {
                        calls.add(index);
                        setState(() => selected = index);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tabs = tester
          .widgetList<EditorTrackDetailTab>(find.byType(EditorTrackDetailTab))
          .toList();
      expect(tabs.map((tab) => tab.label), ['Volume', 'Effects', 'Automation']);
      expect(
        tester.getSize(find.byType(EditorTrackDetailTab).first),
        const Size(180, 38),
      );
      await tester.tap(find.text('Effects'));
      await tester.pumpAndSettle();
      expect(calls, [1]);
      final effects = find.byType(GlassButton).at(1);
      expect(
        tester.getSemantics(effects),
        matchesSemantics(
          label: 'Effects',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls.length, 2);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('compact tabs scale cleanly and respect reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 110,
          child: EditorTrackDetailTab(
            label: 'Localized Automation',
            selected: true,
            onTap: () {},
            height: 38,
            icon: Icons.timeline_rounded,
          ),
        ),
        reduced: true,
        scale: 2,
      ),
    );
    await tester.pumpAndSettle();
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.style, GlassButtonStyle.transparent);
    expect(button.stretch, 0);
    expect(button.interactionScale, 1);
    expect(button.quality, GlassQuality.standard);
    final fill = tester.widget<AnimatedContainer>(
      find
          .descendant(
            of: find.byType(EditorPanelAction),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    expect(fill.duration, Duration.zero);
    expect(
      (fill.decoration! as BoxDecoration).color,
      EditorPanelStyle.selected,
    );
    expect(tester.takeException(), isNull);
  });

  test(
    'FX surfaces keep category identity without gradients or colored glows',
    () {
      final idle = EditorTrackDetailStyle.deviceDecoration(
        selected: false,
        dragging: false,
        active: true,
        accent: Colors.teal,
      );
      final selected = EditorTrackDetailStyle.deviceDecoration(
        selected: true,
        dragging: false,
        active: true,
      );
      final dragged = EditorTrackDetailStyle.deviceDecoration(
        selected: false,
        dragging: true,
        active: true,
      );
      expect(idle.gradient, isNull);
      expect(idle.border, isNull);
      expect(idle.boxShadow, isNull);
      expect(selected.color, EditorPanelStyle.selected);
      expect(selected.boxShadow, isNull);
      expect(dragged.border, isNotNull);
      expect(
        dragged.boxShadow!.single.color,
        const Color.fromRGBO(0, 0, 0, .25),
      );
      expect(EditorTrackDetailStyle.sliderActive, const Color(0xFF0095FF));
      expect(EditorTrackDetailStyle.sliderThumb, const Color(0xFFF4F4F4));
    },
  );
}
