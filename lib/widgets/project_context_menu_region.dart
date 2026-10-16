import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../helpers/platform_capabilities.dart';

/// Lets a project card open its existing options menu at the pointer.
/// Nested cards bind to their own nearest region.
class ProjectContextMenuRegion extends StatefulWidget {
  const ProjectContextMenuRegion({super.key, required this.child});

  final Widget child;

  static void bind(BuildContext context, GlassMenuController controller) {
    context
            .dependOnInheritedWidgetOfExactType<_ProjectContextMenuScope>()
            ?.owner
            .controller =
        controller;
  }

  @override
  State<ProjectContextMenuRegion> createState() =>
      _ProjectContextMenuRegionState();
}

class _ProjectContextMenuRegionState extends State<ProjectContextMenuRegion> {
  GlassMenuController? controller;
  final _focusNode = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ProjectContextMenuScope(
    owner: this,
    child: Focus(
      focusNode: _focusNode,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            controller?.isOpen == true) {
          controller?.close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: PlatformCapabilities.current.isDesktop
            ? (details) {
                _focusNode.requestFocus();
                controller?.openAt(details.globalPosition);
              }
            : null,
        child: widget.child,
      ),
    ),
  );
}

class _ProjectContextMenuScope extends InheritedWidget {
  const _ProjectContextMenuScope({required this.owner, required super.child});

  final _ProjectContextMenuRegionState owner;

  @override
  bool updateShouldNotify(_ProjectContextMenuScope oldWidget) =>
      owner != oldWidget.owner;
}
