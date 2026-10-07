import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/timeline_scrollbar_lane.dart';

void main() {
  const timelineTop = 80.0;
  const clearGap = 12.0;
  const loopStripHeight = 16.0;

  TimelineScrollbarLane lane() {
    return resolveTimelineScrollbarLane(
      timelineTop: timelineTop,
      clearGapAboveTimeline: clearGap,
    );
  }

  test('the scrollbar ends where the loop strip starts', () {
    final actual = lane();

    expect(actual.bottom, timelineTop);
    expect(actual.height, clearGap);
    expect(actual.top, timelineTop - clearGap);
  });

  test('a click on the loop strip does not hit the scrollbar', () {
    final actual = lane();

    expect(
      timelineLoopStripOwnsY(
        y: timelineTop,
        loopStripTop: timelineTop,
        loopStripHeight: loopStripHeight,
        lane: actual,
      ),
      isTrue,
    );
    expect(
      timelineLoopStripOwnsY(
        y: timelineTop + loopStripHeight - 0.5,
        loopStripTop: timelineTop,
        loopStripHeight: loopStripHeight,
        lane: actual,
      ),
      isTrue,
    );
    expect(actual.containsY(timelineTop), isFalse);
    expect(actual.containsY(timelineTop + 4), isFalse);
  });

  test('a click in the gap above the strip still hits the scrollbar', () {
    final actual = lane();

    expect(actual.containsY(timelineTop - 0.5), isTrue);
    expect(actual.containsY(actual.top), isTrue);
    expect(
      timelineLoopStripOwnsY(
        y: timelineTop - 1,
        loopStripTop: timelineTop,
        loopStripHeight: loopStripHeight,
        lane: actual,
      ),
      isFalse,
    );
  });

  test('the scrollbar does not cover the controls above the gap', () {
    final actual = lane();

    expect(actual.containsY(actual.top - 0.5), isFalse);
  });

  test('a missing gap leaves no scrollbar lane', () {
    final actual = resolveTimelineScrollbarLane(
      timelineTop: timelineTop,
      clearGapAboveTimeline: double.nan,
    );

    expect(actual.height, 0);
    expect(actual.containsY(timelineTop - 1), isFalse);
  });
}
