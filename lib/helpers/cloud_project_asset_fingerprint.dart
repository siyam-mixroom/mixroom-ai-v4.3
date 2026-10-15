import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/project_compatibility_service.dart';

// Same asset boundary for publication snapshots and recipient draft detection.
Future<String> cloudProjectAssetsFingerprint(
  Directory directory, {
  bool includeCompatibility = false,
  Directory? audioDirectory,
}) async {
  final paths = <String, String>{};
  final compatible = await ProjectCompatibilityService.isCurrent(directory);
  for (final folder in [
    'audio',
    if (compatible || includeCompatibility)
      ProjectCompatibilityService.directoryName,
  ]) {
    final from = folder == 'audio' && audioDirectory != null
        ? audioDirectory
        : Directory(p.join(directory.path, folder));
    if (!await from.exists()) continue;
    await for (final entry in from.list(recursive: true, followLinks: false)) {
      if (entry is Link) throw const FormatException('Linked asset');
      if (entry is File) {
        paths[p.join(folder, p.relative(entry.path, from: from.path))] =
            (await sha256.bind(entry.openRead()).first).toString();
      }
    }
  }
  final keys = paths.keys.toList()..sort();
  return sha256
      .convert(
        utf8.encode(jsonEncode({for (final key in keys) key: paths[key]})),
      )
      .toString();
}
