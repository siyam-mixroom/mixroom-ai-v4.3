import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Refresh only the overlay after its anchors finish layout. RenderBox bounds
/// read during a resize build still belong to the previous frame; using them
/// indefinitely leaves a popup detached from its control. No idle polling,
/// timers, audio changes or remounting of popup content are needed.
class EditorOverlayAnchorLayout extends StatefulWidget {
  const EditorOverlayAnchorLayout({
    super.key,
    required this.anchors,
    required this.builder,
    this.active = true,
  });

  final List<GlobalKey> anchors;
  final WidgetBuilder builder;
  final bool active;

  @override
  State<EditorOverlayAnchorLayout> createState() =>
      _EditorOverlayAnchorLayoutState();
}

class _EditorOverlayAnchorLayoutState extends State<EditorOverlayAnchorLayout> {
  List<Rect?> _lastBounds = const [];
  bool _scheduled = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      _lastBounds = const [];
    } else if (!_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (!mounted || !widget.active) return;
        final bounds = widget.anchors
            .map((key) {
              final object = key.currentContext?.findRenderObject();
              if (object is! RenderBox || !object.attached || !object.hasSize) {
                return null;
              }
              return object.localToGlobal(Offset.zero) & object.size;
            })
            .toList(growable: false);
        if (!listEquals(bounds, _lastBounds)) {
          setState(() => _lastBounds = bounds);
        }
      });
    }
    return widget.builder(context);
  }
}
