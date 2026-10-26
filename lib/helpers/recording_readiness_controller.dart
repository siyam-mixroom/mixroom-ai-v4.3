import 'dart:async';

import 'package:juce_audio_engine/prepared_recording_session.dart';

class RecordingTakeRequest {
  const RecordingTakeRequest({
    required this.takeId,
    required this.rowId,
    required this.generation,
  });
  final String takeId;
  final int rowId;
  final int generation;
}

typedef ReleasePreparedRecording = Future<void> Function(
  PreparedRecordingSession,
);

/// Serializes resource preparation, not native audio routing. Only the newest
/// context may publish readiness; every superseded writer is released by token.
class RecordingReadinessController {
  RecordingReadinessController({required this.release});
  final ReleasePreparedRecording release;
  Future<void> _tail = Future<void>.value();
  Future<PreparedRecordingSession?>? _pending;
  PreparedRecordingSession? _ready;
  String? _key;
  int _revision = 0;
  bool _disposed = false;
  RecordingTakeRequest? _requestedTake;
  int _takeGeneration = 0;
  int _observedNativeGeneration = -1;
  int get takeGeneration => _takeGeneration;

  /// Native device epochs remain relevant while the editor is unfocused, when
  /// it has no eligible row/context key. Ignore delayed events for older epochs
  /// and revoke an unfinished preparation as well as an older ready writer.
  Future<bool> observeNativeGeneration(int generation) async {
    if (_disposed || generation <= _observedNativeGeneration) return false;
    _observedNativeGeneration = generation;
    if ((_ready == null && _pending == null) ||
        (_ready != null && _ready!.generation >= generation)) {
      return false;
    }
    await invalidate();
    return true;
  }

  RecordingTakeRequest requestTake({
    required String takeId,
    required int rowId,
  }) {
    if (_disposed) throw StateError('Recording readiness is disposed');
    return _requestedTake = RecordingTakeRequest(
      takeId: takeId,
      rowId: rowId,
      generation: ++_takeGeneration,
    );
  }

  bool isCurrentTake(RecordingTakeRequest request) =>
      !_disposed && identical(_requestedTake, request);

  void cancelRequestedTake() {
    _requestedTake = null;
    ++_takeGeneration;
  }

  void finishRequestedTake(RecordingTakeRequest request) {
    if (identical(_requestedTake, request)) cancelRequestedTake();
  }

  PreparedRecordingSession? readyFor(String key) =>
      !_disposed && _key == key ? _ready : null;

  Future<PreparedRecordingSession?> prepare(
    String key,
    Future<PreparedRecordingSession?> Function() operation,
  ) {
    if (_disposed) return Future.value();
    if (_key == key && _ready != null) return Future.value(_ready);
    if (_key == key && _pending != null) return _pending!;
    final revision = ++_revision;
    _key = key;
    final previous = _ready;
    _ready = null;
    final completion = Completer<PreparedRecordingSession?>();
    final future = completion.future;
    _pending = future;
    _tail = _tail.then((_) async {
      PreparedRecordingSession? candidate;
      try {
        if (previous != null) await release(previous);
        if (_disposed || revision != _revision) {
          completion.complete();
          return;
        }
        candidate = await operation();
        if (_disposed || revision != _revision) {
          if (candidate != null) await release(candidate);
          completion.complete();
        } else {
          _ready = candidate;
          completion.complete(candidate);
        }
      } catch (error, stack) {
        if (candidate != null) {
          try {
            await release(candidate);
          } catch (_) {}
        }
        completion.completeError(error, stack);
      } finally {
        if (identical(_pending, future)) _pending = null;
      }
    });
    return future;
  }

  PreparedRecordingSession? consume(String key) {
    final session = readyFor(key);
    if (session != null) {
      _ready = null;
      _pending = null;
      ++_revision;
    }
    return session;
  }

  Future<void> invalidate() {
    cancelRequestedTake();
    ++_revision;
    _key = null;
    _pending = null;
    final previous = _ready;
    _ready = null;
    final cleanup = _tail.then((_) async {
      if (previous != null) await release(previous);
    });
    _tail = cleanup.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return cleanup;
  }

  Future<void> dispose() {
    _disposed = true;
    return invalidate();
  }
}
