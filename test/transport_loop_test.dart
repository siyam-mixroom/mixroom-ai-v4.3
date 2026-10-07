import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/transport_loop.dart';

void main() {
  group('wrapTransportClockToLoop', () {
    test('leaves clocks inside the region unchanged', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 180),
        loopEnabled: true,
        loopStartMs: 100,
        loopEndMs: 250,
      );

      expect(actual, const Duration(milliseconds: 180));
    });

    test('wraps a 200ms loop at the end marker', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 300),
        loopEnabled: true,
        loopStartMs: 100,
        loopEndMs: 300,
      );

      expect(actual, const Duration(milliseconds: 100));
    });

    test('wraps overshoot on a 120ms loop instead of running past it', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 520),
        loopEnabled: true,
        loopStartMs: 400,
        loopEndMs: 520,
      );

      expect(actual, const Duration(milliseconds: 400));
    });

    test('wraps multiple overshoots on a 100ms loop', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 350),
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 100,
      );

      expect(actual, const Duration(milliseconds: 50));
    });

    test('does not wrap when looping is off', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 800),
        loopEnabled: false,
        loopStartMs: 0,
        loopEndMs: 100,
      );

      expect(actual, const Duration(milliseconds: 800));
    });

    test('does not wrap an empty loop region', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 800),
        loopEnabled: true,
        loopStartMs: 200,
        loopEndMs: 200,
      );

      expect(actual, const Duration(milliseconds: 800));
    });

    test('wraps a clock sitting exactly on the end marker', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 150),
        loopEnabled: true,
        loopStartMs: 50,
        loopEndMs: 150,
      );

      expect(actual, const Duration(milliseconds: 50));
    });

    test('leaves a clock one millisecond before the end unchanged', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 149),
        loopEnabled: true,
        loopStartMs: 50,
        loopEndMs: 150,
      );

      expect(actual, const Duration(milliseconds: 149));
    });

    test('does not pull a paused clock from past the loop back in', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 40),
        loopEnabled: true,
        loopStartMs: 100,
        loopEndMs: 200,
      );

      expect(actual, const Duration(milliseconds: 40));
    });

    test('wraps the 50ms UI minimum loop length', () {
      final actual = wrapTransportClockToLoop(
        clock: const Duration(milliseconds: 175),
        loopEnabled: true,
        loopStartMs: 100,
        loopEndMs: 150,
      );

      expect(actual, const Duration(milliseconds: 125));
    });
  });

  group('transportLoopedFromEndToStart', () {
    test('a real wrap from the end to the start counts', () {
      expect(
        transportLoopedFromEndToStart(
          previousSec: 5.9,
          nextSec: 0.05,
          loopEnabled: true,
          loopStartMs: 0,
          loopEndMs: 6000,
        ),
        isTrue,
      );
    });

    test('a small backward nudge inside a short loop does not count', () {
      expect(
        transportLoopedFromEndToStart(
          previousSec: 0.04,
          nextSec: 0.01,
          loopEnabled: true,
          loopStartMs: 0,
          loopEndMs: 100,
        ),
        isFalse,
      );
    });
  });

  group('reconcileLoopedPlayheadSeconds', () {
    test('keeps a playhead that is only slightly ahead of the engine', () {
      final actual = reconcileLoopedPlayheadSeconds(
        displayedSec: 0.12,
        nativeSec: 0.08,
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 2000,
      );

      expect(actual, closeTo(0.12, 0.001));
    });

    test('accepts the engine when the loop really wrapped', () {
      final actual = reconcileLoopedPlayheadSeconds(
        displayedSec: 1.95,
        nativeSec: 0.04,
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 2000,
      );

      expect(actual, closeTo(0.04, 0.001));
    });

    test('does not hold a fake clock when the engine is far behind', () {
      final actual = reconcileLoopedPlayheadSeconds(
        displayedSec: 0.4,
        nativeSec: 0.0,
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 2000,
      );

      expect(actual, closeTo(0.0, 0.001));
    });
  });

  group('isTransportLoopRegionValid', () {
    test('requires a positive-length enabled region', () {
      expect(
        isTransportLoopRegionValid(
          loopEnabled: true,
          loopStartMs: 0,
          loopEndMs: 120,
        ),
        isTrue,
      );
      expect(
        isTransportLoopRegionValid(
          loopEnabled: true,
          loopStartMs: 120,
          loopEndMs: 120,
        ),
        isFalse,
      );
      expect(
        isTransportLoopRegionValid(
          loopEnabled: false,
          loopStartMs: 0,
          loopEndMs: 120,
        ),
        isFalse,
      );
      expect(
        isTransportLoopRegionValid(
          loopEnabled: true,
          loopStartMs: 200,
          loopEndMs: 100,
        ),
        isFalse,
      );
    });
  });
}
