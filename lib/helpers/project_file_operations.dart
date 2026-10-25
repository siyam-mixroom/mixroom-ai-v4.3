import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Serializes local writes with a cloud replacement's final commit.
/// No persistent locks; existing update files handle process interruption.
class ProjectFileOperations {
  static final _pending = <String, Future<void>>{};
  static final _backgroundSaves = <String, Future<void>>{};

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
