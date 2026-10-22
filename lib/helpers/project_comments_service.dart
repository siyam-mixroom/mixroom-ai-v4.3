import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';

class ProjectCommentsCloudException implements Exception {
  const ProjectCommentsCloudException(
    this.code, {
    this.status,
    this.retryAfter,
  });
  final String code;
  final int? status;
  final Duration? retryAfter;
  bool get retryable =>
      status == null || status == 408 || status == 429 || status! >= 500;
  bool get snapshotChanged => const {
    'COMMENT_SNAPSHOT_CHANGED',
    'COMMENT_ACCESS_CHANGED',
  }.contains(code);
  @override
  String toString() => 'Cloud comments are unavailable ($code).';
}

/// Reopen-only authorized snapshots and typed writes, without incoming polling.
class ProjectCommentsService {
  ProjectCommentsService({
    http.Client? httpClient,
    String? baseUrl,
    this.enabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.createThreadsEnabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.repliesEnabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.resolutionEnabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.messageChangesEnabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.historyImportsEnabled = AppApiConfig.cloudProjectCommentsEnabled,
    this.allowLoopbackForTesting = false,
    this.readTimeout = const Duration(seconds: 60),
    this.createTimeout = const Duration(seconds: 20),
    CloudProjectShareCapabilities? shareCapabilities,
  }) : _client = httpClient ?? http.Client(),
       _base = Uri.parse(baseUrl ?? AppApiConfig.apiBaseUrl),
       _shareCapabilities =
           shareCapabilities ?? CloudProjectShareCapabilities.instance;

  final http.Client _client;
  final Uri _base;
  final bool enabled;
  final bool createThreadsEnabled,
      repliesEnabled,
      resolutionEnabled,
      messageChangesEnabled,
      historyImportsEnabled;
  @visibleForTesting
  final Duration readTimeout, createTimeout;
  @visibleForTesting
  final bool allowLoopbackForTesting;
  final CloudProjectShareCapabilities _shareCapabilities;
  static const _maxPageBytes = 4 * 1024 * 1024;
  // Ephemeral current profiles can be larger than their historical snapshots.
  // Keep transport bounded without charging photos against discussion capacity.
  static const _maxSnapshotBytes = ProjectCommentLimits.documentBytes * 8;
  static const _equality = DeepCollectionEquality();

  Future<CloudProjectCommentsSnapshot> read(
    CloudDownloadOperation operation,
    CloudProjectCommentsTarget target,
  ) async {
    operation.check();
    if (!enabled) {
      throw const ProjectCommentsCloudException('COMMENTS_DISABLED');
    }
    _checkOrigin();
    final requestOperation = CloudDownloadOperation(operation.auth);
    try {
      return await Future.any<CloudProjectCommentsSnapshot>([
        _readWithRestarts(requestOperation, target),
        operation.aborted.then<CloudProjectCommentsSnapshot>((_) {
          requestOperation.cancel();
          throw const ProjectCommentsCloudException('CANCELLED');
        }),
      ]).timeout(
        readTimeout,
        onTimeout: () {
          requestOperation.cancel();
          throw const ProjectCommentsCloudException('COMMENTS_TIMEOUT');
        },
      );
    } finally {
      requestOperation.dispose();
    }
  }

  void _checkOrigin() {
    final loopback =
        allowLoopbackForTesting &&
        _base.scheme == 'http' &&
        const {'127.0.0.1', 'localhost', '::1'}.contains(_base.host);
    if ((!loopback && _base.scheme != 'https') ||
        _base.host.isEmpty ||
        _base.userInfo.isNotEmpty ||
        _base.hasQuery ||
        _base.hasFragment) {
      throw const ProjectCommentsCloudException('COMMENTS_UNAVAILABLE');
    }
  }

  Future<CloudProjectCommentsSnapshot> _readWithRestarts(
    CloudDownloadOperation operation,
    CloudProjectCommentsTarget target,
  ) async {
    for (var attempt = 0; ; attempt++) {
      operation.check();
      try {
        return await _readSnapshot(operation, target);
      } on ProjectCommentsCloudException catch (error) {
        if (!error.snapshotChanged || attempt >= 2) rethrow;
      }
    }
  }

  Future<CloudProjectCommentsSnapshot> _readSnapshot(
    CloudDownloadOperation operation,
    CloudProjectCommentsTarget target,
  ) async {
    final token =
        target.groupId.isEmpty ||
            target.ownerId == null ||
            target.ownerId == operation.accountId
        ? null
        : await _shareCapabilities.read(
            operation,
            target.groupId,
            target.projectId,
            target.ownerId,
          );
    operation.check();
    CloudProjectCommentsBinding? binding;
    int? revision;
    Object? capabilities;
    String? cursor;
    var totalBytes = 0;
    final seenCursors = <String>{};
    final entries = <Map<String, dynamic>>[];
    final authorProfiles = <String, Map<String, Object?>>{};
    for (
      var pageNumber = 0;
      pageNumber <=
          ProjectCommentLimits.threads + ProjectCommentLimits.messages;
      pageNumber++
    ) {
      final uri = _base.replace(
        path:
            '${_base.path.replaceFirst(RegExp(r'/$'), '')}/v1/cloud-projects/${Uri.encodeComponent(target.projectId)}/comments',
        queryParameters: {'limit': '100', if (cursor != null) 'cursor': cursor},
      );
      final response = await _page(operation, uri, token);
      totalBytes += response.bodyBytes.length;
      if (totalBytes > _maxSnapshotBytes) {
        throw const FormatException('Comment snapshot exceeds limits.');
      }
      final page = await compute(_decodeCommentPage, response.bodyBytes);
      operation.check();
      if (response.statusCode != 200) {
        final code = page['code'];
        throw ProjectCommentsCloudException(
          code is String && RegExp(r'^[A-Z_]{1,128}$').hasMatch(code)
              ? code
              : 'COMMENTS_UNAVAILABLE',
        );
      }
      if (page['schema_version'] != 1 ||
          page['project_binding'] is! Map<String, dynamic> ||
          page['capabilities'] is! Map ||
          (page['capabilities'] as Map)['canReadComments'] != true ||
          page['revision'] is! int ||
          (page['revision'] as int) < 0 ||
          (page['revision'] as int) > 9007199254740991 ||
          page['entries'] is! List) {
        throw const FormatException('Invalid comment snapshot.');
      }
      final source = CloudProjectCommentsBinding.fromJson(
        page['project_binding'] as Map<String, dynamic>,
      );
      target.validate(source, operation.accountId);
      final profiles = page['author_profiles'];
      // A full page can have 100 distinct authors plus the current caller.
      if (profiles is Map && profiles.length <= 101) {
        for (final entry in profiles.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final raw = entry.value as Map;
          final name = raw['displayName'];
          if (name is! String || name.trim().isEmpty || name.length > 256) {
            continue;
          }
          final url = raw['avatarUrl'];
          final uri = url is String ? Uri.tryParse(url) : null;
          authorProfiles[entry.key as String] = {
            'displayName': name,
            if (raw['username'] case final String username
                when username.length <= 256)
              'username': username,
            if (raw['accessLabel'] case final String label
                when const {
                  'Owner',
                  'Editor',
                  'Viewer',
                  'Team administrator',
                  'Team member',
                  'Comment author',
                  'No current access',
                  'Access unavailable',
                  'Deleted member',
                }.contains(label))
              'accessLabel': label,
            if (url is String &&
                url.length <= 2048 &&
                uri != null &&
                const {'https', 'http'}.contains(uri.scheme) &&
                uri.host.isNotEmpty &&
                uri.userInfo.isEmpty &&
                !RegExp(r'\s').hasMatch(url))
              'avatarUrl': url,
          };
        }
      }
      if (page['document_id'] != source.documentId) {
        throw const FormatException('Invalid discussion identity.');
      }
      if (binding != null &&
          (!_equality.equals(binding.toJson(), source.toJson()) ||
              revision != page['revision'] ||
              !_equality.equals(capabilities, page['capabilities']))) {
        throw const ProjectCommentsCloudException('COMMENT_SNAPSHOT_CHANGED');
      }
      binding ??= source;
      revision ??= page['revision'] as int;
      capabilities ??= page['capabilities'];
      for (final entry in page['entries'] as List) {
        if (entry is! Map<String, dynamic>) {
          throw const FormatException('Invalid comment entry.');
        }
        entries.add(entry);
      }
      if (entries.length >
          ProjectCommentLimits.threads + ProjectCommentLimits.messages) {
        throw const FormatException('Too many comment entries.');
      }
      final next = page['next_cursor'];
      if (next == null) {
        final document = await compute(
          _assembleCommentSnapshot,
          <String, Object?>{
            'documentId': binding.documentId,
            'entries': entries,
          },
        );
        operation.check();
        return CloudProjectCommentsSnapshot(
          binding,
          document,
          revision,
          authorProfiles: Map.unmodifiable(authorProfiles),
          canResolve:
              (capabilities as Map)['canResolveThread'] == true &&
              (capabilities['operations'] is List &&
                  (capabilities['operations'] as List).contains(
                    'set_resolved',
                  )),
          canReply:
              capabilities['canPostComments'] == true &&
              (capabilities['operations'] is List &&
                  (capabilities['operations'] as List).contains('add_reply')),
          canMoveThread:
              capabilities['canMoveThread'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('move_thread'),
          canEdit:
              capabilities['canPostComments'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('edit_message'),
          canDelete:
              capabilities['canPostComments'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('delete_message'),
          canModerate:
              capabilities['canModerateComments'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('delete_message'),
          canDeleteThread:
              capabilities['canModerateComments'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('delete_thread'),
          canImport:
              capabilities['canImportComments'] == true &&
              capabilities['operations'] is List &&
              (capabilities['operations'] as List).contains('import_thread') &&
              (capabilities['operations'] as List).contains('import_reply'),
          canPost:
              capabilities['canPostComments'] == true &&
              (capabilities['operations'] is List &&
                  (capabilities['operations'] as List).contains(
                    'create_thread',
                  )),
        );
      }
      if (next is! String ||
          next.isEmpty ||
          next.length > 8192 ||
          !seenCursors.add(next)) {
        throw const FormatException('Invalid comment page continuation.');
      }
      cursor = next;
    }
    throw const FormatException('Too many comment pages.');
  }

  Future<http.Response> _page(
    CloudDownloadOperation operation,
    Uri uri,
    String? token, {
    String? body,
  }) => operation.auth.authorizedRequest((bearer) async {
    operation.check();
    final request =
        http.AbortableRequest(
            body == null ? 'GET' : 'POST',
            uri,
            abortTrigger: operation.aborted,
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $bearer',
            'Accept': 'application/json',
            if (token != null) 'X-Mixroom-Share-Token': token,
          });
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = body;
    }
    final response = await _client.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      operation.check();
      if (bytes.length + chunk.length > _maxPageBytes) {
        throw const FormatException('Comment page exceeds limits.');
      }
      bytes.add(chunk);
    }
    operation.check();
    return http.Response.bytes(
      bytes.takeBytes(),
      response.statusCode,
      headers: response.headers,
    );
  }, expireSessionOnAuthFailure: false);

  void close() => _client.close();

  /// A retry always sends the exact same immutable command and operation UUID.
  /// The server's durable receipt is the only acknowledgement of delivery.
  Future<CloudCommentWriteReceipt> writeComment(
    CloudDownloadOperation operation,
    CloudProjectCommentsTarget target,
    CloudProjectCommentsBinding binding,
    Map<String, Object?> payload,
    ProjectCommentThread thread,
  ) async {
    operation.check();
    validateCloudCommentWritePayload(payload);
    final importing =
        payload['type'] == 'import_thread' || payload['type'] == 'import_reply';
    final reply =
        payload['type'] == 'add_reply' || payload['type'] == 'import_reply';
    final resolution = payload['type'] == 'set_resolved';
    final threadDeletion = payload['type'] == 'delete_thread';
    final move = payload['type'] == 'move_thread';
    final threadChange = resolution || threadDeletion || move;
    final change =
        payload['type'] == 'edit_message' ||
        payload['type'] == 'delete_message';
    final targetMessage = change
        ? thread.messages.firstWhereOrNull((m) => m.id == payload['message_id'])
        : null;
    if (change &&
        (targetMessage == null ||
            payload['type'] != 'delete_message' &&
                (targetMessage.authorRef != operation.accountId ||
                    targetMessage.version > 0 &&
                        targetMessage.provenance !=
                            ProjectCommentProvenance.serverVerified))) {
      throw const FormatException('Invalid own comment change.');
    }
    final operationId = payload['operation_id'];
    if (!enabled ||
        (importing
            ? !historyImportsEnabled
            : change || threadDeletion || move
            ? !messageChangesEnabled
            : resolution
            ? !resolutionEnabled
            : reply
            ? !repliesEnabled
            : !createThreadsEnabled)) {
      throw const ProjectCommentsCloudException(
        'COMMENTS_DISABLED',
        status: 403,
      );
    }
    _checkOrigin();
    target.validate(binding, operation.accountId);
    if (payload['thread_id'] != thread.id ||
        !reply &&
            !threadChange &&
            !change &&
            (thread.memberRef != target.projectId ||
                !importing && thread.creator != operation.accountId)) {
      throw const FormatException(
        'The queued comment does not match this opening.',
      );
    }
    final token =
        target.ownerId == null || target.ownerId == operation.accountId
        ? null
        : await _shareCapabilities.read(
            operation,
            target.groupId,
            target.projectId,
            target.ownerId,
          );
    operation.check();
    final requestOperation = CloudDownloadOperation(operation.auth);
    try {
      final uri = _base.replace(
        path:
            '${_base.path.replaceFirst(RegExp(r'/$'), '')}/v1/cloud-projects/${Uri.encodeComponent(target.projectId)}/comments/operations',
      );
      final response =
          await _page(
            requestOperation,
            uri,
            token,
            body: jsonEncode(payload),
          ).timeout(
            createTimeout,
            onTimeout: () {
              requestOperation.cancel();
              throw const ProjectCommentsCloudException('COMMENTS_TIMEOUT');
            },
          );
      operation.check();
      final page = await compute(_decodeCommentPage, response.bodyBytes);
      operation.check();
      if (response.statusCode != 200) {
        final seconds = int.tryParse(response.headers['retry-after'] ?? '');
        DateTime? date;
        try {
          if (seconds == null && response.headers['retry-after'] != null) {
            date = HttpDate.parse(response.headers['retry-after']!);
          }
        } on HttpException {
          /* Optional header. */
        } on FormatException {
          /* Optional header. */
        }
        final delay = seconds != null
            ? Duration(seconds: seconds < 0 ? 0 : seconds)
            : date?.difference(DateTime.now().toUtc());
        throw ProjectCommentsCloudException(
          page['code'] is String ? page['code'] : 'COMMENTS_UNAVAILABLE',
          status: response.statusCode,
          retryAfter: delay != null && !delay.isNegative ? delay : null,
        );
      }
      final ack = page['acknowledgement'];
      bool positive(Object? n) => n is int && n > 0 && n <= 9007199254740991;
      if (ack is! Map ||
          ack['type'] != payload['type'] ||
          ack['operation_id'] != operationId ||
          ack['document_id'] != binding.documentId ||
          ack['thread_id'] != thread.id ||
          (threadChange
              ? ack.containsKey('message_id') ||
                    ack.containsKey('message_version') ||
                    !positive(ack['thread_version']) ||
                    (ack['thread_version'] as int) <
                        (payload['expected_thread_version'] as int) ||
                    (ack['thread_version'] as int) >
                        (payload['expected_thread_version'] as int) + 1 ||
                    threadDeletion &&
                        ack['thread_version'] !=
                            (payload['expected_thread_version'] as int) + 1
              : ack['message_id'] != payload['message_id'] ||
                    ack['message_version'] !=
                        (change
                            ? (payload['expected_message_version'] as int) + 1
                            : 1)) ||
          (reply || threadChange || change
              ? !positive(ack['thread_version'])
              : ack['thread_version'] != 1) ||
          !positive(ack['revision']) ||
          ack['server_created_at_utc'] is! String ||
          DateTime.tryParse(ack['server_created_at_utc']) == null ||
          page['entries'] is! List ||
          (page['entries'] as List).length != (threadChange ? 1 : 2)) {
        throw const FormatException('Invalid comment acknowledgement.');
      }
      final entries = List<Object?>.from(page['entries'] as List);
      if (reply ||
          threadChange ||
          change && payload['message_id'] != thread.messages.first.id) {
        // Sparse receipts contain parent metadata and, for replies, that reply.
        // Supply the known root solely to validate the portable thread shape.
        final parent = entries.first;
        final responseMessage = !threadChange ? entries.last : null;
        if (parent is! Map ||
            parent['kind'] != 'thread' ||
            parent['thread'] is! Map ||
            !threadChange &&
                (responseMessage is! Map ||
                    responseMessage['kind'] != 'message')) {
          throw const FormatException('Invalid reply acknowledgement entries.');
        }
        final metadata = parent['thread'] as Map;
        final root = {...thread.messages.first.toJson()};
        if (metadata['deletedAtUtc'] != null) {
          root['originalText'] = '';
          root['deletedAtUtc'] = metadata['deletedAtUtc'];
        }
        entries.insert(1, {
          'kind': 'message',
          'thread_id': thread.id,
          'message': root,
        });
      }
      final document = await compute(
        _assembleCommentSnapshot,
        <String, Object?>{'documentId': binding.documentId, 'entries': entries},
      );
      operation.check();
      final saved = document.threads.single;
      final message = saved.messages.last;
      if (saved.id != thread.id ||
          saved.memberRef != thread.memberRef ||
          saved.creator != thread.creator ||
          saved.createdAtUtc != thread.createdAtUtc ||
          saved.version < (ack['thread_version'] as int) ||
          (threadChange
              ? threadDeletion
                    ? !saved.isDeleted
                    : saved.version == ack['thread_version'] &&
                          !saved.isDeleted &&
                          (move
                              ? !const DeepCollectionEquality().equals(
                                  saved.anchor.toJson(), payload['location_anchor'])
                              : (saved.status == ProjectCommentStatus.resolved) !=
                                  payload['resolved'])
              : message.id != payload['message_id'] ||
                    message.authorRef !=
                        (importing
                            ? (payload['historical_message']
                                  as Map)['authorRef']
                            : change
                            ? targetMessage!.authorRef
                            : operation.accountId) ||
                    message.createdAtUtc !=
                        (change
                            ? targetMessage!.createdAtUtc
                            : DateTime.parse(
                                (importing
                                        ? (payload['historical_message']
                                              as Map)['createdAtUtc']
                                        : payload['created_at_utc'])
                                    as String,
                              )) ||
                    message.version < (ack['message_version'] as int) ||
                    change &&
                        message.version == ack['message_version'] &&
                        !saved.isDeleted &&
                        (payload['type'] == 'delete_message'
                            ? !message.isDeleted
                            : !message.isDeleted &&
                                  (message.originalText != payload['text'] ||
                                      message.originalLanguage !=
                                          (payload.containsKey(
                                                'original_language',
                                              )
                                              ? payload['original_language']
                                              : targetMessage!
                                                    .originalLanguage))) ||
                    message.provenance !=
                        (importing
                            ? ProjectCommentProvenance.imported
                            : change
                            ? targetMessage!.provenance
                            : ProjectCommentProvenance.serverVerified) ||
                    importing &&
                        message.toJson()['importedBy'] !=
                            operation.accountId) ||
          !_equality.equals(saved.toJson()['anchor'], thread.toJson()['anchor']) ||
          !_equality.equals(
            saved.creationContext.toJson(),
            thread.creationContext.toJson(),
          )) {
        throw const FormatException(
          'Comment acknowledgement belongs to another operation.',
        );
      }
      return CloudCommentWriteReceipt(saved, ack['revision'] as int);
    } finally {
      requestOperation.dispose();
    }
  }
}

class CloudCommentWriteReceipt {
  const CloudCommentWriteReceipt(this.thread, this.revision);
  final ProjectCommentThread thread;
  final int revision;
}

Map<String, Object?> cloudCommentCreatePayload(
  String operationId,
  ProjectCommentThread thread,
) {
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  if (!uuid.hasMatch(operationId) ||
      !uuid.hasMatch(thread.id) ||
      thread.messages.length != 1 ||
      !uuid.hasMatch(thread.messages.single.id) ||
      thread.version != 0 ||
      thread.messages.single.version != 0 ||
      thread.isDeleted ||
      thread.status != ProjectCommentStatus.open ||
      thread.messages.single.isDeleted) {
    throw const FormatException('Invalid pending comment creation.');
  }
  final message = thread.messages.single;
  if (message.originalLanguage != null &&
      message.originalLanguage!.length > 64) {
    throw const FormatException('Invalid comment language.');
  }
  final payload = <String, Object?>{
    'operation_id': operationId,
    'type': 'create_thread',
    'thread_id': thread.id,
    'message_id': message.id,
    'text': message.originalText,
    if (message.originalLanguage != null)
      'original_language': message.originalLanguage,
    'created_at_utc': message.createdAtUtc.toUtc().toIso8601String(),
    'anchor': thread.anchor.toJson(),
    'creation_context': thread.creationContext.toJson(),
  };
  validateCloudCommentWritePayload(payload);
  return payload;
}

Map<String, Object?> cloudCommentReplyPayload(
  String operationId,
  String threadId,
  ProjectCommentMessage message,
) {
  if (message.version != 0 || message.isDeleted) {
    throw const FormatException('Invalid pending reply.');
  }
  final payload = <String, Object?>{
    'operation_id': operationId,
    'type': 'add_reply',
    'thread_id': threadId,
    'message_id': message.id,
    'text': message.originalText,
    if (message.originalLanguage != null)
      'original_language': message.originalLanguage,
    'created_at_utc': message.createdAtUtc.toUtc().toIso8601String(),
  };
  validateCloudCommentWritePayload(payload);
  return payload;
}

Map<String, Object?> cloudCommentResolutionPayload(
  String operationId,
  ProjectCommentThread thread,
  bool resolved,
) {
  final payload = <String, Object?>{
    'operation_id': operationId,
    'type': 'set_resolved',
    'thread_id': thread.id,
    // A queued new root is created at version 1 before this command can send.
    'expected_thread_version': thread.version == 0 ? 1 : thread.version,
    'resolved': resolved,
  };
  validateCloudCommentWritePayload(payload);
  return payload;
}

Map<String, Object?> cloudCommentMessageChangePayload(
  String operationId,
  String threadId,
  ProjectCommentMessage message,
  String text, {
  required bool delete,
}) {
  final payload = <String, Object?>{
    'operation_id': operationId,
    'type': delete ? 'delete_message' : 'edit_message',
    'thread_id': threadId,
    'message_id': message.id,
    'expected_message_version': message.version == 0 ? 1 : message.version,
    if (!delete) 'text': text,
    if (!delete) 'original_language': 'und',
  };
  validateCloudCommentWritePayload(payload);
  return payload;
}

Map<String, Object?> cloudCommentThreadDeletionPayload(
  String operationId,
  ProjectCommentThread thread,
) {
  final payload = <String, Object?>{
    'operation_id': operationId,
    'type': 'delete_thread',
    'thread_id': thread.id,
    'expected_thread_version': thread.version,
  };
  validateCloudCommentWritePayload(payload);
  return payload;
}

/// Frozen request bodies survive entity updates and uncertain acknowledgements.
void validateCloudCommentWritePayload(Map<String, Object?> payload) {
  if (payload['type'] == 'import_thread' || payload['type'] == 'import_reply') {
    _validateHistoricalPayload(payload);
    return;
  }
  final create = payload['type'] == 'create_thread';
  final resolution = payload['type'] == 'set_resolved';
  final threadDeletion = payload['type'] == 'delete_thread';
  final move = payload['type'] == 'move_thread';
  final threadChange = resolution || threadDeletion || move;
  final delete = payload['type'] == 'delete_message';
  final change = delete || payload['type'] == 'edit_message';
  final required = {
    'operation_id',
    'type',
    'thread_id',
    if (threadChange) ...[
      'expected_thread_version',
      if (resolution) 'resolved',
      if (move) 'location_anchor',
    ] else ...[
      'message_id',
      if (change) 'expected_message_version' else 'created_at_utc',
      if (!delete) 'text',
    ],
    if (create) ...['anchor', 'creation_context'],
  };
  final allowed = {
    ...required,
    if (!threadChange && !delete) 'original_language',
  };
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  bool version(Object? n) => n is int && n >= 1 && n <= 9007199254740991;
  if ((!create && !threadChange && !change && payload['type'] != 'add_reply') ||
      !payload.keys.toSet().containsAll(required) ||
      payload.keys.any((key) => !allowed.contains(key)) ||
      ['operation_id', 'thread_id', if (!threadChange) 'message_id'].any(
        (key) =>
            payload[key] is! String || !uuid.hasMatch(payload[key] as String),
      ) ||
      !threadChange &&
          !change &&
          (payload['created_at_utc'] is! String ||
              !RegExp(r'(Z|[+-]\d{2}:\d{2})$')
                  .hasMatch(payload['created_at_utc'] as String)) ||
      resolution && payload['resolved'] is! bool ||
      threadChange && !version(payload['expected_thread_version']) ||
      change && !version(payload['expected_message_version']) ||
      payload.containsKey('original_language') &&
          (payload['original_language'] is! String ||
              (payload['original_language'] as String).length > 64) ||
      utf8.encode(jsonEncode(payload)).length > 64 * 1024) {
    throw const FormatException('Invalid queued comment payload.');
  }
  if (move) {
    if (payload['location_anchor'] is! Map) {
      throw const FormatException('Invalid comment location.');
    }
    ProjectCommentAnchor.fromJson(
      Map<String, Object?>.from(payload['location_anchor'] as Map),
    );
  }
  if (threadChange || delete) return;
  final message = ProjectCommentMessage.fromJson({
    'id': payload['message_id'],
    'version': 0,
    'authorRef': 'queued-author',
    'authorDisplaySnapshot': {'displayName': 'Queued member'},
    'provenance': 'local',
    'originalText': payload['text'],
    'createdAtUtc': change ? '2026-01-01T00:00:00Z' : payload['created_at_utc'],
    if (payload['original_language'] != null)
      'originalLanguage': payload['original_language'],
  });
  if (create) {
    ProjectCommentThread.fromJson({
      'id': payload['thread_id'],
      'version': 0,
      'status': 'open',
      'anchor': payload['anchor'],
      'creationContext': payload['creation_context'],
      'creator': message.authorRef,
      'createdAtUtc': payload['created_at_utc'],
      'messages': [message.toJson()],
    });
  }
}

void _validateHistoricalPayload(Map<String, Object?> payload) {
  final root = payload['type'] == 'import_thread';
  final required = {
    'operation_id',
    'type',
    'thread_id',
    'message_id',
    'source_document_id',
    'historical_message',
    if (root) ...['anchor', 'creation_context', 'historical_thread'],
  };
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  bool keys(Map value, Set<String> required, Set<String> optional) =>
      value.keys.toSet().containsAll(required) &&
      value.keys.every(
        (key) => required.contains(key) || optional.contains(key),
      );
  bool identifier(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value == value.trim() &&
      value.length <= 256 &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
  final raw = payload['historical_message'];
  if (!keys(payload, required, {}) ||
      ['operation_id', 'thread_id', 'message_id', 'source_document_id'].any(
        (key) =>
            payload[key] is! String || !uuid.hasMatch(payload[key] as String),
      ) ||
      raw is! Map ||
      !keys(
        raw,
        {'authorRef', 'authorDisplaySnapshot', 'originalText', 'createdAtUtc'},
        {'originalLanguage', 'editedAtUtc', 'deletedAtUtc', 'originMessageId'},
      ) ||
      raw['authorDisplaySnapshot'] is! Map ||
      !keys(
        raw['authorDisplaySnapshot'] as Map,
        {'displayName'},
        {'username'},
      ) ||
      (raw['authorDisplaySnapshot'] as Map).values.any(
        (value) => value is! String || value.length > 256,
      ) ||
      raw.containsKey('originMessageId') &&
          !identifier(raw['originMessageId']) ||
      raw.containsKey('originalLanguage') &&
          (!identifier(raw['originalLanguage']) ||
              (raw['originalLanguage'] as String).length > 64) ||
      utf8.encode(jsonEncode(payload)).length > 64 * 1024) {
    throw const FormatException('Invalid historical comment payload.');
  }
  final message = ProjectCommentMessage.fromJson({
    ...Map<String, Object?>.from(raw),
    'id': payload['message_id'],
    'version': 0,
    'provenance': 'imported',
  });
  if (!root) return;
  final history = payload['historical_thread'];
  if (history is! Map ||
      !keys(
        history,
        {'status'},
        {
          'resolvedBy',
          'resolvedAtUtc',
          'deletedAtUtc',
          'originDocumentId',
          'originThreadId',
          'originMemberRef',
          'locationUnavailable',
          'locationAnchor',
        },
      ) ||
      [
        'resolvedBy',
        'originDocumentId',
        'originThreadId',
        'originMemberRef',
      ].any((key) => history.containsKey(key) && !identifier(history[key])) ||
      history.containsKey('locationUnavailable') && history['locationUnavailable'] is! bool) {
    throw const FormatException('Invalid historical thread payload.');
  }
  ProjectCommentThread.fromJson({
    ...Map<String, Object?>.from(history),
    'id': payload['thread_id'],
    'version': 0,
    'creator': message.authorRef,
    'createdAtUtc': message.createdAtUtc.toIso8601String(),
    'anchor': payload['anchor'],
    'creationContext': payload['creation_context'],
    'messages': [message.toJson()],
  });
}

Map<String, dynamic> _decodeCommentPage(Uint8List bytes) {
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Invalid comments response.');
  }
  return data;
}

ProjectCommentsDocument _assembleCommentSnapshot(Map<String, Object?> source) {
  final threads = <String, Map<String, Object?>>{};
  for (final raw in source['entries'] as List) {
    final entry = raw as Map;
    if (entry['kind'] == 'thread' && entry['thread'] is Map<String, Object?>) {
      final thread = entry['thread'] as Map<String, Object?>;
      final id = thread['id'];
      if (id is! String || threads.containsKey(id)) {
        throw const FormatException('Duplicate comment thread.');
      }
      threads[id] = {...thread, 'messages': <Object?>[]};
    } else if (entry['kind'] == 'message' &&
        entry['message'] is Map<String, Object?>) {
      final parent = threads[entry['thread_id']];
      if (parent == null) {
        throw const FormatException('Comment message has no parent.');
      }
      (parent['messages'] as List).add(entry['message']);
    } else {
      throw const FormatException('Invalid comment entry.');
    }
  }
  return ProjectCommentsDocument.fromJson({
    'schemaVersion': 1,
    'documentId': source['documentId'],
    'threads': threads.values.toList(),
  });
}
