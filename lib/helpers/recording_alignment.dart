import 'dart:math' as math;

/// Keep audio before timeline zero out of the clip, including after reopening.
({double timeMs, Duration trimStart}) recordingPlacement(
  double timelineStartMs,
) {
  return (
    timeMs: math.max(0.0, timelineStartMs),
    trimStart: Duration(milliseconds: math.max(0.0, -timelineStartMs).round()),
  );
}
