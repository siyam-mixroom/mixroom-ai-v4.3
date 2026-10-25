import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

// A process-local optimization, never an authority or a substitute for the
// content checks used before destructive replacement/removal.
final _digests = <String, ({String stamp, String digest})>{};
const _baselineName = '.cloud-assets.json';

String _stamp(FileStat stat) => jsonEncode([
  stat.size,
  stat.modified.microsecondsSinceEpoch,
  stat.changed.microsecondsSinceEpoch,
]);

void _remember(String path, String stamp, String digest) {
  _digests.remove(path);
  if (_digests.length >= 4096) _digests.remove(_digests.keys.first);
  _digests[path] = (stamp: stamp, digest: digest);
}

Future<Map<String, String>> _hashFiles(Map<String, String> paths) async {
  final result = <String, String>{};
  for (final entry in paths.entries) {
    result[entry.key] = (await sha256.bind(File(entry.value).openRead()).first)
        .toString();
  }
  return result;
}

String cloudAssetDigest(Map<String, String> files) {
  final names = files.keys.toList()..sort();
  return sha256
      .convert(
        utf8.encode(jsonEncode({for (final name in names) name: files[name]})),
      )
      .toString();
}

/// File identity for fast change detection. POSIX ctime catches same-size edits
/// with restored mtime. Windows uses creation time, so hashes are not reused.
class CloudProjectAssetIndex {
  CloudProjectAssetIndex._(
    this.directory,
    this.paths,
    this.stamps,
    this.includeCompatibility,
    this.audioDirectory,
  );
  final Directory directory;
  final Map<String, String> paths, stamps;
  final bool includeCompatibility;
  final Directory? audioDirectory;

  static Future<CloudProjectAssetIndex> read(
    Directory directory, {
    bool includeCompatibility = true,
    Directory? audioDirectory,
  }) async {
    final paths = <String, String>{}, stamps = <String, String>{};
    for (final folder in ['audio', if (includeCompatibility) 'compatibility']) {
      final from = folder == 'audio' && audioDirectory != null
          ? audioDirectory
          : Directory(p.join(directory.path, folder));
      if (!await from.exists()) continue;
      await for (final entry in from.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entry is Link) throw const FormatException('Linked asset');
        if (entry is! File) continue;
        final stat = await entry.stat();
        if (stat.type != FileSystemEntityType.file) {
          throw const FileSystemException('Asset changed while reading');
        }
        final name = p.join(folder, p.relative(entry.path, from: from.path));
        paths[name] = p.normalize(entry.absolute.path);
        stamps[name] = _stamp(stat);
      }
    }
    return CloudProjectAssetIndex._(
      directory,
      paths,
      stamps,
      includeCompatibility,
      audioDirectory,
    );
  }

  int get totalBytes => stamps.values.fold<int>(
    0,
    (total, stamp) => total + ((jsonDecode(stamp) as List).first as int),
  );

  Future<bool> isCurrent() async => _same(
    stamps,
    (await read(
      directory,
      includeCompatibility: includeCompatibility,
      audioDirectory: audioDirectory,
    )).stamps,
  );

  Future<String> fingerprint({bool useCache = false}) async {
    final hashes = <String, String>{}, missing = <String, String>{};
    for (final entry in paths.entries) {
      final cached = useCache && !Platform.isWindows
          ? _digests[entry.value]
          : null;
      if (cached != null && cached.stamp == stamps[entry.key]) {
        hashes[entry.key] = cached.digest;
      } else {
        missing[entry.key] = entry.value;
      }
    }
    if (missing.isNotEmpty) {
      hashes.addAll(await Isolate.run(() => _hashFiles(missing)));
    }
    // Never cache or acknowledge a digest of a file being rewritten.
    for (final entry in paths.entries) {
      if (_stamp(await File(entry.value).stat()) != stamps[entry.key]) {
        throw const FileSystemException('Asset changed while hashing');
      }
      _remember(entry.value, stamps[entry.key]!, hashes[entry.key]!);
    }
    if (!await isCurrent()) {
      throw const FileSystemException('Asset list changed while hashing');
    }
    return cloudAssetDigest(hashes);
  }

  /// OS copies plus one worker hash for cold assets. Reuses hashes only when
  /// the source size, mtime and ctime remain identical before and after copy.
  Future<String> copyTo(Directory destination, {void Function()? check}) async {
    final hashes = <String, String>{}, missing = <String, String>{};
    for (final entry in paths.entries) {
      check?.call();
      final target = File(p.join(destination.path, entry.key));
      await target.parent.create(recursive: true);
      await File(entry.value).copy(target.path);
      final cached = Platform.isWindows ? null : _digests[entry.value];
      if (cached != null && cached.stamp == stamps[entry.key]) {
        hashes[entry.key] = cached.digest;
      } else {
        missing[entry.key] = target.path;
      }
    }
    if (missing.isNotEmpty) {
      hashes.addAll(await Isolate.run(() => _hashFiles(missing)));
    }
    check?.call();
    if (!await isCurrent()) {
      throw const FileSystemException('Asset changed while copying');
    }
    for (final entry in paths.entries) {
      final digest = hashes[entry.key]!;
      _remember(entry.value, stamps[entry.key]!, digest);
      final target = File(p.join(destination.path, entry.key));
      _remember(
        p.normalize(target.absolute.path),
        _stamp(await target.stat()),
        digest,
      );
    }
    return cloudAssetDigest(hashes);
  }

  Future<void> saveBaseline(
    String fingerprint, {
    Directory? destination,
  }) async {
    final file = File(p.join((destination ?? directory).path, _baselineName));
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(
        jsonEncode({'version': 1, 'fingerprint': fingerprint, 'files': stamps}),
        flush: true,
      );
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  /// Fast, conservative logout check: reads metadata, never audio content.
  /// Missing/changed state means pending work until sync verifies it again.
  Future<bool> matchesBaseline(String fingerprint) async {
    try {
      final raw = jsonDecode(
        await File(p.join(directory.path, _baselineName)).readAsString(),
      );
      return raw is Map &&
          raw['version'] == 1 &&
          raw['fingerprint'] == fingerprint &&
          raw['files'] is Map &&
          _same(stamps, raw['files'] as Map);
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  static bool _same(Map a, Map b) =>
      a.length == b.length &&
      a.entries.every((entry) => b[entry.key] == entry.value);
}

/// Reuses an in-process digest only while the file identity remains unchanged.
Future<String> cloudProjectFileDigest(File file) async {
  final path = p.normalize(file.absolute.path);
  final stamp = _stamp(await file.stat());
  final cached = _digests[path];
  if (!Platform.isWindows && cached?.stamp == stamp) return cached!.digest;
  final digest = (await Isolate.run(() => _hashFiles({'file': path})))['file']!;
  if (_stamp(await file.stat()) != stamp) {
    throw const FileSystemException('Asset changed while hashing');
  }
  _remember(path, stamp, digest);
  return digest;
}
