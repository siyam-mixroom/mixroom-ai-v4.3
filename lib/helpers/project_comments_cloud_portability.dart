import 'dart:io';

import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_import.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';

/// A library copy/export reads only retained account/member data. No incoming
/// refresh, queue drain, repair, or cloud association inferred from bundle text.
/// The caller retains/disposes [operation] after the whole copy/export finishes.
Future<ProjectCommentsPortableSnapshot> cachedCloudCommentsPortableSnapshot({
  required Directory source,
  required Directory library,
  required Map<String, dynamic> project,
  required CloudDownloadOperation operation,
  DawProjectAccessPolicy? access,
  DawProjectAccessContext? context,
  // Publication may carry the complete private source before first bootstrap.
  // Explicit independent copies/exports keep their existing reopen guard.
  bool allowUnboundLocalHistory = false,
}) async {
  void check() {
    operation.check();
    access?.requireCurrentSession();
    if (context != null &&
        (context.accountId != operation.accountId ||
            context.sessionGeneration != operation.generation)) {
      throw const ProjectAccessDenied('Project session changed.');
    }
  }

  check();
  final account = (project['cloudAccountId'] ?? '').toString();
  if (account.isNotEmpty && account != operation.accountId) {
    // Keep ordinary retained music workflows usable without reading another
    // account's discussion or trusting its downloaded annotation sidecar.
    return ProjectCommentsPortableSnapshot(
      source: source,
      document: null,
      requireCurrent: check,
      sourceBinding: projectCommentsSourceBinding(project),
    );
  }
  final target = CloudProjectCommentsTarget.fromProject(
    project,
    accountId: operation.accountId,
    access: access?.context ?? context,
  );
  // Only cache APIs are used. Disabled service makes accidental HTTP fail closed.
  final service = ProjectCommentsService(enabled: false);
  final reader = ProjectCommentsCloudReader(
    library: library,
    operation: operation,
    target: target,
    service: service,
  );
  ProjectCommentsCloudOutbox? outbox;
  try {
    final loaded = await reader.loadCached();
    check();
    if (loaded.needsRecovery) throw const ProjectCommentsRecoveryRequired();
    final binding = reader.binding;
    ProjectCommentsDocument? document;
    if (binding != null) {
      target.validate(binding, operation.accountId);
      outbox = ProjectCommentsCloudOutbox(reader);
      // loadCached checked regular directory boundaries; never create storage
      // merely to export a project with no journal yet.
      await outbox.load(prepareDirectory: false);
      if (outbox.needsRecovery) throw const ProjectCommentsRecoveryRequired();
      if (outbox.hasUnmaterializedHistory) {
        throw StateError(
          'Open this project to review its complete local comment history before exporting or copying.',
        );
      }
      document = outbox.overlay(
        loaded.state?.document ??
            ProjectCommentsDocument(documentId: binding.documentId),
      );
    }
    check();
    // A verified first upload may have committed before comment bootstrap could
    // stage its source. Never silently turn that eligible local history into an
    // empty canonical export. Downloaded portable sidecars remain ineligible.
    ProjectCommentsState? localState;
    var localNeedsRecovery = false;
    if (!SharedCloudCachePaths.isManaged(source)) {
      try {
        final local = await const ProjectCommentsStore().readSnapshot(source);
        localState = local.state;
        localNeedsRecovery = local.needsRecovery;
      } on FormatException {
        // An unreadable downloaded sidecar is not provenance. Canonical export
        // remains independent of it; original annotation bytes stay untouched.
      }
    }
    check();
    if (localState != null &&
        isLocalCommentHistorySource(localState) &&
        localState.document.threads.isNotEmpty &&
        localState.document.documentId != binding?.documentId &&
        (outbox == null ||
            !outbox.hasHistorySource(localState.document.documentId))) {
      if (allowUnboundLocalHistory && binding == null && !localNeedsRecovery) {
        return ProjectCommentsPortableSnapshot(
          source: source,
          document: localState.document,
          requireCurrent: check,
          sourceBinding: projectCommentsSourceBinding(project),
        );
      }
      throw StateError(
        'Open this project to finish its local comment history handoff before exporting or copying.',
      );
    }
    return ProjectCommentsPortableSnapshot(
      source: source,
      document: document == null
          ? null
          : portableProjectCommentsForMember(document, target.projectId),
      requireCurrent: check,
      sourceBinding: projectCommentsSourceBinding(project),
    );
  } finally {
    outbox?.dispose();
    service.close();
  }
}
