import 'package:flutter/widgets.dart';

/// Only explicitly grouped, non-overlapping surfaces share a capture. A portal
/// inherits the host context but paints in the overlay, outside that capture.
BackdropKey? sharedGlassBackdropKey(BuildContext context) {
  final group = BackdropGroup.of(context);
  if (group == null) return null;
  var escapedGroup = false;
  context.visitAncestorElements((element) {
    if (element.widget is OverlayPortal) {
      escapedGroup = true;
      return false;
    }
    return element.widget is! BackdropGroup;
  });
  return escapedGroup ? null : group.backdropKey;
}
