import 'dart:math' as math;

/// Figma's zero-based numbered beat divisions and finely spaced short ticks.
/// This presentation is independent of the editing/snap grid policy.
class EditorTimelineRulerLayout {
  const EditorTimelineRulerLayout._({
    required this.beatMs,
    required this.labelStride,
    required this.firstLabelIndex,
    required this.lastLabelIndex,
    required this.tickDivisions,
  });

  final double beatMs;
  final int labelStride;
  final int firstLabelIndex;
  final int lastLabelIndex;
  final int tickDivisions;

  double get labelIntervalMs => beatMs * labelStride;
  String labelAt(int index) => '${index * labelStride}';

  factory EditorTimelineRulerLayout.resolve({
    required double bpm,
    required int beatUnit,
    required double pixelsPerMs,
    required double scrollOffsetMs,
    required double viewportWidth,
  }) {
    final safeBpm = bpm.isFinite && bpm > 0 ? bpm : 120.0;
    final safePixelsPerMs = pixelsPerMs.isFinite && pixelsPerMs > 0
        ? pixelsPerMs
        : 0.1;
    final beatMs = 60000 / safeBpm * 4 / math.max(1, beatUnit);
    final beatPixels = beatMs * safePixelsPerMs;
    final startMs = scrollOffsetMs.isFinite ? scrollOffsetMs : 0.0;
    final endMs = startMs + math.max(0, viewportWidth) / safePixelsPerMs;
    final lastBeat = math.max(0, (endMs / beatMs).ceil());
    final minimumLabelSpacing = math.max(
      24.0,
      lastBeat.toString().length * 7 + 8,
    );
    var stride = 1;
    while (beatPixels * stride < minimumLabelSpacing) {
      stride *= 2;
    }
    final intervalMs = beatMs * stride;
    final intervalPixels = beatPixels * stride;
    // Keep the ruler airy at normal zoom. Refine in musical powers of two
    // only when the next subdivision still has at least 12 logical pixels.
    // There is no fixed eighth-division cap: closer zoom can reveal more ticks
    // without changing beat numbering or the editing/snap grid.
    var tickDivisions = 2;
    while (intervalPixels / (tickDivisions * 2) >= 12.0) {
      tickDivisions *= 2;
    }
    return EditorTimelineRulerLayout._(
      beatMs: beatMs,
      labelStride: stride,
      firstLabelIndex: math.max(0, (startMs / intervalMs).floor()),
      lastLabelIndex: math.max(0, (endMs / intervalMs).ceil()),
      tickDivisions: tickDivisions,
    );
  }
}
