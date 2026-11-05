import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Serializes local writes with a cloud replacement's final commit.
/// No persistent locks; existing update files handle process interruption.
class ProjectFileOperations {
  static final _pending = <String, Future<void>>{};
  static final _backgroundSaves = <String, Future<void>>{};

  /// Prefer the platform's atomic replacement. If it cannot replace an
  /// existing file, retain that file until the replacement has committed.
  /// Callers hold [exclusive]; an interrupted fallback leaves a recovery file.
  static Future<void> replaceFile(
    File temporary,
    File target, {
    void Function()? requireWrite,
    bool synchronousIo = false,
  }) async {
    FutureOr<File> move(File file, String path) =>
        synchronousIo ? file.renameSync(path) : file.rename(path);
    FutureOr<bool> exists(File file) =>
        synchronousIo ? file.existsSync() : file.exists();
    Future<void> remove(File file) async {
      if (synchronousIo) {
        file.deleteSync();
        return;
      }
      await file.delete();
    }

    requireWrite?.call();
    try {
      await move(temporary, target.path);
      return;
    } on FileSystemException {
      if (!await exists(temporary) || !await exists(target)) rethrow;
    }
    final backup = File(
      '${target.path}.replace-backup-${DateTime.now().microsecondsSinceEpoch}',
    );
    requireWrite?.call();
    await move(target, backup.path);
    try {
      requireWrite?.call();
      await move(temporary, target.path);
    } catch (_) {
      try {
        if (!await exists(target)) await move(backup, target.path);
      } on FileSystemException {
        // Keep the backup for the existing recovery loader if rollback fails.
      }
      rethrow;
    }
    try {
      await remove(backup);
    } on FileSystemException {
      // Cleanup must not turn a committed save into a failure.
    }
  }

  /// Directory-changing library actions must not abandon an outgoing draft.
  /// Reads and the editor's existing write locks remain available to its save.
  static void retainBackgroundSave(Directory directory, Future<void> saved) {
    final key = p.normalize(directory.absolute.path);
    _backgroundSaves[key] = saved;
    unawaited(
      saved.then((_) {
        if (identical(_backgroundSaves[key], saved)) {
          _backgroundSaves.remove(key);
        }
      }),
    );
  }

  static Future<void> waitForBackgroundSave(Directory directory) async {
    final key = p.normalize(directory.absolute.path);
    while (true) {
      final saved = _backgroundSaves[key];
      if (saved == null) return;
      await saved;
      if (identical(_backgroundSaves[key], saved)) return;
    }
  }

  static Future<T> exclusive<T>(
    Directory directory,
    Future<T> Function() action,
  ) async {
    final key = p.normalize(directory.absolute.path);
    final previous = _pending[key];
    final release = Completer<void>();
    _pending[key] = release.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      release.complete();
      if (identical(_pending[key], release.future)) _pending.remove(key);
    }
  }
}
