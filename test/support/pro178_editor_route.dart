import 'package:flutter/material.dart';
import 'package:mixroom/helpers/editor_background_exit.dart';

Route<void> pro178EditorRoute(
  WidgetBuilder builder, {
  VoidCallback? onCompleted,
}) {
  final route = EditorBackgroundRoute<void>(builder: builder);
  route.completed.then((_) => onCompleted?.call());
  return route;
}
