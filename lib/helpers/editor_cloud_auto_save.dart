import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

const cloudSavePendingLabel = 'Saved on this device · Cloud save pending';

bool cloudSaveInterruptedByLocalChanges(Object error) =>
    (error is CloudSharingException && error.code == 'LOCAL_WORK_CHANGED') ||
    (error is CloudDownloadException && error.code == 'LOCAL_WORK_CHANGED');

String cloudLibrarySaveFailureLabel(Object error) {
  final raw = error.toString().toLowerCase();
  if (raw.contains('project_quota_exceeded') ||
      raw.contains('cloud project limit') || raw.contains('personal project limit')) {
    return 'Saved on this device · Cloud project limit reached';
  }
  if (raw.contains('storage_quota_exceeded') || raw.contains('storage limit') ||
      raw.contains('quota')) {
    return 'Saved on this device · Cloud storage full';
  }
  return cloudAutoSyncFailureIsPermanent(error)
      ? 'Saved on this device · Cloud save paused'
      : cloudSavePendingLabel;
}

/// Scheduling only: the DAW owns its existing timer, eligibility and uploader.
/// No permissions, network work or persisted state live here.
class EditorCloudAutoSave {
  EditorCloudAutoSave({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  static const debounce = Duration(seconds: 60);
  bool dirty = false;
  String? pausedCode;
  int _failures = 0;
  DateTime? _quietUntil, _retryAt;

  void changed() {
    dirty = true;
    _quietUntil = _now().add(debounce);
  }

  void started() => dirty = false;

  void completed({required bool newerDraft}) {
    _failures = 0;
    _retryAt = null;
    dirty = newerDraft;
    _quietUntil = newerDraft ? _now().add(debounce) : null;
  }

  void pause(String code) {
    dirty = true;
    pausedCode = code;
    _retryAt = null;
  }

  void explicitRetry() {
    pausedCode = null;
    _failures = 0;
    _retryAt = null;
  }

  void failed(Object error) {
    dirty = true;
    if (error is CloudSharingException && error.code == 'LOCAL_WORK_CHANGED') {
      _quietUntil = _now().add(debounce);
      return;
    }
    final retry = editorCloudAutoRetryDelay(error, _failures + 1);
    if (retry == null) {
      pause(
        error is CloudSharingException ? error.code : 'SAVE_NEEDS_ATTENTION',
      );
    } else {
      _failures = (_failures + 1).clamp(1, 4);
      _retryAt = _now().add(retry);
    }
  }

  bool get retryScheduled => _retryAt != null && pausedCode == null;

  /// Back flushes the quiet-period draft, but never bypasses a failure pause or
  /// a provider retry delay. Local checkpoints remain independent.
  bool get canFlushOnExit =>
      dirty &&
      pausedCode == null &&
      (_retryAt == null || !_retryAt!.isAfter(_now()));

  Duration? get delay {
    if (!dirty || pausedCode != null) return null;
    final now = _now();
    var end = _quietUntil ?? now;
    if (_retryAt != null && _retryAt!.isAfter(end)) end = _retryAt!;
    return end.isAfter(now) ? end.difference(now) : Duration.zero;
  }
}

Duration? editorCloudAutoRetryDelay(Object error, int failureCount) {
  // Access, conflict, integrity and recovery errors never gain retry authority
  // from an unrelated HTTP status or a local entitlement change.
  if (error is CloudSharingException &&
      const {
        'REVISION_CONFLICT',
        'ACCESS_CHANGED',
        'ACCESS_DENIED',
        'AUTHENTICATION_REQUIRED',
        'OWNER_REQUIRED',
        'EDITOR_REQUIRED',
        'PUBLICATION_DISABLED',
        'EDITOR_PUBLICATION_DISABLED',
        'ACCOUNTING_NOT_READY',
        'QUOTA_EXCEEDED',
        'STORAGE_QUOTA_EXCEEDED',
        'PROJECT_QUOTA_EXCEEDED',
        'CLOUD_CAPABILITY_REQUIRED',
        'INVALID_RESPONSE',
        'INVALID_UPLOAD',
        'UNSUPPORTED_PROJECT',
        'INTENT_RECOVERY_REQUIRED',
        'DRAFT_RECOVERY_REQUIRED',
        'SESSION_CLOSED',
      }.contains(error.code)) {
    return null;
  }
  final retryable =
      error is TimeoutException ||
      error is SocketException ||
      error is http.ClientException ||
      (error is CloudDownloadException && error.retryable) ||
      (error is CloudSharingException &&
          (error.retryable || error.code == 'PUBLICATION_UNCONFIRMED'));
  if (!retryable) return null;
  final minutes = [2, 4, 8, 15][(failureCount - 1).clamp(0, 3)];
  var delay = Duration(minutes: minutes);
  final retryAfter = error is CloudSharingException
      ? error.retryAfterSeconds
      : null;
  if (retryAfter != null && retryAfter > delay.inSeconds) {
    delay = Duration(seconds: retryAfter);
  }
  return delay;
}

/// Legacy editor and library uploads share the same passive retry policy.
bool cloudAutoSyncFailureIsPermanent(Object error) {
  if ((error is CloudSharingException && error.code == 'LOCAL_WORK_CHANGED') ||
      (error is CloudDownloadException && error.code == 'LOCAL_WORK_CHANGED')) return false;
  if (error is CloudProjectApiException) {
    return error.statusCode >= 400 &&
        error.statusCode < 500 &&
        error.statusCode != 408 &&
        error.statusCode != 429;
  }
  if (error is CloudSharingException || error is CloudDownloadException) {
    return editorCloudAutoRetryDelay(error, 1) == null;
  }
  final raw = error.toString().toLowerCase();
  return raw.contains('revision conflict') ||
      raw.contains('current plan') ||
      raw.contains('limit reached') ||
      raw.contains('storage limit') ||
      raw.contains('(403)');
}
