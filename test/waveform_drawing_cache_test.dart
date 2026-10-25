import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/waveform_drawing_cache.dart';

class _RasterizationFailure implements ui.PictureRasterizationException {
  const _RasterizationFailure();

  @override
  String get message => 'Injected rasterization failure';

  @override
  StackTrace? get stack => null;
}

class _FailingImageCanvas implements ui.Canvas {
  _FailingImageCanvas(this.delegate);

  final ui.Canvas delegate;
  Object? nextFailure;
  ui.Image? failedImage;
  int successfulImages = 0;

  @override
  void drawImageRect(ui.Image image, ui.Rect src, ui.Rect dst, ui.Paint paint) {
    final failure = nextFailure;
    if (failure != null) {
      nextFailure = null;
      failedImage = image;
      throw failure;
    }
    delegate.drawImageRect(image, src, dst, paint);
    successfulImages++;
  }

  @override
  void save() => delegate.save();

  @override
  void restore() => delegate.restore();

  @override
  void clipRect(
    ui.Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) => delegate.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);

  @override
  void drawRect(ui.Rect rect, ui.Paint paint) => delegate.drawRect(rect, paint);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final warmCache in [false, true]) {
    testWidgets(
      'raster failure evicts tile and paints directly, warm=$warmCache',
      (tester) async {
        final cache = WaveformDrawingCache(maxTilesPerFrame: 1);
        addTearDown(cache.dispose);
        final recorder = ui.PictureRecorder();
        final target = ui.Canvas(recorder);
        final canvas = _FailingImageCanvas(target);
        final directColumns = <int>[];
        void draw(int end) {
          cache.beginFrame(0);
          cache.draw(
            canvas: canvas,
            geometryKey: 'clip',
            rect: const ui.Rect.fromLTWH(0, 0, 1000, 48),
            devicePixelRatio: 2,
            firstColumn: 0,
            endColumn: end,
            paintColumns: (paintTarget, first, end, origin) {
              if (identical(paintTarget, canvas)) {
                directColumns.addAll(
                  List.generate(end - first, (i) => first + i),
                );
              }
              paintTarget.drawRect(
                ui.Rect.fromLTWH(
                  origin.dx + first,
                  10,
                  (end - first).toDouble(),
                  20,
                ),
                ui.Paint(),
              );
            },
          );
        }

        if (warmCache) draw(100);
        final successfulBefore = canvas.successfulImages;
        final saveCount = target.getSaveCount();
        canvas.nextFailure = const _RasterizationFailure();
        draw(256);
        expect(target.getSaveCount(), saveCount);
        expect(canvas.failedImage!.debugDisposed, isTrue);
        expect(directColumns, List.generate(warmCache ? 128 : 256, (i) => i));
        expect(cache.cachedTileCount, warmCache ? 1 : 0);
        expect(cache.cachedPixels, warmCache ? 260 * 96 : 0);
        expect(canvas.successfulImages - successfulBefore, warmCache ? 1 : 0);

        // A later frame can retry the failed tile and continue using the cache.
        final fallback = cache.fallbackColumns;
        draw(256);
        expect(cache.fallbackColumns, warmCache ? fallback : fallback + 128);
        expect(cache.cachedTileCount, warmCache ? 2 : 1);
        recorder.endRecording().dispose();
      },
    );
  }

  testWidgets('unrelated image errors propagate and restore the canvas', (
    tester,
  ) async {
    final cache = WaveformDrawingCache();
    addTearDown(cache.dispose);
    final recorder = ui.PictureRecorder();
    final target = ui.Canvas(recorder);
    final canvas = _FailingImageCanvas(target)
      ..nextFailure = StateError('unrelated bug');
    final saveCount = target.getSaveCount();
    expect(
      () => cache.draw(
        canvas: canvas,
        geometryKey: 'clip',
        rect: const ui.Rect.fromLTWH(0, 0, 1000, 48),
        devicePixelRatio: 1,
        firstColumn: 0,
        endColumn: 100,
        paintColumns: (_, __, ___, ____) {},
      ),
      throwsStateError,
    );
    expect(target.getSaveCount(), saveCount);
    recorder.endRecording().dispose();
  });

  for (final dpr in [1.0, 1.5, 2.0, 2.625, 3.0, 3.5]) {
    testWidgets('cached tiles match direct drawing across seams at DPR $dpr', (
      tester,
    ) async {
      final cache = WaveformDrawingCache();
      addTearDown(cache.dispose);
      for (final left in [-95.375, -127.9, -128.1, -259.25]) {
        final rect = ui.Rect.fromLTWH(left, 7.25, 3000, 42.5);
        final first = (-left).floor();
        final end = (330 - left).ceil();
        void columns(ui.Canvas canvas, int first, int end, ui.Offset origin) {
          double snap(double x) => (x * dpr + 0.5).floorToDouble() / dpr;
          final path = ui.Path();
          for (var col = first; col < end; col++) {
            final amplitude = (col % 31 + 1) / 32;
            final center = rect.top + rect.height / 2;
            final halfHeight = amplitude * (rect.height / 2 - 1.5);
            final x = snap(col.toDouble());
            path.moveTo(x, snap(center - halfHeight) - snap(rect.top));
            path.lineTo(x, snap(center + halfHeight) - snap(rect.top));
          }
          canvas.save();
          canvas.translate(origin.dx, origin.dy);
          canvas.drawPath(
            path,
            ui.Paint()
              ..color = const ui.Color(0xAAFFFFFF)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = math.max(1 / dpr, 0.5)
              ..isAntiAlias = false,
          );
          canvas.restore();
        }

        Future<Uint8List> render(bool cached) async {
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder)..scale(dpr);
          canvas.clipRect(const ui.Rect.fromLTWH(0, 0, 330, 60));
          if (cached) {
            cache.beginFrame(0);
            cache.draw(
              canvas: canvas,
              geometryKey: (rect.width, rect.height, dpr),
              rect: rect,
              devicePixelRatio: dpr,
              firstColumn: first,
              endColumn: end,
              paintColumns: columns,
            );
          } else {
            columns(
              canvas,
              first,
              end,
              ui.Offset(
                (rect.left * dpr + 0.5).floorToDouble() / dpr,
                (rect.top * dpr + 0.5).floorToDouble() / dpr,
              ),
            );
          }
          final picture = recorder.endRecording();
          return (await tester.runAsync(() async {
            final image = await picture.toImage(
              (330 * dpr).ceil(),
              (60 * dpr).ceil(),
            );
            picture.dispose();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            image.dispose();
            return Uint8List.fromList(bytes!.buffer.asUint8List());
          }))!;
        }

        expect(await render(true), await render(false), reason: 'left=$left');
      }
      expect(cache.cacheHits, greaterThan(0));
    });
  }

  testWidgets('slow scrolling reuses drawing and bounds cold-frame work', (
    tester,
  ) async {
    final cache = WaveformDrawingCache();
    addTearDown(cache.dispose);
    var sampledColumns = 0;
    for (var frame = 0; frame < 240; frame++) {
      cache.beginFrame(0);
      final left = -frame * 0.8;
      final first = (-left).floor();
      final end = (640 - left).ceil();
      final before = cache.tilesCreated;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      cache.draw(
        canvas: canvas,
        geometryKey: 'unchanged waveform',
        rect: ui.Rect.fromLTWH(left, 0, 1000000, 48),
        devicePixelRatio: 3,
        firstColumn: first,
        endColumn: end,
        paintColumns: (canvas, first, end, origin) {
          sampledColumns += end - first;
          canvas.drawRect(
            ui.Rect.fromLTWH(
              origin.dx + first,
              10,
              (end - first).toDouble(),
              20,
            ),
            ui.Paint(),
          );
        },
      );
      recorder.endRecording().dispose();
      expect(cache.tilesCreated - before, lessThanOrEqualTo(2));
      expect(cache.cachedPixels, lessThanOrEqualTo(cache.maxPixels));
    }
    // Includes cold frames, direct fallback and adjacent prefetch. Never
    // allocate a bitmap for the full million-column clip.
    expect(sampledColumns, lessThan(240 * 640 * 0.05));
    expect(cache.cachedTileCount, lessThan(12));
    expect(cache.cacheHits, greaterThan(1000));
  });

  testWidgets('tiny cache falls back without dropping waveform columns', (
    tester,
  ) async {
    final cache = WaveformDrawingCache(maxPixels: 1);
    addTearDown(cache.dispose);
    final painted = <int>[];
    cache.beginFrame(0);
    final recorder = ui.PictureRecorder();
    cache.draw(
      canvas: ui.Canvas(recorder),
      geometryKey: 'too large for cache',
      rect: const ui.Rect.fromLTWH(-300, 0, 2000, 48),
      devicePixelRatio: 3,
      firstColumn: 300,
      endColumn: 900,
      paintColumns: (_, first, end, __) {
        painted.addAll(List.generate(end - first, (i) => first + i));
      },
    );
    recorder.endRecording().dispose();
    expect(painted, List.generate(600, (i) => 300 + i));
    expect(cache.cachedPixels, 0);
    expect(cache.tilesCreated, 0);
  });

  testWidgets(
    'cache evicts unused tiles while preserving recently drawn tiles',
    (tester) async {
      final cache = WaveformDrawingCache(
        maxPixels: 132 * 16 * 2,
        maxTilesPerFrame: 1,
      );
      addTearDown(cache.dispose);
      void draw(int tile) {
        cache.beginFrame(0);
        final recorder = ui.PictureRecorder();
        cache.draw(
          canvas: ui.Canvas(recorder),
          geometryKey: 'clip',
          rect: const ui.Rect.fromLTWH(0, 0, 10000, 16),
          devicePixelRatio: 1,
          firstColumn: tile * 128,
          endColumn: tile * 128 + 100,
          paintColumns: (_, __, ___, ____) {},
        );
        recorder.endRecording().dispose();
        expect(cache.cachedPixels, lessThanOrEqualTo(cache.maxPixels));
      }

      draw(0);
      draw(1);
      draw(0);
      draw(2);
      final created = cache.tilesCreated;
      draw(0);
      expect(cache.tilesCreated, created);
      draw(1);
      expect(cache.tilesCreated, created + 1);
      expect(cache.cachedTileCount, 2);
    },
  );

  testWidgets('edits and memory pressure release retained rasters', (
    tester,
  ) async {
    final cache = WaveformDrawingCache();
    addTearDown(cache.dispose);
    void draw() {
      final recorder = ui.PictureRecorder();
      cache.draw(
        canvas: ui.Canvas(recorder),
        geometryKey: 'clip',
        rect: const ui.Rect.fromLTWH(0, 0, 1000, 48),
        devicePixelRatio: 2,
        firstColumn: 0,
        endColumn: 100,
        paintColumns: (_, __, ___, ____) {},
      );
      recorder.endRecording().dispose();
    }

    cache.beginFrame(0);
    draw();
    expect(cache.cachedPixels, greaterThan(0));
    cache.beginFrame(1);
    expect(cache.cachedPixels, 0);
    draw();
    cache.clear();
    expect(cache.cachedTileCount, 0);
    expect(cache.cachedPixels, 0);
  });

  testWidgets(
    'changing zoom draws immediately without creating transient tiles',
    (tester) async {
      final cache = WaveformDrawingCache();
      addTearDown(cache.dispose);
      var painted = 0;
      void frame(double zoom) {
        cache.beginFrame(0, pixelsPerMs: zoom);
        final recorder = ui.PictureRecorder();
        cache.draw(
          canvas: ui.Canvas(recorder),
          geometryKey: zoom,
          rect: const ui.Rect.fromLTWH(0, 0, 1000, 48),
          devicePixelRatio: 3,
          firstColumn: 0,
          endColumn: 100,
          paintColumns: (_, first, end, __) => painted += end - first,
        );
        recorder.endRecording().dispose();
      }

      frame(0.1);
      final created = cache.tilesCreated;
      frame(0.2);
      frame(0.3);
      expect(cache.tilesCreated, created);
      expect(cache.fallbackColumns, 200);
      expect(painted, greaterThanOrEqualTo(200));
      frame(0.3);
      expect(cache.tilesCreated, greaterThan(created));
    },
  );
}
