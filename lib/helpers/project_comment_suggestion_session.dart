import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';
import 'package:uuid/uuid.dart';

enum CommentSuggestionPhase { ready, preparing, preview, applying, completed }

/// One in-memory handoff. No executable plan, conversation, or outcome is saved.
class CommentSuggestionSession extends ChangeNotifier {
  CommentSuggestionSession({
    required this.auth,
    required this.intent,
    required this.isCurrent,
    required this.unavailableReason,
    required this.prepare,
    required this.execute,
    required this.isPreparedCurrent,
    required this.canUndo,
    required this.undo,
    this.onCapture,
  });
  final AuthService auth;
  final CommentSuggestionIntent intent;
  final bool Function(bool applying) isCurrent;
  final String? Function() unavailableReason;
  final Future<Map<String, dynamic>> Function(
    CommentSuggestionIntent,
    CommentAssistanceOperation,
  )
  prepare;
  final Future<CommentSuggestionExecutionResult> Function(
    CommentSuggestionPreparation,
    CommentAssistanceOperation,
  )
  execute;
  final bool Function(CommentSuggestionPreparation) isPreparedCurrent;
  final bool Function(Object) canUndo;
  final Future<void> Function(Object) undo;
  final void Function(
    String type,
    Map<String, Object?> refs,
    Object? undoToken,
  )?
  onCapture;
  String? _planId, _applicationId;
  void _capture(String type, {Object? undoToken}) {
    try {
      onCapture?.call(type, {
        if (_planId != null) 'operation_id': _planId,
        if (_applicationId != null) 'application_id': _applicationId,
        if (preparation?.handoff['comment_capture_planning_request_id']
            case final String id)
          'planning_request_id': id,
      }, undoToken);
    } catch (_) {}
  }

  CommentSuggestionPhase phase = CommentSuggestionPhase.ready;
  CommentSuggestionPreparation? preparation;
  CommentSuggestionExecutionResult? result;
  String? message;
  CommentSuggestionOutcome? lastOutcome;
  CommentAssistanceOperation? _operation;
  bool _disposed = false;
  int _attempt = 0;
  bool get busy => phase == CommentSuggestionPhase.preparing || applying;
  bool get applying => phase == CommentSuggestionPhase.applying;
  bool get completed => phase == CommentSuggestionPhase.completed;
  bool get undoAvailable =>
      !_disposed && result?.undoToken != null && canUndo(result!.undoToken!);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void validate() {
    if (_disposed || applying || completed) return;
    if (preparation != null &&
        (!isCurrent(false) ||
            !isPreparedCurrent(preparation!) ||
            unavailableReason() != null)) {
      cancel();
      message = 'The project changed after the plan was prepared. Use the suggestion again.';
      _notify();
    }
  }

  Future<void> use() async {
    if (_disposed || busy || completed) return;
    cancel(notify: false);
    final reason = unavailableReason();
    if (reason != null || !intent.locationAvailable || !isCurrent(false)) {
      message = reason ?? 'Location unavailable. Nothing was changed.';
      lastOutcome = CommentSuggestionOutcome.rejected;
      _notify();
      return;
    }
    final attempt = ++_attempt;
    _planId = const Uuid().v4();
    _applicationId = null;
    CommentAssistanceOperation? operation;
    try {
      operation = CommentAssistanceOperation(
        auth: auth,
        request: intent.request,
        isCurrent: () =>
            !_disposed && isCurrent(applying) && unavailableReason() == null,
      );
      _operation = operation;
      phase = CommentSuggestionPhase.preparing;
      message = null;
      _notify();
      final handoff = await Future.any([
        prepare(intent, operation),
        operation.aborted.then<Map<String, dynamic>>(
          (_) => throw const CommentAssistanceException(
            CommentAssistanceFailure.cancelled,
          ),
        ),
      ]);
      operation.check();
      if (_disposed || attempt != _attempt) return;
      if (!const {
        'execute_now',
        'ask_confirmation',
      }.contains(handoff['decision'])) {
        message = (handoff['message'] as String?)?.trim();
        if (message == null || message!.isEmpty) {
          message = 'No changes were prepared. Nothing was changed.';
        }
        phase = CommentSuggestionPhase.ready;
        lastOutcome = CommentSuggestionOutcome.rejected;
        _capture('ai_plan_rejected');
        operation.dispose();
        _operation = null;
      } else {
        final prepared = CommentSuggestionPreparation(handoff);
        if (!isPreparedCurrent(prepared)) {
          throw StateError('v3_execution_state_changed');
        }
        preparation = prepared;
        phase = CommentSuggestionPhase.preview;
        _capture('ai_prepared');
      }
    } catch (error) {
      if (kDebugMode) {
        final code =
            error is StateError &&
                RegExp(r'^v3_[a-z0-9_]+$').hasMatch(error.message)
            ? error.message
            : error.runtimeType.toString();
        debugPrint('[CommentSuggestion] stage=prepare code=$code');
      }
      if (!_disposed && attempt == _attempt) {
        preparation = null;
        phase = CommentSuggestionPhase.ready;
        message =
            'AI changes could not be prepared. Nothing was changed. Try again.';
        lastOutcome = CommentSuggestionOutcome.failed;
        _capture('ai_plan_failed');
      }
      operation?.dispose();
      if (identical(operation, _operation)) _operation = null;
    }
    _notify();
  }

  Future<void> apply() async {
    final prepared = preparation, operation = _operation;
    if (_disposed ||
        phase != CommentSuggestionPhase.preview ||
        prepared == null ||
        operation == null) {
      return;
    }
    try {
      operation.check();
      if (!isPreparedCurrent(prepared)) {
        validate();
        return;
      }
      phase = CommentSuggestionPhase.applying;
      _applicationId = const Uuid().v4();
      _notify();
      // Execution owns settlement and rollback, even if this surface is disposed.
      final executed = await execute(prepared, operation);
      _capture(
        executed.outcome == CommentSuggestionOutcome.applied
            ? 'ai_applied'
            : 'ai_apply_${executed.outcome.name}',
        undoToken: executed.undoToken,
      );
      if (!_disposed) {
        result = executed;
        lastOutcome = executed.outcome;
        message = executed.message;
        phase = executed.outcome == CommentSuggestionOutcome.rejected
            ? CommentSuggestionPhase.ready
            : CommentSuggestionPhase.completed;
      }
    } catch (_) {
      _capture('ai_apply_failed');
      if (!_disposed) {
        message = 'The changes could not be applied. Review the project state.';
        phase = CommentSuggestionPhase.completed;
        lastOutcome = CommentSuggestionOutcome.failed;
      }
    } finally {
      preparation = null;
      operation.dispose();
      if (identical(_operation, operation)) _operation = null;
      _notify();
    }
  }

  void cancel({bool notify = true}) {
    if (completed) return;
    _operation?.cancel();
    // Let the original transaction settle before clearing it.
    if (applying) {
      return;
    }
    if (phase == CommentSuggestionPhase.preparing ||
        phase == CommentSuggestionPhase.preview) {
      _capture('ai_plan_cancelled');
    }
    _attempt++;
    _operation?.dispose();
    _operation = null;
    preparation = null;
    phase = CommentSuggestionPhase.ready;
    lastOutcome = CommentSuggestionOutcome.cancelled;
    message = null;
    if (notify) _notify();
  }

  Future<void> undoApplied() async {
    final token = result?.undoToken;
    if (!undoAvailable || token == null) return;
    try {
      await undo(token);
    } catch (_) {
      if (!_disposed) {
        message = 'Undo could not finish. Review the project state.';
        _notify();
      }
      return;
    }
    if (_disposed) return;
    result = const CommentSuggestionExecutionResult(
      CommentSuggestionOutcome.undone,
      'Undone.',
    );
    message = result!.message;
    lastOutcome = result!.outcome;
    _notify();
  }

  @override
  void dispose() {
    if (!applying && !completed) cancel(notify: false);
    _disposed = true;
    _attempt++;
    _operation?.cancel();
    if (!applying) _operation?.dispose();
    super.dispose();
  }
}
