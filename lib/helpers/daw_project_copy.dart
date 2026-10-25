import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/models/project_comments.dart';

/// Independent ownership never writes family links back to the viewed source.
Future<Directory> saveIndependentDawProjectCopy({
  required Directory source,
  required DawProjectAccessPolicy access,
  required int maxProjects,
  required bool useCompatibleAudio,
  Directory? destinationRoot,
  String? cloudWorkspaceId,
  String? cloudOrganizationId,
  ProjectCommentsPortableSnapshot? commentsSnapshot,
}) => ProjectFileOperations.exclusive(source, () async {
  access.requireCurrentSession();
  if (!await ProjectManager.canCreateNew(maxProjects: maxProjects)) {
    throw StateError('Your local project limit has been reached.');
  }
  final sourceJson = await ProjectManager.readProjectJson(source);
  final sourceFingerprint = ProjectCompatibilityService.sourceFingerprint(
    sourceJson,
  );
  final currentCompatibility = await ProjectCompatibilityService.isCurrent(
    source,
  );
  if (useCompatibleAudio && !currentCompatibility) {
    throw StateError(
      'This project needs current compatible audio before it can be copied for editing.',
    );
  }
  if (useCompatibleAudio && commentsSnapshot?.document != null) {
    // Rendered rows can combine or replace source clips. Keep original context
    // readable without treating a coincidentally retained ID as an exact map.
    final snapshot = commentsSnapshot!;
    commentsSnapshot = ProjectCommentsPortableSnapshot(
      source: snapshot.source,
      document: snapshot.document!.withThreads(
        snapshot.document!.threads
            .map(
              (thread) => thread.anchor is ClipCommentAnchor
                  ? ProjectCommentThread.fromJson({
                      ...thread.toJson(),
                      'locationUnavailable': true,
                    })
                  : thread,
            )
            .toList(),
      ),
      requireCurrent: snapshot.requireCurrent,
      sourceBinding: snapshot.sourceBinding,
    );
  }
  Directory? destination;
  var committed = false;
  try {
    destination = await ProjectManager.duplicateProject(
      source,
      destinationRoot: destinationRoot,
      commentsSnapshot: commentsSnapshot,
    );
    access.requireCurrentSession();
    final identity = await ProjectManager.readProjectJson(destination);
    Map<String, dynamic> copy = identity;
    if (useCompatibleAudio) {
      final compatible = await ProjectCompatibilityService.resolveForOpen(
        projectDir: source,
        sourceProject: sourceJson,
        canHostExternalPlugins: false,
        hasPlugin: (_) => false,
      );
      if (!compatible.usingCompatibleAudio) {
        throw StateError(
          'This project needs current compatible audio before it can be copied for editing.',
        );
      }
      copy = compatible.projectState;
      final tracks = (copy['tracks'] as List? ?? []).whereType<Map>();
      final promoted =
          await ProjectCompatibilityService.promoteAudioForEditedCopy(
            sourceProjectDir: source,
            editedProjectDir: destination,
            audioFiles: [
              for (final track in tracks)
                ProjectCompatibilityService.resolveAudioFile(
                  source,
                  '${track['fileName']}',
                ),
            ],
          );
      for (final track in tracks) {
        final oldPath = p.normalize(
          ProjectCompatibilityService.resolveAudioFile(
            source,
            '${track['fileName']}',
          ).path,
        );
        final file = promoted[oldPath];
        if (file != null) {
          track['fileName'] = p.basename(file.path);
        }
        if (!await File(
          p.join(destination.path, 'audio', '${track['fileName']}'),
        ).exists()) {
          throw StateError('An asset required by this copy is missing.');
        }
      }
      copy.remove('compatibility');
    }
    for (final key in ['projectId', 'name', 'createdAt', 'lastOpenedAt']) {
      copy[key] = identity[key];
    }
    ProjectManager.stripCloudSyncMetadata(copy);
    if (cloudWorkspaceId?.isNotEmpty == true) {
      copy['cloudWorkspaceId'] = cloudWorkspaceId;
    }
    if (cloudOrganizationId?.isNotEmpty == true) {
      copy['cloudOrganizationId'] = cloudOrganizationId;
    }
    ProjectManager.stripFamilyMetadata(copy);
    copy.remove('bundledDemoAssetPath');
    copy.remove('project_id');
    copy.remove('undoHistory');
    for (final name in [
      '.mixroom_recovery',
      '.mixroom_undo',
      '.mixroom_versions',
    ]) {
      final stale = Directory(p.join(destination.path, name));
      if (await stale.exists()) await stale.delete(recursive: true);
    }
    final compatibilityDirectory = ProjectCompatibilityService.directoryFor(
      destination,
    );
    if (useCompatibleAudio || !currentCompatibility) {
      if (await compatibilityDirectory.exists()) {
        await compatibilityDirectory.delete(recursive: true);
      }
      if (!currentCompatibility) copy.remove('compatibility');
    } else {
      final projectionFile = ProjectCompatibilityService.projectionFileFor(
        destination,
      );
      if (await projectionFile.exists()) {
        final projection = Map<String, dynamic>.from(
          jsonDecode(await projectionFile.readAsString()) as Map,
        );
        ProjectManager.stripCloudSyncMetadata(projection);
        ProjectManager.stripFamilyMetadata(projection);
        projection.remove('bundledDemoAssetPath');
        projection.remove('undoHistory');
        for (final key in ['projectId', 'name', 'createdAt', 'lastOpenedAt']) {
          projection[key] = identity[key];
        }
        await ProjectCompatibilityService.writeCompatibleProjection(
          projectDir: destination,
          project: projection,
        );
        await ProjectCompatibilityService.rebaseForImportedProject(
          projectDir: destination,
          sourceProject: copy,
          strict: true,
        );
      }
    }
    if (ProjectCompatibilityService.sourceFingerprint(
          await ProjectManager.readProjectJson(source),
        ) !=
        sourceFingerprint) {
      throw StateError(
        'The source changed while preparing the copy. Please retry.',
      );
    }
    access.requireCurrentSession();
    await ProjectManager.writeProjectJson(
      destination,
      copy,
      requireWrite: access.requireCurrentSession,
    );
    final finalSnapshot = commentsSnapshot;
    if (finalSnapshot != null) {
      finalSnapshot.validateProject(
        await ProjectManager.readProjectJson(source),
      );
      finalSnapshot.validateFor(source);
    }
    committed = true;
    ProjectManager.notifyProjectLibraryChanged();
    return destination;
  } finally {
    if (!committed && destination != null && await destination.exists()) {
      await destination.delete(recursive: true);
      ProjectManager.notifyProjectLibraryChanged();
    }
  }
});
