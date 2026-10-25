import 'dart:async';

import 'package:flutter/material.dart';

/// Retains unsaved in-memory edits on failure so Retry uses the same document.
class EditorExitTask {
  EditorExitTask({required this.saveAndClose, required this.onError});

  final Future<void> Function() saveAndClose;
  final void Function(Object error, VoidCallback retry) onError;
  final _done = Completer<void>();
  bool _running = false;

  Future<void> get done => _done.future;

  void retry() {
    if (_running || _done.isCompleted) return;
    _running = true;
    // Let navigation render before starting any save/native work.
    unawaited(
      Future<void>(() async {
        try {
          await WidgetsBinding.instance.endOfFrame;
          await saveAndClose();
          _done.complete();
        } catch (error) {
          onError(error, retry);
        } finally {
          _running = false;
        }
      }),
    );
  }
}

/// The editor stays mounted until its local save and shutdown settle.
class EditorBackgroundRoute<T> extends MaterialPageRoute<T> {
  EditorBackgroundRoute({required super.builder});

  @override
  bool get popGestureEnabled => false;

  EditorExitTask? _exitTask;
  bool _leaving = false;

  Future<void> leave(EditorExitTask task, T? result) {
    if (_exitTask != null) return completed.then<void>((_) {});
    _exitTask = task;
    // Settle the visual transition while this route is still active, so the
    // library is neither shifted nor hit-test blocked during background work.
    controller!.value = 0;
    navigator!.pop(result);
    task.retry();
    return completed.then<void>((_) {});
  }

  @override
  bool didPop(T? result) {
    final task = _exitTask;
    if (task == null || willHandlePopInternally) return super.didPop(result);
    final owner = navigator!;
    _leaving = true;
    // Complete navigation immediately, without running the reverse transition
    // that would dispose this document before the local checkpoint settles.
    controller!.stop();
    offstage = true;
    for (final entry in overlayEntries) {
      entry.opaque = false;
    }
    didComplete(result);
    unawaited(
      task.done.then((_) {
        if (navigator == owner) owner.finalizeRoute(this);
      }),
    );
    return true;
  }

  @override
  Widget buildModalBarrier() =>
      _leaving ? const SizedBox.shrink() : super.buildModalBarrier();
}
