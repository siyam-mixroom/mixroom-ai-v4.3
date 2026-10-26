import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Prepared headers live outside project bundles. A process-held lease makes
/// orphan cleanup safe when another Mixroom process is still using its input.
class RecordingStagingArea {
  RecordingStagingArea._(this.directory, this._lease);
  final Directory directory;
  final RandomAccessFile _lease;

  static Future<RecordingStagingArea> create(
    String owner, {
    Directory? baseDirectory,
  }) async {
    final root =
        baseDirectory ??
        Directory(
          p.join(
            (await getTemporaryDirectory()).path,
            'mixroom_recording_ready',
          ),
        );
    await root.create(recursive: true);
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory || p.basename(entry.path).startsWith('${pid}_')) {
        continue;
      }
      RandomAccessFile? lease;
      try {
        lease = await File(p.join(entry.path, 'owner.lock'))
            .open(mode: FileMode.append);
        await lease.lock(FileLock.exclusive);
        // A live owner holds this lock for its entire lifetime. Once acquired,
        // close our handle before deletion so Windows can remove owner.lock.
        await lease.close();
        lease = null;
        await entry.delete(recursive: true);
      } on FileSystemException {
        // A live owner or an unavailable folder is never ours to delete.
      } finally {
        await lease?.close();
      }
    }
    final directory = Directory(p.join(root.path, '${pid}_$owner'));
    await directory.create();
    final lease = await File(p.join(directory.path, 'owner.lock'))
        .open(mode: FileMode.append);
    await lease.lock(FileLock.exclusive);
    return RecordingStagingArea._(directory, lease);
  }

  Future<void> dispose() async {
    await _lease.close();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      /* retry at next startup */
    }
  }
}
