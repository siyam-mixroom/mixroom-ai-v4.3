import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_left_panel_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';

Widget harness(
  Widget child, {
  bool reducedMotion = false,
  double scale = 1,
  bool highContrast = false,
}) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: reducedMotion,
      textScaler: TextScaler.linear(scale),
      highContrast: highContrast,
    ),
    child: child!,
  ),
);

void main() {
  testWidgets(
    'read-only inspector actions ignore taps and re-enable for editing',
    (tester) async {
      var calls = 0;
      for (final canEdit in [false, true, false]) {
        await tester.pumpWidget(
          harness(
            EditorPanelAction(
              label: 'Reverse',
              onTap: canEdit ? () => calls++ : null,
              child: const Text('Reverse'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = tester.widget<GlassButton>(find.byType(GlassButton));
        expect(button.enabled, canEdit);
        final before = calls;
        await tester.tap(find.text('Reverse'), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(calls, before + (canEdit ? 1 : 0));
        expect(tester.takeException(), isNull);
      }
    },
  );
  for (final width in [180.0, 280.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'paired row actions fit $width at ${scale}x and retain callbacks',
        (tester) async {
          var shown = 0, collapsed = 0;
          await tester.pumpWidget(
            harness(
              SizedBox(
                width: width,
                child: EditorPanelActionPair(
                  first: EditorPanelAction(
                    label: 'Show Row',
                    onTap: () => shown++,
                    child: const Text('Show Row'),
                  ),
                  second: EditorPanelAction(
                    label: 'Collapse',
                    onTap: () => collapsed++,
                    child: const Text('Collapse'),
                  ),
                ),
              ),
              scale: scale,
            ),
          );
          await tester.pumpAndSettle();
          final first = tester.getRect(find.byType(EditorPanelAction).first);
          final second = tester.getRect(find.byType(EditorPanelAction).last);
          if (width < 240 * scale) {
            expect(first.left, second.left);
            expect(second.top - first.bottom, 8);
            expect(first.width, width);
          } else {
            expect(first.top, second.top);
            expect(second.left - first.right, 8);
          }
          await tester.tap(find.text('Show Row'));
          await tester.tap(find.text('Collapse'));
          expect(shown, 1);
          expect(collapsed, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('selected action icons share the readable blue foreground', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        EditorPanelAction(
          label: 'Selected action',
          selected: true,
          onTap: () {},
          width: 144,
          child: const Icon(Icons.tune),
        ),
      ),
    );
    final iconContext = tester.element(find.byIcon(Icons.tune));
    expect(
      IconTheme.of(iconContext).color,
      EditorPanelStyle.selectedForeground,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('one Standard backdrop, quiet sections, mirrored Figma palette', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 272,
          height: 600,
          child: EditorRightPanelSurface(
            child: ListView(
              children: [
                Container(
                  decoration: EditorPanelStyle.sectionDecoration(),
                  child: const Text('Track'),
                ),
                Container(
                  decoration: EditorPanelStyle.insetDecoration(),
                  child: const Text('Group'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(glass.quality, GlassQuality.standard);
    expect(glass.settings!.glassColor, Colors.transparent);
    expect(glass.settings!.blur, const LiquidGlassSettings().blur);
    expect(
      glass.settings!.lightIntensity,
      const LiquidGlassSettings().lightIntensity,
    );
    expect(find.byType(GlassContainer), findsOneWidget);
    expect(EditorPanelStyle.corners.topLeft, const Radius.circular(34));
    expect(EditorPanelStyle.corners.topRight, Radius.zero);
    expect(EditorLeftPanelStyle.gradient.colors, [
      const Color.fromRGBO(25, 94, 160, .40),
      const Color.fromRGBO(244, 244, 244, .40),
    ]);
    expect(EditorPanelStyle.sectionDecoration().border, isNull);
    expect(EditorPanelStyle.sectionDecoration().gradient, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel actions preserve taps, keyboard, disabled and selection', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var taps = 0;
      await tester.pumpWidget(
        harness(
          EditorPanelAction(
            label: 'Show Row',
            onTap: () => taps++,
            width: 144,
            selected: true,
            child: const Text('Show Row'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(EditorPanelAction)),
        const Size(144, 44),
      );
      expect(
        tester.getSemantics(find.byType(GlassButton)),
        matchesSemantics(
          label: 'Show Row',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byType(GlassButton));
      await tester.pumpAndSettle();
      expect(taps, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(taps, 2);
      await tester.pumpWidget(
        harness(
          const EditorPanelAction(
            label: 'Disabled',
            onTap: null,
            width: 144,
            child: Text('Disabled'),
          ),
        ),
      );
      await tester.tap(find.byType(GlassButton));
      await tester.pumpAndSettle();
      expect(taps, 2);
      expect(
        tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('reduced motion disables movement and material animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        EditorPanelAction(
          label: 'Reset',
          onTap: () {},
          width: 144,
          child: const Text('Reset'),
        ),
        reducedMotion: true,
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.stretch, 0);
    expect(button.interactionScale, 1);
    expect(
      tester
          .widget<AnimatedContainer>(
            find
                .descendant(
                  of: find.byType(EditorPanelAction),
                  matching: find.byType(AnimatedContainer),
                )
                .first,
          )
          .duration,
      Duration.zero,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('master retains tap and up/down drag toggles', (tester) async {
    var toggles = 0;
    var expanded = false;
    await tester.pumpWidget(
      harness(
        StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: 260,
            child: EditorPanelMasterMeter(
              title: 'Master',
              toggleLabel: 'Toggle Master Rack',
              levelLabel: '-10.0 dBFS',
              levelColor: Colors.green,
              expanded: expanded,
              onToggle: () => setState(() {
                toggles++;
                expanded = !expanded;
              }),
              meter: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(EditorPanelMasterMeter));
    await tester.pumpAndSettle();
    expect(toggles, 1);
    expect(expanded, isTrue);
    await tester.drag(find.byType(EditorPanelMasterMeter), const Offset(0, 35));
    await tester.pumpAndSettle();
    expect(toggles, 2);
    expect(expanded, isFalse);
    await tester.drag(
      find.byType(EditorPanelMasterMeter),
      const Offset(0, -35),
    );
    await tester.pumpAndSettle();
    expect(toggles, 3);
    expect(expanded, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final width in [190.0, 272.0, 420.0]) {
    testWidgets('resized panel $width supports large text and high contrast', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(
          SizedBox(
            width: width,
            height: 400,
            child: EditorRightPanelSurface(
              child: Column(
                children: [
                  EditorPanelAction(
                    label: 'Export',
                    onTap: () {},
                    primary: true,
                    child: const Text('Export'),
                  ),
                  const Spacer(),
                  EditorPanelMasterMeter(
                    title: 'Master',
                    toggleLabel: 'Expand Master Rack',
                    levelLabel: '-120.0 dBFS',
                    levelColor: Colors.white,
                    expanded: false,
                    onToggle: () {},
                    meter: const ColoredBox(color: Colors.black),
                  ),
                ],
              ),
            ),
          ),
          scale: 2,
          highContrast: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  test('right-panel integration retains the existing operation inventory', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final start = source.indexOf('  Widget _buildTabletRightDawPanel({');
    final end = source.indexOf(
      '  Future<void> _showMasterMixAutomationSheet',
      start,
    );
    final panel = source.substring(start, end);
    for (final action in [
      '_timelineController.ensureRowExpanded',
      '_timelineController.collapseExpandedRows',
      '_finishTabletAudioClipRename',
      '_closeTabletAudioClipOptions',
      '_handleToggleClipNormalize',
      '_commitTabletAudioClipGain',
      '_commitTabletAudioClipPitch',
      '_handleDisableClipTempoFollow',
      '_handleAdjustClipToTempo',
      '_handleStretchClipToTempoPreservePitch',
      '_setAudioClipReversedFromPanel',
      '_handleDetectClipTempoAndSetProjectTempo',
      '_openAudioPitchLabForClip',
      '_handleStemSeparationForClip',
      '_createSamplerFromAudioClip',
      'BypassEffectAction',
      'ReorderEffectAction',
      'RemoveEffectAction',
      'TrackPresetChangeAction',
      '_requestRowEffectAutomationClip',
      '_commitRowGainFromUi',
      '_commitRowPanFromUi',
      'JuceAudioEngine.setMasterGain',
      'JuceAudioEngine.setMasterPan',
      '_showMasterMixAutomationSheet',
      '_cancelContainedExportProgress',
      '_exportAndNavigate',
      '_desktopNativeWavOnlyExport',
      'SubscriptionCapability.highQualityExport',
      '_resizeTabletRightPanelBy',
      '_tabletRightPanelHandleResized',
    ]) {
      expect(panel, contains(action), reason: 'Must retain $action');
    }
    expect(panel, contains('EditorRightPanelSurface('));
    expect(panel, isNot(contains('ImageFilter.blur')));
    expect(panel, contains('EditorPanelStyle.duration(context)'));
  });
}
