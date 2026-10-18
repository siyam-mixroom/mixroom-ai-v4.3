import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/halo.dart';
import 'package:mixroom/helpers/mix_change_highlighter.dart';
import 'package:mixroom/widgets/daw_tutorial_overlay.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1024, 768),
    const Size(1440, 900),
  ]) {
    test('keeps card visible and target clear at $size', () {
      for (final target in [
        Rect.fromLTWH(16, 64, 44, 44),
        Rect.fromLTWH(size.width - 60, size.height - 60, 44, 44),
        Rect.fromLTWH(size.width / 2, size.height / 2, 44, 44),
      ]) {
        final layout = TutorialCardLayout(
          targets: [target],
          safe: const EdgeInsets.all(12),
        );
        final constraints = layout.getConstraintsForChild(
          BoxConstraints.tight(size),
        );
        final cardSize = Size(constraints.maxWidth, 280);
        final card = layout.getPositionForChild(size, cardSize) & cardSize;
        expect(card.left, greaterThanOrEqualTo(12));
        expect(card.top, greaterThanOrEqualTo(12));
        expect(card.right, lessThanOrEqualTo(size.width - 12));
        expect(card.bottom, lessThanOrEqualTo(size.height - 12));
        expect(card.overlaps(target), isFalse);
      }
    });
  }

  test(
    'fits beside the full volume area without covering the tab or controls',
    () {
      const size = Size(1440, 900);
      const volume = Rect.fromLTRB(12, 240, 1112, 560);
      final layout = TutorialCardLayout(
        targets: [volume],
        safe: const EdgeInsets.all(12),
      );
      final constraints = layout.getConstraintsForChild(
        BoxConstraints.tight(size),
      );
      final cardSize = Size(constraints.maxWidth, 290);
      final card = layout.getPositionForChild(size, cardSize) & cardSize;
      expect(card.overlaps(volume), isFalse);
      expect(card.overlaps(volume.inflate(12)), isFalse);
      expect(card.right, lessThanOrEqualTo(size.width - 12));
    },
  );

  test('final card centers in the safe viewport', () {
    final layout = TutorialCardLayout(
      targets: const [],
      safe: const EdgeInsets.all(12),
      centered: true,
    );
    const size = Size(1440, 900);
    const cardSize = Size(340, 260);
    final card = layout.getPositionForChild(size, cardSize) & cardSize;
    expect(card.center, size.center(Offset.zero));
  });

  test('waiting card leaves the chat history unobstructed', () {
    for (final entry in [
      (
        size: const Size(390, 844),
        history: const Rect.fromLTWH(12, 390, 366, 300),
      ),
      (
        size: const Size(1440, 900),
        history: const Rect.fromLTWH(450, 280, 540, 500),
      ),
    ]) {
      final layout = TutorialCardLayout(
        targets: [entry.history],
        safe: const EdgeInsets.all(12),
      );
      final width = layout
          .getConstraintsForChild(BoxConstraints.tight(entry.size))
          .maxWidth;
      final cardSize = Size(width, 250);
      final card = layout.getPositionForChild(entry.size, cardSize) & cardSize;
      expect(card.overlaps(entry.history.inflate(12)), isFalse);
    }
  });

  testWidgets(
    'all 23 steps hold their position through remounts and move on one smooth path',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final highlighter = MixChangeHighlighter();
      Widget harness(int step, {bool showTarget = true}) => MaterialApp(
        home: Stack(
          children: [
            if (showTarget && step != 22)
              Positioned(
                left: step.isEven ? 80 : 1220,
                top: step % 3 == 0 ? 100 : 650,
                child: Halo(
                  key: ValueKey('target-$step'),
                  highlighter: highlighter,
                  haloKey: HaloKey('target-$step'),
                  child: const SizedBox(width: 64, height: 44),
                ),
              ),
            Positioned.fill(
              key: const ValueKey('daw-tutorial-overlay'),
              child: DawTutorialOverlay(
                highlighter: highlighter,
                targets: step == 22 ? const [] : [HaloKey('target-$step')],
                centerCard: step == 22,
                stepKey: step,
                title: 'Step ${step + 1}',
                body: step.isEven ? 'A short instruction.' : 'A longer instruction that wraps across several lines so the card changes height between steps.',
                progressLabel: '${step + 1} of 23',
                progress: (step + 1) / 23,
                statusLabel: 'Take a look',
                hint: 'Select Next to continue.',
                actionRequired: false,
                completed: false,
                waiting: false,
                nextLabel: 'Next',
                skipLabel: 'Skip',
                onSkip: () {},
                onNext: () {},
              ),
            ),
          ],
        ),
      );
      Offset position() => tester.getTopLeft(find.byType(EditorPopupSurface));
      Future<void> frames(int count) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      await tester.pumpWidget(harness(0));
      await frames(40);
      for (var step = 1; step < 23; step++) {
        final start = position();
        await tester.pumpWidget(harness(step, showTarget: false));
        // A new card size must not re-solve the old anchor and jump on this frame.
        expect(
          (position() - start).distance,
          lessThan(0.01),
          reason: 'Step ${step + 1} changed position before its target settled',
        );
        if (step != 22) {
          await frames(8);
          expect((position() - start).distance, lessThan(0.01));
        }
        await tester.pumpWidget(harness(step));
        final positions = <Offset>[position()];
        for (var frame = 0; frame < 48; frame++) {
          await frames(1);
          positions.add(position());
        }
        final end = positions.last;
        final travel = end - start;
        for (var i = 1; i < positions.length; i++) {
          final delta = positions[i] - positions[i - 1];
          expect(
            delta.dx * travel.dx,
            greaterThanOrEqualTo(-0.01),
            reason: 'Step ${step + 1} reversed horizontally',
          );
          expect(
            delta.dy * travel.dy,
            greaterThanOrEqualTo(-0.01),
            reason: 'Step ${step + 1} reversed vertically',
          );
          expect(
            delta.distance,
            lessThan(200),
            reason: 'Step ${step + 1} jumped between frames',
          );
        }
      }
      expect(
        tester.getRect(find.byType(EditorPopupSurface)).center,
        const Offset(720, 450),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      highlighter.dispose();
    },
  );

  testWidgets(
    'retargeting during a move starts at the current visible position',
    (tester) async {
      final highlighter = MixChangeHighlighter();
      var step = 0;
      var left = 20.0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Stack(
                children: [
                  Positioned(
                    left: left,
                    top: 80,
                    child: Halo(
                      highlighter: highlighter,
                      haloKey: const HaloKey('moving'),
                      child: const SizedBox(width: 44, height: 44),
                    ),
                  ),
                  Positioned.fill(
                    key: const ValueKey('daw-tutorial-overlay'),
                    child: DawTutorialOverlay(
                      highlighter: highlighter,
                      targets: const [HaloKey('moving')],
                      stepKey: step,
                      title: 'Step $step',
                      body: step == 2
                          ? 'A longer instruction that changes the card height while it is still moving across the screen.'
                          : 'Short instruction.',
                      progressLabel: 'Step $step',
                      progress: 0.5,
                      statusLabel: 'Take a look',
                      hint: 'Select Next to continue.',
                      actionRequired: false,
                      completed: false,
                      waiting: false,
                      nextLabel: 'Next',
                      skipLabel: 'Skip',
                      onSkip: () {},
                      onNext: () {},
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
      Future<void> frames(int count) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      Offset position() => tester.getTopLeft(find.byType(EditorPopupSurface));
      await frames(40);
      update(() {
        step = 1;
        left = 700;
      });
      await frames(20);
      final midFlight = position();
      update(() {
        step = 2;
        left = 300;
      });
      await tester.pump();
      expect((position() - midFlight).distance, lessThan(0.01));
      var previous = position();
      for (var i = 0; i < 48; i++) {
        await frames(1);
        expect((position() - previous).distance, lessThan(120));
        previous = position();
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      highlighter.dispose();
    },
  );

  for (final size in [const Size(320, 568), const Size(390, 844)]) {
    testWidgets(
      'phone timeline tutorial clears the first track and dock at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final highlighter = MixChangeHighlighter();
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: const EdgeInsets.only(bottom: 34),
                textScaler: const TextScaler.linear(1.5),
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 80,
                    bottom: 160,
                    child: Halo(
                      highlighter: highlighter,
                      haloKey: const HaloKey('timeline'),
                      child: const SizedBox(),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 120,
                    child: Halo(
                      highlighter: highlighter,
                      haloKey: const HaloKey('first-track'),
                      child: const SizedBox(width: 80, height: 80),
                    ),
                  ),
                  Positioned.fill(
                    child: DawTutorialOverlay(
                      highlighter: highlighter,
                      targets: const [HaloKey('timeline')],
                      placementTargets: const [HaloKey('first-track')],
                      belowTarget: true,
                      bottomClearance: 172,
                      stepKey: 'phone-timeline',
                      title: 'This is the timeline.',
                      body: 'Every clip lives here. Move, trim, and arrange your song from left to right.',
                      progressLabel: 'Step 1 of 23',
                      progress: 1 / 23,
                      statusLabel: 'Take a look',
                      hint: 'Select Next to continue.',
                      actionRequired: false,
                      completed: false,
                      waiting: false,
                      nextLabel: 'Next',
                      skipLabel: 'Skip',
                      onSkip: () {},
                      onNext: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final card = tester.getRect(find.byType(EditorPopupSurface));
        expect(card.top, greaterThanOrEqualTo(218));
        expect(card.bottom, lessThanOrEqualTo(size.height - 172 - 34));
        expect(card.height, greaterThan(0));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        highlighter.dispose();
      },
    );
  }

  testWidgets('halo anchors track layout and unregister after removal', (
    tester,
  ) async {
    final highlighter = MixChangeHighlighter();
    const target = HaloKey('tutorial:test');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Halo(
            highlighter: highlighter,
            haloKey: target,
            child: const SizedBox(width: 48, height: 48),
          ),
        ),
      ),
    );
    expect(highlighter.targetBounds([target]).single.size, const Size(48, 48));
    highlighter.trigger([target], persistent: true);
    await tester.pump(const Duration(seconds: 30));
    expect(highlighter.active.value, contains(target));
    await tester.pumpWidget(const SizedBox());
    expect(highlighter.targetBounds([target]), isEmpty);
    highlighter.dispose();
  });

  testWidgets(
    'preview, action, and completed states stay explicit and allow target taps',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final highlighter = MixChangeHighlighter();
      const target = HaloKey('tutorial:test');
      var taps = 0;
      var next = 0;
      var skipped = 0;
      Widget harness({
        bool action = false,
        bool completed = false,
        double scale = 1,
        bool skipAction = false,
      }) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            textScaler: TextScaler.linear(scale),
          ),
          child: Stack(
            children: [
              Positioned(
                left: 20,
                top: 80,
                child: Halo(
                  highlighter: highlighter,
                  haloKey: target,
                  child: GestureDetector(
                    onTap: () => taps++,
                    child: Container(width: 48, height: 48, color: Colors.blue),
                  ),
                ),
              ),
              Positioned.fill(
                child: DawTutorialOverlay(
                  highlighter: highlighter,
                  targets: const [target],
                  stepKey: 'test',
                  title: 'Add audio files',
                  body: 'This is where you can import recordings.',
                  progressLabel: 'Step 5 of 23',
                  progress: 5 / 23,
                  statusLabel: completed
                      ? 'Action completed'
                      : action
                      ? 'Try it now'
                      : 'Take a look',
                  hint: completed
                      ? 'Moving to the next step…'
                      : action
                      ? 'Tap the highlighted control.'
                      : 'Just a preview. Select Next to continue.',
                  actionRequired: action,
                  completed: completed,
                  waiting: false,
                  nextLabel: 'Next',
                  skipLabel: 'Skip',
                  skipActionLabel: 'Skip AI demo',
                  onSkipAction: skipAction ? () => skipped++ : null,
                  onSkip: () {},
                  onNext: action ? null : () => next++,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(harness());
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Take a look'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      final textContext = tester.element(find.text('Add audio files'));
      expect(
        DefaultTextStyle.of(textContext).style.decoration,
        TextDecoration.none,
      );
      await tester.tap(find.text('Next'));
      expect(next, 1);
      await tester.pumpWidget(harness(action: true));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Try it now'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      await tester.tapAt(const Offset(44, 104));
      expect(taps, 1);
      await tester.pumpWidget(harness(action: true, completed: true));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(find.text('Action completed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(harness(skipAction: true));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Skip AI demo'));
      expect(skipped, 1);
      await tester.pumpWidget(harness(scale: 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      highlighter.dispose();
    },
  );
}
