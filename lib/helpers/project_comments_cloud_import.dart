import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:uuid/uuid.dart';

/// Frozen historical observations, not current authorship or access authority.
/// The source file remains intact; only one command enters the durable outbox
/// at a time. Its fingerprint prevents silently resuming from changed history.
class CloudCommentHistory {
  CloudCommentHistory(
    this.sourceDocumentId,
    this.fingerprint,
    this.commands,
    this.document,
  );
  final String sourceDocumentId, fingerprint;
  final List<CloudCommentHistoryCommand> commands;
  final ProjectCommentsDocument document;

  static Future<CloudCommentHistory> prepare(
    ProjectCommentsDocument source,
    CloudProjectCommentsBinding binding,
  ) => compute(_prepareHistory, {
    'source': source.toJson(),
    'member': binding.projectId,
    'canonical': binding.canonicalProjectId,
  });
}

class CloudCommentHistoryCommand {
  CloudCommentHistoryCommand(this.payload, this.carrier);
  final Map<String, Object?> payload;
  final ProjectCommentThread carrier;
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

bool isLocalCommentHistorySource(ProjectCommentsState state) =>
    state.device['localHistorySource'] == true ||
    state.device['draftsByAuthor'] is Map &&
        (state.device['draftsByAuthor'] as Map).isNotEmpty;

String historicalCommentId(String documentId, String kind, String original) =>
    _uuid.hasMatch(original.toLowerCase())
    ? original.toLowerCase()
    : const Uuid().v5(documentId.toLowerCase(), '$kind:$original');

CloudCommentHistory _prepareHistory(Map<String, Object?> input) {
  final source = ProjectCommentsDocument.fromJson(
    input['source'] as Map<String, Object?>,
  );
  final sourceId = source.documentId.toLowerCase();
  String id(String kind, String original) =>
      historicalCommentId(sourceId, kind, original);
  final commands = <CloudCommentHistoryCommand>[];
  for (final thread in source.threads) {
    final raw = thread.toJson();
    final threadId = id('thread', thread.id);
    final history = <String, Object?>{
      'status': raw['status'],
      if (raw['locationUnavailable'] == true) 'locationUnavailable': true,
      if (raw['locationAnchor'] != null)
        'locationAnchor': raw['locationAnchor'],
      for (final key in ['resolvedBy', 'resolvedAtUtc', 'deletedAtUtc'])
        if (raw[key] != null) key: raw[key],
      'originDocumentId': raw['originDocumentId'] ?? source.documentId,
      'originThreadId': raw['originThreadId'] ?? thread.id,
      if (raw['originMemberRef'] != null || thread.memberRef != null)
        'originMemberRef': raw['originMemberRef'] ?? thread.memberRef,
    };
    ProjectCommentMessage? root;
    // A deleted parent is represented by its tombstone alone. A deleted root
    // in a live thread still needs its placeholder before the live replies.
    for (final message
        in thread.isDeleted ? thread.messages.take(1) : thread.messages) {
      final original = message.toJson();
      final display = message.authorDisplaySnapshot;
      final historicalMessage = <String, Object?>{
        'authorRef': message.authorRef,
        'authorDisplaySnapshot': {
          'displayName': display['displayName'],
          if (display['username'] != null) 'username': display['username'],
        },
        'originalText': thread.isDeleted || message.isDeleted
            ? ''
            : message.originalText,
        'createdAtUtc': original['createdAtUtc'],
        for (final key in ['originalLanguage', 'editedAtUtc', 'deletedAtUtc'])
          if (original[key] != null) key: original[key],
        if (thread.isDeleted && !message.isDeleted)
          'deletedAtUtc': raw['deletedAtUtc'],
        'originMessageId': original['originMessageId'] ?? message.id,
      };
      final pending = ProjectCommentMessage.fromJson({
        ...historicalMessage,
        'id': id('message', message.id),
        'version': 0,
        'provenance': 'imported',
      });
      final isRoot = root == null;
      root ??= pending;
      final type = isRoot ? 'import_thread' : 'import_reply';
      final payload = <String, Object?>{
        'operation_id': const Uuid().v5(
          sourceId,
          'mixroom:comment-history:v1:${input['canonical']}:${input['member']}:$type:$threadId:${pending.id}',
        ),
        'type': type,
        'source_document_id': sourceId,
        'thread_id': threadId,
        'message_id': pending.id,
        'historical_message': historicalMessage,
        if (isRoot) ...{
          'anchor': raw['anchor'],
          'creation_context': thread.creationContext.toJson(),
          'historical_thread': history,
        },
      };
      validateCloudCommentWritePayload(payload);
      final carrier = ProjectCommentThread.fromJson({
        ...raw,
        ...history,
        'id': threadId,
        'memberRef': input['member'],
        'version': 0,
        'provenance': 'imported',
        if (raw['resolvedBy'] != null) 'resolutionProvenance': 'imported',
        'messages': [root.toJson(), if (!isRoot) pending.toJson()],
      });
      commands.add(CloudCommentHistoryCommand(payload, carrier));
    }
  }
  return CloudCommentHistory(
    sourceId,
    sha256.convert(utf8.encode(jsonEncode(source.toJson()))).toString(),
    List.unmodifiable(commands),
    ProjectCommentsDocument(
      documentId: cloudCommentDocumentId(input['canonical'] as String),
      threads: _historyThreads(commands),
    ),
  );
}

List<ProjectCommentThread> _historyThreads(
  List<CloudCommentHistoryCommand> commands,
) {
  final threads = <String, Map<String, Object?>>{};
  for (final command in commands) {
    final carrier = command.carrier;
    final thread = threads.putIfAbsent(
      carrier.id,
      () => {...carrier.toJson(), 'messages': <Map<String, Object?>>[]},
    );
    (thread['messages'] as List).add(carrier.messages.last.toJson());
  }
  return threads.values.map(ProjectCommentThread.fromJson).toList();
}
