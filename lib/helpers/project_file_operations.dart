import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Serializes local writes with a cloud replacement's final commit.
class ProjectFileOperations {
  static final _pending = <String, Future<void>>{};
  static final _pendingWriters = <String, Future<void>>{};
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

  /// Serialize the revision check and commit across current app processes.
  /// The lock file lives outside the project so directory swaps and bundle
  /// export do not replace its inode or package it. The kernel releases the
  /// lock when a writer closes its descriptor or the process exits.
  static Future<T> exclusiveWrite<T>(
    Directory directory,
    Future<T> Function() action, {
    bool synchronousIo = false,
  }) => exclusive(directory, () async {
    FutureOr<bool> exists() =>
        synchronousIo ? directory.existsSync() : directory.exists();
    FutureOr<String> resolve() => synchronousIo
        ? directory.resolveSymbolicLinksSync()
        : directory.resolveSymbolicLinks();
    final canonical = p.normalize(
      await exists() ? await resolve() : directory.absolute.path,
    );
    final pathKey = Platform.isWindows ? canonical.toLowerCase() : canonical;
    // POSIX locks belong to the process. Serialize aliases within this app
    // before opening the descriptor so closing one cannot release the other.
    return _serialize(_pendingWriters, pathKey, () async {
      final digest = sha256.convert(utf8.encode(pathKey));
      final locks = Directory(
        p.join(Directory.systemTemp.path, 'mixroom-project-write-locks'),
      );
      final file = File(p.join(locks.path, '$digest.lock'));
      if (synchronousIo) {
        locks.createSync(recursive: true);
        final lock = file.openSync(mode: FileMode.append);
        try {
          lock.lockSync(FileLock.blockingExclusive);
          return await action();
        } finally {
          lock.closeSync();
        }
      }
      await locks.create(recursive: true);
      final lock = await file.open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        return await action();
      } finally {
        await lock.close();
      }
    });
  });

  static Future<T> exclusive<T>(
    Directory directory,
    Future<T> Function() action,
  ) => _serialize(_pending, p.normalize(directory.absolute.path), action);

  static Future<T> _serialize<T>(
    Map<String, Future<void>> pending,
    String key,
    Future<T> Function() action,
  ) async {
    final previous = pending[key];
    final release = Completer<void>();
    pending[key] = release.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      release.complete();
      if (identical(pending[key], release.future)) pending.remove(key);
    }
  }
}
