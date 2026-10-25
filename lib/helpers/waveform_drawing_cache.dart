import 'dart:math' as math;
import 'dart:ui' as ui;

typedef WaveformColumnPainter = void Function(
  ui.Canvas canvas,
  int firstColumn,
  int endColumn,
  ui.Offset origin,
);

/// Retains small waveform rasters in clip-local coordinates. Scrolling changes
/// their placement, not their geometry. Callers still clip to the visible clip.
class WaveformDrawingCache {
  WaveformDrawingCache({
    this.maxPixels = 4 * 1024 * 1024,
    this.maxTilesPerFrame = 2,
  });

  static const int tileColumns = 128;
  static const int _paddingPixels = 2;
  final int maxPixels;
  final int maxTilesPerFrame;
  final _tiles = <Object, ui.Image>{};
  int _pixels = 0;
  int _createdThisFrame = 0;
  int? _revision;
  double? _pixelsPerMs;
  bool _disposed = false;

  int get cachedPixels => _pixels;
  int get cachedTileCount => _tiles.length;
  int tilesCreated = 0;
  int cacheHits = 0;
  int fallbackColumns = 0;

  void beginFrame(int revision, {double? pixelsPerMs}) {
    if (_revision != revision) clear();
    _revision = revision;
    // A changing zoom cannot reuse the previous geometry. Draw directly until
    // it settles, rather than adding texture creation to every pinch frame.
    final zoomChanged = _pixelsPerMs != null && _pixelsPerMs != pixelsPerMs;
    _pixelsPerMs = pixelsPerMs;
    _createdThisFrame = zoomChanged ? maxTilesPerFrame : 0;
  }

  void clear() {
    for (final image in _tiles.values) {
      image.dispose();
    }
    _tiles.clear();
    _pixels = 0;
  }

  void dispose() {
    clear();
    _disposed = true;
  }

  void draw({
    required ui.Canvas canvas,
    required Object geometryKey,
    required ui.Rect rect,
    required double devicePixelRatio,
    required int firstColumn,
    required int endColumn,
    required WaveformColumnPainter paintColumns,
  }) {
    final dpr = devicePixelRatio;
    final columnCount = rect.width.ceil();
    final firstTile = firstColumn ~/ tileColumns;
    final lastTile = (endColumn - 1) ~/ tileColumns;
    final imageHeight = (rect.height * dpr).ceil();
    final imagePaint = ui.Paint()..filterQuality = ui.FilterQuality.none;
    // Round ties consistently on both sides of zero. The first visible tile
    // can start offscreen while its individual visible bars have positive x.
    double snap(double value) => (value * dpr + 0.5).floorToDouble() / dpr;
    final verticalPhase = rect.top - snap(rect.top);
    canvas.save();
    canvas.clipRect(
      ui.Rect.fromLTRB(
        snap(rect.left) +
            (snap(firstColumn - 1.0) + snap(firstColumn.toDouble())) / 2,
        rect.top,
        snap(rect.left) +
            (snap(endColumn - 1.0) + snap(endColumn.toDouble())) / 2,
        rect.bottom,
      ),
      doAntiAlias: false,
    );

    ui.Image? tile(int index, {bool prefetch = false}) {
      final key = (geometryKey, verticalPhase, index);
      if (prefetch && _tiles.containsKey(key)) return _tiles[key];
      final existing = _tiles.remove(key);
      if (existing != null) {
        _tiles[key] = existing;
        cacheHits++;
        return existing;
      }
      final start = index * tileColumns;
      final end = math.min(start + tileColumns, columnCount);
      if (start < 0 || end <= start) return null;
      final width =
          ((snap(end.toDouble()) - snap(start.toDouble())) * dpr).round() +
          2 * _paddingPixels;
      final pixels = width * imageHeight;
      if (_disposed ||
          _createdThisFrame >= maxTilesPerFrame ||
          imageHeight <= 0 ||
          pixels > maxPixels ||
          (prefetch && _pixels + pixels > maxPixels)) {
        return null;
      }
      final recorder = ui.PictureRecorder();
      final target = ui.Canvas(recorder)..scale(dpr);
      paintColumns(
        target,
        start,
        end,
        ui.Offset(_paddingPixels / dpr - snap(start.toDouble()), 0),
      );
      final picture = recorder.endRecording();
      final ui.Image image;
      try {
        // Returns a GPU image handle immediately; rasterization stays on the
        // raster thread. No PNG encoding, readback, or future blocks scrolling.
        image = picture.toImageSync(width, imageHeight);
      } finally {
        picture.dispose();
      }
      while (_pixels + pixels > maxPixels && _tiles.isNotEmpty) {
        final evicted = _tiles.remove(_tiles.keys.first)!;
        _pixels -= evicted.width * evicted.height;
        evicted.dispose();
      }
      _tiles[key] = image;
      _pixels += pixels;
      _createdThisFrame++;
      tilesCreated++;
      return image;
    }

    try {
      var allCached = true;
      for (var index = firstTile; index <= lastTile; index++) {
        final image = tile(index);
        if (image != null) {
          try {
            canvas.drawImageRect(
              image,
              ui.Rect.fromLTWH(
                0,
                0,
                image.width.toDouble(),
                image.height.toDouble(),
              ),
              ui.Rect.fromLTWH(
                snap(rect.left) +
                    snap((index * tileColumns).toDouble()) -
                    _paddingPixels / dpr,
                snap(rect.top),
                image.width / dpr,
                image.height / dpr,
              ),
              imagePaint,
            );
            continue;
          } on ui.PictureRasterizationException {
            // toImageSync returns a handle before rasterization completes.
            // Failure can surface here, including on a previously cached tile.
            final failed = _tiles.remove((geometryKey, verticalPhase, index));
            if (failed != null) {
              _pixels -= failed.width * failed.height;
              failed.dispose();
            }
          }
        }
        allCached = false;
        final first = math.max(firstColumn, index * tileColumns);
        final end = math.min(endColumn, (index + 1) * tileColumns);
        fallbackColumns += end - first;
        paintColumns(
          canvas,
          first,
          end,
          ui.Offset(snap(rect.left), snap(rect.top)),
        );
      }
      // Visible work always takes priority. Warm one neighboring tile in each
      // direction, within the same per-frame budget, without scheduling UI work.
      if (allCached) {
        tile(lastTile + 1, prefetch: true);
        if (firstTile > 0) tile(firstTile - 1, prefetch: true);
      }
    } finally {
      canvas.restore();
    }
  }
}
