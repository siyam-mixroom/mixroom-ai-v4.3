import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';

import 'support/control_finders.dart';

void main() {
  testWidgets(
    'panel tabs keep shared height, centered labels and equal targets',
    (tester) async {
      for (final width in [88.0, 248.0, 400.0]) {
        for (final selected in [null, 0, 1, 2]) {
          final calls = <int>[];
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: EditorToolbarPanelTabs(
                    width: width,
                    labels: const ['Track', 'FX', 'Mix'],
                    selectedIndex: selected,
                    onTap: calls.add,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byType(EditorToolbarPanelTabs)),
            Size(width, EditorToolbarStyle.height),
          );
          final targets = find.byType(EditorToolbarSegment);
          final rects = [
            for (var i = 0; i < 3; i++) tester.getRect(targets.at(i)),
          ];
          for (var i = 0; i < 3; i++) {
            expect(rects[i].height, EditorToolbarStyle.height);
            expect(rects[i].width, closeTo((width - 2) / 3, .001));
            final text = find.text(['Track', 'FX', 'Mix'][i]);
            expect(
              tester.getCenter(text).dx,
              closeTo(rects[i].center.dx, .001),
            );
            expect(
              tester.getCenter(text).dy,
              closeTo(rects[i].center.dy, .001),
            );
            expect(tester.widget<Text>(text).style!.fontSize, 12);
            expect(
              tester.widget<Text>(text).style!.fontWeight,
              FontWeight.w600,
            );
            expect(
              tester.widget<EditorToolbarSegment>(targets.at(i)).selected,
              i == selected,
            );
            await tester.tap(
              controlWithLabel(
                '${i == selected ? 'Hide' : 'Show'} ${['Track', 'FX', 'Mix'][i]} panel',
              ),
            );
            await tester.pumpAndSettle();
          }
          expect(calls, [0, 1, 2]);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
