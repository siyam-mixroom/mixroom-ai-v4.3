import 'package:flutter/widgets.dart';

/// Only the focused editor owns text shortcuts; nearby fields do not.
bool isEditorTextEntryFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.widget is EditableText ||
      context?.findAncestorWidgetOfExactType<EditableText>() != null;
}
