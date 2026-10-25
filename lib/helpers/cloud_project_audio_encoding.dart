import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/project_file_operations.dart';

/// One bounded entry per source content hash. Conversion and promotion are
/// serialized; partial/changed encodings never become reusable cache entries.
Future<File> cachedCloudAudioEncoding({
  required File source,
  required Directory cache,
  required Future<void> Function(String output) convert,
}) => ProjectFileOperations.exclusive(cache, () async {
  await cache.create(recursive: true);
  final key = await cloudProjectFileDigest(source);
  final encoded = File(p.join(cache.path, '$key.flac'));
  final receipt = File('${encoded.path}.sha256');
  try {
    if (await encoded.length() > 0 &&
        await receipt.readAsString() == await cloudProjectFileDigest(encoded)) {
      return encoded;
    }
  } on FileSystemException {
    // Missing or incomplete entry: prepare a new one atomically.
  }
  final temporary = await cache.createTemp('.encoding-');
  try {
    final output = File(p.join(temporary.path, 'audio.flac'));
    await convert(output.path);
    if (await output.length() <= 0 ||
        await cloudProjectFileDigest(source) != key) {
      throw const FileSystemException('Audio changed while encoding');
    }
    final digest = await cloudProjectFileDigest(output);
    await output.rename(encoded.path);
    final pending = File(p.join(temporary.path, 'digest'));
    await pending.writeAsString(digest, flush: true);
    await pending.rename(receipt.path);
    return encoded;
  } finally {
    await temporary.delete(recursive: true);
  }
});

/// Retain only encodings used by this successful bundle; edits cannot grow an
/// unbounded secondary audio library. Remove from Device deletes the cache too.
Future<void> pruneCloudAudioEncodings(Directory cache, Set<String> used) =>
    ProjectFileOperations.exclusive(cache, () async {
      if (!await cache.exists()) return;
      await for (final entry in cache.list(followLinks: false)) {
        if (entry is Directory &&
            p.basename(entry.path).startsWith('.encoding-')) {
          await entry.delete(recursive: true);
        } else if (entry is File &&
            !used.contains(p.basename(entry.path).split('.').first)) {
          await entry.delete();
        }
      }
    });
