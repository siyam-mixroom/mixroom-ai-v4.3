import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_import.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// A finite post-publication attempt, not a background sync service. Editors
/// register their live controller; closed projects use the same queue.
class ProjectCommentsPublicationHandoff {
  static final _editors = <String, _OpenComments>{};
  static final _attempts = <String, Future<void>>{};
  static String _path(Directory directory) =>
      p.normalize(directory.absolute.path);

  /// Freeze the already readable discussion for a music publication. No read
  /// request, delivery, repair or draft flush is initiated here. Call before
  /// taking the project file lock: a live controller may have a write in flight.
  static Future<ProjectCommentsPortableSnapshot> snapshotForPublication({
    required Directory directory,
    required CloudDownloadOperation operation,
    required Map<String, dynamic> project,
    DawProjectAccessContext? context,
    VoidCallback? onUnavailable,
  }) async {
    operation.check();
    final registered =
        _editors[_path(directory)] ??
        _editors.values
            .where(
              (entry) => _path(entry.controller.directory) == _path(directory),
            )
            .firstOrNull;
    final editor =
        registered != null &&
            identical(registered.auth, operation.auth) &&
            registered.generation == operation.generation
        ? registered
        : null;
    void check() {
      operation.check();
    }

    ProjectCommentsPortableSnapshot snapshot([
      ProjectCommentsDocument? document,
    ]) => ProjectCommentsPortableSnapshot(
      source: directory,
      document: document?.threads.isEmpty == true ? null : document,
      requireCurrent: check,
      sourceBinding: projectCommentsSourceBinding(project),
    );

    check();
    try {
      if (editor != null) {
        editor.requireCurrent();
        if (!editor.controller.ready) {
          throw const ProjectCommentsRecoveryRequired();
        }
        final live = await editor.controller.portableSnapshot();
        check();
        editor.requireCurrent();
        live.validateProject(project);
        // The immutable capture can outlive this editor while music publishes.
        return snapshot(live.document);
      }
      if ((project['cloudProjectId'] ?? project['cloud_project_id'] ?? '')
          .toString()
          .isNotEmpty) {
        final cached = await cachedCloudCommentsPortableSnapshot(
          source: directory,
          library: await ProjectManager.libraryDirectory(),
          project: project,
          operation: operation,
          context: context,
          allowUnboundLocalHistory: true,
        );
        return snapshot(cached.document);
      }
      final loaded = await const ProjectCommentsStore().readSnapshot(directory);
      check();
      if (loaded.needsRecovery) throw const ProjectCommentsRecoveryRequired();
      return snapshot(loaded.state?.document);
    } catch (_) {
      // An annotation failure must not turn a music save into a failed save.
      // An explicit null suppresses stale sidecar fallback; all originals and
      // canonical work remain untouched. Session/project failures still surface.
      check();
      onUnavailable?.call();
      return snapshot();
    }
  }

  /// A failed first bootstrap has no canonical history yet. Its independently
  /// authored local source remains usable offline; a fetched/staged discussion
  /// must always open through the ordinary cloud path instead.
  static Future<bool> hasUnstagedLocalSource({
    required AuthService auth,
    required Directory directory,
    required Map<String, dynamic> project,
    required ProjectCommentsService service,
  }) async {
    if (!service.enabled ||
        !auth.isSignedIn ||
        SharedCloudCachePaths.isManaged(directory) ||
        project['cloudAccountId'] != auth.signedInUser!.userId) {
      return false;
    }
    final operation = CloudDownloadOperation(auth);
    ProjectCommentsCloudOutbox? outbox;
    try {
      // Opening immediately after a library upload must not start a local
      // writer while that finite handoff is freezing the same source history.
      final inFlight =
          _attempts[jsonEncode([
            operation.accountId,
            operation.generation,
            _path(directory),
            project['projectId'] ?? project['project_id'],
            project['cloudProjectId'] ?? project['cloud_project_id'],
          ])];
      if (inFlight != null) await inFlight;
      operation.check();
      final local = await const ProjectCommentsStore().readSnapshot(directory);
      if (local.needsRecovery ||
          local.state == null ||
          !isLocalCommentHistorySource(local.state!)) {
        return false;
      }
      final state = local.state!;
      if (state.document.threads.isEmpty &&
          (state.device['draftsByAuthor'] is! Map ||
              (state.device['draftsByAuthor'] as Map).isEmpty)) {
        return false;
      }
      final reader = ProjectCommentsCloudReader(
        library: await ProjectManager.libraryDirectory(),
        operation: operation,
        target: CloudProjectCommentsTarget.fromProject(
          project,
          accountId: operation.accountId,
        ),
        service: service,
      );
      final cached = await reader.loadCached();
      if (cached.needsRecovery) return false;
      if (reader.binding == null) return true;
      outbox = ProjectCommentsCloudOutbox(reader);
      await outbox.load(prepareDirectory: false);
      return !outbox.needsRecovery &&
          !outbox.hasRecordedHistory &&
          !(state.document.threads.isEmpty &&
              outbox.hasDraftSource(state.document.documentId));
    } catch (_) {
      // A damaged canonical cache uses its existing recovery flow.
      return false;
    } finally {
      outbox?.dispose();
      operation.dispose();
    }
  }

  /// Reopen supplies request hints only. Fresh comment authorization remains
  /// mandatory before this private local source can enter a cloud journal.
  static Future<void> resumePendingAssociation({
    required AuthService auth,
    required Directory directory,
    required Map<String, dynamic> project,
    required ProjectCommentsService service,
  }) => afterPublication(
    auth: auth,
    sessionGeneration: auth.sessionGeneration,
    directory: directory,
    localProjectId: (project['projectId'] ?? project['project_id']) as String,
    publication: CloudProjectAccessItem.fromJson({
      'project_id': project['cloudProjectId'] ?? project['cloud_project_id'],
      'user_id': auth.signedInUser?.userId,
      'group_id': project['cloudGroupId'] ?? '',
      'workspace_id': project['cloudWorkspaceId'] ?? '',
      'organization_id': project['cloudOrganizationId'] ?? '',
      'member_kind': project['cloudMemberKind'] ?? 'original',
    }),
    service: service,
  );

  static VoidCallback register({
    required AuthService auth,
    required ProjectCommentsController controller,
    required ProjectCommentsService service,
    required VoidCallback requireCurrent,
  }) {
    final key = _path(controller.directory);
    final entry = _OpenComments(
      auth,
      auth.sessionGeneration,
      controller,
      service,
      requireCurrent,
    );
    _editors[key] = entry;
    return () {
      if (identical(_editors[key], entry)) _editors.remove(key);
      controller.retryPublicationHandoff = null;
    };
  }

  /// Call only after the existing publication and local acknowledgement win.
  /// Capture the session synchronously, before the music operation is disposed.
  static Future<void> afterPublication({
    required AuthService auth,
    required int sessionGeneration,
    required Directory directory,
    required String localProjectId,
    required CloudProjectAccessItem publication,
    ProjectCommentsService? service,
  }) {
    if (!auth.isSignedIn ||
        auth.sessionGeneration != sessionGeneration ||
        SharedCloudCachePaths.isManaged(directory)) {
      return Future.value();
    }
    final registered =
        _editors[_path(directory)] ??
        _editors.values
            .where(
              (entry) => _path(entry.controller.directory) == _path(directory),
            )
            .firstOrNull;
    final editor =
        registered != null &&
            identical(registered.auth, auth) &&
            registered.generation == sessionGeneration
        ? registered
        : null;
    final commentsService =
        service ?? editor?.service ?? ProjectCommentsService();
    final ownsService = service == null && editor == null;
    if (!commentsService.enabled) {
      if (ownsService) commentsService.close();
      return Future.value();
    }
    final account = auth.signedInUser!.userId;
    final key = jsonEncode([
      account,
      sessionGeneration,
      _path(directory),
      localProjectId,
      publication.projectId,
    ]);
    final active = _attempts[key];
    if (active != null) {
      if (ownsService) commentsService.close();
      return active;
    }
    final operation = CloudDownloadOperation(auth);
    final future =
        _run(
          directory,
          localProjectId,
          publication,
          operation,
          commentsService,
          editor,
        ).whenComplete(() {
          _attempts.remove(key);
          if (ownsService) commentsService.close();
        });
    _attempts[key] = future;
    if (editor != null) {
      editor.controller.retryPublicationHandoff = () => afterPublication(
        auth: auth,
        sessionGeneration: sessionGeneration,
        directory: directory,
        localProjectId: localProjectId,
        publication: publication,
        service: service,
      );
    }
    return future;
  }

  static Future<void> _run(
    Directory directory,
    String localId,
    CloudProjectAccessItem publication,
    CloudDownloadOperation operation,
    ProjectCommentsService service,
    _OpenComments? editor,
  ) async {
    ProjectCommentsCloudReader? reader;
    ProjectCommentsCloudOutbox? outbox;
    var adopted = false;
    try {
      // Owner publication still owns this queue until its finally block. Never
      // issue comment HTTP under publication or local project locks.
      await CloudProjectOperations.waitForIdle(
        operation.accountId,
        publication.projectId,
      );
      operation.check();
      editor?.requireCurrent();
      final project = await ProjectFileOperations.exclusive(
        directory,
        () async {
          operation.check();
          final current = await ProjectManager.readProjectJson(directory);
          if ((current['projectId'] ?? current['project_id']) != localId ||
              (current['cloudProjectId'] ?? current['cloud_project_id']) !=
                  publication.projectId ||
              current['cloudAccountId'] != operation.accountId ||
              '${current['cloudGroupId'] ?? ''}' != publication.groupId ||
              '${current['cloudWorkspaceId'] ?? ''}' !=
                  publication.workspaceId ||
              '${current['cloudOrganizationId'] ?? ''}' !=
                  publication.organizationId) {
            throw StateError(
              'The published comment project or account changed.',
            );
          }
          return current;
        },
      );
      if (editor?.controller.isCloud == true) {
        await editor!.controller.cloudReader!.acknowledgeOwnerAssociation(
          project,
          publication,
        );
        return;
      }
      final local = await const ProjectCommentsStore().readSnapshot(directory);
      if (local.needsRecovery) throw const ProjectCommentsRecoveryRequired();
      if (editor == null &&
          (local.state == null ||
              !isLocalCommentHistorySource(local.state!) ||
              local.state!.document.threads.isEmpty &&
                  (local.state!.device['draftsByAuthor'] is! Map ||
                      (local.state!.device['draftsByAuthor'] as Map)
                          .isEmpty))) {
        return;
      }
      final library = await ProjectManager.libraryDirectory();
      reader = ProjectCommentsCloudReader(
        library: library,
        operation: operation,
        target: CloudProjectCommentsTarget.fromProject(
          project,
          accountId: operation.accountId,
        ),
        service: service,
      );
      final cached = await reader.loadCached();
      if (cached.needsRecovery) throw const ProjectCommentsRecoveryRequired();
      if (editor == null && reader.binding != null) {
        outbox = ProjectCommentsCloudOutbox(reader);
        await outbox.load(prepareDirectory: false);
        if (outbox.needsRecovery) throw const ProjectCommentsRecoveryRequired();
        if ((outbox.hasCompletedHistory(local.state!.document.documentId) ||
                local.state!.document.threads.isEmpty &&
                    outbox.hasDraftSource(local.state!.document.documentId)) &&
            !outbox.hasPending) {
          return;
        }
        outbox.dispose();
        outbox = null;
      }
      editor?.controller.publicationHandoffPending();
      final fresh = await reader.fetchAndCache();
      operation.check();
      editor?.requireCurrent();
      if (editor != null) {
        final preference =
            'project_comments_visible_v1_${
            // Use exactly the existing cloud editor preference namespace.
            sha256.convert(utf8.encode('${operation.accountId}:${publication.projectId}'))}';
        final prefs = await SharedPreferences.getInstance();
        adopted = await editor.controller.adoptPublishedCloud(
          reader,
          fresh,
          localProjectId: localId,
          persistVisibility: (value) async {
            operation.check();
            if (!await prefs.setBool(preference, value)) {
              throw const FileSystemException(
                'Comment visibility could not be saved.',
              );
            }
          },
        );
      } else {
        outbox = ProjectCommentsCloudOutbox(reader);
        await outbox.load();
        if (outbox.needsRecovery) throw const ProjectCommentsRecoveryRequired();
        await outbox.prepareLocalHistory(
          directory,
          allowNew: true,
          localProjectId: localId,
        );
        final allDrafts = local.state!.device['draftsByAuthor'];
        final author = 'account:${operation.accountId}';
        if (allDrafts is Map && allDrafts[author] is Map) {
          await outbox.importLocalDrafts(
            local.state!.document.documentId,
            author,
            Map<String, Object?>.from(allDrafts[author] as Map),
          );
        }
        await outbox.drainEligible();
      }
    } catch (error) {
      // The music receipt and original local source remain the recovery record.
      editor?.controller.publicationHandoffPending(error);
    } finally {
      outbox?.dispose();
      if (!adopted) {
        reader?.dispose();
        operation.dispose();
      }
    }
  }
}

class _OpenComments {
  _OpenComments(
    this.auth,
    this.generation,
    this.controller,
    this.service,
    this.requireCurrent,
  );
  final AuthService auth;
  final int generation;
  final ProjectCommentsController controller;
  final ProjectCommentsService service;
  final VoidCallback requireCurrent;
}
