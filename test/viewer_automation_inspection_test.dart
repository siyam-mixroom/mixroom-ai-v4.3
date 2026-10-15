import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';

void main() {
  testWidgets(
    'Viewer can inspect and copy automation but cannot edit or drag it',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      PlatformCapabilities.debugResetForCurrentPlatform();
      try {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (_) async => null,
        );
        var changes = 0, drags = 0;
        final points = [
          AutomationPoint(x: 50, volume: .5),
          AutomationPoint(x: 150, volume: .5),
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  height: 200,
                  child: buildAutomationLaneForTest(
                    points: points,
                    canEdit: () => false,
                    onChanged: (_) => changes++,
                    onPointDrag: () => drags++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.longPressAt(const Offset(300, 100));
        await tester.pumpAndSettle();
        expect(
          changes,
          0,
          reason: 'Long-pressing empty space must not add a point',
        );
        await tester.dragFrom(const Offset(50, 100), const Offset(40, 30));
        await tester.pumpAndSettle();
        expect(drags, 0);
        final laneGesture = tester.widget<GestureDetector>(
          find
              .descendant(
                of: find.byKey(const ValueKey('automation_lane_test')),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        laneGesture.onLongPressStart!(
          const LongPressStartDetails(
            globalPosition: Offset(150, 100),
            localPosition: Offset(150, 100),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Copy value'), findsOneWidget);
        for (final label in [
          'Type value',
          'Delete point',
          'Paste value',
          'Set to Value of Previous Point',
        ]) {
          final tile = tester.widget<ListTile>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(ListTile),
            ),
          );
          expect(tile.enabled, isFalse, reason: label);
          expect(tile.onTap, isNull, reason: label);
        }
        await tester.tap(find.text('Copy value'));
        await tester.pumpAndSettle();
        expect(changes, 0);
        expect(points.map((p) => p.volume), [.5, .5]);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        debugDefaultTargetPlatformOverride = null;
        PlatformCapabilities.debugResetForCurrentPlatform();
      }
    },
  );
  testWidgets(
    'An open automation menu and active drag cannot bypass access loss',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      PlatformCapabilities.debugResetForCurrentPlatform();
      try {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (_) async => null,
        );
        var editable = true;
        var changes = 0;
        var drags = 0;
        final points = [
          AutomationPoint(x: 50, volume: .5),
          AutomationPoint(x: 150, volume: .5),
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  height: 200,
                  child: buildAutomationLaneForTest(
                    points: points,
                    canEdit: () => editable,
                    onChanged: (_) => changes++,
                    onPointDrag: () => drags++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final drag = await tester.startGesture(const Offset(50, 100));
        await drag.moveBy(const Offset(25, 0));
        await tester.pump();
        expect(
          drags,
          greaterThan(0),
          reason: 'Editor gestures remain functional',
        );
        final beforeReduction = drags;
        editable = false;
        await drag.moveBy(const Offset(25, 0));
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          drags,
          beforeReduction,
          reason: 'The ongoing gesture rechecks current permission',
        );
        editable = true;
        final gesture = tester.widget<GestureDetector>(
          find
              .descendant(
                of: find.byKey(const ValueKey('automation_lane_test')),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        gesture.onLongPressStart!(
          const LongPressStartDetails(
            globalPosition: Offset(150, 100),
            localPosition: Offset(150, 100),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ListTile>(
                find.ancestor(
                  of: find.text('Delete point'),
                  matching: find.byType(ListTile),
                ),
              )
              .enabled,
          isTrue,
        );
        editable = false;
        await tester.tap(find.text('Delete point'));
        await tester.pumpAndSettle();
        expect(
          changes,
          0,
          reason: 'A previously enabled menu cannot mutate after downgrade',
        );
        expect(points, hasLength(2));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        debugDefaultTargetPlatformOverride = null;
        PlatformCapabilities.debugResetForCurrentPlatform();
      }
    },
  );
}
