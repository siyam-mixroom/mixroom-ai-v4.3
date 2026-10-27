import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Lets a [Ticker] skip display refreshes so it runs close to [targetFps].
///
/// A muted ticker requests no frames. The ticker is unmuted halfway between
/// the last skipped refresh and the next wanted one, so timer jitter can't
/// cost an extra frame. Displays at or below [targetFps] are never throttled.
///
/// [minTickInterval] is the shortest gap the UI will actually show. A closer
/// gap is stretched by one more refresh, so a tick is never thrown away.
/// On a 144 Hz display that is 3 refreshes (48 Hz), not 2 (72 Hz). Two
/// refreshes are 13.9 ms apart, and a 16 ms UI gate would keep only every
/// other tick.
class TickerFramePacer {
  TickerFramePacer({
    this.targetFps = 60,
    this.minTickInterval = const Duration(milliseconds: 16),
    double Function()? refreshRate,
  }) : _refreshRate = refreshRate ?? _implicitViewRefreshRate;

  final double targetFps;
  final Duration minTickInterval;
  final double Function() _refreshRate;
  Timer? _resumeTimer;

  bool get isHolding => _resumeTimer != null;

  /// How many display refreshes one tick should span.
  int refreshesPerTick() {
    final rate = _refreshRate();
    if (!rate.isFinite || rate <= 0 || targetFps <= 0) return 1;
    var refreshes = (rate / targetFps + 0.05).floor();
    if (refreshes < 1) refreshes = 1;
    final minUs = minTickInterval.inMicroseconds;
    if (minUs <= 0) return refreshes;
    while (refreshes * Duration.microsecondsPerSecond < minUs * rate) {
      if (refreshes >= rate) return refreshes;
      refreshes++;
    }
    return refreshes;
  }

  /// Call from the ticker callback to skip the refreshes until the next tick.
  void holdAfterTick(Ticker ticker) {
    if (_resumeTimer != null) return;
    final refreshes = refreshesPerTick();
    if (refreshes <= 1) return;
    final refreshPeriodUs = Duration.microsecondsPerSecond / _refreshRate();
    final waitUs = ((refreshes - 0.5) * refreshPeriodUs).round();
    ticker.muted = true;
    _resumeTimer = Timer(Duration(microseconds: waitUs), () {
      _resumeTimer = null;
      ticker.muted = false;
    });
  }

  /// Cancels a pending hold and lets [ticker] run at the display rate again.
  void release(Ticker? ticker) {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    if (ticker != null && ticker.muted) ticker.muted = false;
  }

  static double _implicitViewRefreshRate() =>
      WidgetsBinding
          .instance
          .platformDispatcher
          .implicitView
          ?.display
          .refreshRate ??
      0;
}
