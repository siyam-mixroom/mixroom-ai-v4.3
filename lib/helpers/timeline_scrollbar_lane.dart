import 'dart:math' as math;

/// Vertical slot for the desktop timeline scrollbar.
///
/// The loop strip is the top band of the ruler. The scrollbar used to be
/// centered on that same edge, so one click both scrolled and edited the
/// loop. The lane now ends where the ruler begins.
class TimelineScrollbarLane {
  const TimelineScrollbarLane({required this.top, required this.height});

  final double top;
  final double height;

  double get bottom => top + height;

  bool containsY(double y) => y.isFinite && y >= top && y < bottom;
}

TimelineScrollbarLane resolveTimelineScrollbarLane({
  required double timelineTop,
  required double clearGapAboveTimeline,
}) {
  final gap = clearGapAboveTimeline.isFinite
      ? math.max(0.0, clearGapAboveTimeline)
      : 0.0;
  final top = timelineTop.isFinite ? timelineTop : 0.0;
  return TimelineScrollbarLane(top: top - gap, height: gap);
}

/// True when [y] is inside the loop strip and outside the scrollbar lane.
bool timelineLoopStripOwnsY({
  required double y,
  required double loopStripTop,
  required double loopStripHeight,
  required TimelineScrollbarLane lane,
}) {
  if (!y.isFinite || !loopStripTop.isFinite || loopStripHeight <= 0) {
    return false;
  }
  final inStrip = y >= loopStripTop && y < loopStripTop + loopStripHeight;
  if (!inStrip) return false;
  return !lane.containsY(y);
}
