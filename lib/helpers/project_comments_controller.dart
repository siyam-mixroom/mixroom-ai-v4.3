import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_import.dart';
import 'package:mixroom/helpers/project_comment_translations.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/project_comment_capture_delivery.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:uuid/uuid.dart';

enum CommentSurface { none, thread, list, listAndThread }

/// One editor discussion and its drafts. Music and comment writes are separate.
class ProjectCommentsController extends ChangeNotifier {
  ProjectCommentsController({
    required this.directory,
    required String authorRef,
    required this.authorDisplaySnapshot,
    required this.originalLanguage,
    this.currentAuthorProfile,
    this.authorProfileUpdates,
    this.store = const ProjectCommentsStore(),
    this.enabled = false,
    Future<void> Function(bool enabled)? persistEnabled,
    ProjectCommentsCloudReader? cloudReader,
    // Preserve the existing public named constructor parameters.
    // ignore: prefer_initializing_formals
  }) : _authorRef = authorRef,
       _cloudReader = cloudReader,
       // ignore: prefer_initializing_formals
       _persistEnabled = persistEnabled {
    composer.addListener(_draftChanged);
    replyComposer.addListener(_draftChanged);
    cloudReader?.operation.auth.addListener(_cloudAuthChanged);
    authorProfileUpdates?.addListener(_notify);
  }

  /// Updated by the editor after a folder rename, once drafts are flushed.
  Directory directory;
  String _authorRef;
  String get authorRef => _authorRef;
  final String originalLanguage;
  final Map<String, Object?> authorDisplaySnapshot;
  ProjectCommentTranslations? translations;
  ProjectCommentCaptureDelivery? localCaptureDelivery, cloudCaptureDelivery;
  AuthService? captureAuth;
  void resumeCaptureDelivery() {
    unawaited(localCaptureDelivery?.drain());
    unawaited(cloudCaptureDelivery?.drain());
  }

  Directory? get cloudCaptureDirectory => cloudReader?.binding == null
      ? null
      : cloudReader!.canonicalDirectoryFor(cloudReader!.binding!);

  Future<void> _captureWrites = Future<void>.value();
  Future<void> capturePrivateOutcome(
    String type,
    ProjectCommentThread thread,
    ProjectCommentMessage message,
    Map<String, Object?> refs, {
    String? undoRecordId,
  }) {
    final result = _capturePrivateOutcome(
      type,
      thread,
      message,
      refs,
      undoRecordId: undoRecordId,
    );
    _captureWrites = Future.wait([_captureWrites, result]).then((_) {});
    return result;
  }

  Future<void> _capturePrivateOutcome(
    String type,
    ProjectCommentThread thread,
    ProjectCommentMessage message,
    Map<String, Object?> refs, {
    String? undoRecordId,
  }) async {
    if (!ready) return;
    final folder = cloudCaptureDirectory ?? directory, actor = authorRef;
    final event = commentCaptureEvent(
      actorRef: actor,
      documentId: document.documentId,
      type: type,
      thread: thread,
      message: message,
      outcome: refs,
    );
    final auth = captureAuth, account = captureAuth?.signedInUser?.userId;
    final operation = auth?.isSignedIn == true
        ? CloudDownloadOperation(auth!)
        : null;
    try {
      if (!await commentCaptureAllowed(
        accountId: commentCaptureAccount(authorRef),
      )) {
        return;
      }
      void check() {
        operation?.check();
        if (auth?.signedInUser?.userId != account) {
          throw StateError('Capture account changed.');
        }
      }

      check();
      await ProjectCommentsStore(requireWrite: check).update(folder, (state) {
        if (state == null || state.document.documentId != event['document_id']) {
          throw StateError('Capture discussion changed.');
        }
        var next = appendCommentCapture(state, event, actor);
        if (undoRecordId != null) {
          final links = Map<String, Object?>.from(
            next.device['commentCaptureUndoLinks'] as Map? ?? {},
          );
          links[undoRecordId] = {'owner': actor, 'event': event};
          while (links.length > 16) {
            links.remove(links.keys.first);
          }
          try {
            next = ProjectCommentsState(
              document: next.document,
              device: {...next.device, 'commentCaptureUndoLinks': links},
            );
          } catch (_) {}
        }
        return next;
      });
      resumeCaptureDelivery();
    } catch (_) {
      // Optional capture never changes a suggestion, execution or Undo result.
    } finally {
      operation?.dispose();
    }
  }

  Future<void> captureUndoOutcome(String recordId, {required bool undo}) async {
    final actor = authorRef, auth = captureAuth;
    final account = auth?.signedInUser?.userId;
    final operation = auth?.isSignedIn == true
        ? CloudDownloadOperation(auth!)
        : null;
    final folders = {
      directory.path: directory,
      if (cloudCaptureDirectory case final Directory cloud) cloud.path: cloud,
    };
    try {
      await _captureWrites;
      if (!await commentCaptureAllowed(
        accountId: commentCaptureAccount(authorRef),
      )) {
        return;
      }
      void check() {
        operation?.check();
        if (auth?.signedInUser?.userId != account) {
          throw StateError('Capture account changed.');
        }
      }

      for (final folder in folders.values) {
        final store = ProjectCommentsStore(requireWrite: check);
        final loaded = await store.load(folder);
        if (loaded.needsRecovery || loaded.state == null) continue;
        final link =
            (loaded.state!.device['commentCaptureUndoLinks']
                as Map?)?[recordId];
        if (link is! Map || link['event'] is! Map) continue;
        final owner = link['owner'];
        if (owner != actor && owner != 'account:$account' && owner != account) {
          continue;
        }
        final event = Map<String, Object?>.from(link['event'] as Map)
          ..['event_id'] = const Uuid().v4()
          ..['event_type'] = undo ? 'ai_undone' : 'ai_redone'
          ..['occurred_at'] = DateTime.now().toUtc().toIso8601String();
        await store.update(
          folder,
          (state) => appendCommentCapture(state!, event, actor),
        );
        resumeCaptureDelivery();
        return;
      }
    } catch (_) {
    } finally {
      operation?.dispose();
    }
  }
  final Map<String, Object?> Function()? currentAuthorProfile;
  final Listenable? authorProfileUpdates;

  Map<String, Object?> displayFor(ProjectCommentMessage message) {
    final snapshot = portableCommentDisplaySnapshot(message.authorDisplaySnapshot);
    final own = projectCommentAuthorMatches(message.authorRef, authorRef);
    if (message.provenance == ProjectCommentProvenance.imported && !own) {
      return {...snapshot, 'accessLabel': 'Historical author'};
    }
    final live = own
        ? cloudReader?.authorProfiles[authorRef]
        : message.provenance == ProjectCommentProvenance.serverVerified
            ? cloudReader?.authorProfiles[message.authorRef] : null;
    if (live != null) return live;
    if (own) {
      return {...snapshot, ...?currentAuthorProfile?.call(),
        'accessLabel': isCloud ? 'Comment author' : 'Local author'};
    }
    // Offline snapshots are historical, never evidence of current access.
    return {...snapshot, 'accessLabel': 'Access unavailable'};
  }
  final ProjectCommentsStore store;
  ProjectCommentsCloudReader? _cloudReader;
  ProjectCommentsCloudReader? get cloudReader => _cloudReader;
  Future<void> Function(bool enabled)? _persistEnabled;
  Future<void> Function(bool enabled)? get persistEnabled => _persistEnabled;
  Future<void> Function()? retryPublicationHandoff;
  final composer = TextEditingController();
  final replyComposer = TextEditingController();
  ProjectCommentsState? _state;
  ProjectCommentsDocument? _cloudBaseDocument;
  ProjectCommentsCloudOutbox? _cloudOutbox;
  ProjectCommentsDocument get document => _state!.document;
  bool enabled, loading = true, posting = false, needsRecovery = false;
  Object? lastError;
  String? selectedThreadId;
  CommentSurface surface = CommentSurface.none;
  bool get isListOpen =>
      surface == CommentSurface.list || surface == CommentSurface.listAndThread;
  bool get isThreadOpen =>
      surface == CommentSurface.thread || surface == CommentSurface.listAndThread;
  ProjectCommentAnchor? pendingAnchor;
  ProjectCommentCreationContext? pendingContext;
  bool draftPinVisible = false;
  String? _pendingThreadId;
  Timer? _draftTimer;
  Completer<void>? _writeSettled;
  bool _disposed = false, _restoringDraft = false;
  bool _cloudOpenStarted = false, cloudFetching = false;
  bool _cloudSaveFailed = false;
  bool _cloudViewLimited = false;
  bool _publicationPending = false, _publicationSwitching = false;
  bool _localHistoryFrozen = false;
  int _draftGeneration = 0, _savedDraftGeneration = 0;
  final Map<String, Object?> _drafts = {};

  bool get ready => !loading && _state != null;
  bool get hasUnsavedDrafts => _draftGeneration != _savedDraftGeneration;
  bool get isCloud => cloudReader != null;
  bool get _canWrite =>
      ready &&
      !needsRecovery &&
      !_cloudViewLimited &&
      !posting &&
      !_publicationSwitching &&
      !_localHistoryFrozen;
  bool get canPost =>
      _canWrite &&
      (!isCloud || _cloudOutbox?.ready == true && cloudReader!.canCreate);
  bool get canReply =>
      _canWrite &&
      (!isCloud ||
          _cloudOutbox?.ready == true &&
              cloudReader!.canReply &&
              (selectedThreadId == null ||
                  !_cloudOutbox!.hasPendingResolution(selectedThreadId!) &&
                      !_cloudOutbox!.hasPendingDeletion(selectedThreadId!) &&
                      !_cloudOutbox!.hasPendingHistory(selectedThreadId!)));
  bool canResolveThread(ProjectCommentThread thread) =>
      _canWrite &&
      !thread.isDeleted &&
      (!isCloud || _cloudOutbox?.canSetResolved(thread) == true);
  bool canEditMessage(
    ProjectCommentThread thread,
    ProjectCommentMessage message, {
    bool delete = false,
  }) =>
      _canWrite &&
      !thread.isDeleted &&
      !message.isDeleted &&
      (isCloud
          ? _cloudOutbox?.canChangeMessage(thread, message, delete: delete) ==
                true
          : delete ||
                message.authorRef == authorRef &&
                    message.provenance == ProjectCommentProvenance.local);
  bool canMoveThread(ProjectCommentThread thread) =>
      _canWrite &&
      canLocateThread(thread) &&
      !thread.isDeleted &&
      !thread.messages.first.isDeleted &&
      projectCommentAuthorMatches(thread.messages.first.authorRef, authorRef) &&
      (!isCloud || _cloudOutbox?.canMoveThread(thread) == true);

  bool canDeleteThread(ProjectCommentThread thread) =>
      _canWrite &&
      !thread.isDeleted &&
      (!isCloud || _cloudOutbox?.canDeleteThread(thread) == true);
  String editTextFor(ProjectCommentMessage message) =>
      _cloudOutbox?.editTextFor(message) ?? message.originalText;
  List<String> get savedCloudEdits => _cloudOutbox?.savedEdits ?? const [];
  String? syncStatusFor(String threadId, {String? messageId}) =>
      _cloudOutbox?.statusFor(threadId, messageId: messageId);
  bool get canRetryCloud =>
      _cloudOutbox?.hasPending == true ||
      _publicationPending && retryPublicationHandoff != null;
  bool get canRetryCloudNow =>
      _cloudOutbox?.canRetry == true ||
      _publicationPending &&
          !_publicationSwitching &&
          retryPublicationHandoff != null;
  Future<void> retryCloudComments() async {
    if (_publicationPending && !isCloud) {
      await retryPublicationHandoff?.call();
    } else {
      await _cloudOutbox?.retry();
    }
  }

  void resumeCloudComments() {
    if (_publicationPending && !isCloud) {
      unawaited(retryPublicationHandoff?.call());
      return;
    }
    if (_cloudOutbox?.hasPending == true) {
      unawaited(_cloudOutbox?.retry(includePaused: false));
    }
  }

  bool canLocateThread(ProjectCommentThread thread) =>
      thread.toJson()['locationUnavailable'] != true &&
      (!isCloud || thread.memberRef == cloudReader!.target.projectId);
  bool get hasStatusNotice => needsRecovery || lastError != null ||
      _cloudViewLimited || _cloudSaveFailed || _publicationPending ||
      _cloudOutbox?.needsReview == true || _cloudOutbox?.hasFailed == true ||
      _cloudOutbox?.lastError != null || canRetryCloud;
  String get statusMessage => needsRecovery
      ? 'Recovered comments are available. Restore them before editing.'
      : isCloud
      ? _cloudViewLimited
            ? 'Some comments could not be displayed. Your pending work is kept.'
            : _cloudSaveFailed
            ? 'Comments could not be saved. Your draft is kept. Try again.'
            : _cloudOutbox?.needsReview == true
            ? 'A comment changed. Reopen the project to review it before trying again.'
            : _cloudOutbox?.hasFailed == true || _cloudOutbox?.lastError != null
            ? 'Some comments need attention. Your work is saved on this device.'
            : _cloudOutbox?.hasPending == true
            ? 'Comments are saved on this device and waiting to sync.'
            : lastError != null
            ? 'Comments could not be refreshed. Cached comments are kept. Reopen the project to try again.'
            : cloudFetching
            ? 'Loading cloud comments…'
            : canPost || canReply
            ? 'Comments are synced. Reopen the project to see updates from others.'
            : 'Comments are read only. Reopen the project to refresh them.'
      : _publicationPending
      ? 'Comments are saved on this device and waiting to connect to cloud. Retry or reopen to finish.'
      : lastError != null
      ? 'Comments could not be saved. Your draft is kept. Try again.'
      : 'Choose Comment in the timeline tools, then tap a clip or an empty timeline point. Comments are saved on this device.';
  List<ProjectCommentThread> get threads => ready
      ? document.threads
            .where(
              (thread) =>
                  !thread.isDeleted && thread.visibleMessages.isNotEmpty,
            )
            .toList()
      : const [];
  ProjectCommentThread? get selectedThread {
    for (final thread in threads) {
      if (thread.id == selectedThreadId) return thread;
    }
    return null;
  }

  Future<void> load() async {
    if (isCloud) return _loadCloud();
    try {
      final loaded = await store.load(directory);
      if (_disposed) return;
      _state =
          loaded.state ??
          ProjectCommentsState(document: ProjectCommentsDocument.empty());
      needsRecovery = loaded.needsRecovery;
      lastError = null;
      final allDrafts = _state!.device['draftsByAuthor'];
      if (allDrafts is Map && allDrafts[authorRef] is Map) {
        _drafts.addAll(Map<String, Object?>.from(allDrafts[authorRef] as Map));
      }
      final draft = _drafts['new'];
      if (draft is Map) {
        _restoringDraft = true;
        composer.text = draft['text'] is String ? draft['text'] as String : '';
        // Malformed private draft metadata must not hide posted discussion.
        try {
          if (composer.text.trim().isNotEmpty &&
              draft['anchor'] is Map && draft['context'] is Map) {
            pendingAnchor = ProjectCommentAnchor.fromJson(
              Map<String, Object?>.from(draft['anchor'] as Map),
            );
            pendingContext = ProjectCommentCreationContext.fromJson(
              Map<String, Object?>.from(draft['context'] as Map),
            );
            _pendingThreadId = const Uuid().v4();
          }
        } catch (_) {
          pendingAnchor = null;
          pendingContext = null;
        }
        _restoringDraft = false;
      }
    } catch (error) {
      lastError = error;
    } finally {
      loading = false;
      _notify();
    }
  }

  /// Capture the already readable view after any local write finishes. Neither
  /// export nor copy refreshes incoming comments or starts queued delivery.
  Future<ProjectCommentsPortableSnapshot> portableSnapshot() async {
    await _writeSettled?.future;
    void check() {
      if (_disposed || !ready || needsRecovery || _cloudViewLimited) {
        throw const ProjectCommentsRecoveryRequired();
      }
      cloudReader?.operation.check();
    }

    check();
    final source = directory;
    final project = Map<String, dynamic>.from(
      jsonDecode(await File('${source.path}/project.json').readAsString())
          as Map,
    );
    check();
    final target = cloudReader?.target;
    final binding = projectCommentsSourceBinding(project);
    if (target != null &&
        (binding['cloudProjectId'] != target.projectId ||
            binding['cloudGroupId'] != target.groupId ||
            binding['cloudWorkspaceId'] != target.workspaceId ||
            binding['cloudOrganizationId'] != target.organizationId ||
            binding['cloudAccountId']!.isNotEmpty &&
                binding['cloudAccountId'] !=
                    cloudReader!.operation.accountId)) {
      throw StateError(
        'The comment project changed. Reopen it before exporting.',
      );
    }
    return ProjectCommentsPortableSnapshot(
      source: source,
      document: isCloud
          ? portableProjectCommentsForMember(
              document,
              cloudReader!.target.projectId,
            )
          : document,
      sourceBinding: binding,
      requireCurrent: () {
        check();
        if (directory.absolute.path != source.absolute.path) {
          throw StateError('The comment project changed during export.');
        }
      },
    );
  }

  Future<void> _loadCloud() async {
    if (_cloudOpenStarted || _disposed) return;
    _cloudOpenStarted = true;
    cloudFetching = true;
    try {
      final loaded = await cloudReader!.loadCached();
      if (_disposed) return;
      cloudReader!.operation.check();
      _state =
          loaded.state ??
          ProjectCommentsState(document: ProjectCommentsDocument.empty());
      _cloudBaseDocument = _state!.document;
      needsRecovery = loaded.needsRecovery;
      loading = false;
      await _prepareCloudOutbox();
      lastError = await _prepareCloudHistory(allowNew: false);
      _notify();
      if (!needsRecovery) {
        final fresh = await cloudReader!.fetchAndCache();
        if (_disposed) return;
        cloudReader!.operation.check();
        _state = fresh;
        _cloudBaseDocument = fresh.document;
        await _prepareCloudOutbox();
        await _cloudOutbox?.reconcile(fresh);
        final historyError = await _prepareCloudHistory(allowNew: true);
        if (_cloudOutbox?.hasPending == true) await _cloudOutbox?.retry();
        lastError = historyError;
      }
    } catch (error) {
      if (!_disposed) {
        lastError = error;
        if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      }
    } finally {
      loading = false;
      cloudFetching = false;
      _cloudOutbox?.start();
      _notify();
    }
  }

  Future<void> _prepareCloudOutbox() async {
    if (_cloudOutbox != null ||
        cloudReader!.binding == null ||
        !(cloudReader!.service.createThreadsEnabled ||
            cloudReader!.service.repliesEnabled ||
            cloudReader!.service.resolutionEnabled ||
            cloudReader!.service.messageChangesEnabled ||
            cloudReader!.service.historyImportsEnabled)) {
      return;
    }
    final outbox = ProjectCommentsCloudOutbox(cloudReader!);
    outbox.onCapture = resumeCaptureDelivery;
    _cloudOutbox = outbox;
    outbox.addListener(_cloudOutboxChanged);
    await outbox.load();
    if (_disposed) return;
    needsRecovery = needsRecovery || outbox.needsRecovery;
    _drafts.addAll(outbox.drafts);
    final draft = _drafts['new'];
    if (draft is Map) {
      _restoringDraft = true;
      try {
        composer.text = draft['text'] is String ? draft['text'] as String : '';
        if (composer.text.trim().isNotEmpty &&
            draft['anchor'] is Map && draft['context'] is Map) {
          pendingAnchor = ProjectCommentAnchor.fromJson(
            Map<String, Object?>.from(draft['anchor'] as Map),
          );
          pendingContext = ProjectCommentCreationContext.fromJson(
            Map<String, Object?>.from(draft['context'] as Map),
          );
          _pendingThreadId = const Uuid().v4();
        }
      } catch (_) {
        pendingAnchor = null;
        pendingContext = null;
      } finally {
        _restoringDraft = false;
      }
    }
  }

  Future<Object?> _prepareCloudHistory({required bool allowNew}) async {
    try {
      await _cloudOutbox?.prepareLocalHistory(directory, allowNew: allowNew);
      return null;
    } catch (error) {
      // Local import recovery must not prevent a healthy authorized read or
      // masquerade as recovery of the separate canonical cache/journal.
      cloudReader!.operation.check();
      return error;
    }
  }

  void publicationHandoffPending([Object? error]) {
    if (_disposed || isCloud) return;
    _publicationPending = true;
    if (error != null) lastError = error;
    _notify();
  }

  /// Switch this existing UI/controller only after durable cloud preparation.
  /// The caller owns reader until this succeeds; no music or UI surface reload.
  Future<bool> adoptPublishedCloud(
    ProjectCommentsCloudReader reader,
    ProjectCommentsState fresh, {
    required String localProjectId,
    required Future<void> Function(bool) persistVisibility,
  }) async {
    if (_disposed || isCloud || !ready || needsRecovery) return false;
    _publicationSwitching = true;
    _notify();
    final outbox = ProjectCommentsCloudOutbox(reader);
    var adopted = false;
    try {
      await _writeSettled?.future;
      await flushDrafts();
      reader.operation.check();
      if (_disposed || hasUnsavedDrafts) {
        throw StateError('Local comment drafts could not be saved.');
      }
      final sourceId = document.documentId;
      final oldSelection = selectedThreadId;
      _captureDrafts();
      await outbox.load();
      if (outbox.needsRecovery) throw const ProjectCommentsRecoveryRequired();
      final existingDrafts = outbox.drafts;
      await outbox.prepareLocalHistory(
        directory,
        allowNew: true,
        localProjectId: localProjectId,
      );
      _localHistoryFrozen = outbox.hasRecordedHistory;
      if (document.threads.isNotEmpty && !outbox.hasRecordedHistory) {
        throw StateError(
          'Local comment history is kept until owner import is available.',
        );
      }
      final conflict = await outbox.importLocalDrafts(sourceId, authorRef, {
        ..._drafts,
      });
      // Text can still be typed while disk operations run. Keep its final local
      // recovery copy before retiring local persistence, even on draft conflict.
      await flushDrafts();
      reader.operation.check();
      if (_disposed || hasUnsavedDrafts) {
        throw StateError('Local comment drafts are kept.');
      }
      final newSelection = oldSelection == null
          ? null
          : historicalCommentId(sourceId, 'thread', oldSelection);
      bool occupied(Object? value) =>
          value is Map &&
          (value['anchor'] is Map ||
              value['text'] is String && (value['text'] as String).isNotEmpty);
      _cloudReader = reader;
      _authorRef = reader.operation.accountId;
      _persistEnabled = persistVisibility;
      reader.operation.auth.addListener(_cloudAuthChanged);
      _cloudOutbox = outbox;
      _state = fresh;
      _cloudBaseDocument = fresh.document;
      _drafts
        ..clear()
        ..addAll(outbox.drafts);
      selectedThreadId = newSelection;
      _restoringDraft = true;
      if (occupied(existingDrafts['new'])) {
        final draft = _drafts['new'] as Map;
        final text = draft['text'] is String ? draft['text'] as String : '';
        if (composer.text != text) {
          composer.text = text;
        }
        try {
          pendingAnchor = draft['anchor'] is Map
              ? ProjectCommentAnchor.fromJson(
                  Map<String, Object?>.from(draft['anchor'] as Map),
                )
              : null;
          pendingContext = draft['context'] is Map
              ? ProjectCommentCreationContext.fromJson(
                  Map<String, Object?>.from(draft['context'] as Map),
                )
              : null;
        } catch (_) {
          // Match normal cloud opening: invalid private location metadata must
          // not discard a valid draft or leave a half-adopted controller.
          pendingAnchor = null;
          pendingContext = null;
        }
        draftPinVisible = draftPinVisible && pendingAnchor != null && pendingContext != null;
        _pendingThreadId = pendingAnchor == null ? null : const Uuid().v4();
      }
      if (newSelection != null && occupied(existingDrafts[newSelection])) {
        final raw = (_drafts[newSelection] as Map)['text'];
        final text = raw is String ? raw : '';
        if (replyComposer.text != text) replyComposer.text = text;
      }
      _restoringDraft = false;
      _draftGeneration++;
      _publicationPending = false;
      _localHistoryFrozen = false;
      _cloudOpenStarted = true;
      lastError = conflict
          ? StateError(
              'Some local drafts remain in the original project; existing cloud drafts were kept.',
            )
          : null;
      outbox.addListener(_cloudOutboxChanged);
      adopted = true;
      _cloudOutboxChanged();
      await _saveEnabled(enabled);
      await flushDrafts();
      outbox.start();
      return true;
    } finally {
      _publicationSwitching = false;
      if (!adopted) {
        _localHistoryFrozen = _localHistoryFrozen || outbox.hasRecordedHistory;
        outbox.dispose();
      }
      _notify();
    }
  }

  void _cloudOutboxChanged() {
    final outbox = _cloudOutbox;
    if (_state != null && outbox != null) {
      // Preserve this open view's own changes even if another opening later
      // folds canonical acknowledgements into its newer fetched snapshot.
      try {
        final acknowledged = outbox.overlay(
          _cloudBaseDocument ?? _state!.document,
          includePending: false,
        );
        _state = ProjectCommentsState(
          document: outbox.overlay(acknowledged),
          device: _state!.device,
        );
        _cloudBaseDocument = acknowledged;
        _cloudViewLimited = false;
      } on FormatException catch (error) {
        // A valid fetched discussion plus offline work can exceed portable view
        // limits. Keep both durable sources and the readable base; never throw
        // from a listener or silently drop the pending operation.
        lastError = error;
        _cloudViewLimited = true;
      }
      needsRecovery = needsRecovery || outbox.needsRecovery;
    }
    _notify();
  }

  void _cloudAuthChanged() {
    try {
      cloudReader!.operation.check();
    } catch (error) {
      _state = null;
      _cloudOutbox?.removeListener(_cloudOutboxChanged);
      _cloudOutbox?.dispose();
      _cloudOutbox = null;
      selectedThreadId = null;
      surface = CommentSurface.none;
      lastError = error;
      _notify();
    }
  }

  void setEnabled(bool value) {
    enabled = value;
    if (!value) {
      surface = CommentSurface.none;
      dismissDraft();
    }
    _notify();
    unawaited(_saveEnabled(value));
    unawaited(flushDrafts());
  }

  Future<void> _saveEnabled(bool value) async {
    try {
      await persistEnabled?.call(value);
    } catch (error) {
      lastError = error;
      _notify();
    }
  }

  void beginDraft(
    ProjectCommentAnchor anchor,
    ProjectCommentCreationContext context,
  ) {
    if (!enabled || !canPost) return;
    _captureDrafts();
    pendingAnchor = anchor;
    pendingContext = context;
    _pendingThreadId ??= const Uuid().v4();
    draftPinVisible = true;
    surface = CommentSurface.none;
    selectedThreadId = null;
    _draftChanged();
  }

  void openThread(String id) {
    final fromList = isListOpen;
    dismissDraft();
    _captureDrafts();
    selectedThreadId = id;
    _restoringDraft = true;
    final draft = _drafts[id];
    replyComposer.text = draft is Map && draft['text'] is String
        ? draft['text'] as String
        : '';
    _restoringDraft = false;
    final selected = selectedThread;
    surface = selected != null && !canLocateThread(selected) && !canReply
        ? CommentSurface.list
        : fromList ? CommentSurface.listAndThread : CommentSurface.thread;
    _notify();
  }

  void showList() {
    dismissDraft();
    surface = CommentSurface.list;
    _notify();
  }

  /// Wide layouts keep the list behind its conversation. Phones show only one
  /// surface, and retain their existing close behavior.
  void closeThread({bool keepList = false}) {
    if (keepList && surface == CommentSurface.listAndThread) {
      surface = CommentSurface.list;
      draftPinVisible = false;
      _notify();
      unawaited(flushDrafts());
    } else {
      closeSurface();
    }
  }

  void closeSurface() {
    surface = CommentSurface.none;
    dismissDraft();
    _notify();
    unawaited(flushDrafts());
  }

  void resumeDraft() {
    if (pendingAnchor != null && !draftPinVisible) {
      draftPinVisible = true;
      _notify();
    }
  }

  /// Leaving composition hides its preview. Only authored text keeps a target;
  /// an empty placement must not become the next comment's stale location.
  void dismissDraft() {
    if (_disposed) return;
    final discard = !posting && composer.text.trim().isEmpty &&
        (pendingAnchor != null || pendingContext != null);
    if (!draftPinVisible && !discard) return;
    draftPinVisible = false;
    if (discard) {
      pendingAnchor = null;
      pendingContext = null;
      _pendingThreadId = null;
    }
    _draftChanged();
  }

  Future<bool> post({bool reply = false}) async {
    if (reply ? !canReply : !canPost) return false;
    if (isCloud) return reply ? _postCloudReply() : _postCloud();
    final submittedInput = reply ? replyComposer : composer;
    if (submittedInput.value.composing.isValid &&
        !submittedInput.value.composing.isCollapsed) {
      return false;
    }
    final text = submittedInput.text;
    if (text.trim().isEmpty) return false;
    final parent = reply ? selectedThread : null;
    if (reply &&
        (parent == null || parent.status == ProjectCommentStatus.resolved)) {
      return false;
    }
    if (!reply && (pendingAnchor == null || pendingContext == null)) {
      return false;
    }
    final now = DateTime.now().toUtc();
    final messageId = const Uuid().v4();
    final threadId = reply ? parent!.id : _pendingThreadId!;
    // Freeze the submitted payload; a subsequent draft is independent.
    final anchor = pendingAnchor;
    final context = pendingContext;
    final success = await _change((current) {
      final message = ProjectCommentMessage(
        id: messageId,
        authorRef: authorRef,
        authorDisplaySnapshot: authorDisplaySnapshot,
        originalText: text,
        originalLanguage: originalLanguage,
        createdAtUtc: now,
      );
      final updated = [...current.document.threads];
      if (reply) {
        final index = updated.indexWhere((thread) => thread.id == threadId);
        if (index < 0 ||
            updated[index].isDeleted ||
            updated[index].status != ProjectCommentStatus.open) {
          throw StateError('The comment is unavailable or resolved.');
        }
        final thread = updated[index];
        updated[index] = ProjectCommentThread.fromJson({
          ...thread.toJson(),
          'version': thread.version + 1,
          'messages': [
            ...thread.messages.map((m) => m.toJson()),
            message.toJson(),
          ],
        });
      } else if (!updated.any((thread) => thread.id == threadId)) {
        updated.add(
          ProjectCommentThread(
            id: threadId,
            anchor: anchor!,
            creationContext: context!,
            creator: authorRef,
            createdAtUtc: now,
            messages: [message],
          ),
        );
      }
      return current.document.withThreads(updated);
    }, clearDraft: reply ? threadId : 'new');
    if (success && !_disposed) {
      final input = reply ? replyComposer : composer;
      // A reply can finish after the user switches to another conversation.
      // Its composer is independent even when it contains identical text.
      final sameDraft = (!reply || selectedThreadId == threadId) &&
          input.text == text;
      if (sameDraft) input.clear();
      if (!reply && pendingAnchor == anchor && pendingContext == context) {
        if (sameDraft) {
          pendingAnchor = null;
          pendingContext = null;
          _pendingThreadId = null;
          draftPinVisible = false;
        } else {
          _pendingThreadId = const Uuid().v4();
        }
      }
      if (!reply) openThread(threadId);
      unawaited(flushDrafts());
    }
    return success;
  }

  Future<bool> moveThread(String id, ProjectCommentAnchor anchor) async {
    final thread = threads.where((thread) => thread.id == id).firstOrNull;
    if (thread == null || !canMoveThread(thread)) return false;
    if (!isCloud) {
      return _change(
        (current) => current.document.withThreads(
          current.document.threads.map((currentThread) {
            if (currentThread.id != id) return currentThread;
            if (currentThread.isDeleted ||
                currentThread.version != thread.version) {
              throw StateError('The comment changed before it could move.');
            }
            return ProjectCommentThread.fromJson({
              ...currentThread.toJson(),
              'version': currentThread.version + 1,
              'locationAnchor': anchor.toJson(),
              'locationUnavailable': false,
            });
          }).toList(),
        ),
      );
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    _draftTimer?.cancel();
    _notify();
    try {
      await _cloudOutbox!.enqueueMove(thread, anchor);
      lastError = null;
      _cloudSaveFailed = false;
      return true;
    } catch (error) {
      lastError = error;
      _cloudSaveFailed = true;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }

  Future<bool> setResolved(String id, bool resolved) {
    if (isCloud) return _setCloudResolved(id, resolved);
    return _change((current) {
      return current.document.withThreads(
        current.document.threads.map((thread) {
          if (thread.id != id || thread.isDeleted) return thread;
          return ProjectCommentThread.fromJson({
            ...thread.toJson(),
            'version': thread.version + 1,
            'status': resolved ? 'resolved' : 'open',
            'resolvedBy': resolved ? authorRef : null,
            'resolvedAtUtc': resolved
                ? DateTime.now().toUtc().toIso8601String()
                : null,
          });
        }).toList(),
      );
    });
  }

  Future<bool> _setCloudResolved(String id, bool resolved) async {
    final thread = threads.where((t) => t.id == id).firstOrNull;
    if (thread == null || !canResolveThread(thread)) return false;
    if ((thread.status == ProjectCommentStatus.resolved) == resolved) {
      return true;
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    _draftTimer?.cancel();
    _notify();
    try {
      await _cloudOutbox!.enqueueResolution(thread, resolved);
      lastError = null;
      _cloudSaveFailed = false;
      return true;
    } catch (error) {
      lastError = error;
      _cloudSaveFailed = true;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }

  Future<bool> editMessage(
    String threadId,
    String messageId,
    String text, {
    bool delete = false,
  }) {
    if (isCloud) {
      return _editCloudMessage(threadId, messageId, text, delete: delete);
    }
    return _change((current) {
      return current.document.withThreads(
        current.document.threads.map((thread) {
          if (thread.id != threadId || thread.isDeleted) return thread;
          final messages = thread.messages.map((message) {
            if (message.id != messageId) return message;
            if (message.isDeleted ||
                !delete &&
                    (message.authorRef != authorRef ||
                        message.provenance != ProjectCommentProvenance.local)) {
              throw StateError('This comment cannot be edited.');
            }
            final now = DateTime.now().toUtc().toIso8601String();
            return ProjectCommentMessage.fromJson({
              ...message.toJson(),
              'version': message.version + 1,
              'originalText': delete ? '' : text,
              if (delete) 'deletedAtUtc': now else 'editedAtUtc': now,
            });
          }).toList();
          return ProjectCommentThread.fromJson({
            ...thread.toJson(),
            'version': thread.version + 1,
            'messages': messages.map((m) => m.toJson()).toList(),
            if (messages.every((m) => m.isDeleted))
              'deletedAtUtc': DateTime.now().toUtc().toIso8601String(),
          });
        }).toList(),
      );
    });
  }

  Future<bool> deleteThread(String threadId) async {
    final thread = threads.where((t) => t.id == threadId).firstOrNull;
    if (thread == null || !canDeleteThread(thread)) return false;
    if (!isCloud) {
      return _change(
        (current) => current.document.withThreads(
          current.document.threads.map((t) {
            if (t.id != threadId || t.isDeleted) return t;
            final now = DateTime.now().toUtc().toIso8601String();
            return ProjectCommentThread.fromJson({
              ...t.toJson(),
              'version': t.version + 1,
              'deletedAtUtc': now,
              'messages': t.messages
                  .map(
                    (m) => {
                      ...m.toJson(),
                      'version': m.version + (m.isDeleted ? 0 : 1),
                      'originalText': '',
                      'deletedAtUtc': m.toJson()['deletedAtUtc'] ?? now,
                    },
                  )
                  .toList(),
            });
          }).toList(),
        ),
      );
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    _notify();
    try {
      await _cloudOutbox!.enqueueThreadDeletion(thread);
      lastError = null;
      return true;
    } catch (error) {
      lastError = error;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }

  Future<bool> _editCloudMessage(
    String threadId,
    String messageId,
    String text, {
    required bool delete,
  }) async {
    final thread = threads.where((t) => t.id == threadId).firstOrNull;
    final message = thread?.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    if (thread == null ||
        message == null ||
        !canEditMessage(thread, message, delete: delete)) {
      return false;
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    _draftTimer?.cancel();
    _notify();
    try {
      final cancelled = await _cloudOutbox!.enqueueMessageChange(
        thread,
        message,
        text,
        delete: delete,
      );
      if (!_disposed && cancelled) {
        final root = thread.messages.first.id == message.id;
        final base = _cloudBaseDocument!;
        _cloudBaseDocument = base.withThreads([
          for (final t in base.threads)
            if (t.id != thread.id)
              t
            else if (!root)
              ProjectCommentThread.fromJson({
                ...t.toJson(),
                'messages': t.messages
                    .where((m) => m.id != message.id)
                    .map((m) => m.toJson())
                    .toList(),
              }),
        ]);
        if (root) {
          _drafts.remove(thread.id);
          _draftGeneration++;
          if (selectedThreadId == thread.id) {
            selectedThreadId = null;
            surface = isListOpen ? CommentSurface.list : CommentSurface.none;
            _restoringDraft = true;
            replyComposer.clear();
            _restoringDraft = false;
          }
        }
        _cloudOutboxChanged();
      }
      lastError = null;
      _cloudSaveFailed = false;
      return true;
    } catch (error) {
      lastError = error;
      _cloudSaveFailed = true;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }

  Future<bool> _change(
    ProjectCommentsDocument Function(ProjectCommentsState current) change, {
    String? clearDraft,
  }) async {
    if (isCloud || !canPost) return false;
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    lastError = null;
    _draftTimer?.cancel();
    _captureDrafts();
    final generation = _draftGeneration;
    _notify();
    try {
      var captureAllowed = false;
      final drafts = {..._drafts}..remove(clearDraft);
      final next = await store.update(directory, (current) {
        final base = current ?? _state!;
        final next = ProjectCommentsState(
          document: change(base),
          device: _deviceWithDrafts(base.device, drafts),
        );
        return captureAllowed ? captureLocalCommentChanges(base, next, authorRef) : next;
      }, beforeChange: () async {
        captureAllowed = await commentCaptureAllowed(accountId: commentCaptureAccount(authorRef));
      });
      if (!_disposed) {
        _state = next;
        if (clearDraft != null) _drafts.remove(clearDraft);
      }
      _savedDraftGeneration = generation;
      resumeCaptureDelivery();
      return true;
    } catch (error) {
      lastError = error;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
    }
  }

  void _captureDrafts() {
    final hasText = composer.text.trim().isNotEmpty;
    _drafts['new'] = {
      'text': composer.text,
      if (hasText && pendingAnchor != null) 'anchor': pendingAnchor!.toJson(),
      if (hasText && pendingContext != null) 'context': pendingContext!.toJson(),
    };
    if (selectedThreadId != null) {
      _drafts[selectedThreadId!] = {'text': replyComposer.text};
    }
  }

  Map<String, Object?> _deviceWithDrafts(
    Map<String, Object?> device,
    Map<String, Object?> drafts,
  ) => {
    ...device,
    'localHistorySource': true,
    'draftsByAuthor': {
      if (device['draftsByAuthor'] is Map)
        ...Map<String, Object?>.from(device['draftsByAuthor'] as Map),
      authorRef: drafts,
    },
  };

  void _draftChanged() {
    if (_restoringDraft ||
        _disposed ||
        isCloud && _cloudOutbox?.ready != true) {
      return;
    }
    _draftGeneration++;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(flushDrafts());
    });
    _notify();
  }

  Future<void> flushDrafts() async {
    _draftTimer?.cancel();
    await _writeSettled?.future;
    if (!ready || needsRecovery || _draftGeneration == _savedDraftGeneration) {
      return;
    }
    _captureDrafts();
    final drafts = {..._drafts};
    final generation = _draftGeneration;
    try {
      if (isCloud) {
        await _cloudOutbox?.saveDrafts(drafts);
        _savedDraftGeneration = generation;
        return;
      }
      final next = await store.update(directory, (current) {
        final base = current ?? _state!;
        return ProjectCommentsState(
          document: base.document,
          device: _deviceWithDrafts(base.device, drafts),
        );
      });
      if (!_disposed) {
        _state = next;
        _savedDraftGeneration = generation;
      }
    } catch (error) {
      lastError = error;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      _notify();
    }
  }

  Future<void> restoreRecovery() async {
    try {
      if (_cloudOutbox?.needsRecovery == true) {
        await _cloudOutbox!.restoreRecovery();
      } else {
        final restored = isCloud
            ? await cloudReader!.restoreRecovery()
            : await store.restoreRecovery(directory);
        if (_disposed) return;
        _state = restored;
        if (isCloud) _cloudBaseDocument = restored.document;
      }
      if (_disposed) return;
      needsRecovery = false;
      lastError = null;
      // Restoring a derived read cache must retain this device's durable posts.
      if (isCloud) _cloudOutboxChanged();
      // Recovery replaces saved data; keep the user's current unsent draft.
      await flushDrafts();
      _cloudOutbox?.start();
      _notify();
    } catch (error) {
      lastError = error;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    translations?.dispose();
    localCaptureDelivery?.close();
    cloudCaptureDelivery?.close();
    authorProfileUpdates?.removeListener(_notify);
    unawaited(flushDrafts());
    _disposed = true;
    _cloudOutbox?.removeListener(_cloudOutboxChanged);
    _cloudOutbox?.dispose();
    cloudReader?.operation.auth.removeListener(_cloudAuthChanged);
    cloudReader?.dispose();
    _draftTimer?.cancel();
    composer.dispose();
    replyComposer.dispose();
    super.dispose();
  }

  Future<bool> _postCloudReply() async {
    final parent = selectedThread, text = replyComposer.text;
    if (parent == null ||
        parent.isDeleted ||
        parent.status != ProjectCommentStatus.open ||
        text.trim().isEmpty ||
        replyComposer.value.composing.isValid &&
            !replyComposer.value.composing.isCollapsed) {
      return false;
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    _draftTimer?.cancel();
    _notify();
    try {
      final message = ProjectCommentMessage(
        id: const Uuid().v4(),
        authorRef: authorRef,
        authorDisplaySnapshot: authorDisplaySnapshot,
        originalText: text,
        originalLanguage: originalLanguage,
        createdAtUtc: DateTime.now().toUtc(),
      );
      // Check the complete visible view before acknowledging a durable reply.
      document.withThreads(
        document.threads
            .map(
              (thread) => thread.id == parent.id
                  ? ProjectCommentThread.fromJson({
                      ...thread.toJson(),
                      'messages': [
                        ...thread.messages.map((m) => m.toJson()),
                        message.toJson(),
                      ],
                    })
                  : thread,
            )
            .toList(),
      );
      await _cloudOutbox!.enqueueReply(parent, message);
      if (!_disposed) {
        if (selectedThreadId == parent.id) {
          if (replyComposer.text == text) replyComposer.clear();
        } else {
          // Switching threads during persistence must not clear another input.
          final draft = _drafts[parent.id];
          if (draft is Map && draft['text'] == text) _drafts.remove(parent.id);
        }
        lastError = null;
        _cloudSaveFailed = false;
      }
      return true;
    } catch (error) {
      lastError = error;
      _cloudSaveFailed = true;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }

  Future<bool> _postCloud() async {
    final text = composer.text;
    final anchor = pendingAnchor, context = pendingContext;
    if (text.trim().isEmpty ||
        anchor == null ||
        context == null ||
        composer.value.composing.isValid &&
            !composer.value.composing.isCollapsed) {
      return false;
    }
    posting = true;
    final settled = Completer<void>();
    _writeSettled = settled;
    final generation = _draftGeneration;
    _draftTimer?.cancel();
    _notify();
    try {
      final now = DateTime.now().toUtc(), id = _pendingThreadId!;
      final thread = ProjectCommentThread(
        id: id,
        memberRef: cloudReader!.target.projectId,
        anchor: anchor,
        creationContext: context,
        creator: authorRef,
        createdAtUtc: now,
        messages: [
          ProjectCommentMessage(
            id: const Uuid().v4(),
            authorRef: authorRef,
            authorDisplaySnapshot: authorDisplaySnapshot,
            originalText: text,
            originalLanguage: originalLanguage,
            createdAtUtc: now,
          ),
        ],
      );
      // Reject capacity/size excess before claiming a durable local post.
      document.withThreads([...document.threads, thread]);
      await _cloudOutbox!.enqueue(thread);
      if (!_disposed) {
        _savedDraftGeneration = generation;
        if (composer.text == text) {
          composer.clear();
          if (pendingAnchor == anchor && pendingContext == context) {
            pendingAnchor = null;
            pendingContext = null;
            _pendingThreadId = null;
            draftPinVisible = false;
          }
        } else {
          _pendingThreadId = const Uuid().v4();
        }
        openThread(id);
        lastError = null;
        _cloudSaveFailed = false;
      }
      return true;
    } catch (error) {
      lastError = error;
      _cloudSaveFailed = true;
      if (error is ProjectCommentsRecoveryRequired) needsRecovery = true;
      return false;
    } finally {
      posting = false;
      settled.complete();
      if (identical(_writeSettled, settled)) _writeSettled = null;
      _notify();
      if (!_disposed) unawaited(flushDrafts());
    }
  }
}
