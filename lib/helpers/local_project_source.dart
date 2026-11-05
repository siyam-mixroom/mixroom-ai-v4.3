import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';

const localProjectUnavailableMessage =
    'This device copy is unavailable. Refresh your library and try again.';

/// Refresh a menu's captured reference after saves/renames, never by its name.
/// Reading a recovery snapshot here would silently publish recovered content.
Future<({ProjectMeta meta, Map<String, dynamic> project})>
resolveLocalProjectSource({
  required ProjectMeta reference,
  required CloudDownloadOperation operation,
}) async {
  var directory = reference.dir;
  final referenceAccount = reference.libraryAccountId ?? reference.cloudAccountId;
  try {
    if (reference.projectId.isEmpty ||
        (referenceAccount != null &&
            referenceAccount.isNotEmpty &&
            referenceAccount != operation.accountId) ||
        SharedCloudCachePaths.isManaged(directory)) {
      throw const FileSystemException(localProjectUnavailableMessage);
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      await ProjectFileOperations.waitForBackgroundSave(directory);
      operation.check();
      final release = await CloudProjectOperations.acquire(
        'legacy-publication',
        p.normalize(directory.absolute.path),
      );
      try {
        operation.check();
        final candidates = (await ProjectManager.listProjects())
            .where(
              (item) =>
                  item.projectId == reference.projectId &&
                  !SharedCloudCachePaths.isManaged(item.dir) &&
                  (item.libraryAccountId == operation.accountId ||
                      !ProjectManager.accountLibraryEnabled &&
                          item.libraryAccountId == null),
            )
            .toList();
        operation.check();
        if (candidates.length != 1) {
          throw const FileSystemException(localProjectUnavailableMessage);
        }
        final meta = candidates.single;
        if (!p.equals(directory.absolute.path, meta.dir.absolute.path)) {
          directory = meta.dir;
          continue; // Release the old lease before acquiring the moved one.
        }
        final project = await ProjectFileOperations.exclusive(
          directory,
          () async {
            operation.check();
            final source = await ProjectManager.readProjectJson(directory);
            operation.check();
            final owner =
                source['libraryAccountId'] ??
                source['cloudAccountId'] ??
                source['cloud_account_id'];
            if ((source['projectId'] ?? source['project_id']) !=
                    reference.projectId ||
                (ProjectManager.accountLibraryEnabled || owner != null) &&
                    owner != operation.accountId) {
              throw const FileSystemException(localProjectUnavailableMessage);
            }
            return source;
          },
        );
        return (meta: meta, project: project);
      } finally {
        release();
      }
    }
    throw const FileSystemException(localProjectUnavailableMessage);
  } on FileSystemException {
    operation.check();
    throw const CloudDownloadException(
      'LOCAL_PROJECT_UNAVAILABLE',
      localProjectUnavailableMessage,
    );
  } on FormatException {
    operation.check();
    throw const CloudDownloadException(
      'LOCAL_PROJECT_UNAVAILABLE',
      localProjectUnavailableMessage,
    );
  }
}
