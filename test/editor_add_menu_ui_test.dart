import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/daw_add_menu_config.dart';
import 'package:mixroom/widgets/editor_add_menu_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

Widget harness(Widget child, {bool reducedMotion = false, double scale = 1}) =>
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reducedMotion,
          highContrast: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets(
    'one Standard popup surface; action geometry and fonts stay compact',
    (tester) async {
      await tester.pumpWidget(
        harness(
          EditorAddMenu(
            visible: true,
            width: 288,
            child: EditorAddMenuAction(
              icon: Icons.audiotrack,
              title: 'Add Audio File',
              horizontalInset: 4,
              onTap: () {},
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(EditorAddMenu)).width, 288);
      expect(find.byType(GlassContainer), findsOneWidget);
      final surface = tester.widget<GlassContainer>(
        find.byType(GlassContainer),
      );
      expect(surface.quality, PopupGlassMaterial.quality);
      expect(surface.settings!.glassColor, EditorPopupStyle.menuTint);
      expect(surface.settings!.backerColor, EditorPopupStyle.backer);
      expect(surface.padding, const EdgeInsets.all(1));
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.style, GlassButtonStyle.transparent);
      expect(button.height, isNull);
      expect(tester.widget<Icon>(find.byIcon(Icons.audiotrack)).size, 19);
      final label = tester.widget<Text>(find.text('Add Audio File'));
      expect(label.style!.fontSize, 15);
      expect(label.style!.fontWeight, FontWeight.w500);
      final fill = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(
        fill.padding,
        const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      );
      expect((fill.decoration! as BoxDecoration).border, isNull);
      expect((fill.decoration! as BoxDecoration).gradient, isNull);
      expect(tester.getSize(find.byType(GlassButton)).width, 278);
      final contentHeight = tester.getSize(find.byType(Row)).height;
      expect(
        tester.getSize(find.byType(GlassButton)).height,
        contentHeight + 20,
      );
      expect(
        tester.getSize(find.byType(EditorAddMenu)).height,
        contentHeight + 28,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('short menu scrolls every action into an aligned clickable row', (
    tester,
  ) async {
    final calls = <String>[];
    final labels = [
      'Add Audio File',
      'Add Instrument Lane',
      'Select & Group Rows',
      'File Browser',
    ];
    await tester.pumpWidget(
      harness(
        EditorAddMenu(
          visible: true,
          width: 288,
          maxHeight: 146,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final label in labels)
                EditorAddMenuAction(
                  icon: Icons.add,
                  title: label,
                  onTap: () => calls.add(label),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in labels) {
      await Scrollable.ensureVisible(
        tester.element(find.text(label)),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      expect(find.text(label).hitTestable(), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(calls, labels);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'all desktop and tablet action callbacks fire once in config order',
    (tester) async {
      for (final tablet in [false, true]) {
        final ids = <String>[];
        final actions = buildDawAddMenuActions(
          usesTabletAddMenu: tablet,
          selectedGroupRowCount: 2,
          rowGroupingSelectionMode: false,
        );
        await tester.pumpWidget(
          harness(
            EditorAddMenu(
              visible: true,
              width: tablet ? 230 : 288,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final action in actions)
                    EditorAddMenuAction(
                      key: ValueKey(action.id),
                      icon: Icons.add,
                      title: action.title,
                      subtitle: action.subtitle,
                      onTap: () => ids.add(action.id),
                    ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tops = actions
            .map((a) => tester.getTopLeft(find.byKey(ValueKey(a.id))).dy)
            .toList();
        expect(tops, orderedEquals([...tops]..sort()));
        for (final action in actions) {
          await tester.tap(find.byKey(ValueKey(action.id)));
          await tester.pumpAndSettle();
        }
        expect(ids, actions.map((a) => a.id).toList());
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'selected, disabled and keyboard interaction use library semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var calls = 0;
      Widget action({bool enabled = true}) => EditorAddMenuAction(
        title: 'Group Rows',
        subtitle: 'Apply changes and effects together',
        icon: Icons.folder_outlined,
        selected: true,
        enabled: enabled,
        trailing: const EditorAddMenuCount(count: 2, active: true),
        onTap: () => calls++,
      );
      await tester.pumpWidget(harness(SizedBox(width: 288, child: action())));
      expect(
        tester.widget<Text>(find.text('Group Rows')).style!.color,
        EditorPopupStyle.selectedForeground,
      );
      expect(tester.getSize(find.byType(EditorAddMenuCount)).height, 24);
      final fill = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      expect(
        (fill.decoration! as BoxDecoration).color,
        EditorPopupStyle.selected,
      );
      expect(
        tester.getSemantics(find.byType(GlassButton)),
        matchesSemantics(
          label: 'Group Rows',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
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
      expect(calls, 1);
      await tester.pumpWidget(
        harness(SizedBox(width: 288, child: action(enabled: false))),
      );
      expect(
        tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
        isFalse,
      );
      await tester.tap(find.byType(GlassButton));
      await tester.pumpAndSettle();
      expect(calls, 1);
      semantics.dispose();
    },
  );

  testWidgets(
    'library reveal never moves or crops rows and hidden actions cannot activate',
    (tester) async {
      var calls = 0;
      Widget menu(bool visible) => harness(
        EditorAddMenu(
          visible: visible,
          width: 288,
          child: EditorAddMenuAction(
            title: 'File Browser',
            icon: Icons.folder_open,
            onTap: () => calls++,
          ),
        ),
      );
      await tester.pumpWidget(menu(false));
      final size = tester.getSize(find.byType(EditorAddMenu));
      await tester.pumpWidget(menu(true));
      await tester.pump(const Duration(milliseconds: 80));
      final effect = tester.widget<GlassMaterialize>(
        find.byType(GlassMaterialize),
      );
      expect(effect.scaleFrom, 1);
      expect(effect.contentSigma, 0);
      expect(effect.duration, const Duration(milliseconds: 160));
      expect(tester.getSize(find.byType(EditorAddMenu)), size);
      await tester.pumpWidget(menu(false));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .descendant(
                    of: find.byType(EditorAddMenu),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
      expect(
        tester
            .widget<ExcludeFocus>(
              find
                  .descendant(
                    of: find.byType(EditorAddMenu),
                    matching: find.byType(ExcludeFocus),
                  )
                  .first,
            )
            .excluding,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('long labels and counts wrap at 200% with reduced motion', (
    tester,
  ) async {
    for (final width in [230.0, 288.0]) {
      await tester.pumpWidget(
        harness(
          EditorAddMenu(
            visible: true,
            width: width,
            maxHeight: 300,
            child: EditorAddMenuAction(
              title: 'Select & Group Rows',
              subtitle: 'Tap row headers to select rows',
              icon: Icons.folder_outlined,
              trailing: const EditorAddMenuCount(count: 12, active: false),
              onTap: () {},
            ),
          ),
          reducedMotion: true,
          scale: 2,
        ),
      );
      final effect = tester.widget<GlassMaterialize>(
        find.byType(GlassMaterialize),
      );
      expect(effect.duration, Duration.zero);
      expect(effect.scaleFrom, 1);
      expect(effect.contentSigma, 0);
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.stretch, 0);
      expect(button.interactionScale, 1);
      expect(
        tester.getSize(find.byType(EditorAddMenuAction)).height,
        greaterThan(60),
      );
      expect(
        tester.getSize(find.byType(EditorAddMenu)).height,
        lessThanOrEqualTo(300),
      );
      await tester.ensureVisible(find.text('Tap row headers to select rows'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  test(
    'editor keeps anchors, dismissal, tutorials and every action workflow',
    () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final handler = source.substring(
        source.indexOf('  Future<void> _handleAddActionSelection('),
        source.indexOf('  List<int> _rowsForActiveGroupingAction()'),
      );
      for (final callback in [
        '_addRow()',
        '_pickAndInsertAudioTrack()',
        '_openCaptureDeck()',
        '_openSampleBrowser(',
        '_addInstrumentClipFromPicker()',
        '_createRowGroup(groupingRows)',
        '_enterRowGroupingSelectionMode()',
      ]) {
        expect(handler, contains(callback));
      }
      expect(handler, contains('Duration(milliseconds: 65)'));
      final tile = source.substring(
        source.indexOf('  Widget _buildAddActionTile('),
        source.indexOf('  Widget _buildAddActionCountPill('),
      );
      expect(tile, contains('MultiHalo('));
      expect(tile, contains("'tutorial:add_instrument'"));
      expect(tile, contains("'tutorial:add_audio'"));
      expect(source, contains('onTap: _closeAddActionsPanel,'));
      expect(source, contains('right: addActionsRight,'));
      expect(source, contains('bottom: addActionsBottom,'));
      expect(source, contains('defaultWidth: _kAddActionsPanelWidth,'));
      expect(source, contains('_handleAddActionSelection('));
    },
  );
}
