import 'dart:async';
import 'dart:convert';

/// One queue for publication and verified replacement of a cloud identity.
class CloudProjectOperations {
  static final _pending = <String, Future<void>>{};
  static Future<void> waitForIdle(String accountId, String projectId) async {
    final pending = _pending[jsonEncode([accountId, projectId])];
    if (pending != null) await pending;
  }

  static Future<void Function()> acquire(
    String accountId,
    String projectId,
  ) async {
    final key = jsonEncode([accountId, projectId]);
    final previous = _pending[key];
    final released = Completer<void>();
    _pending[key] = released.future;
    if (previous != null) await previous;
    return () {
      if (released.isCompleted) return;
      released.complete();
      if (identical(_pending[key], released.future)) _pending.remove(key);
    };
  }
}
