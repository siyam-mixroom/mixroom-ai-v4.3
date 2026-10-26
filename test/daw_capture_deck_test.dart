import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/daw_capture_deck.dart';

void main() {
  Future<void> pumpDeck(
    WidgetTester tester, {
    bool desktop = true,
    bool recording = false,
    bool starting = false,
    bool busy = false,
    bool canBounceSelection = true,
    bool canFreezeRow = true,
    bool canCleanUpRecording = true,
    double? height,
    double textScale = 1,
    List<double> recordingPeaks = const <double>[0.12, 0.48, 0.31, 0.76],
    VoidCallback? onClose,
    Future<void> Function()? onStartRecording,
    Future<void> Function()? onStopRecording,
    Future<void> Function()? onCaptureMix,
    Future<void> Function()? onBounceSelection,
    Future<void> Function()? onFreezeRow,
    Future<void> Function()? onCleanUpRecording,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: SizedBox(
              width: desktop ? 760 : 360,
              height: height ?? (desktop ? 420 : 560),
              child: DawCaptureDeck(
                desktop: desktop,
                fullscreen: false,
                busy: busy,
                recording: recording,
                starting: starting,
                playing: false,
                recordingPeaks: recordingPeaks,
                selectedRowName: 'Vocals',
                selectedClipLabel: 'Lead take',
                selectedClipCount: 1,
                canBounceSelection: canBounceSelection,
                canFreezeRow: canFreezeRow,
                canCleanUpRecording: canCleanUpRecording,
                onFullscreenChanged: (_) {},
                onClose: onClose ?? () {},
                onStartRecording: onStartRecording ?? () async {},
                onStopRecording: onStopRecording ?? () async {},
                onCaptureMix: onCaptureMix ?? () async {},
                onBounceSelection: onBounceSelection ?? () async {},
                onFreezeRow: onFreezeRow ?? () async {},
                onOpenExport: () async {},
                onCleanUpRecording: onCleanUpRecording ?? () async {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('short capture deck keeps every action reachable', (
    tester,
  ) async {
    var freezeCalls = 0;
    await pumpDeck(tester, height: 360, onFreezeRow: () async => freezeCalls++);
    expect(tester.takeException(), isNull);
    final freeze = find.byKey(const ValueKey('capture_deck_freeze_button'));
    await tester.ensureVisible(freeze);
    await tester.pumpAndSettle();
    await tester.tap(freeze);
    await tester.pump();
    expect(freezeCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop capture deck exposes recording and bounce controls', (
    tester,
  ) async {
    var recordStarted = false;
    var mixCaptured = false;
    var bounced = false;
    var cleaned = false;

    await pumpDeck(
      tester,
      onStartRecording: () async => recordStarted = true,
      onCaptureMix: () async => mixCaptured = true,
      onBounceSelection: () async => bounced = true,
      onCleanUpRecording: () async => cleaned = true,
    );

    expect(find.byKey(const ValueKey('daw_capture_deck')), findsOneWidget);
    expect(find.text('Capture Deck'), findsOneWidget);
    expect(find.text('Lead take'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('capture_deck_record_button')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('capture_deck_capture_mix_button')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('capture_deck_bounce_button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('capture_deck_cleanup_button')));
    await tester.pump();

    expect(recordStarted, isTrue);
    expect(mixCaptured, isTrue);
    expect(bounced, isTrue);
    expect(cleaned, isTrue);
  });

  testWidgets(
    'mobile capture deck uses compact actions and disables invalid work',
    (tester) async {
      var bounced = false;
      var frozen = false;

      await pumpDeck(
        tester,
        desktop: false,
        canBounceSelection: false,
        canFreezeRow: false,
        canCleanUpRecording: false,
        onBounceSelection: () async => bounced = true,
        onFreezeRow: () async => frozen = true,
      );

      expect(find.text('Bounce'), findsOneWidget);
      expect(find.text('Freeze Track'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('capture_deck_bounce_button')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('capture_deck_freeze_button')),
      );
      await tester.pump();

      expect(bounced, isFalse);
      expect(frozen, isFalse);
    },
  );

  testWidgets('compact capture action keeps its complete label visible', (
    tester,
  ) async {
    var calls = 0;
    await pumpDeck(tester, desktop: false, onFreezeRow: () async => calls++);
    final label = tester.widget<Text>(find.text('Freeze Track'));
    expect(label.maxLines, 2);
    expect(label.textAlign, TextAlign.center);
    final target = find.byKey(const ValueKey('capture_deck_freeze_button'));
    expect(tester.getSize(target), const Size(104, 42));
    await tester.tap(target);
    await tester.pump();
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty live waveform does not draw synthetic audio', (
    tester,
  ) async {
    await pumpDeck(tester, recordingPeaks: const <double>[]);

    expect(find.text('No live input yet'), findsOneWidget);
  });
  for (final desktop in [true, false]) {
    testWidgets(
      'pending capture is cancellable without claiming recording ($desktop)',
      (tester) async {
        var canceled = 0;
        await pumpDeck(
          tester,
          desktop: desktop,
          starting: true,
          recording: false,
          recordingPeaks: const [],
          onStopRecording: () async {
            canceled++;
          },
        );
        expect(find.text('Preparing recording…'), findsOneWidget);
        expect(find.text('Recording input'), findsNothing);
        expect(find.text('Cancel recording start'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('capture_deck_record_button')),
        );
        await tester.pump();
        expect(canceled, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
