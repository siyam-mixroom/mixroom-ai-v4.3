import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_cloud_import.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:uuid/uuid.dart';

/// Account/canonical journal outside replaceable music caches. It retains own
/// writes/moderation targets plus their root carrier, never a whole fetched history.
class ProjectCommentsCloudOutbox extends ChangeNotifier {
  ProjectCommentsCloudOutbox(this.reader);
  final ProjectCommentsCloudReader reader;
  void Function()? onCapture;
  ProjectCommentsState? _state, _parsedState;
  List<_PendingComment> _parsedPending = [];
  bool needsRecovery = false, sending = false, _disposed = false;
  Object? lastError;
  Timer? _timer;
  Future<void>? _draining;
  CloudCommentHistory? _history;
  bool _fillingHistory = false;
  static const _equal = DeepCollectionEquality();
  static const _delays = [2, 5, 15, 30, 60];

  String get member => reader.target.projectId;
  bool get ready => _state != null && !needsRecovery && !_disposed;
  ProjectCommentsStore get _store =>
      ProjectCommentsStore(requireWrite: reader.operation.check);
  ProjectCommentsState get _empty => ProjectCommentsState(
    document: ProjectCommentsDocument(documentId: reader.binding!.documentId),
    device: {
      'outgoingSchema': 2,
      'cloudIdentity': reader.binding!.canonicalIdentity,
      'pendingOperations': <Object?>[],
      'ackRevisions': <String, Object?>{},
    },
  );
  List<_PendingComment> _pending(ProjectCommentsState state) {
    // State is immutable. Validate frozen payloads once per state, rather than
    // repeatedly decoding them for every visible message's status label.
    if (identical(state, _parsedState)) return _parsedPending;
    final pending = (state.device['pendingOperations'] as List)
        .map(
          (e) => _PendingComment.fromJson(Map<String, Object?>.from(e as Map)),
        )
        .toList();
    _parsedState = state;
    return _parsedPending = pending;
  }

  List<_PendingComment> get _current => _state == null
      ? []
      : _pending(_state!).where((p) => p.projectId == member).toList();
  _PendingComment? _dependency(
    _PendingComment item,
    ProjectCommentsState state,
  ) {
    // Status changes wait for all earlier writes to this thread. Replies do not
    // advance its version, so their frozen requests need no rebasing.
    if (item.isThreadChange || item.isMessageChange) {
      for (final previous in _pending(state)) {
        if (previous.operationId == item.operationId) break;
        if (previous.threadId == item.threadId) return previous;
      }
    }
    return _pending(state)
        .firstWhereOrNull((p) => p.operationId == item.dependsOn);
  }

  bool hasPendingResolution(String id) =>
      _state != null &&
      _pending(_state!).any((p) => p.isResolution && p.threadId == id);

  bool hasPendingDeletion(String id) =>
      _state != null &&
      _pending(_state!)
          .any((p) => (p.isDelete || p.isThreadDeletion) && p.threadId == id);

  bool canDeleteThread(ProjectCommentThread thread) {
    if (!ready ||
        !reader.canDeleteThread ||
        thread.isDeleted ||
        thread.version == 0 ||
        hasPendingHistory(thread.id)) {
      return false;
    }
    return _pending(_state!)
        .where((p) => p.threadId == thread.id)
        .every((p) => p.isThreadDeletion && _reviewedConflict(p, thread));
  }

  bool canMoveThread(ProjectCommentThread thread) {
    if (!ready ||
        !reader.canMoveThread ||
        thread.version == 0 ||
        thread.isDeleted ||
        thread.messages.first.isDeleted ||
        !projectCommentAuthorMatches(
          thread.messages.first.authorRef, reader.operation.accountId) ||
        hasPendingHistory(thread.id)) {
      return false;
    }
    return _pending(_state!)
        .where((p) => p.threadId == thread.id)
        .every((p) => p.isMove && _reviewedConflict(p, thread));
  }

  bool canSetResolved(ProjectCommentThread thread) {
    if (!ready ||
        !reader.canResolve ||
        thread.isDeleted ||
        hasPendingDeletion(thread.id) ||
        _current.any((p) => p.isMove && p.threadId == thread.id) ||
        hasPendingHistory(thread.id)) {
      return false;
    }
    final pending = _pending(_state!)
        .firstWhereOrNull((p) => p.isResolution && p.threadId == thread.id);
    // A confirmed version conflict can be replaced only after the user has
    // reopened and is acting on a newer displayed server version.
    return pending == null || _reviewedConflict(pending, thread);
  }

  bool _reviewedConflict(_PendingComment item, ProjectCommentThread thread) =>
      item.paused &&
      item.errorCode == 'COMMENT_VERSION_CONFLICT' &&
      thread.version > (item.payload['expected_thread_version'] as int);
  bool canChangeMessage(
    ProjectCommentThread thread,
    ProjectCommentMessage message, {
    bool delete = false,
  }) {
    if (!ready ||
        (delete ? !reader.canDelete : !reader.canEdit) ||
        thread.isDeleted ||
        message.isDeleted ||
        hasPendingHistory(thread.id) ||
        _pending(_state!)
            .any((p) => p.isThreadDeletion && p.threadId == thread.id) ||
        !(delete && reader.canModerate && message.version > 0 ||
            message.authorRef == reader.operation.accountId &&
                (message.version == 0
                    ? message.provenance == ProjectCommentProvenance.local
                    : message.provenance ==
                          ProjectCommentProvenance.serverVerified))) {
      return false;
    }
    final pending = _pending(
      _state!,
    ).firstWhereOrNull((p) => p.isMessageChange && p.messageId == message.id);
    return pending == null || _reviewedMessageConflict(pending, message);
  }

  bool _reviewedMessageConflict(
    _PendingComment item,
    ProjectCommentMessage message,
  ) =>
      item.paused &&
      item.errorCode == 'COMMENT_VERSION_CONFLICT' &&
      message.version > (item.payload['expected_message_version'] as int);

  String editTextFor(ProjectCommentMessage message) =>
      _current
              .firstWhereOrNull(
                (p) =>
                    p.payload['type'] == 'edit_message' &&
                    p.messageId == message.id,
              )
              ?.payload['text']
          as String? ??
      message.originalText;

  List<String> get savedEdits => [
    ..._current
        .where((p) => p.payload['type'] == 'edit_message' && p.paused)
        .map((p) => p.payload['text'] as String),
    ...((_state?.device['localDraftConflicts'] as Map?)?[member] as Map? ?? {})
        .values
        .whereType<String>(),
  ];

  bool get _hasRemainingHistory {
    final progress =
        (_state?.device['historyImports'] as Map?)?[member] as Map?;
    return _history != null &&
        progress != null &&
        (progress['next'] as int) < (progress['total'] as int);
  }

  bool get hasPending => _current.isNotEmpty || _hasRemainingHistory;

  /// A library snapshot has no local source preview. Never export just the
  /// already queued prefix of a discussion whose remaining history is local.
  bool get hasUnmaterializedHistory {
    final progress =
        (_state?.device['historyImports'] as Map?)?[member] as Map?;
    if (progress == null) return false;
    final next = progress['next'] as int;
    final queued = _current.any((p) => p.isImport && p.historyIndex == next);
    return next + (queued ? 1 : 0) < (progress['total'] as int);
  }

  bool get hasRecordedHistory =>
      (_state?.device['historyImports'] as Map?)?[member] != null;

  bool hasHistorySource(String sourceDocumentId) =>
      ((_state?.device['historyImports'] as Map?)?[member]
          as Map?)?['sourceDocumentId'] ==
      sourceDocumentId.toLowerCase();

  bool hasDraftSource(String sourceDocumentId) =>
      (_state?.device['localDraftImports'] as Map? ?? {}).keys
          .whereType<String>()
          .any((key) => key.startsWith('$member:$sourceDocumentId:'));

  bool hasCompletedHistory(String sourceDocumentId) {
    final progress =
        (_state?.device['historyImports'] as Map?)?[member] as Map?;
    return progress != null &&
        progress['sourceDocumentId'] == sourceDocumentId.toLowerCase() &&
        progress['next'] == progress['total'];
  }

  bool hasPendingHistory(String threadId) {
    final history = _history;
    final progress =
        (_state?.device['historyImports'] as Map?)?[member] as Map?;
    return history != null &&
        progress != null &&
        history.commands
            .skip(progress['next'] as int)
            .any((c) => c.carrier.id == threadId);
  }

  bool get needsReview => _current.any((p) => p.needsReview);
  bool get canRetry =>
      _current.any((p) => !p.needsReview) ||
      _current.isEmpty && _hasRemainingHistory;
  bool get hasFailed =>
      _current.any((p) => p.paused || _dependency(p, _state!)?.paused == true);
  String? statusFor(String threadId, {String? messageId}) {
    final pending = _current
        .where(
          (p) =>
              p.threadId == threadId &&
              (messageId == null ||
                  p.isThreadChange ||
                  p.messageId == messageId),
        )
        .toList();
    if (pending.isNotEmpty) {
      return pending.any(
            (p) => p.paused || _dependency(p, _state!)?.paused == true,
          )
          ? 'Needs attention'
          : 'Pending';
    }
    final progress =
        (_state?.device['historyImports'] as Map?)?[member] as Map?;
    if (progress != null &&
        _history?.commands
                .skip(progress['next'] as int)
                .any(
                  (c) =>
                      c.carrier.id == threadId &&
                      (messageId == null ||
                          c.payload['message_id'] == messageId),
                ) ==
            true) {
      return 'Pending';
    }
    final thread = _state?.document.threads.firstWhereOrNull(
      (t) => t.id == threadId,
    );
    if ((messageId == null || messageId == thread?.messages.first.id) &&
        (_state?.device['ackRevisions'] as Map?)?.containsKey(threadId) ==
            true) {
      return 'Synced';
    }
    return thread?.messages.any(
              (m) =>
                  (messageId == null || m.id == messageId) &&
                  m.authorRef == reader.operation.accountId &&
                  m.version > 0,
            ) ==
            true
        ? 'Synced'
        : null;
  }

  Map<String, Object?> get drafts {
    final roots = _state?.device['draftsByMember'];
    final replies = _state?.device['replyDraftsByMember'];
    return {
      if (roots is Map && roots[member] is Map)
        'new': Map<String, Object?>.from(roots[member] as Map),
      if (replies is Map && replies[member] is Map)
        ...Map<String, Object?>.from(replies[member] as Map),
    };
  }

  Future<void> load({bool prepareDirectory = true}) async {
    reader.operation.check();
    if (prepareDirectory) await reader.prepareCanonicalDirectory();
    final loaded = await _store.load(
      reader.canonicalDirectoryFor(reader.binding!),
    );
    reader.operation.check();
    final state = _upgrade(loaded.state ?? _empty);
    _validate(state);
    if (_disposed) return;
    _state = state;
    needsRecovery = loaded.needsRecovery;
    _notify();
  }

  /// Only independent/local working history may seed a verified owner target.
  /// Downloaded bundles lose device state at import and managed caches are
  /// excluded regardless of the annotation contents. Cached capability alone
  /// can resume a staged source, but cannot select a new one.
  Future<void> prepareLocalHistory(
    Directory source, {
    required bool allowNew,
    String? localProjectId,
  }) async {
    if (!ready ||
        !reader.canImport ||
        SharedCloudCachePaths.isManaged(source)) {
      return;
    }
    final recorded = (_state!.device['historyImports'] as Map?)?[member];
    if (!allowNew && recorded == null) return;
    await ProjectFileOperations.exclusive(source, () async {
      reader.operation.check();
      final projectFile = File('${source.path}/project.json');
      final raw = jsonDecode(await projectFile.readAsString());
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Invalid source project.');
      }
      final binding = projectCommentsSourceBinding(raw);
      final target = reader.target;
      if (binding['cloudProjectId'] != target.projectId ||
          localProjectId != null &&
              (raw['projectId'] ?? raw['project_id']) != localProjectId ||
          binding['cloudAccountId']!.isNotEmpty &&
              binding['cloudAccountId'] != reader.operation.accountId ||
          binding['cloudGroupId'] != target.groupId ||
          binding['cloudWorkspaceId'] != target.workspaceId ||
          binding['cloudOrganizationId'] != target.organizationId) {
        throw const FormatException(
          'Local history belongs to another cloud binding.',
        );
      }
      final loaded = await const ProjectCommentsStore().readSnapshot(source);
      if (loaded.needsRecovery) {
        // This recovery belongs to the original local source, not the healthy
        // canonical cache/outbox. Do not route cloud Restore to the wrong file.
        throw const FormatException(
          'Local comment history needs recovery before import. The source is kept.',
        );
      }
      final state = loaded.state;
      if (state == null ||
          state.document.threads.isEmpty ||
          state.document.documentId == reader.binding!.documentId) {
        return;
      }
      if (!isLocalCommentHistorySource(state)) {
        return;
      }
      final history = await CloudCommentHistory.prepare(
        state.document,
        reader.binding!,
      );
      reader.operation.check();
      if (_disposed) return;
      await _change((current) {
        final sources = Map<String, Object?>.from(
          current.device['historyImports'] as Map? ?? {},
        );
        final previous = sources[member] as Map?;
        if (previous != null &&
            (previous['sourceDocumentId'] != history.sourceDocumentId ||
                previous['fingerprint'] != history.fingerprint ||
                previous['total'] != history.commands.length)) {
          throw const FormatException(
            'The staged local history changed. Original comments are kept.',
          );
        }
        sources[member] =
            previous ??
            {
              'sourceDocumentId': history.sourceDocumentId,
              'fingerprint': history.fingerprint,
              'next': 0,
              'total': history.commands.length,
            };
        return ProjectCommentsState(
          document: current.document,
          device: {...current.device, 'historyImports': sources},
        );
      });
      _history = history;
      await _fillHistory();
    });
  }

  Future<void> _fillHistory() async {
    final history = _history;
    if (!ready || !reader.canImport || history == null || _fillingHistory) {
      return;
    }
    final progress = (_state!.device['historyImports'] as Map)[member] as Map;
    if ((progress['next'] as int) >= history.commands.length ||
        _current.any((p) => p.isImport)) {
      return;
    }
    _fillingHistory = true;
    try {
      await _change((state) {
        final index =
            ((state.device['historyImports'] as Map)[member] as Map)['next']
                as int;
        if (index >= history.commands.length ||
            _pending(state).any((p) => p.isImport && p.projectId == member)) {
          return state;
        }
        final command = history.commands[index];
        final carrier = command.carrier;
        final existing = state.document.threads.firstWhereOrNull(
          (t) => t.id == carrier.id,
        );
        final item = _PendingComment(
          member,
          command.payload,
          historyIndex: index,
        );
        return ProjectCommentsState(
          document: state.document.withThreads([
            ...state.document.threads.where((t) => t.id != carrier.id),
            existing == null ? carrier : _mergeThread(existing, carrier),
          ]),
          device: {
            ...state.device,
            'pendingOperations': [
              ...(state.device['pendingOperations'] as List),
              item.toJson(),
            ],
          },
        );
      });
    } finally {
      _fillingHistory = false;
    }
  }

  // Upgrade only the known root-only journal. The next atomic mutation persists
  // v2 before any HTTP; every existing request/UUID/backoff remains unchanged.
  ProjectCommentsState _upgrade(ProjectCommentsState state) {
    if (state.device['outgoingSchema'] != 1) return state;
    final rows = state.device['pendingCreates'];
    if (rows is! List ||
        state.document.threads.any(
          (t) =>
              t.creator != reader.operation.accountId || t.messages.length != 1,
        )) {
      throw const FormatException('Invalid legacy cloud comment journal.');
    }
    final operations = rows.map((raw) {
      final row = Map<String, Object?>.from(raw as Map);
      if (row['type'] != 'create_thread') {
        throw const FormatException('Unsupported legacy comment operation.');
      }
      final thread = _thread(state, row['threadId'] as String);
      return {
        ...row,
        'projectId': thread.memberRef,
        'payload': cloudCommentCreatePayload(
          row['operationId'] as String,
          thread,
        ),
      };
    }).toList();
    final device = {...state.device}..remove('pendingCreates');
    return ProjectCommentsState(
      document: state.document,
      device: {...device, 'outgoingSchema': 2, 'pendingOperations': operations},
    );
  }

  void _validate(ProjectCommentsState state) {
    if (state.document.documentId != reader.binding!.documentId ||
        state.device['outgoingSchema'] != 2 ||
        !_equal.equals(
          state.device['cloudIdentity'],
          reader.binding!.canonicalIdentity,
        ) ||
        state.device['pendingOperations'] is! List ||
        state.device['ackRevisions'] is! Map) {
      throw const FormatException('Invalid cloud comment journal.');
    }
    final operations = _pending(state), ids = <String>{}, messages = <String>{};
    final creates = <String>{}, resolutions = <String>{}, changes = <String>{};
    final deletions = <String>{}, moves = <String>{};
    for (final item in operations) {
      if (!ids.add(item.operationId) ||
          !item.isThreadChange &&
              !(item.isMessageChange ? changes : messages).add(
                item.messageId!,
              ) ||
          item.isRoot && !creates.add(item.threadId)) {
        throw const FormatException('Duplicate queued comment.');
      }
      final thread = _thread(state, item.threadId);
      if (item.isThreadChange) {
        if (!(item.isThreadDeletion
                    ? deletions
                    : item.isMove
                    ? moves
                    : resolutions)
                .add(item.threadId) ||
            thread.memberRef == null ||
            item.dependsOn != null ||
            item.queuedAtUtc == null ||
            thread.version == 0 &&
                (item.isThreadDeletion ||
                    !operations.any(
                      (p) => p.isRoot && p.threadId == thread.id,
                    ))) {
          throw const FormatException('Invalid queued thread change.');
        }
        continue;
      }
      final message = thread.messages.firstWhereOrNull(
        (m) => m.id == item.messageId,
      );
      if (item.isImport) {
        final progress =
            (state.device['historyImports'] as Map?)?[item.projectId];
        final historical = item.payload['historical_message'] as Map;
        if (thread.memberRef != item.projectId ||
            message == null ||
            progress is! Map ||
            progress['next'] != item.historyIndex ||
            progress['sourceDocumentId'] !=
                item.payload['source_document_id'] ||
            item.dependsOn != null ||
            message.authorRef != historical['authorRef'] ||
            message.createdAtUtc !=
                DateTime.parse(historical['createdAtUtc'] as String) ||
            message.version == 0 &&
                (message.provenance != ProjectCommentProvenance.imported ||
                    historical.entries.any(
                      (e) => !_equal.equals(message.toJson()[e.key], e.value),
                    )) ||
            item.isRoot &&
                (thread.messages.first.id != item.messageId ||
                    !_equal.equals(
                      thread.toJson()['anchor'],
                      item.payload['anchor'],
                    ) ||
                    !_equal.equals(
                      thread.creationContext.toJson(),
                      item.payload['creation_context'],
                    )) ||
            !item.isRoot && thread.messages.first.id == item.messageId) {
          throw const FormatException('Invalid queued historical comment.');
        }
        continue;
      }
      if (item.isMessageChange) {
        if (thread.memberRef == null ||
            message == null ||
            item.dependsOn != null ||
            item.queuedAtUtc == null ||
            !item.isDelete &&
                (message.authorRef != reader.operation.accountId ||
                    message.version > 0 &&
                        message.provenance !=
                            ProjectCommentProvenance.serverVerified) ||
            message.version == 0 &&
                (message.authorRef != reader.operation.accountId ||
                    !operations.any(
                      (p) => !p.isMessageChange && p.messageId == message.id,
                    ))) {
          throw const FormatException('Invalid own message change.');
        }
        continue;
      }
      if (thread.memberRef == null ||
          message == null ||
          message.authorRef != reader.operation.accountId ||
          message.createdAtUtc !=
              DateTime.parse(item.payload['created_at_utc'] as String) ||
          message.version == 0 &&
              (message.originalText != item.payload['text'] ||
                  message.originalLanguage !=
                      item.payload['original_language']) ||
          item.isCreate &&
              (thread.creator != reader.operation.accountId ||
                  thread.memberRef != item.projectId ||
                  thread.messages.first.id != item.messageId ||
                  !_equal.equals(
                    thread.toJson()['anchor'],
                    item.payload['anchor'],
                  ) ||
                  !_equal.equals(
                    thread.creationContext.toJson(),
                    item.payload['creation_context'],
                  )) ||
          !item.isCreate && thread.messages.first.id == item.messageId) {
        throw const FormatException('Invalid queued comment target or author.');
      }
      final dependency = operations.firstWhereOrNull(
        (p) => p.operationId == item.dependsOn,
      );
      if (item.isCreate && item.dependsOn != null ||
          dependency != null &&
              (!dependency.isRoot || dependency.threadId != item.threadId)) {
        throw const FormatException('Invalid comment dependency.');
      }
    }
    final ack = state.device['ackRevisions'] as Map;
    for (final entry in ack.entries) {
      if (entry.key is! String ||
          entry.value is! int ||
          (entry.value as int) < 1 ||
          (entry.value as int) > 9007199254740991 ||
          _thread(state, entry.key).version < 1) {
        throw const FormatException('Invalid acknowledged comment.');
      }
    }
    for (final thread in state.document.threads) {
      if (thread.memberRef == null ||
          !ack.containsKey(thread.id) &&
              !operations.any((p) => p.threadId == thread.id) ||
          thread.messages.first.version == 0 && !creates.contains(thread.id)) {
        throw const FormatException('Untracked cloud comment.');
      }
      for (final message in thread.messages.skip(1)) {
        // Moderation retains only its target reply and the root carrier. These
        // are authenticated snapshot entities, not new messages by this user.
        final moderated =
            message.version > 0 &&
            (message.provenance == ProjectCommentProvenance.serverVerified ||
                message.provenance == ProjectCommentProvenance.imported) &&
            (operations.any((p) => p.isDelete && p.messageId == message.id) ||
                message.isDeleted && ack.containsKey(thread.id));
        final imported =
            message.provenance == ProjectCommentProvenance.imported &&
            (message.version == 0
                ? operations.any((p) => p.isImport && p.messageId == message.id)
                : message.toJson()['importedBy'] == reader.operation.accountId);
        if (!imported &&
            !moderated &&
            (message.authorRef != reader.operation.accountId ||
                message.version == 0 && !messages.contains(message.id) ||
                message.version > 0 &&
                    message.provenance !=
                        ProjectCommentProvenance.serverVerified)) {
          throw const FormatException('Invalid own reply overlay.');
        }
      }
    }
    for (final key in ['draftsByMember', 'replyDraftsByMember']) {
      if (state.device[key] != null && state.device[key] is! Map) {
        throw const FormatException('Invalid cloud comment drafts.');
      }
    }
    final draftImports = state.device['localDraftImports'];
    if (draftImports != null &&
        (draftImports is! Map ||
            draftImports.entries.any(
              (entry) => entry.key is! String || entry.value != true,
            ))) {
      throw const FormatException('Invalid local comment draft import record.');
    }
    final draftConflicts = state.device['localDraftConflicts'];
    if (draftConflicts != null &&
        (draftConflicts is! Map ||
            draftConflicts.entries.any(
              (entry) =>
                  entry.key is! String ||
                  entry.value is! Map ||
                  (entry.value as Map).entries.any(
                    (draft) => draft.key is! String || draft.value is! String,
                  ),
            ))) {
      throw const FormatException('Invalid retained local comment drafts.');
    }
    final histories = state.device['historyImports'];
    if (histories != null) {
      if (histories is! Map ||
          histories.entries.any((e) {
            final value = e.value;
            return e.key is! String ||
                value is! Map ||
                value['sourceDocumentId'] is! String ||
                !RegExp(r'^[0-9a-f-]{36}$')
                    .hasMatch(value['sourceDocumentId'] as String) ||
                value['fingerprint'] is! String ||
                !RegExp(r'^[0-9a-f]{64}$')
                    .hasMatch(value['fingerprint'] as String) ||
                value['next'] is! int ||
                value['total'] is! int ||
                (value['next'] as int) < 0 ||
                (value['total'] as int) < 1 ||
                (value['next'] as int) > (value['total'] as int) ||
                (value['total'] as int) > ProjectCommentLimits.messages;
          })) {
        throw const FormatException('Invalid historical import progress.');
      }
    }
  }

  Future<void> _change(
    ProjectCommentsState Function(ProjectCommentsState) change, {
    Map<String, Object?>? capture,
  }) async {
    reader.operation.check();
    var captureAllowed = false;
    late ProjectCommentsState next;
    try {
      next = await _store.update(
        reader.canonicalDirectoryFor(reader.binding!),
        (current) {
          final before = _upgrade(current ?? _empty);
          _validate(before);
          var after = change(before);
          if (captureAllowed) {
            after = appendCommentCapture(
              after,
              capture!,
              reader.operation.accountId,
            );
          }
          _validate(after);
          return after;
        },
        beforeChange: capture == null
            ? null
            : () async {
                captureAllowed = await commentCaptureAllowed(
                  accountId: reader.operation.accountId,
                );
              },
      );
    } on ProjectCommentsRecoveryRequired {
      needsRecovery = true;
      _notify();
      rethrow;
    }
    reader.operation.check();
    if (!_disposed) {
      _state = next;
      _notify();
      if (captureAllowed) onCapture?.call();
    }
  }

  Future<void> reconcile(ProjectCommentsState snapshot) async {
    final revision = snapshot.device['lastFetchedRevision'];
    if (!ready || revision is! int || _state!.document.threads.isEmpty) return;
    await _change((state) {
      final fetched = {for (final t in snapshot.document.threads) t.id: t};
      final operations = _pending(state);
      // A fresh authorized view can settle a definitively rejected intent when
      // another commenter achieved it or deleted its target. Uncertain writes
      // still need their original receipt, and absence is never a tombstone.
      final settled = operations.where((item) {
        final actual = fetched[item.threadId];
        return item.isThreadChange &&
            item.needsReview &&
            actual != null &&
            actual.version > (item.payload['expected_thread_version'] as int) &&
            actual.version >= _thread(state, item.threadId).version &&
            (actual.isDeleted ||
                item.isResolution &&
                    (actual.status == ProjectCommentStatus.resolved) ==
                        item.payload['resolved'] ||
                item.isMove &&
                    _equal.equals(
                      actual.anchor.toJson(),
                      item.payload['location_anchor'],
                    ));
      }).toList();
      final settledIds = settled.map((p) => p.operationId).toSet();
      final settledThreads = settled.map((p) => p.threadId).toSet();
      final pending = operations
          .where((p) => !settledIds.contains(p.operationId))
          .toList();
      final pendingThreads = pending.map((p) => p.threadId).toSet();
      final ack = Map<String, Object?>.from(
        state.device['ackRevisions'] as Map,
      );
      final removed = state.document.threads
          .where(
            (t) =>
                !pendingThreads.contains(t.id) &&
                (settledThreads.contains(t.id) && !ack.containsKey(t.id) ||
                    ack[t.id] is int &&
                        (ack[t.id] as int) <= revision &&
                        fetched[t.id] != null &&
                        fetched[t.id]!.version >= t.version &&
                        t.messages.every(
                          (message) => fetched[t.id]!.messages.any(
                            (m) =>
                                m.id == message.id &&
                                m.version >= message.version,
                          ),
                        )),
          )
          .map((t) => t.id)
          .toSet();
      ack.removeWhere((key, _) => removed.contains(key));
      return ProjectCommentsState(
        document: state.document.withThreads(
          state.document.threads.where((t) => !removed.contains(t.id)).toList(),
        ),
        device: {
          ...state.device,
          'ackRevisions': ack,
          'pendingOperations': pending.map((p) => p.toJson()).toList(),
        },
      );
    });
  }

  ProjectCommentsDocument overlay(
    ProjectCommentsDocument base, {
    bool includePending = true,
  }) {
    if (_state == null) return base;
    final threads = {for (final t in base.threads) t.id: t};
    for (final local
        in _history?.document.threads ?? <ProjectCommentThread>[]) {
      final actual = threads[local.id];
      if (actual == null) {
        threads[local.id] = local;
      } else if (!actual.isDeleted) {
        threads[local.id] = _mergeThread(actual, local);
      }
    }
    for (final own in _state!.document.threads) {
      final remote = threads[own.id];
      // Broader family history requires this opening's fresh authorized view.
      if (own.memberRef != member && remote == null) continue;
      if (remote == null) {
        threads[own.id] = own;
      } else if (!remote.isDeleted) {
        threads[own.id] = _mergeThread(remote, own);
      }
    }
    // Keep the canonical server versions untouched in storage. Pending status is
    // a reversible display overlay and never supersedes a newer server version.
    for (final item in _pending(
      _state!,
    ).where((p) => includePending && p.isResolution && !p.paused)) {
      final thread = threads[item.threadId];
      if (thread == null ||
          thread.isDeleted ||
          thread.version > (item.payload['expected_thread_version'] as int)) {
        continue;
      }
      threads[thread.id] = _resolved(
        thread,
        item.payload['resolved'] as bool,
        reader.operation.accountId,
        item.queuedAtUtc!,
      );
    }
    for (final item in _pending(
      _state!,
    ).where((p) => includePending && p.isMove && !p.paused)) {
      final thread = threads[item.threadId];
      if (thread == null ||
          thread.isDeleted ||
          thread.version > (item.payload['expected_thread_version'] as int)) {
        continue;
      }
      threads[thread.id] = ProjectCommentThread.fromJson({
        ...thread.toJson(),
        'locationAnchor': item.payload['location_anchor'],
        'locationUnavailable': false,
      });
    }
    for (final item in _pending(
      _state!,
    ).where((p) => includePending && p.isMessageChange && !p.paused)) {
      final thread = threads[item.threadId];
      if (thread == null || thread.isDeleted) continue;
      final message = thread.messages.firstWhereOrNull(
        (m) => m.id == item.messageId,
      );
      if (message == null ||
          message.isDeleted ||
          message.version > (item.payload['expected_message_version'] as int)) {
        continue;
      }
      final messages = thread.messages
          .map(
            (m) => m.id == message.id
                ? ProjectCommentMessage.fromJson({
                    ...m.toJson(),
                    'originalText': item.isDelete ? '' : item.payload['text'],
                    if (!item.isDelete)
                      'originalLanguage': item.payload['original_language'],
                    if (item.isDelete)
                      'deletedAtUtc': item.queuedAtUtc!.toIso8601String()
                    else
                      'editedAtUtc': item.queuedAtUtc!.toIso8601String(),
                  })
                : m,
          )
          .toList();
      threads[thread.id] = ProjectCommentThread.fromJson({
        ...thread.toJson(),
        'messages': messages.map((m) => m.toJson()).toList(),
        if (messages.every((m) => m.isDeleted))
          'deletedAtUtc': item.queuedAtUtc!.toIso8601String(),
      });
    }
    for (final item in _pending(
      _state!,
    ).where((p) => includePending && p.isThreadDeletion && !p.paused)) {
      final thread = threads[item.threadId];
      if (thread == null ||
          thread.isDeleted ||
          thread.version > (item.payload['expected_thread_version'] as int)) {
        continue;
      }
      threads[thread.id] = _deletedThread(thread, item.queuedAtUtc!);
    }
    return base.withThreads(threads.values.toList());
  }

  /// Returns true only when an undispatched creation was cancelled locally.
  Future<bool> enqueueMessageChange(
    ProjectCommentThread parent,
    ProjectCommentMessage message,
    String text, {
    required bool delete,
  }) async {
    if (!canChangeMessage(parent, message, delete: delete)) {
      throw StateError('This comment cannot be changed yet.');
    }
    final payload = cloudCommentMessageChangePayload(
      const Uuid().v4(),
      parent.id,
      message,
      text,
      delete: delete,
    );
    final capture = commentCaptureEvent(
      actorRef: reader.operation.accountId,
      documentId: reader.binding!.documentId,
      type: delete ? 'deleted' : 'edited',
      thread: parent,
      message: message,
      text: text,
      operationId: payload['operation_id'] as String,
      outcome: const {'delivery': 'queued'},
    );
    if (!delete && capture['own_source'] == true) {
      capture['original_language'] = 'und';
    }
    var cancelled = false;
    await _change((state) {
      final operations = _pending(state);
      final existing = operations.firstWhereOrNull(
        (p) => p.isMessageChange && p.messageId == message.id,
      );
      if (existing != null && !_reviewedMessageConflict(existing, message)) {
        throw StateError('A change is already saved for this comment.');
      }
      final creation = operations.firstWhereOrNull(
        (p) =>
            !p.isResolution && !p.isMessageChange && p.messageId == message.id,
      );
      var own = state.document.threads.firstWhereOrNull(
        (t) => t.id == parent.id,
      );
      if (message.version == 0 && creation == null) {
        throw StateError('The comment needs its saved creation.');
      }
      if (creation != null && !creation.dispatched) {
        // The event ID remains this edit's identity; its operation reference is
        // the actual queued creation, or the creation cancelled by deletion.
        capture['operation_id'] = creation.operationId;
        capture['delivery'] = delete ? 'cancelled' : 'queued';
        final stored = own!.messages.firstWhere((m) => m.id == message.id);
        final root = own.messages.first.id == message.id;
        if (delete) {
          if (root &&
              operations.any((p) => p.threadId == parent.id && p.dispatched)) {
            throw StateError('This thread is already sending.');
          }
          cancelled = true;
          final remaining = operations
              .where(
                (p) =>
                    root ? p.threadId != parent.id : p.messageId != message.id,
              )
              .toList();
          final ack = Map<String, Object?>.from(
            state.device['ackRevisions'] as Map,
          );
          final keepCarrier =
              !root &&
              (ack.containsKey(parent.id) ||
                  remaining.any((p) => p.threadId == parent.id));
          final replyDrafts = Map<String, Object?>.from(
            state.device['replyDraftsByMember'] as Map? ?? {},
          );
          if (root) {
            replyDrafts[member] = Map<String, Object?>.from(
              replyDrafts[member] as Map? ?? {},
            )..remove(parent.id);
          }
          return ProjectCommentsState(
            document: state.document.withThreads([
              ...state.document.threads.where((t) => t.id != parent.id),
              if (keepCarrier)
                ProjectCommentThread.fromJson({
                  ...own.toJson(),
                  'messages': own.messages
                      .where((m) => m.id != message.id)
                      .map((m) => m.toJson())
                      .toList(),
                }),
            ]),
            device: {
              ...state.device,
              'pendingOperations': remaining.map((p) => p.toJson()).toList(),
              if (root) 'replyDraftsByMember': replyDrafts,
            },
          );
        }
        final updated = ProjectCommentMessage.fromJson({
          ...stored.toJson(),
          'originalText': text,
          'originalLanguage': 'und',
        });
        return ProjectCommentsState(
          document: state.document.withThreads(
            state.document.threads
                .map(
                  (t) => t.id != parent.id
                      ? t
                      : ProjectCommentThread.fromJson({
                          ...t.toJson(),
                          'messages': t.messages
                              .map(
                                (m) => m.id == message.id
                                    ? updated.toJson()
                                    : m.toJson(),
                              )
                              .toList(),
                        }),
                )
                .toList(),
          ),
          device: {
            ...state.device,
            'pendingOperations': operations
                .map(
                  (p) => p.operationId == creation.operationId
                      ? p.withPayload({
                          ...p.payload,
                          'text': text,
                          'original_language': 'und',
                        }).toJson()
                      : p.toJson(),
                )
                .toList(),
          },
        );
      }
      final carrier = ProjectCommentThread.fromJson({
        ...parent.toJson(),
        'messages': [
          parent.messages.first.toJson(),
          if (message.id != parent.messages.first.id) message.toJson(),
        ],
      });
      own = own == null ? carrier : _mergeThread(own, carrier);
      if (own.isDeleted ||
          own.messages.firstWhere((m) => m.id == message.id).isDeleted) {
        throw StateError('This comment was deleted.');
      }
      final item = _PendingComment(
        member,
        payload,
        queuedAtUtc: DateTime.now().toUtc(),
      );
      return ProjectCommentsState(
        document: state.document.withThreads([
          ...state.document.threads.where((t) => t.id != parent.id),
          own,
        ]),
        device: {
          ...state.device,
          'pendingOperations': [
            ...operations
                .where((p) => p.operationId != existing?.operationId)
                .map((p) => p.toJson()),
            item.toJson(),
          ],
        },
      );
    }, capture: capture);
    start();
    return cancelled;
  }

  Future<void> enqueueMove(
    ProjectCommentThread parent,
    ProjectCommentAnchor anchor,
  ) async {
    if (!canMoveThread(parent)) {
      throw StateError('This comment cannot be moved yet.');
    }
    final item = _PendingComment(member, {
      'operation_id': const Uuid().v4(),
      'type': 'move_thread',
      'thread_id': parent.id,
      'expected_thread_version': parent.version,
      'location_anchor': anchor.toJson(),
    }, queuedAtUtc: DateTime.now().toUtc());
    await _change((state) {
      final operations = _pending(state);
      if (operations.any(
        (p) =>
            p.threadId == parent.id &&
            !(p.isMove && _reviewedConflict(p, parent)),
      )) {
        throw StateError('A change is already saved for this thread.');
      }
      final own = state.document.threads.firstWhereOrNull(
        (t) => t.id == parent.id,
      );
      final carrier = ProjectCommentThread.fromJson({
        ...parent.toJson(),
        'messages': [parent.messages.first.toJson()],
      });
      return ProjectCommentsState(
        document: state.document.withThreads([
          ...state.document.threads.where((t) => t.id != parent.id),
          own == null ? carrier : _mergeThread(own, carrier),
        ]),
        device: {
          ...state.device,
          'pendingOperations': [
            ...operations
                .where((p) => !(p.isMove && p.threadId == parent.id))
                .map((p) => p.toJson()),
            item.toJson(),
          ],
        },
      );
    });
    start();
  }

  Future<void> enqueueResolution(
    ProjectCommentThread parent,
    bool resolved,
  ) async {
    if (!canSetResolved(parent)) {
      throw StateError('This thread status is not ready to change.');
    }
    final item = _PendingComment(
      member,
      cloudCommentResolutionPayload(const Uuid().v4(), parent, resolved),
      queuedAtUtc: DateTime.now().toUtc(),
    );
    await _change(
      (state) {
        final operations = _pending(state);
        final existing = operations.firstWhereOrNull(
          (p) => p.isResolution && p.threadId == parent.id,
        );
        if (operations.any((p) => p.isDelete && p.threadId == parent.id)) {
          throw StateError('A deletion is already saved for this thread.');
        }
        if (existing != null && !_reviewedConflict(existing, parent)) {
          throw StateError('A status change is already saved for this thread.');
        }
        final own = state.document.threads.firstWhereOrNull(
          (t) => t.id == parent.id,
        );
        final root = ProjectCommentThread.fromJson({
          ...parent.toJson(),
          'messages': [parent.messages.first.toJson()],
        });
        final carrier = own == null ? root : _mergeThread(own, root);
        if (carrier.isDeleted ||
            parent.version == 0 &&
                !operations.any((p) => p.isCreate && p.threadId == parent.id)) {
          throw StateError('The status change needs its saved thread.');
        }
        return ProjectCommentsState(
          document: state.document.withThreads([
            ...state.document.threads.where((t) => t.id != parent.id),
            carrier,
          ]),
          device: {
            ...state.device,
            'pendingOperations': [
              ...operations
                  .where((p) => p.operationId != existing?.operationId)
                  .map((p) => p.toJson()),
              item.toJson(),
            ],
          },
        );
      },
      capture: commentCaptureEvent(
        actorRef: reader.operation.accountId,
        documentId: reader.binding!.documentId,
        type: resolved ? 'resolved' : 'reopened',
        thread: parent,
        operationId: item.operationId,
        outcome: const {'delivery': 'queued'},
      ),
    );
    start();
  }

  Future<void> enqueueThreadDeletion(ProjectCommentThread parent) async {
    if (!canDeleteThread(parent)) {
      throw StateError('This thread cannot be deleted yet.');
    }
    final item = _PendingComment(
      member,
      cloudCommentThreadDeletionPayload(const Uuid().v4(), parent),
      queuedAtUtc: DateTime.now().toUtc(),
    );
    await _change(
      (state) {
        final operations = _pending(state);
        final previous = operations
            .where((p) => p.threadId == parent.id)
            .toList();
        if (previous.any(
          (p) => !p.isThreadDeletion || !_reviewedConflict(p, parent),
        )) {
          throw StateError('Another change is already saved for this thread.');
        }
        final own = state.document.threads.firstWhereOrNull(
          (t) => t.id == parent.id,
        );
        final root = ProjectCommentThread.fromJson({
          ...parent.toJson(),
          'messages': [parent.messages.first.toJson()],
        });
        final carrier = own == null ? root : _mergeThread(own, root);
        if (carrier.isDeleted) throw StateError('This thread was deleted.');
        return ProjectCommentsState(
          document: state.document.withThreads([
            ...state.document.threads.where((t) => t.id != parent.id),
            carrier,
          ]),
          device: {
            ...state.device,
            'pendingOperations': [
              ...operations
                  .where((p) => p.threadId != parent.id)
                  .map((p) => p.toJson()),
              item.toJson(),
            ],
          },
        );
      },
      capture: commentCaptureEvent(
        actorRef: reader.operation.accountId,
        documentId: reader.binding!.documentId,
        type: 'thread_deleted',
        thread: parent,
        operationId: item.operationId,
        outcome: const {'delivery': 'queued'},
      ),
    );
    start();
  }

  Future<void> enqueue(ProjectCommentThread thread) async {
    if (!ready ||
        !reader.canCreate ||
        thread.memberRef != member ||
        thread.creator != reader.operation.accountId) {
      throw StateError('Comments are not ready to post.');
    }
    final item = _PendingComment(
      member,
      cloudCommentCreatePayload(const Uuid().v4(), thread),
    );
    await _change(
      (state) {
        if (state.document.threads.any((t) => t.id == thread.id)) {
          throw StateError('This comment was already saved.');
        }
        final drafts = Map<String, Object?>.from(
          state.device['draftsByMember'] as Map? ?? {},
        )..remove(member);
        return ProjectCommentsState(
          document: state.document.withThreads([
            ...state.document.threads,
            thread,
          ]),
          device: {
            ...state.device,
            'pendingOperations': [
              ...(state.device['pendingOperations'] as List),
              item.toJson(),
            ],
            'draftsByMember': drafts,
          },
        );
      },
      capture: commentCaptureEvent(
        actorRef: reader.operation.accountId,
        documentId: reader.binding!.documentId,
        type: 'created',
        thread: thread,
        operationId: item.operationId,
        outcome: const {'delivery': 'queued'},
      ),
    );
    start();
  }

  Future<void> enqueueReply(
    ProjectCommentThread parent,
    ProjectCommentMessage message,
  ) async {
    if (!ready ||
        !reader.canReply ||
        parent.isDeleted ||
        parent.status != ProjectCommentStatus.open ||
        message.authorRef != reader.operation.accountId) {
      throw StateError(
        'The thread is unavailable or resolved. Your reply is kept.',
      );
    }
    final payload = cloudCommentReplyPayload(
      const Uuid().v4(),
      parent.id,
      message,
    );
    await _change(
      (state) {
        final existing = state.document.threads.firstWhereOrNull(
          (t) => t.id == parent.id,
        );
        final root = ProjectCommentThread.fromJson({
          ...parent.toJson(),
          'messages': [parent.messages.first.toJson()],
        });
        final carrier = existing == null ? root : _mergeThread(existing, root);
        if (carrier.isDeleted ||
            carrier.status != ProjectCommentStatus.open ||
            _pending(state).any(
              (p) => (p.isResolution || p.isDelete) && p.threadId == parent.id,
            )) {
          throw StateError(
            'The thread is unavailable or resolved. Your reply is kept.',
          );
        }
        final dependency = _pending(state)
            .firstWhereOrNull((p) => p.isRoot && p.threadId == parent.id);
        if (parent.version == 0 && dependency == null) {
          throw StateError('The reply needs its saved parent.');
        }
        final item = _PendingComment(
          member,
          payload,
          dependsOn: parent.version == 0 ? dependency!.operationId : null,
        );
        final replies = Map<String, Object?>.from(
          state.device['replyDraftsByMember'] as Map? ?? {},
        );
        final drafts = Map<String, Object?>.from(replies[member] as Map? ?? {})
          ..remove(parent.id);
        replies[member] = drafts;
        final updated = ProjectCommentThread.fromJson({
          ...carrier.toJson(),
          'messages': [
            ...carrier.messages.map((m) => m.toJson()),
            message.toJson(),
          ],
        });
        return ProjectCommentsState(
          document: state.document.withThreads([
            ...state.document.threads.where((t) => t.id != parent.id),
            updated,
          ]),
          device: {
            ...state.device,
            'pendingOperations': [
              ...(state.device['pendingOperations'] as List),
              item.toJson(),
            ],
            'replyDraftsByMember': replies,
          },
        );
      },
      capture: commentCaptureEvent(
        actorRef: reader.operation.accountId,
        documentId: reader.binding!.documentId,
        type: 'replied',
        thread: parent,
        message: message,
        operationId: payload['operation_id'] as String,
        outcome: const {'delivery': 'queued'},
      ),
    );
    start();
  }

  Future<void> saveDrafts(Map<String, Object?> value) async {
    if (!ready) return;
    await _change(
      (state) => ProjectCommentsState(
        document: state.document,
        device: {
          ...state.device,
          'draftsByMember': {
            ...Map<String, Object?>.from(
              state.device['draftsByMember'] as Map? ?? {},
            ),
            member: Map<String, Object?>.from(value['new'] as Map? ?? {}),
          },
          'replyDraftsByMember': {
            ...Map<String, Object?>.from(
              state.device['replyDraftsByMember'] as Map? ?? {},
            ),
            member: {...value}..remove('new'),
          },
        },
      ),
    );
  }

  /// Copy only the selected local author's drafts, once. A destination draft
  /// always wins; the untouched source remains the recovery copy on conflict.
  Future<bool> importLocalDrafts(
    String documentId,
    String author,
    Map<String, Object?> drafts,
  ) async {
    var conflict = false;
    await _change((state) {
      final imports = Map<String, Object?>.from(
        state.device['localDraftImports'] as Map? ?? {},
      );
      final key = '$member:$documentId:$author';
      if (imports.containsKey(key)) return state;
      final roots = Map<String, Object?>.from(
        state.device['draftsByMember'] as Map? ?? {},
      );
      final replies = Map<String, Object?>.from(
        state.device['replyDraftsByMember'] as Map? ?? {},
      );
      final memberReplies = Map<String, Object?>.from(
        replies[member] as Map? ?? {},
      );
      final conflicts = Map<String, Object?>.from(
        state.device['localDraftConflicts'] as Map? ?? {},
      );
      final memberConflicts = Map<String, Object?>.from(
        conflicts[member] as Map? ?? {},
      );
      for (final entry in drafts.entries) {
        if (entry.value is! Map) continue;
        final raw = entry.value as Map;
        if (raw['text'] is! String) continue;
        final draft = <String, Object?>{
          'text': raw['text'] as String,
          if (entry.key == 'new') ...{
            if (raw['anchor'] is Map) 'anchor': raw['anchor'],
            if (raw['context'] is Map) 'context': raw['context'],
          },
        };
        if ((draft['text'] as String).isEmpty && !draft.containsKey('anchor')) {
          continue;
        }
        final target = entry.key == 'new'
            ? member
            : historicalCommentId(documentId, 'thread', entry.key);
        final destination = entry.key == 'new' ? roots : memberReplies;
        final existing = destination[target];
        final occupied =
            existing is Map &&
            ((existing['text'] is String &&
                    (existing['text'] as String).isNotEmpty) ||
                existing['anchor'] is Map);
        if (occupied) {
          if (!_equal.equals(existing, draft)) {
            conflict = true;
            memberConflicts['$key:${entry.key}'] = draft['text'];
          }
        } else {
          destination[target] = draft;
        }
      }
      replies[member] = memberReplies;
      imports[key] = true;
      if (memberConflicts.isNotEmpty) conflicts[member] = memberConflicts;
      return ProjectCommentsState(
        document: state.document,
        device: {
          ...state.device,
          'draftsByMember': roots,
          'replyDraftsByMember': replies,
          'localDraftImports': imports,
          if (conflicts.isNotEmpty) 'localDraftConflicts': conflicts,
        },
      );
    });
    return conflict;
  }

  Future<void> retry({bool includePaused = true}) async {
    if (!ready) return;
    try {
      await _change(
        (state) => ProjectCommentsState(
          document: state.document,
          device: {
            ...state.device,
            'pendingOperations': _pending(state)
                .map(
                  (p) =>
                      p.projectId == member &&
                          !p.needsReview &&
                          (includePaused || !p.paused)
                      ? p.reset().toJson()
                      : p.toJson(),
                )
                .toList(),
          },
        ),
      );
      lastError = null;
      start();
    } catch (error) {
      lastError = error;
      _notify();
    }
  }

  void start() {
    if (_disposed || !ready || sending) return;
    _timer?.cancel();
    unawaited(drainEligible(scheduleRetry: true));
  }

  /// A library handoff drains due work without creating a closed-editor timer.
  /// It never resets attempts, paused operations or persisted retry deadlines.
  Future<void> drainEligible({bool scheduleRetry = false}) =>
      _draining ??= _drain(scheduleRetry: scheduleRetry).whenComplete(() {
        _draining = null;
      });

  Future<void> _drain({required bool scheduleRetry}) async {
    if (sending || !ready) return;
    sending = true;
    try {
      while (!_disposed && ready) {
        reader.operation.check();
        await _fillHistory();
        final current = _current;
        final order = {
          for (var i = 0; i < current.length; i++) current[i].operationId: i,
        };
        final eligible = current
            .where((p) => !p.paused && _dependency(p, _state!) == null)
            .toList();
        if (eligible.isEmpty) break;
        eligible.sort((a, b) {
          final due =
              (a.nextAttemptAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                  .compareTo(
                    b.nextAttemptAt ?? DateTime.fromMillisecondsSinceEpoch(0),
                  );
          return due != 0
              ? due
              : order[a.operationId]!.compareTo(order[b.operationId]!);
        });
        var item = eligible.first;
        final wait =
            item.nextAttemptAt?.difference(DateTime.now().toUtc()) ??
            Duration.zero;
        if (wait > Duration.zero) {
          if (scheduleRetry) _timer = Timer(wait, start);
          break;
        }
        var claimed = false;
        await _change(
          (state) => ProjectCommentsState(
            document: state.document,
            device: {
              ...state.device,
              'pendingOperations': _pending(state).map((p) {
                if (p.operationId != item.operationId ||
                    p.paused ||
                    _dependency(p, state) != null ||
                    p.nextAttemptAt != null &&
                        p.nextAttemptAt!.isAfter(DateTime.now().toUtc())) {
                  return p.toJson();
                }
                claimed = true;
                item = p.copy(attempts: p.attempts + 1, dispatched: true);
                return item.toJson();
              }).toList(),
            },
          ),
        );
        if (!claimed) continue;
        CloudCommentWriteReceipt receipt;
        try {
          receipt = await reader.service.writeComment(
            reader.operation,
            reader.target,
            reader.binding!,
            item.payload,
            _thread(_state!, item.threadId),
          );
        } catch (error) {
          reader.operation.check();
          final retryable =
              error is! ProjectCommentsCloudException || error.retryable;
          await _change(
            (state) => ProjectCommentsState(
              document: state.document,
              device: {
                ...state.device,
                'pendingOperations': _pending(state).map((p) {
                  if (p.operationId != item.operationId) return p.toJson();
                  var delay = Duration(
                    seconds:
                        _delays[(p.attempts - 1).clamp(0, _delays.length - 1)],
                  );
                  if (error is ProjectCommentsCloudException &&
                      error.retryAfter != null &&
                      error.retryAfter! > delay) {
                    delay = error.retryAfter!;
                  }
                  return p
                      .copy(
                        paused: !retryable || p.attempts >= _delays.length,
                        nextAttemptAt: DateTime.now().toUtc().add(delay),
                        errorCode: error is ProjectCommentsCloudException
                            ? error.code
                            : 'COMMENTS_UNAVAILABLE',
                      )
                      .toJson();
                }).toList(),
              },
            ),
          );
          continue;
        }
        await _change(
          (state) {
            if (!_pending(state)
                .any((p) => p.operationId == item.operationId)) {
              return state;
            }
            final thread = _mergeThread(
              _thread(state, item.threadId),
              receipt.thread,
            );
            final ack = Map<String, Object?>.from(
              state.device['ackRevisions'] as Map,
            );
            final previous = ack[thread.id] as int? ?? 0;
            ack[thread.id] = receipt.revision > previous
                ? receipt.revision
                : previous;
            final histories = Map<String, Object?>.from(
              state.device['historyImports'] as Map? ?? {},
            );
            if (item.isImport) {
              final progress = Map<String, Object?>.from(
                histories[item.projectId] as Map,
              );
              if (progress['next'] != item.historyIndex ||
                  progress['sourceDocumentId'] !=
                      item.payload['source_document_id']) {
                throw const FormatException(
                  'Historical import progress changed.',
                );
              }
              histories[item.projectId] = {
                ...progress,
                'next': item.historyIndex! + 1,
              };
            }
            return ProjectCommentsState(
              document: state.document.withThreads(
                state.document.threads
                    .map((t) => t.id == thread.id ? thread : t)
                    .toList(),
              ),
              device: {
                ...state.device,
                'pendingOperations': _pending(state)
                    .where((p) => p.operationId != item.operationId)
                    .map((p) => p.toJson())
                    .toList(),
                'ackRevisions': ack,
                if (histories.isNotEmpty) 'historyImports': histories,
              },
            );
          },
          capture: item.isImport
              ? null
              : commentCaptureEvent(
                  actorRef: reader.operation.accountId,
                  documentId: reader.binding!.documentId,
                  type: 'delivered',
                  thread: receipt.thread,
                  message: receipt.thread.messages.firstWhereOrNull(
                    (m) => m.id == item.messageId,
                  ),
                  operationId: item.operationId,
                  outcome: {
                    'delivery': 'delivered',
                    'server_revision': receipt.revision,
                  },
                ),
        );
        lastError = null;
      }
    } catch (error) {
      if (!_disposed) lastError = error;
    } finally {
      sending = false;
      _notify();
    }
  }

  Future<void> restoreRecovery() async {
    await _store.restoreRecovery(reader.canonicalDirectoryFor(reader.binding!));
    await load();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

ProjectCommentThread _thread(ProjectCommentsState state, String id) =>
    state.document.threads.firstWhere(
      (t) => t.id == id,
      orElse: () => throw const FormatException('Missing queued comment.'),
    );

ProjectCommentThread _mergeThread(
  ProjectCommentThread before,
  ProjectCommentThread update,
) {
  final messages = {for (final m in before.messages) m.id: m};
  for (final message in update.messages) {
    final previous = messages[message.id];
    if (previous == null ||
        previous.isDeleted &&
            message.isDeleted &&
            message.version > previous.version ||
        !previous.isDeleted &&
            (message.isDeleted ||
                message.version > previous.version ||
                message.version == 0 && previous.version == 0)) {
      messages[message.id] = message;
    }
  }
  final metadata =
      update.isDeleted || !before.isDeleted && update.version > before.version
      ? update
      : before;
  return ProjectCommentThread.fromJson({
    ...metadata.toJson(),
    'messages': messages.values
        .map(
          (m) => {
            ...m.toJson(),
            if (metadata.isDeleted) ...{
              'originalText': '',
              'deletedAtUtc':
                  m.toJson()['deletedAtUtc'] ??
                  metadata.toJson()['deletedAtUtc'],
            },
          },
        )
        .toList(),
  });
}

ProjectCommentThread _deletedThread(ProjectCommentThread thread, DateTime at) =>
    ProjectCommentThread.fromJson({
      ...thread.toJson(),
      'deletedAtUtc': at.toIso8601String(),
      'messages': thread.messages
          .map(
            (m) => {
              ...m.toJson(),
              'originalText': '',
              'deletedAtUtc':
                  m.toJson()['deletedAtUtc'] ?? at.toIso8601String(),
            },
          )
          .toList(),
    });

class _PendingComment {
  _PendingComment(
    this.projectId,
    Map<String, Object?> payload, {
    this.dependsOn,
    this.attempts = 0,
    this.dispatched = false,
    this.paused = false,
    this.nextAttemptAt,
    this.errorCode,
    this.queuedAtUtc,
    this.historyIndex,
  }) : payload = Map.unmodifiable(payload);
  final String projectId;
  final Map<String, Object?> payload;
  final String? dependsOn, errorCode;
  final int attempts;
  final bool paused, dispatched;
  final DateTime? nextAttemptAt;
  final DateTime? queuedAtUtc;
  final int? historyIndex;
  String get operationId => payload['operation_id'] as String;
  String get threadId => payload['thread_id'] as String;
  String? get messageId => payload['message_id'] as String?;
  bool get isCreate => payload['type'] == 'create_thread';
  bool get isImport =>
      payload['type'] == 'import_thread' || payload['type'] == 'import_reply';
  bool get isRoot => isCreate || payload['type'] == 'import_thread';
  bool get isResolution => payload['type'] == 'set_resolved';
  bool get isThreadDeletion => payload['type'] == 'delete_thread';
  bool get isMove => payload['type'] == 'move_thread';
  bool get isThreadChange => isResolution || isThreadDeletion || isMove;
  bool get isDelete => payload['type'] == 'delete_message';
  bool get isMessageChange => isDelete || payload['type'] == 'edit_message';
  bool get needsReview =>
      (isThreadChange || isMessageChange) &&
      paused &&
      const {
        'COMMENT_VERSION_CONFLICT',
        'COMMENT_THREAD_DELETED',
        'COMMENT_THREAD_NOT_FOUND',
        'COMMENT_MESSAGE_DELETED',
        'COMMENT_MESSAGE_NOT_FOUND',
      }.contains(errorCode);
  factory _PendingComment.fromJson(Map<String, Object?> j) {
    final uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    );
    if (j['payload'] is! Map ||
        j['projectId'] is! String ||
        (j['projectId'] as String).isEmpty ||
        (j['projectId'] as String).length > 256 ||
        (j['projectId'] as String).trim() != j['projectId'] ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(j['projectId'] as String) ||
        j['attempts'] is! int ||
        (j['attempts'] as int) < 0 ||
        (j['attempts'] as int) > 1000000 ||
        j['paused'] is! bool ||
        j['dispatched'] != null && j['dispatched'] is! bool ||
        j['errorCode'] != null && j['errorCode'] is! String ||
        j['dependsOn'] != null &&
            (j['dependsOn'] is! String ||
                !uuid.hasMatch(j['dependsOn'] as String)) ||
        j['nextAttemptAt'] != null &&
            (j['nextAttemptAt'] is! String ||
                DateTime.tryParse(j['nextAttemptAt'] as String) == null) ||
        j['queuedAtUtc'] != null &&
            (j['queuedAtUtc'] is! String ||
                DateTime.tryParse(j['queuedAtUtc'] as String)?.isUtc != true) ||
        j['historyIndex'] != null &&
            (j['historyIndex'] is! int ||
                (j['historyIndex'] as int) < 0 ||
                (j['historyIndex'] as int) >= ProjectCommentLimits.messages)) {
      throw const FormatException('Invalid pending comment operation.');
    }
    final payload = Map<String, Object?>.from(j['payload'] as Map);
    validateCloudCommentWritePayload(payload);
    final importing =
        payload['type'] == 'import_thread' || payload['type'] == 'import_reply';
    if (importing != (j['historyIndex'] != null)) {
      throw const FormatException('Invalid import operation progress.');
    }
    if (j['operationId'] != payload['operation_id'] ||
        j['threadId'] != payload['thread_id'] ||
        j['type'] != payload['type']) {
      throw const FormatException('Invalid pending comment identity.');
    }
    return _PendingComment(
      j['projectId'] as String,
      payload,
      dependsOn: j['dependsOn'] as String?,
      attempts: j['attempts'] as int,
      // Older journals did not retain dispatch history across Retry. Be conservative.
      dispatched: j['dispatched'] != false || (j['attempts'] as int) > 0,
      paused: j['paused'] as bool,
      nextAttemptAt: j['nextAttemptAt'] == null
          ? null
          : DateTime.parse(j['nextAttemptAt'] as String),
      errorCode: j['errorCode'] as String?,
      queuedAtUtc: j['queuedAtUtc'] == null
          ? null
          : DateTime.parse(j['queuedAtUtc'] as String),
      historyIndex: j['historyIndex'] as int?,
    );
  }
  _PendingComment reset() => _PendingComment(
    projectId,
    payload,
    dispatched: dispatched,
    dependsOn: dependsOn,
    nextAttemptAt: nextAttemptAt,
    queuedAtUtc: queuedAtUtc,
    historyIndex: historyIndex,
  );
  _PendingComment copy({
    int? attempts,
    bool? dispatched,
    bool? paused,
    DateTime? nextAttemptAt,
    String? errorCode,
  }) => _PendingComment(
    projectId,
    payload,
    dependsOn: dependsOn,
    attempts: attempts ?? this.attempts,
    dispatched: dispatched ?? this.dispatched,
    paused: paused ?? this.paused,
    nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
    errorCode: errorCode ?? this.errorCode,
    queuedAtUtc: queuedAtUtc,
    historyIndex: historyIndex,
  );
  _PendingComment withPayload(Map<String, Object?> value) => _PendingComment(
    projectId,
    value,
    dependsOn: dependsOn,
    attempts: attempts,
    paused: paused,
    dispatched: dispatched,
    nextAttemptAt: nextAttemptAt,
    errorCode: errorCode,
    queuedAtUtc: queuedAtUtc,
    historyIndex: historyIndex,
  );
  Map<String, Object?> toJson() => {
    'operationId': operationId,
    'threadId': threadId,
    'type': payload['type'],
    'projectId': projectId,
    'payload': payload,
    'attempts': attempts,
    'dispatched': dispatched,
    'paused': paused,
    if (dependsOn != null) 'dependsOn': dependsOn,
    if (nextAttemptAt != null)
      'nextAttemptAt': nextAttemptAt!.toUtc().toIso8601String(),
    if (errorCode != null) 'errorCode': errorCode,
    if (queuedAtUtc != null) 'queuedAtUtc': queuedAtUtc!.toIso8601String(),
    if (historyIndex != null) 'historyIndex': historyIndex,
  };
}

ProjectCommentThread _resolved(
  ProjectCommentThread thread,
  bool resolved,
  String actor,
  DateTime time,
) => ProjectCommentThread.fromJson(
  {
    ...thread.toJson(),
    'status': resolved ? 'resolved' : 'open',
    'resolvedBy': resolved ? actor : null,
    'resolvedAtUtc': resolved ? time.toIso8601String() : null,
  }..remove('resolutionProvenance'),
);
