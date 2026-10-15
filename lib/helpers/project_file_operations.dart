import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Serializes local writes with a cloud replacement's final commit.
/// No persistent locks; existing update files handle process interruption.
class ProjectFileOperations {
  static final _pending = <String, Future<void>>{};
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
