import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/loop_strip_hit.dart';

void main() {
  const startMs = 1000.0;
  const endMs = 5000.0;
  const pixelsPerMs = 0.1;

  LoopStripHit hitAt(double fingerX, {double? fingerMs}) {
    final ms = fingerMs ?? (fingerX / pixelsPerMs);
    return resolveLoopStripHit(
      fingerX: fingerX,
      fingerMs: ms,
      hasLoop: true,
      loopStartMs: startMs,
      loopEndMs: endMs,
      pixelsPerMs: pixelsPerMs,
      scrollOffsetMs: 0.0,
    );
  }

  test('an empty strip creates a loop', () {
    final hit = resolveLoopStripHit(
      fingerX: 40,
      fingerMs: 400,
      hasLoop: false,
      loopStartMs: null,
      loopEndMs: null,
      pixelsPerMs: pixelsPerMs,
      scrollOffsetMs: 0,
    );
    expect(hit.kind, LoopStripHitKind.create);
  });

  test('the middle of a loop moves it', () {
    expect(hitAt(300).kind, LoopStripHitKind.move);
  });

  test('the edges resize instead of drawing a new loop', () {
    expect(hitAt(100).kind, LoopStripHitKind.resizeStart);
    expect(hitAt(500).kind, LoopStripHitKind.resizeEnd);
  });

  test('a magnet snap outside the edge still resizes that edge', () {
    // 10px slop around the start (x=100). A snapped time of 0 would used to
    // look "outside" and replace the loop.
    final hit = resolveLoopStripHit(
      fingerX: 104,
      fingerMs: 0,
      hasLoop: true,
      loopStartMs: startMs,
      loopEndMs: endMs,
      pixelsPerMs: pixelsPerMs,
      scrollOffsetMs: 0,
    );
    expect(hit.kind, LoopStripHitKind.resizeStart);
  });

  test('a press outside the loop creates a replacement', () {
    expect(hitAt(40).kind, LoopStripHitKind.create);
    expect(hitAt(640).kind, LoopStripHitKind.create);
  });
}
