import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/editor_timeline_ruler_layout.dart';

void main() {
  EditorTimelineRulerLayout resolve({
    double bpm = 120,
    int beatUnit = 4,
    double scale = 0.05,
    double offset = 0,
    double width = 840,
  }) => EditorTimelineRulerLayout.resolve(
    bpm: bpm,
    beatUnit: beatUnit,
    pixelsPerMs: scale,
    scrollOffsetMs: offset,
    viewportWidth: width,
  );

  test('ruler is zero based and labels beats, not only bars', () {
    final ruler = resolve();
    expect(ruler.beatMs, 500);
    expect(ruler.labelStride, 1);
    expect(
      [for (var i = 0; i < 5; i++) ruler.labelAt(i)],
      ['0', '1', '2', '3', '4'],
    );
    expect(ruler.labelIntervalMs * 0.05, 25);
    expect(ruler.tickDivisions, 2);
    expect(ruler.lastLabelIndex, 34);
  });

  test('numbered divisions remain tied to real tempo and beat unit', () {
    expect(resolve(bpm: 92).beatMs, closeTo(60000 / 92, 0.001));
    expect(resolve(beatUnit: 8, scale: 0.1).beatMs, 250);
  });

  test('zoom adds fine ticks between numbers without changing their cadence', () {
    for (final sample in [(0.05, 2), (0.15, 4), (0.4, 16), (0.8, 32)]) {
      final ruler = resolve(scale: sample.$1);
      expect(ruler.labelStride, 1);
      expect(ruler.labelIntervalMs, 500);
      expect(ruler.tickDivisions, sample.$2);
      expect(ruler.labelIntervalMs * sample.$1 / ruler.tickDivisions,
          greaterThanOrEqualTo(12));
    }
  });

  test('ordinary zoom is less dense but closer zoom grows past eighth ticks', () {
    final ordinary = resolve(scale: 0.15);
    final closer = resolve(scale: 0.4);
    expect(ordinary.tickDivisions - 1, 3);
    expect(closer.tickDivisions, greaterThan(8));
    expect(closer.tickDivisions, greaterThan(ordinary.tickDivisions));
  });

  test('tick counts grow monotonically and never crowd the ruler', () {
    var previous = 0;
    for (var beatPixels = 24; beatPixels <= 2000; beatPixels++) {
      final ruler = resolve(scale: beatPixels / 500);
      expect(ruler.tickDivisions, greaterThanOrEqualTo(previous));
      expect(beatPixels / ruler.tickDivisions, greaterThanOrEqualTo(12));
      previous = ruler.tickDivisions;
    }
  });

  test('zoomed-out and long timelines skip labels instead of overlapping', () {
    for (final scale in [0.000001, 0.001, 0.01, 0.05, 0.4]) {
      final ruler = resolve(scale: scale, offset: 5000000);
      final spacing = ruler.labelIntervalMs * scale;
      expect(spacing, greaterThanOrEqualTo(24));
      expect(spacing / ruler.tickDivisions, greaterThanOrEqualTo(12));
      expect(
        ruler.lastLabelIndex - ruler.firstLabelIndex,
        lessThanOrEqualTo(37),
      );
    }
  });

  test(
    'scrolling preserves absolute numbering and permits negative preroll',
    () {
      final ruler = resolve(offset: 5100);
      expect(ruler.labelAt(ruler.firstLabelIndex), '10');
      expect(resolve(offset: -3000).firstLabelIndex, 0);
    },
  );
}
