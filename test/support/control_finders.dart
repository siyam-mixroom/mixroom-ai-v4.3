import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locate a labeled control independently of whether its hover hint is enabled.
/// Flutter's byTooltip targets RawTooltip, which is absent for quiet controls.
Finder controlWithLabel(Pattern label, {bool skipOffstage = true}) =>
    find.byWidgetPredicate((widget) {
      if (widget is! Tooltip) return false;
      final message = widget.message ?? widget.richMessage?.toPlainText() ?? '';
      return label is RegExp ? label.hasMatch(message) : label == message;
    }, skipOffstage: skipOffstage);
