import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/cloud_llm_service.dart';
import 'package:mixroom/ai/dictation_waveform.dart';
import 'package:mixroom/widgets/chat_usage_ring.dart';

void main() {
  test('PCM history follows microphone power, handles split samples and resets between takes', () {
    final waveform = DictationWaveform();
    final buffer = ByteData(640 * 2);
    var notifications = 0;
    waveform.addListener(() => notifications++);
    waveform.addPcm(buffer.buffer.asUint8List());
    expect(waveform.recent(0), 0);
    for (var offset = 0; offset < buffer.lengthInBytes; offset += 2) {
      buffer.setInt16(offset, -8192, Endian.little);
    }
    final bytes = buffer.buffer.asUint8List();
    waveform.addPcm(Uint8List.sublistView(bytes, 0, 5));
    expect(notifications, 1);
    waveform.addPcm(Uint8List.sublistView(bytes, 5));
    expect(waveform.recent(0), closeTo(0.888, 0.01));
    expect(waveform.recent(1), 0);
    waveform.addPcm(Uint8List(640 * 2));
    expect(waveform.recent(0), 0);
    expect(waveform.recent(1), greaterThan(.8));
    waveform.clear();
    expect(waveform.recent(1), 0);
    waveform.dispose();
  });

  testWidgets(
    'usage ring shows the tighter limit, reveals both windows on hover and opens on click',
    (tester) async {
      final status = AiPromptRateLimitStatus.fromAgentQuota({
        'daily': {'used': 4, 'limit': 20, 'remaining': 16},
        'weekly': {'used': 93, 'limit': 100, 'remaining': 7},
        'can_submit': true,
        'extra_prompts_remaining': 3,
      });
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ChatUsageRing(
                status: status,
                loading: false,
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      );
      final ring = find.byKey(const ValueKey('chat-usage'));
      final indicator = find.descendant(
        of: ring,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(tester.widget<CircularProgressIndicator>(indicator).value, 0.07);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(ring));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining('Weekly  93/100 · 7% left'), findsOneWidget);
      await tester.tap(ring);
      expect(taps, 1);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'unlimited and unavailable states have distinct readings and remain clickable',
    (tester) async {
      var taps = 0;
      Future<void> show(
        AiPromptRateLimitStatus? status, {
        bool loading = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatUsageRing(
                status: status,
                loading: loading,
                onTap: () => taps++,
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('chat-usage')));
      }

      const window = {
        'used': 17,
        'limit': null,
        'remaining': 1000000000,
        'unlimited': true,
      };
      await show(
        AiPromptRateLimitStatus.fromAgentQuota({
          'daily': window,
          'weekly': window,
          'can_submit': true,
        }),
      );
      expect(find.byIcon(Icons.all_inclusive), findsOneWidget);
      expect(
        find.byTooltip(
          'Prompt usage\nDaily  17 used · Unlimited\nWeekly  17 used · Unlimited',
        ),
        findsOneWidget,
      );
      await show(null);
      expect(find.byTooltip('Prompt usage\nUsage unavailable'), findsOneWidget);
      await show(null, loading: true);
      expect(find.byTooltip('Prompt usage\nLoading usage…'), findsOneWidget);
      expect(taps, 3);
    },
  );
}
