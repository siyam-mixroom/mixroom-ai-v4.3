import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_shell_figma.dart';

/// Reserve iOS system chrome once, above the Navigator, for every route and
/// overlay. Page-level SafeAreas then see consumed top/side padding, while
/// keyboard and bottom/home-indicator handling remain with the existing pages.
class MixroomSystemSafeViewport extends StatelessWidget {
  const MixroomSystemSafeViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || Theme.of(context).platform != TargetPlatform.iOS) {
      return child;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // Extend the app's backdrop behind system chrome instead of painting
        // a separate opaque navy strip outside the Navigator.
        const IgnorePointer(child: MixroomFigmaHomeBackground()),
        SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) => MediaQuery(
              // Popovers and keyboard-aware panels use the same local viewport
              // as the Navigator, not the larger physical screen behind it.
              data: MediaQuery.of(context).copyWith(size: constraints.biggest),
              child: ClipRect(child: child),
            ),
          ),
        ),
      ],
    );
  }
}
