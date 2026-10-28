import 'dart:io';

import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';

enum ProjectAccountMismatch { project, pendingPublication }

String accountMismatchCopyError(Object error) =>
    error is StateError &&
        error.message == 'Your local project limit has been reached.'
    ? 'Your local project limit has been reached.'
    : 'The copy could not be saved. Your original project is unchanged.';

class _MismatchCommentsSnapshot extends ProjectCommentsPortableSnapshot {
  _MismatchCommentsSnapshot({
    required super.source,
    required super.requireCurrent,
    required Map<String, dynamic> project,
  }) : _libraryAccount = project['libraryAccountId'],
       _cloudAccountAlias = project['cloud_account_id'],
       super(
         document: null,
         sourceBinding: projectCommentsSourceBinding(project),
       );

  final Object? _libraryAccount;
  final Object? _cloudAccountAlias;

  @override
  void validateProject(Map<String, dynamic> project) {
    super.validateProject(project);
    if (project['libraryAccountId'] != _libraryAccount ||
        project['cloud_account_id'] != _cloudAccountAlias) {
      throw StateError('The project account changed. Please try again.');
    }
  }
}

/// Metadata and retained journals are hints for presentation, never grants.
Future<ProjectAccountMismatch?> projectAccountMismatch({
  required Directory directory,
  required Map<String, dynamic> project,
  required String accountId,
  bool verifiedSharedAccess = false,
}) async {
  if (accountId.isEmpty ||
      verifiedSharedAccess ||
      SharedCloudCachePaths.isManaged(directory)) {
    return null;
  }
  for (final key in [
    'libraryAccountId',
    'cloudAccountId',
    'cloud_account_id',
  ]) {
    final value = project[key];
    if (value is String && value.trim().isNotEmpty && value != accountId) {
      return ProjectAccountMismatch.project;
    }
  }
  if (await OwnerCloudPublication.hasCreationIntentFor(
    directory,
    otherThanAccount: accountId,
    requireKnownAccount: true,
  )) {
    return ProjectAccountMismatch.pendingPublication;
  }
  return null;
}

/// Deliberately omit another account's discussion, including local sidecars.
Future<Directory> copyAccountMismatchProject({
  required Directory source,
  required CloudDownloadOperation operation,
  required int maxProjects,
}) async {
  operation.check();
  final project = await ProjectManager.readProjectJson(source);
  if (await projectAccountMismatch(
        directory: source,
        project: project,
        accountId: operation.accountId,
      ) ==
      null) {
    throw StateError('The project account changed. Please try again.');
  }
  operation.check();
  final access = DawProjectAccessPolicy.local();
  try {
    return await saveIndependentDawProjectCopy(
      source: source,
      access: access,
      maxProjects: maxProjects,
      useCompatibleAudio: false,
      commentsSnapshot: _MismatchCommentsSnapshot(
        source: source,
        requireCurrent: operation.check,
        project: project,
      ),
    );
  } finally {
    access.dispose();
  }
}
