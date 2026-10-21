import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/halo.dart';
import 'package:mixroom/helpers/mix_change_highlighter.dart';
import 'package:mixroom/widgets/daw_tutorial_overlay.dart';
import 'package:mixroom/widgets/editor_add_menu_ui.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1024, 768),
    const Size(1440, 900),
  ]) {
    testWidgets('preview blocks import and other controls at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final highlighter = MixChangeHighlighter();
      var imports = 0;
      var exports = 0;
      var next = 0;
      var showTutorial = true;
      var finalStep = false;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Stack(
                children: [
                  Positioned(
                    left: 16,
                    top: 60,
                    child: Halo(
                      highlighter: highlighter,
                      haloKey: const HaloKey('add_audio'),
                      child: SizedBox(
                        width: 220,
                        child: EditorAddMenuAction(
                          icon: Icons.audiotrack,
                          title: 'Add Audio File',
                          onTap: () => imports++,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 12,
                    child: FilledButton(
                      onPressed: () => exports++,
                      child: const Text('Export'),
                    ),
                  ),
                  if (showTutorial)
                    Positioned.fill(
                      child: _overlay(
                        highlighter,
                        targets: const [HaloKey('add_audio')],
                        finalStep: finalStep,
                        onNext: () {
                          next++;
                          if (finalStep) update(() => showTutorial = false);
                        },
                        onSkip: () => update(() => showTutorial = false),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(tester.getCenter(find.text('Add Audio File')));
      await tester.tapAt(tester.getCenter(find.text('Export')));
      expect(imports, 0);
      expect(exports, 0);
      await tester.tap(find.text('Next'));
      expect(next, 1);

      // Tab stays in the tutorial rather than activating background controls.
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(
          focused.findAncestorWidgetOfExactType<DawTutorialOverlay>(),
          isNotNull,
        );
      }
      await tester.tap(find.byTooltip('Skip'));
      await tester.pump();
      await tester.tap(find.text('Add Audio File'));
      await tester.tap(find.text('Export'));
      expect(imports, 1);
      expect(exports, 1);

      update(() => showTutorial = true);
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.text('Add Audio File')));
      expect(imports, 1, reason: 'Replaying the tutorial restores its guard');
      update(() => finalStep = true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(tester.getCenter(find.text('Add Audio File')));
      expect(imports, 1, reason: 'The final step still protects the workspace');
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.tap(find.text('Add Audio File'));
      expect(imports, 2, reason: 'Done restores the normal import action');
      await tester.pumpWidget(const SizedBox());
      highlighter.dispose();
    });
  }

  testWidgets('only live action targets pass taps and complete drag gestures', (
    tester,
  ) async {
    final highlighter = MixChangeHighlighter();
    var targetMounted = true;
    var left = 16.0;
    var completed = false;
    var waiting = false;
    var taps = 0;
    var drags = 0;
    var unrelated = 0;
    var scrollbarTaps = 0;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Stack(
              children: [
                Positioned(
                  left: 16,
                  top: 60,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unrelated++,
                    child: const SizedBox(width: 80, height: 44),
                  ),
                ),
                if (targetMounted)
                  Positioned(
                    left: left,
                    top: 60,
                    child: Halo(
                      highlighter: highlighter,
                      haloKey: const HaloKey('action'),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => taps++,
                        onHorizontalDragEnd: (_) => drags++,
                        child: const SizedBox(width: 80, height: 44),
                      ),
                    ),
                  ),
                Positioned(
                  left: 400,
                  top: 60,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unrelated++,
                    child: const SizedBox(width: 80, height: 44),
                  ),
                ),
                Positioned(
                  left: 650,
                  top: 60,
                  child: Halo(
                    highlighter: highlighter,
                    haloKey: const HaloKey('scrollbar'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => scrollbarTaps++,
                      child: const SizedBox(width: 80, height: 44),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: _overlay(
                    highlighter,
                    targets: const [HaloKey('action')],
                    interactionTargets: const [
                      HaloKey('action'),
                      HaloKey('scrollbar'),
                    ],
                    actionRequired: true,
                    completed: completed,
                    waiting: waiting,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    // Hit testing works before the spotlight/card's position settles.
    await tester.tapAt(const Offset(56, 82));
    expect(taps, 1);
    await tester.dragFrom(const Offset(56, 82), const Offset(150, 0));
    expect(drags, 1);
    await tester.tapAt(const Offset(690, 82));
    expect(
      scrollbarTaps,
      1,
      reason: 'Scrollbars can work outside the spotlight',
    );
    await tester.tapAt(const Offset(440, 82));
    expect(
      unrelated,
      0,
      reason: 'The gap between allowed targets stays blocked',
    );

    update(() => left = 160);
    await tester.pump();
    await tester.tapAt(const Offset(56, 82));
    expect(
      unrelated,
      0,
      reason: 'The old spotlight is not an interaction hole',
    );
    await tester.tapAt(const Offset(200, 82));
    expect(taps, 2);

    update(() => completed = true);
    await tester.pump();
    await tester.tapAt(const Offset(200, 82));
    expect(taps, 2, reason: 'Completed actions cannot be repeated');

    update(() {
      completed = false;
      waiting = true;
    });
    await tester.pump();
    await tester.tapAt(const Offset(200, 82));
    expect(
      taps,
      2,
      reason: 'Waiting steps cannot activate background controls',
    );

    update(() {
      waiting = false;
      targetMounted = false;
    });
    await tester.pump();
    await tester.tapAt(const Offset(56, 82));
    expect(unrelated, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    highlighter.dispose();
  });
}

Widget _overlay(
  MixChangeHighlighter highlighter, {
  required List<HaloKey> targets,
  List<HaloKey>? interactionTargets,
  bool actionRequired = false,
  bool completed = false,
  bool waiting = false,
  bool finalStep = false,
  VoidCallback? onNext,
  VoidCallback? onSkip,
}) => DawTutorialOverlay(
  highlighter: highlighter,
  targets: targets,
  interactionTargets: interactionTargets,
  stepKey: finalStep ? 'done' : 'step',
  centerCard: finalStep,
  title: 'Audio tracks start here.',
  body: 'Here is where you can add audio files or recordings to the project.',
  progressLabel: 'Step 5 of 23',
  progress: 5 / 23,
  statusLabel: 'Take a look',
  hint: 'Just a preview. Select Next to continue.',
  actionRequired: actionRequired,
  completed: completed,
  waiting: waiting,
  nextLabel: finalStep ? 'Done' : 'Next',
  skipLabel: 'Skip',
  onSkip: onSkip ?? () {},
  onNext: onNext,
);
