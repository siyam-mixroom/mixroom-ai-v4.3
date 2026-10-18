import 'dart:io';

import 'package:flutter/services.dart';

const projectCommentVisualFallbacks = ['PRO11 Japanese', 'PRO11 Emoji'];

/// The widget test font collection lacks native Japanese/emoji fallback. Use
/// the host's existing fonts for visual acceptance without shipping font files.
Future<void> loadProjectCommentVisualFallbacks() async {
  if (!Platform.isMacOS ||
      const String.fromEnvironment('PRO11_VISUAL_EVIDENCE').isEmpty) {
    return;
  }
  final fonts = Directory('/System/Library/Fonts');
  final japanese = fonts
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith(' W3.ttc'))
      .firstOrNull;
  for (final entry in {
    'PRO11 Japanese': japanese,
    'PRO11 Emoji': File('${fonts.path}/Apple Color Emoji.ttc'),
  }.entries) {
    final file = entry.value;
    if (file == null || !file.existsSync()) continue;
    final loader = FontLoader(entry.key)
      ..addFont(file.readAsBytes().then(ByteData.sublistView));
    await loader.load();
  }
}
