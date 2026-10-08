import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps native titlebar dragging away from editor and shared app controls,
/// including their complete hit targets. Geometry follows real layout/paint
/// transforms rather than guessed toolbar widths; no gestures or semantics
/// are intercepted.
class EditorWindowDragExclusion extends SingleChildRenderObjectWidget {
  const EditorWindowDragExclusion({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _DragExclusionBox();
}

class _DragExclusionBox extends RenderProxyBox {
  static const _channel = MethodChannel('mixroom/editor_window_controls');
  static final _bounds = <_DragExclusionBox, Rect>{};
  static List<Rect> _published = [];
  static bool _scheduled = false;

  static bool get _enabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  static void _schedulePublish() {
    if (!_enabled || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _scheduled = false;
      final rects = _bounds.values.toList(growable: false);
      if (listEquals(_published, rects)) return;
      _published = rects;
      try {
        await _channel.invokeMethod<void>('dragExclusions', [
          for (final rect in rects)
            {
              'x': rect.left,
              'y': rect.top,
              'width': rect.width,
              'height': rect.height,
            },
        ]);
      } on MissingPluginException {
        // Tests and non-native previews have no AppKit window.
      } on PlatformException catch (error) {
        debugPrint('Editor drag exclusions: ${error.message}');
      }
    });
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_enabled) {
      final rect = MatrixUtils.transformRect(
        getTransformTo(null),
        Offset.zero & size,
      );
      // Only controls intersecting the existing native 34px drag band matter.
      final inTitlebar = rect.top < 34 && rect.bottom > 0 && !rect.isEmpty;
      if (inTitlebar && _bounds[this] != rect) {
        _bounds[this] = rect;
        _schedulePublish();
      } else if (!inTitlebar && _bounds.remove(this) != null) {
        _schedulePublish();
      }
    }
    super.paint(context, offset);
  }

  @override
  void detach() {
    if (_bounds.remove(this) != null) _schedulePublish();
    super.detach();
  }
}
