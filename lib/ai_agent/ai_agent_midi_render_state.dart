import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Object? aiCanonicalRenderValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: aiCanonicalRenderValue(value[key])};
  }
  if (value is Iterable) {
    return value.map(aiCanonicalRenderValue).toList(growable: false);
  }
  return value;
}

String aiRenderFingerprint(Object value) => sha256
    .convert(utf8.encode(jsonEncode(aiCanonicalRenderValue(value))))
    .toString();

/// A capture caches each asset once across both virtual and source fingerprints.
/// Each new capture rehashes mutable files even when their size and mtime agree.
Future<Map<String, String>> aiRenderAssetVersions(
  Iterable<String> paths,
) async {
  final assets = <String, String>{};
  var bytes = 0;
  for (final path in paths.toSet()) {
    final file = File(path);
    final before = await file.stat();
    bytes += before.size;
    if (before.type != FileSystemEntityType.file ||
        before.size <= 0 ||
        bytes > 256 * 1024 * 1024) {
      throw const FileSystemException('Incomplete or oversized render asset');
    }
    final hash = await sha256.bind(file.openRead(0, before.size + 1)).single;
    final after = await file.stat();
    if (before.size != after.size ||
        before.changed != after.changed ||
        before.modified != after.modified) {
      throw const FileSystemException('Render asset changed while reading');
    }
    assets[path] = hash.toString();
  }
  return assets;
}
