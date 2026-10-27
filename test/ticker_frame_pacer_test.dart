import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/ticker_frame_pacer.dart';

/// Pumps one second of display refreshes and returns how often the ticker ran.
Future<int> _ticksPerSecond(WidgetTester tester, double refreshRate) async {
  final pacer = TickerFramePacer(refreshRate: () => refreshRate);
  var ticks = 0;
  late final Ticker ticker;
  ticker = Ticker((_) {
    ticks++;
    pacer.holdAfterTick(ticker);
  });
  ticker.start();
  final refresh = Duration(
    microseconds: (Duration.microsecondsPerSecond / refreshRate).round(),
  );
  for (var i = 0; i < refreshRate.round(); i++) {
    await tester.pump(refresh);
  }
  pacer.release(ticker);
  ticker.dispose();
  return ticks;
}

void main() {
  test('ticks stay at or above the 16 ms UI gate', () {
    int refreshes(double rate) =>
        TickerFramePacer(refreshRate: () => rate).refreshesPerTick();
    expect(refreshes(0), 1);
    expect(refreshes(double.nan), 1);
    expect(refreshes(59.94), 1);
    expect(refreshes(60), 1);
    expect(refreshes(90), 2);
    expect(refreshes(119.88), 2);
    expect(refreshes(120), 2);
    expect(refreshes(144), 3);
    expect(refreshes(165), 3);
    expect(refreshes(240), 4);

    void keepsEveryTick(double rate) {
      final count = refreshes(rate);
      final gapUs = count * Duration.microsecondsPerSecond / rate;
      expect(gapUs, greaterThanOrEqualTo(16000), reason: '$rate Hz');
      expect(rate / count, greaterThanOrEqualTo(45), reason: '$rate Hz');
    }

    keepsEveryTick(90);
    keepsEveryTick(120);
    keepsEveryTick(144);
    keepsEveryTick(165);
    keepsEveryTick(240);
  });

  testWidgets('120 Hz playback ticks at 60 fps', (tester) async {
    final ticks = await _ticksPerSecond(tester, 120);
    expect(ticks, inInclusiveRange(58, 61));
  });

  testWidgets('144 Hz playback ticks at 48 fps, not 36', (tester) async {
    final ticks = await _ticksPerSecond(tester, 144);
    expect(ticks, inInclusiveRange(46, 50));
  });

  testWidgets('60 Hz keeps its full rate and 90 Hz steps to 45', (
    tester,
  ) async {
    expect(await _ticksPerSecond(tester, 60), inInclusiveRange(59, 61));
    expect(await _ticksPerSecond(tester, 90), inInclusiveRange(43, 47));
  });

  testWidgets('release cancels a hold and unmutes the ticker', (tester) async {
    final pacer = TickerFramePacer(refreshRate: () => 120);
    final ticker = Ticker((_) {})..start();
    pacer.holdAfterTick(ticker);
    expect(pacer.isHolding, isTrue);
    expect(ticker.muted, isTrue);

    pacer.release(ticker);
    expect(pacer.isHolding, isFalse);
    expect(ticker.muted, isFalse);
    ticker.dispose();
  });

  testWidgets('a hold unmutes by itself before the next wanted refresh', (
    tester,
  ) async {
    final pacer = TickerFramePacer(refreshRate: () => 120);
    final ticker = Ticker((_) {})..start();
    pacer.holdAfterTick(ticker);
    await tester.pump(const Duration(milliseconds: 12));
    expect(ticker.muted, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(ticker.muted, isFalse);
    expect(pacer.isHolding, isFalse);
    ticker.dispose();
  });
}
