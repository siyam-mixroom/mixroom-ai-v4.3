import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_window_drag_exclusion.dart';

/// Supplies a controller and Escape handling without altering menu layout or motion.
class MixroomGlassMenuHost extends StatefulWidget {
  const MixroomGlassMenuHost({super.key, required this.builder});

  final Widget Function(
    BuildContext context,
    GlassMenuController controller,
    bool reduceMotion,
  )
  builder;

  @override
  State<MixroomGlassMenuHost> createState() => _MixroomGlassMenuHostState();
}

class _MixroomGlassMenuHostState extends State<MixroomGlassMenuHost> {
  final _controller = GlassMenuController();
  final _focusNode = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focusNode,
    skipTraversal: true,
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          _controller.isOpen) {
        _controller.close();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Listener(
      // A touch-opened menu does not necessarily focus its Material trigger.
      // Keep Escape in this host's focus chain without adding a Tab stop.
      onPointerDown: (_) => _focusNode.requestFocus(),
      child: EditorWindowDragExclusion(
        child: widget.builder(
          context,
          _controller,
          MediaQuery.disableAnimationsOf(context),
        ),
      ),
    ),
  );
}
