import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/tablet_daw_panel_layout.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';

void main() {
  testWidgets('wide bottom row centers the capped chat bar in the button gap', (
    tester,
  ) async {
    for (final screenWidth in <double>[1600, 3456]) {
      await _pumpBottomRow(tester, screenWidth: screenWidth);

      final chat = tester.getRect(find.byKey(const Key('chat')));
      final slot = tester.getRect(find.byKey(const Key('chat-slot')));
      final loop = tester.getRect(find.byKey(const Key('loop')));
      final mix = tester.getRect(find.byKey(const Key('mix')));

      expect(chat.width, TabletDawPanelLayout.bottomTabletChatMaxWidth);
      expect(chat.center.dx, closeTo(slot.center.dx, 0.5));
      expect(chat.left, greaterThan(loop.right));
      expect(chat.right, lessThan(mix.left));
      expect(slot.center.dx, isNot(closeTo(screenWidth / 2, 1)));
      expect(
        _expandedChatBarRect(baseRect: chat, stackWidth: screenWidth),
        chat,
      );
    }
  });

  testWidgets('narrower rows fill the gap instead of overlapping the buttons', (
    tester,
  ) async {
    for (final screenWidth in <double>[1000, 800, 520, 360]) {
      await _pumpBottomRow(tester, screenWidth: screenWidth);

      final chat = tester.getRect(find.byKey(const Key('chat')));
      final slot = tester.getRect(find.byKey(const Key('chat-slot')));
      final loop = tester.getRect(find.byKey(const Key('loop')));
      final mix = tester.getRect(find.byKey(const Key('mix')));

      expect(chat.left, closeTo(slot.left, 0.5));
      expect(chat.right, closeTo(slot.right, 0.5));
      expect(
        chat.width,
        lessThan(TabletDawPanelLayout.bottomTabletChatMaxWidth),
      );
      expect(chat.left, greaterThan(loop.right));
      expect(chat.right, lessThan(mix.left));
      expect(tester.takeException(), isNull);
    }
  });

  test(
    'editor centers the capped chat slot and keeps overlays on that slot',
    () {
      final editor = File('lib/screens/audio_editor.dart').readAsStringSync();
      final start = editor.indexOf(
        'Widget _buildTabletDesktopBottomControlRow',
      );
      final end = editor.indexOf('Widget _buildTabletDesktopUndoRedoPill');
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final row = editor.substring(start, end);

      expect(row, contains('alignment: Alignment.center,'));
      expect(row, isNot(contains('? Alignment.centerLeft')));
      expect(row, contains('key: _bottomChatBarAnchorKey'));
      expect(row, contains('maxWidth: chatMaxWidth'));

      final expandStart = editor.indexOf('Rect _expandedBottomChatBarRect');
      final expandEnd = editor.indexOf(
        'Rect _displayedBottomChatBarRectForOverlay',
      );
      final expand = editor.substring(expandStart, expandEnd);
      expect(expand, contains('editorExpandedChatBarRect('));
      expect(expand, contains('baseRect: baseRect'));
      expect(expand, contains('maxWidth: maxWidth'));
      expect(expand, contains('_kDesktopDawChatBarMaxWidth'));
      expect(expand, contains('mixRect.left - 10.0'));
      expect(
        editor.contains('_topPopupAnchorRect(_bottomChatBarAnchorKey)'),
        isTrue,
      );
    },
  );
}

Future<void> _pumpBottomRow(
  WidgetTester tester, {
  required double screenWidth,
}) async {
  await tester.binding.setSurfaceSize(Size(screenWidth, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: _BottomChatRowProbe(screenWidth: screenWidth),
        ),
      ),
    ),
  );
}

class _BottomChatRowProbe extends StatelessWidget {
  const _BottomChatRowProbe({required this.screenWidth});

  final double screenWidth;

  @override
  Widget build(BuildContext context) {
    final compact = screenWidth < 860;
    final chatMaxWidth = TabletDawPanelLayout.bottomTabletChatMaxWidthForScreen(
      screenWidth,
    );
    final controlGap = compact ? 8.0 : 10.0;
    final transportGap = compact ? 10.0 : 16.0;
    final railInset = compact ? 4.0 : 6.0;
    final leftLaneWidth = math.max(
      0.0,
      TabletDawPanelLayout.expandedLeftPanelWidth(availableWidth: screenWidth) -
          28.0,
    );

    Widget button(String name) {
      return SizedBox(key: Key(name), width: 48, height: 48);
    }

    return SizedBox(
      width: screenWidth,
      height: 68,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: leftLaneWidth, height: 48),
          SizedBox(width: transportGap + railInset),
          button('metronome'),
          SizedBox(width: controlGap),
          button('loop'),
          SizedBox(width: controlGap),
          Expanded(
            child: SizedBox(
              key: const Key('chat-slot'),
              width: double.infinity,
              height: 48,
              child: Align(
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: math.min(
                      chatMaxWidth,
                      TabletDawPanelLayout.bottomTabletChatMinWidth,
                    ),
                    maxWidth: chatMaxWidth,
                  ),
                  child: const SizedBox(
                    key: Key('chat'),
                    width: double.infinity,
                    height: 48,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: controlGap),
          button('mix'),
          SizedBox(width: controlGap),
          button('add'),
        ],
      ),
    );
  }
}

Rect _expandedChatBarRect({
  required Rect baseRect,
  required double stackWidth,
}) {
  final maxWidth = TabletDawPanelLayout.bottomTabletChatMaxWidthForScreen(
    stackWidth,
  );
  const rightMargin = 16.0;
  final availableRight = math.max(baseRect.right, stackWidth - rightMargin);
  return editorExpandedChatBarRect(
    baseRect: baseRect,
    availableRight: availableRight,
    maxWidth: maxWidth,
  );
}
