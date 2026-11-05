import 'package:flutter/painting.dart';

/// Find the closest clear position to the bottom right, including spaces above
/// or beside a resized chat/popup. Never settle for overlapping a control.
Rect? dawPetPlacement({
  required Rect bounds,
  required Size size,
  required Iterable<Rect> obstacles,
  Offset? preferredOrigin,
  double gap = 12,
}) {
  if (size.width > bounds.width || size.height > bounds.height) return null;
  final blocked = obstacles.map((rect) => rect.inflate(gap)).toList();
  final xs = <double>{bounds.left, bounds.right - size.width};
  final ys = <double>{bounds.top, bounds.bottom - size.height};
  final preferred = Offset(
    (preferredOrigin?.dx ?? bounds.right - size.width).clamp(
      bounds.left,
      bounds.right - size.width,
    ),
    (preferredOrigin?.dy ?? bounds.bottom - size.height).clamp(
      bounds.top,
      bounds.bottom - size.height,
    ),
  );
  xs.add(preferred.dx);
  ys.add(preferred.dy);
  for (final rect in blocked) {
    xs.addAll([rect.left - size.width, rect.right]);
    ys.addAll([rect.top - size.height, rect.bottom]);
  }
  final candidates =
      <Rect>[
        for (final x in xs)
          for (final y in ys) Rect.fromLTWH(x, y, size.width, size.height),
      ]..sort(
        (a, b) => (a.topLeft - preferred).distanceSquared.compareTo(
          (b.topLeft - preferred).distanceSquared,
        ),
      );
  for (final rect in candidates) {
    if (rect.left < bounds.left ||
        rect.top < bounds.top ||
        rect.right > bounds.right ||
        rect.bottom > bounds.bottom) {
      continue;
    }
    if (!blocked.any(rect.overlaps)) return rect;
  }
  return null;
}
