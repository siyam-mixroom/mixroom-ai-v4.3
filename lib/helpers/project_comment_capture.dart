import 'dart:convert';

import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const commentCaptureQueueKey = 'commentCaptureEvents';
const commentCaptureMaxEntries = 128;
const commentCaptureMaxBytes = 256 * 1024;

/// Read the existing diagnostics preference, failing closed for optional capture.
Future<bool> commentCaptureAllowed({String? accountId}) async {
  if (!AppApiConfig.enableProjectSnapshotTelemetry) return false;
  if (!await CommentTrainingConsent.isEnabled(accountId: accountId)) {
    return false;
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(PrivacyPreferences.analyticsAndCrashDiagnosticsKey) ??
        true;
  } catch (_) {
    return false;
  }
}

String? commentCaptureAccount(String author) => author.startsWith('local:')
    ? null
    : author.startsWith('account:')
    ? author.substring(8)
    : author;

String _safeText(String value) => value
    .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), '[redacted]')
    .replaceAll(
      RegExp(
        r'(?:file://)?/(?:Users|Library|Applications|System|Volumes|private|var|tmp)/[^\s]*|[A-Za-z]:\\[^\s]*',
      ),
      '[redacted]',
    )
    .replaceAll(RegExp(r'[^\s@]+@[^\s@]+\.[^\s@]+'), '[redacted]');

/// Imported v1 data preserves unknown fields for portability; capture is an
/// allowlisted projection and must not transmit those fields or private IDs.
bool commentCaptureIsSafe(Object? value) {
  if (value is String) return _safeText(value) == value;
  if (value is List) return value.every(commentCaptureIsSafe);
  if (value is Map) {
    return value.entries.every((entry) {
      final key = entry.key.toString().toLowerCase().replaceAll(
        RegExp('[^a-z0-9]'),
        '',
      );
      return !const {
            'path',
            'filepath',
            'file',
            'sourcefile',
            'credentials',
            'authorization',
            'token',
            'secret',
            'password',
            'accesstoken',
            'refreshtoken',
            'idtoken',
            'apikey',
            'email',
            'username',
            'avatarurl',
            'draft',
          }.contains(key) &&
          commentCaptureIsSafe(entry.value);
    });
  }
  return value == null || value is bool || value is num && value.isFinite;
}

Map<String, Object?> _anchor(ProjectCommentAnchor anchor) => switch (anchor) {
  TimelineCommentAnchor() => {
    'type': 'timeline',
    'timeUs': anchor.timeUs,
    if (anchor.laneRef != null) 'laneRef': anchor.laneRef,
  },
  ClipCommentAnchor() => {
    'type': 'clip',
    'clipRef': anchor.clipRef,
    'sourcePosition': {
      'unit': anchor.isAudio ? 'microseconds' : 'beats',
      'value': anchor.isAudio ? anchor.sourceTimeUs : anchor.sourceBeat,
    },
  },
};

Map<String, Object?> _creation(ProjectCommentCreationContext context) {
  final raw = context.toJson();
  final clip = context.facts['clip'];
  final facts = <String, Object?>{
    for (final key in ['musicHasUnsavedChanges', 'labelsTruncated'])
      if (context.facts[key] is bool) key: context.facts[key],
    if (clip is Map)
      'clip': {
        for (final key in [
          'startUs',
          'durationUs',
          'trimStartUs',
          'trimEndUs',
          'midiNoteCount',
          'sourceTempo',
          'gain',
          'pitchSemitones',
          'reversed',
          'midiNotesOmitted',
        ])
          if (clip[key] is num || clip[key] is bool) key: clip[key],
        if (const {'audio', 'midi'}.contains(clip['kind']))
          'kind': clip['kind'],
        if (clip['clipId'] is String &&
            _safeText(clip['clipId']) == clip['clipId'])
          'clipId': clip['clipId'],
        if (clip['relevantMidiNotes'] is List)
          'relevantMidiNotes': [
            for (final note in (clip['relevantMidiNotes'] as List).take(32))
              if (note is Map)
                {
                  for (final k in [
                    'pitch',
                    'startBeat',
                    'lengthBeats',
                    'velocity',
                  ])
                    if (note[k] is num) k: note[k],
                },
          ],
      },
  };
  return {
    for (final k in [
      'timeUs',
      'tempo',
      'meterNumerator',
      'meterDenominator',
      'musicDigest',
      'musicRevision',
      'clipRef',
      'laneRef',
    ])
      if (raw[k] != null) k: raw[k],
    'facts': facts,
  };
}

Map<String, Object?> commentCaptureEvent({
  required String actorRef,
  required String documentId,
  required String type,
  required ProjectCommentThread thread,
  ProjectCommentMessage? message,
  String? text,
  String? operationId,
  Map<String, Object?> outcome = const {},
}) {
  final source = message ?? thread.messages.first;
  final own =
      source.authorRef == actorRef &&
      source.provenance != ProjectCommentProvenance.imported;
  final id = operationId == null
      ? const Uuid().v4()
      : const Uuid().v5(
          Namespace.url.value,
          'mixroom:comment-capture:v1:$documentId:$operationId:$type',
        );
  return {
    'schema_version': 1,
    'event_id': id,
    'event_type': type,
    'occurred_at': DateTime.now().toUtc().toIso8601String(),
    'document_id': documentId,
    'thread_id': thread.id,
    'thread_version': thread.version,
    'message_id': source.id,
    'message_version': source.version,
    if (thread.memberRef != null) 'member_id': thread.memberRef,
    'own_source': own,
    'source_provenance': source.provenance.name,
    for (final entry in {
      'origin_document_id': thread.toJson()['originDocumentId'],
      'origin_thread_id': thread.toJson()['originThreadId'],
      'origin_member_id': thread.toJson()['originMemberRef'],
      'origin_message_id': source.toJson()['originMessageId'],
    }.entries)
      if (entry.value is String &&
          _safeText(entry.value as String) == entry.value)
        entry.key: entry.value,
    'anchor': _anchor(thread.anchor),
    'creation_context': _creation(thread.creationContext),
    if (own && const {'created', 'replied', 'edited'}.contains(type)) ...{
      'original_text': _safeText(text ?? source.originalText),
      if (source.originalLanguage != null)
        'original_language': source.originalLanguage,
    },
    if (operationId != null) 'operation_id': operationId,
    ...outcome,
  };
}

/// Optional capture shares the comment commit; it cannot exhaust draft/outbox
/// space or change whether the human operation succeeds. Original provenance is
/// retained in the queued event, independent of subsequent edits or pin movement.
ProjectCommentsState appendCommentCapture(
  ProjectCommentsState state,
  Map<String, Object?> event,
  String actorRef,
) {
  try {
    if (!commentCaptureIsSafe(event)) return state;
    final raw = state.device[commentCaptureQueueKey];
    if (raw != null && raw is! List) return state; // Preserve unreadable input.
    final rows = <Object?>[...?raw as List?];
    if (rows.any(
      (e) => e is Map && (e['event'] as Map?)?['event_id'] == event['event_id'],
    )) {
      return state;
    }
    rows.add({
      'owner': actorRef,
      if (!actorRef.startsWith('local:'))
        'account': actorRef.startsWith('account:')
            ? actorRef.substring(8)
            : actorRef,
      'event': event,
      'attempts': 0,
    });
    Map<String, Object?> device() => {
      ...state.device,
      commentCaptureQueueKey: rows,
    };
    if (rows.length > commentCaptureMaxEntries ||
        utf8.encode(jsonEncode(rows)).length > commentCaptureMaxBytes ||
        utf8.encode(jsonEncode(device())).length >
            ProjectCommentLimits.deviceBytes) {
      return state;
    }
    return ProjectCommentsState(document: state.document, device: device());
  } catch (_) {
    return state;
  }
}

ProjectCommentsState captureLocalCommentChanges(
  ProjectCommentsState before,
  ProjectCommentsState after,
  String actor,
) {
  var result = after;
  void record(
    String type,
    ProjectCommentThread thread, [
    ProjectCommentMessage? message,
  ]) {
    result = appendCommentCapture(
      result,
      commentCaptureEvent(
        actorRef: actor,
        documentId: after.document.documentId,
        type: type,
        thread: thread,
        message: message,
      ),
      actor,
    );
  }

  final oldThreads = {for (final t in before.document.threads) t.id: t};
  for (final thread in after.document.threads) {
    final old = oldThreads[thread.id];
    if (old == null) {
      if (thread.messages.first.provenance == ProjectCommentProvenance.local &&
          thread.creator == actor) {
        record('created', thread);
      }
      continue;
    }
    if (thread.isDeleted && !old.isDeleted) {
      record('thread_deleted', thread);
      continue;
    }
    if (thread.status != old.status) {
      record(
        thread.status == ProjectCommentStatus.resolved
            ? 'resolved'
            : 'reopened',
        thread,
      );
    }
    final oldMessages = {for (final m in old.messages) m.id: m};
    for (final message in thread.messages) {
      final previous = oldMessages[message.id];
      if (previous == null) {
        record('replied', thread, message);
      } else if (message.isDeleted && !previous.isDeleted) {
        record('deleted', thread, message);
      } else if (message.originalText != previous.originalText) {
        record('edited', thread, message);
      }
    }
  }
  return result;
}
