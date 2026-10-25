import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';

/// Promote a complete library, retaining the original until copying succeeds.
Future<Directory> openPrivateProjectLibrary(
  Directory legacy,
  Directory target,
) async {
  if (!await target.exists()) {
    await target.parent.create(recursive: true);
    if (await legacy.exists()) {
      await File(p.join(legacy.path, '.previous-library-path'))
          .writeAsString(legacy.absolute.path, flush: true);
      try {
        await legacy.rename(target.path);
      } on FileSystemException catch (error) {
        if (!_isCrossDevice(error)) rethrow;
        final staging = await target.parent.createTemp('.library-migration-');
        try {
          await for (final entry in legacy.list(
            recursive: true,
            followLinks: false,
          )) {
            final destination = p.join(
              staging.path,
              p.relative(entry.path, from: legacy.path),
            );
            if (entry is Directory) {
              await Directory(destination).create(recursive: true);
            } else if (entry is File) {
              await File(destination).parent.create(recursive: true);
              await _copyVerified(entry, destination);
            } else if (entry is Link) {
              await Link(destination).parent.create(recursive: true);
              await Link(destination).create(await entry.target());
            }
          }
          await staging.rename(target.path);
        } finally {
          if (await staging.exists()) await staging.delete(recursive: true);
        }
        await legacy.delete(recursive: true);
      }
    } else {
      await target.create(recursive: true);
    }
  }
  // Top-level exports are user files, not working projects. Keep their Files
  // locations, and retry safely if migration stopped between individual moves.
  if (await File(p.join(target.path, '.previous-library-path')).exists()) {
    await for (final entry in target.list(followLinks: false)) {
      if (entry is! File ||
          !{
            '.mixroom',
            '.wav',
            '.mp3',
            '.flac',
            '.m4a',
            '.mid',
          }.contains(p.extension(entry.path).toLowerCase())) {
        continue;
      }
      final destination = p.join(legacy.path, p.basename(entry.path));
      if (await File(destination).exists()) continue;
      await legacy.create(recursive: true);
      try {
        await entry.rename(destination);
      } on FileSystemException catch (error) {
        if (!_isCrossDevice(error)) rethrow;
        final staging = await legacy.createTemp('.export-migration-');
        try {
          final copied = await _copyVerified(
            entry,
            p.join(staging.path, p.basename(entry.path)),
          );
          await copied.rename(destination);
          await entry.delete();
        } finally {
          await staging.delete(recursive: true);
        }
      }
    }
  }
  return target;
}

bool _isCrossDevice(FileSystemException error) =>
    error.osError?.errorCode == (Platform.isWindows ? 17 : 18);

Future<File> _copyVerified(File source, String destination) async {
  final copied = await source.copy(destination);
  final originalHash = await sha256.bind(source.openRead()).first;
  final copiedHash = await sha256.bind(copied.openRead()).first;
  if (originalHash != copiedHash) {
    throw FileSystemException(
      'Library migration verification failed',
      source.path,
    );
  }
  return copied;
}

// iOS may move an app's data container when installing an update. Only the
// sandbox prefix may change: retain the exact library-relative path.
final _iosLibrary = RegExp(
  r'^(?:/private)?/var/mobile/Containers/Data/Application/'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/(?:Documents|Library/Application Support)/mixroom_projects(?=/|$)',
);

// Simulator installs can also replace the application container. Require the
// same user and simulated device; only the application UUID may differ.
final _simulatorLibrary = RegExp(
  r'^(/Users/[^/]+/Library/Developer/CoreSimulator/Devices/'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/data/Containers/Data/Application/)'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/(?:Documents|Library/Application Support)/mixroom_projects(?=/|$)',
);

String relocateIosLibraryPath(String stored, Directory library) {
  final current = p.normalize(library.absolute.path);
  final marker = File(p.join(current, '.previous-library-path'));
  if (marker.existsSync()) {
    final previous = marker.readAsStringSync();
    if (p.normalize(stored) == stored && p.isWithin(previous, stored)) {
      return p.join(current, p.relative(stored, from: previous));
    }
  }
  var currentMatch = _iosLibrary.firstMatch(current);
  var previousMatch = _iosLibrary.firstMatch(stored);
  if (currentMatch == null) {
    currentMatch = _simulatorLibrary.firstMatch(current);
    previousMatch = _simulatorLibrary.firstMatch(stored);
    if (currentMatch?.group(1) != previousMatch?.group(1)) return stored;
  }
  if (currentMatch == null ||
      currentMatch.end != current.length ||
      previousMatch == null ||
      p.normalize(stored) != stored) {
    return stored;
  }
  final relocated = '$current${stored.substring(previousMatch.end)}';
  return p.isWithin(current, relocated) ? relocated : stored;
}

/// Resolve retained bookkeeping paths, never project content or permissions.
/// All existing identity, account, revision and filesystem checks still run.
dynamic decodeProjectLibraryMetadata(String source, Directory library) {
  dynamic visit(dynamic value) {
    if (value is List) return value.map(visit).toList();
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key as String:
              {'directory', 'bundle', 'target'}.contains(entry.key) &&
                  entry.value is String
              ? relocateIosLibraryPath(entry.value as String, library)
              : visit(entry.value),
      };
    }
    return value;
  }

  return visit(jsonDecode(source));
}
