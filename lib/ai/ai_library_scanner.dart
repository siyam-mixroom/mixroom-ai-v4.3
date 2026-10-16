import 'dart:io';

import 'package:path/path.dart' as p;

class AiLibraryRootScanResult {
  const AiLibraryRootScanResult({
    required this.entries,
    required this.available,
  });

  final List<String> entries;
  final bool available;
}

/// A root is indexed only after its entire enumeration succeeds. A revoked
/// grant or unreadable descendant must not leave a partial catalog behind.
Future<AiLibraryRootScanResult> scanAiLibraryAudioRoot(
  String rootPath, {
  required Set<String> audioExtensions,
  Future<bool> Function(Directory)? directoryExists,
  Stream<FileSystemEntity> Function(Directory)? listDirectory,
}) async {
  const unavailable = AiLibraryRootScanResult(entries: [], available: false);
  final root = Directory(rootPath);
  try {
    if (!await (directoryExists?.call(root) ?? root.exists())) {
      return unavailable;
    }
    final entries = <String>[];
    final entities =
        listDirectory?.call(root) ??
        root.list(recursive: true, followLinks: false);
    await for (final entity in entities) {
      if (entity is! File ||
          !audioExtensions.contains(p.extension(entity.path).toLowerCase())) {
        continue;
      }
      final relative = p
          .relative(entity.path, from: root.path)
          .replaceAll('\\', '/');
      if (relative.startsWith('..') || relative.trim().isEmpty) continue;
      entries.add(relative);
    }
    entries.sort();
    return AiLibraryRootScanResult(
      entries: List<String>.unmodifiable(entries),
      available: true,
    );
  } on FileSystemException {
    return unavailable;
  }
}
