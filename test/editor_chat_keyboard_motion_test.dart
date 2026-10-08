import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_chat_ui.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final size in [const Size(1024, 768), const Size(1387, 969)]) {
      for (final reduced in [false, true]) {
        testWidgets('$platform $size reduced=$reduced chat follows keyboard', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduced),
                child: child!,
              ),
              home: const _ChatPositionFixture(isDesktop: false),
            ),
          );
          await tester.pumpAndSettle();

          final bar = find.byKey(const ValueKey('input'));
          final history = find.byKey(const ValueKey('history'));
          void check(double inset) {
            expect(
              tester.getRect(bar).bottom,
              closeTo(size.height - 12 - inset, .01),
            );
            expect(
              tester.getRect(bar).top - tester.getRect(history).bottom,
              closeTo(12, .01),
            );
            expect(tester.takeException(), isNull);
          }

          check(0);
          // Repeated incremental OS metrics, including reversal before settling.
          for (var repeat = 0; repeat < 3; repeat++) {
            for (final inset in [
              20.0,
              80.0,
              160.0,
              240.0,
              300.0,
              160.0,
              80.0,
              0.0,
            ]) {
              tester.view.viewInsets = FakeViewPadding(bottom: inset);
              await tester.pump();
              check(inset);
              await tester.pump(const Duration(milliseconds: 16));
              check(inset);
            }
          }
          expect(tester.hasRunningAnimations, false);
        });
      }
    }
  }

  for (final reduced in [false, true]) {
    testWidgets('desktop retains resize transition reduced=$reduced', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: const _ChatPositionFixture(isDesktop: true),
        ),
      );
      await tester.pumpAndSettle();
      for (final position in tester.widgetList<AnimatedPositioned>(
        find.byType(AnimatedPositioned),
      )) {
        expect(
          position.duration,
          reduced ? Duration.zero : const Duration(milliseconds: 190),
        );
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);
      await tester.pump();
      expect(tester.hasRunningAnimations, !reduced);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  test('real history and floating input use the same motion policy', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final history = source.substring(
      source.indexOf('  Widget _buildAnchoredChatHistoryOverlay()'),
      source.indexOf('  Widget _buildFloatingTabletDesktopChatBarOverlay()'),
    );
    final input = source.substring(
      source.indexOf('  Widget _buildFloatingTabletDesktopChatBarOverlay()'),
      source.indexOf('  void _handleBottomAddButtonTap()'),
    );
    for (final section in [history, input]) {
      expect(section, contains('duration: editorChatPositionDuration('));
      expect(
        section,
        contains('isDesktop: PlatformCapabilities.current.isDesktop'),
      );
      expect(section, contains('_displayedBottomChatBarRectForOverlay('));
    }
  });
}

class _ChatPositionFixture extends StatelessWidget {
  const _ChatPositionFixture({required this.isDesktop});
  final bool isDesktop;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final duration = editorChatPositionDuration(context, isDesktop: isDesktop);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          AnimatedPositioned(
            duration: duration,
            curve: Curves.easeOutCubic,
            left: 100,
            right: 100,
            bottom: 72 + inset,
            height: 200,
            child: const ColoredBox(
              key: ValueKey('history'),
              color: Colors.grey,
            ),
          ),
          AnimatedPositioned(
            duration: duration,
            curve: Curves.easeOutCubic,
            left: 100,
            right: 100,
            bottom: 12 + inset,
            height: 48,
            child: const ColoredBox(key: ValueKey('input'), color: Colors.blue),
          ),
        ],
      ),
    );
  }
}
