import 'dart:math' as math;

/// What a pointer on the loop strip (or the ruler fallback) should do.
enum LoopStripHitKind { create, move, resizeStart, resizeEnd }

class LoopStripHit {
  const LoopStripHit(this.kind);

  final LoopStripHitKind kind;
}

/// Decide a loop-strip gesture from the raw pointer position.
///
/// Edges win over the middle, and the middle is tested in raw milliseconds
/// rather than a magnet-snapped value. Snapping first made a click on an
/// existing edge look like it was outside the loop, so the drag replaced
/// the loop instead of resizing it.
LoopStripHit resolveLoopStripHit({
  required double fingerX,
  required double fingerMs,
  required bool hasLoop,
  required double? loopStartMs,
  required double? loopEndMs,
  required double pixelsPerMs,
  required double scrollOffsetMs,
  double edgeSlopPx = 10.0,
}) {
  if (!hasLoop ||
      loopStartMs == null ||
      loopEndMs == null ||
      !fingerX.isFinite ||
      !fingerMs.isFinite ||
      !pixelsPerMs.isFinite ||
      pixelsPerMs <= 0.0 ||
      loopEndMs <= loopStartMs) {
    return const LoopStripHit(LoopStripHitKind.create);
  }

  final startPx = (loopStartMs - scrollOffsetMs) * pixelsPerMs;
  final endPx = (loopEndMs - scrollOffsetMs) * pixelsPerMs;
  final leftPx = math.min(startPx, endPx);
  final rightPx = math.max(startPx, endPx);
  final startDistance = (fingerX - startPx).abs();
  final endDistance = (fingerX - endPx).abs();
  final nearStart = startDistance <= edgeSlopPx;
  final nearEnd = endDistance <= edgeSlopPx;
  if (nearStart && nearEnd) {
    return LoopStripHit(
      startDistance <= endDistance
          ? LoopStripHitKind.resizeStart
          : LoopStripHitKind.resizeEnd,
    );
  }
  if (nearStart) return const LoopStripHit(LoopStripHitKind.resizeStart);
  if (nearEnd) return const LoopStripHit(LoopStripHitKind.resizeEnd);

  final insideMs = fingerMs >= loopStartMs && fingerMs <= loopEndMs;
  final insidePx = fingerX >= leftPx && fingerX <= rightPx;
  if (insideMs || insidePx) {
    return const LoopStripHit(LoopStripHitKind.move);
  }
  return const LoopStripHit(LoopStripHitKind.create);
}
