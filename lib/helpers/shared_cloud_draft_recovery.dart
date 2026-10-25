import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';

/// Private recovery is not an editable library project and consumes no copy slot.
/// A completed snapshot survives cache removal until explicitly recovered/removed.
class SharedCloudDraftSnapshot {
  const SharedCloudDraftSnapshot(this.directory, this.name, this.createdAt);
  final Directory directory;
  final String name;
  final DateTime createdAt;
}

class SharedCloudDraftRecovery {
  static Future<List<SharedCloudDraftSnapshot>> orphaned(
    Directory library, String account, {required void Function() requireCurrent}
  ) async {
    final root = Directory(p.join(SharedCloudCachePaths.accountRoot(library, account).path, '.draft_recovery_v1'));
    if (!await root.exists()) return [];
    final result = <SharedCloudDraftSnapshot>[];
    final store = SharedCloudCacheStore(library);
    await for (final entry in root.list(followLinks: false)) {
      requireCurrent();
      if (entry is! Directory) continue;
      try {
        final raw = decodeProjectLibraryMetadata(await File(p.join(entry.path, '.draft.json')).readAsString(), library);
        if (raw is! Map || raw['version'] != 1) continue;
        final record = SharedCloudCacheRecord.parse(raw['cache']);
        final created = DateTime.tryParse('${raw['created_at']}');
        if (created == null || record.verified.accountId != account ||
            !SharedCloudCachePaths.belongsToAccount(record.directory, account) ||
            !p.equals(record.directory.parent.absolute.path, root.parent.absolute.path)) {
          continue;
        }
        try {
          final current = await store.readFor(record.directory, account);
          if (current.key == record.key) continue;
        } on CloudDownloadException { /* The old binding is no longer usable. */ }
        final json = await ProjectManager.readProjectJson(entry);
        if (!record.matchesDocument(json, requireFingerprint: false)) continue;
        result.add(SharedCloudDraftSnapshot(entry, '${json['name'] ?? 'Device draft'}', created));
      } on FormatException { /* Incomplete/corrupt snapshots grant nothing. */ }
        on FileSystemException { /* One unreadable snapshot does not hide others. */ }
        on CloudDownloadException { /* Invalid retained provenance. */ }
    }
    requireCurrent();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }
  static Future<Directory> preserve(
    SharedCloudCacheRecord record, {
    Map<String, dynamic>? state,
    void Function()? requireCurrent,
  }) => ProjectFileOperations.exclusive(record.directory, () async {
    requireCurrent?.call();
    final original = await ProjectManager.readProjectJson(record.directory);
    if (!record.matchesDocument(original, requireFingerprint: false)) {
      throw StateError('The draft association changed. Its files are kept.');
    }
    final before = await cloudProjectAssetsFingerprint(
      record.directory,
      includeCompatibility: true,
    );
    final library = record.directory.parent.parent.parent;
    final root = Directory(
      p.join(
        SharedCloudCachePaths.accountRoot(
          library,
          record.verified.accountId,
        ).path,
        '.draft_recovery_v1',
      ),
    );
    final output = Directory(p.join(root.path, const Uuid().v4()));
    var committed = false;
    try {
      await output.create(recursive: true);
      var count = 1, bytes = 0;
      for (final folder in [
        'audio',
        ProjectCompatibilityService.directoryName,
      ]) {
        final source = Directory(p.join(record.directory.path, folder));
        if (!await source.exists()) continue;
        await for (final entry in source.list(
          recursive: true,
          followLinks: false,
        )) {
          requireCurrent?.call();
          if (entry is Link) {
            throw const FormatException('Linked recovery asset');
          }
          if (entry is! File) continue;
          count++;
          bytes += await entry.length();
          if (count > ProjectBundleLimits.entries ||
              bytes > ProjectBundleLimits.extractedBytes) {
            throw StateError(
              'The draft exceeds safe recovery limits. Its files are kept.',
            );
          }
          final target = File(
            p.join(
              output.path,
              p.relative(entry.path, from: record.directory.path),
            ),
          );
          await target.parent.create(recursive: true);
          final hash = await sha256.bind(entry.openRead()).first;
          await entry.copy(target.path);
          if (hash != await sha256.bind(target.openRead()).first ||
              hash != await sha256.bind(entry.openRead()).first) {
            throw StateError(
              'Draft assets changed while preserving work. Retry.',
            );
          }
        }
      }
      if (before !=
              await cloudProjectAssetsFingerprint(
                record.directory,
                includeCompatibility: true,
              ) ||
          jsonEncode(original) !=
              jsonEncode(
                await ProjectManager.readProjectJson(record.directory),
              )) {
        throw StateError('The draft changed while preserving work. Retry.');
      }
      final document = Map<String, dynamic>.from(state ?? original);
      if (!record.matchesDocument(document, requireFingerprint: false)) {
        throw StateError('The draft state does not match this cache.');
      }
      await File(p.join(output.path, 'project.json'))
          .writeAsString(jsonEncode(document), flush: true);
      requireCurrent?.call();
      await File(p.join(output.path, '.draft.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'cache': record.toJson(),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }),
        flush: true,
      );
      committed = true;
      return output;
    } finally {
      if (!committed && await output.exists()) {
        await output.delete(recursive: true);
      }
    }
  });

  static Future<Directory?> latest(SharedCloudCacheRecord cache) async {
    final root = Directory(
      p.join(cache.directory.parent.path, '.draft_recovery_v1'),
    );
    if (!await root.exists()) return null;
    Directory? latest;
    DateTime? newest;
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory) continue;
      final marker = File(p.join(entry.path, '.draft.json'));
      if (!await marker.exists()) {
        continue; // An incomplete snapshot grants nothing.
      }
      final value = decodeProjectLibraryMetadata(await marker.readAsString(), cache.directory.parent.parent.parent);
      if (value is! Map || value['version'] != 1) {
        throw const FormatException('Invalid draft recovery');
      }
      final record = SharedCloudCacheRecord.parse(value['cache']);
      final created = DateTime.tryParse('${value['created_at']}');
      if (created == null) {
        throw const FormatException('Invalid draft recovery time');
      }
      if (record.key != cache.key) continue;
      if (newest == null || created.isAfter(newest)) {
        newest = created;
        latest = entry;
      }
    }
    return latest;
  }

  static Future<Directory> recoverCopy(
    Directory snapshot, {
    required String accountId,
    required int maxProjects,
    required void Function() requireCurrent,
    ProjectCommentsPortableSnapshot? commentsSnapshot,
    CloudDownloadOperation? commentsOperation,
    String? cloudWorkspaceId,
    String? cloudOrganizationId,
  }) async {
    requireCurrent();
    final descriptor = decodeProjectLibraryMetadata(
      await File(p.join(snapshot.path, '.draft.json')).readAsString(),
      await ProjectManager.libraryDirectory(),
    );
    if (descriptor is! Map || descriptor['version'] != 1) {
      throw const FormatException('Invalid recovery');
    }
    final record = SharedCloudCacheRecord.parse(descriptor['cache']);
    final expectedRoot = p.join(
      record.directory.parent.path,
      '.draft_recovery_v1',
    );
    if (record.verified.accountId != accountId ||
        !p.equals(snapshot.parent.absolute.path, expectedRoot)) {
      throw const ProjectAccessDenied(
        'This recovery belongs to another account.',
      );
    }
    if (!await ProjectManager.canCreateNew(maxProjects: maxProjects)) {
      throw StateError('Your local project limit has been reached.');
    }
    if (commentsSnapshot == null && commentsOperation != null) {
      commentsSnapshot = await cachedCloudCommentsPortableSnapshot(source: snapshot,
        library: await ProjectManager.libraryDirectory(), project: await ProjectManager.readProjectJson(snapshot),
        operation: commentsOperation, context: record.context(commentsOperation.auth));
    }
    // Duplication strips managed-source metadata and history without touching it.
    final copy = await ProjectManager.duplicateProject(snapshot, commentsSnapshot: commentsSnapshot,
      cloudWorkspaceId: cloudWorkspaceId, cloudOrganizationId: cloudOrganizationId);
    try {
      requireCurrent();
      final descriptorCopy = File(p.join(copy.path, '.draft.json'));
      if (await descriptorCopy.exists()) await descriptorCopy.delete();
      return copy;
    } catch (_) {
      await copy.delete(recursive: true);
      rethrow;
    }
  }

  static Directory _replacementRoot(SharedCloudCacheRecord record) => Directory(
    p.join(
      record.directory.parent.path,
      '.draft_recovery_v1',
      '.replace_${sha256.convert(utf8.encode(record.key)).toString()}',
    ),
  );

  /// Explicitly replace one selected cache with an independent recovered draft.
  /// The candidate is staged outside the library; no additional slot is needed.
  static Future<({Directory directory, bool cleanupPending})>
  recoverReplacingCache(
    Directory snapshot, {
    required SharedCloudCacheRecord record,
    required SharedCloudCacheStore store,
    required int maxProjects,
    required void Function() requireCurrent,
    CloudDownloadOperation? commentsOperation,
  }) async {
    final release = await CloudProjectOperations.acquire(
      record.verified.accountId,
      record.verified.projectId,
    );
    final operation = _replacementRoot(record);
    Directory? target;
    var committed = false;
    try {
      requireCurrent();
      await recoverReplacement(record, store, requireCurrent: requireCurrent);
      final current = await store.readFor(
        record.directory,
        record.verified.accountId,
      );
      if (jsonEncode(current.toJson()) != jsonEncode(record.toJson())) {
        throw StateError('The cache changed. Confirm recovery again.');
      }
      // Retain the current draft as well as the selected older recovery.
      await preserve(record, requireCurrent: requireCurrent);
      final sourceJson = await ProjectManager.readProjectJson(record.directory);
      final assets = await cloudProjectAssetsFingerprint(
        record.directory,
        includeCompatibility: true,
      );
      final descriptor = jsonDecode(
        await File(p.join(snapshot.path, '.draft.json')).readAsString(),
      );
      if (descriptor is! Map ||
          descriptor['version'] != 1 ||
          SharedCloudCacheRecord.parse(descriptor['cache']).key != record.key ||
          !p.equals(
            snapshot.parent.absolute.path,
            p.join(record.directory.parent.path, '.draft_recovery_v1'),
          )) {
        throw const FormatException('Invalid draft recovery');
      }
      final stage = await ProjectManager.duplicateProject(
        snapshot,
        destinationRoot: Directory(p.join(operation.path, 'candidate')),
        commentsSnapshot: commentsOperation == null ? null : await cachedCloudCommentsPortableSnapshot(
          source: snapshot, library: await ProjectManager.libraryDirectory(), project: await ProjectManager.readProjectJson(snapshot),
          operation: commentsOperation, context: record.context(commentsOperation.auth)),
      );
      await File(p.join(stage.path, '.draft.json')).delete();
      final copyJson = await ProjectManager.readProjectJson(stage);
      target = await ProjectManager.reserveProjectDirectory(
        name: copyJson['name'] as String,
      );
      copyJson['name'] = p.basename(target.path);
      await ProjectManager.writeProjectJson(stage, copyJson);
      final projection = ProjectCompatibilityService.projectionFileFor(stage);
      if (await projection.exists()) {
        final json = Map<String, dynamic>.from(
          jsonDecode(await projection.readAsString()),
        );
        json['name'] = copyJson['name'];
        await ProjectCompatibilityService.writeCompatibleProjection(
          projectDir: stage,
          project: json,
        );
      }
      await ProjectFileOperations.exclusive(record.directory, () async {
        requireCurrent();
        final now = await store.readFor(
          record.directory,
          record.verified.accountId,
        );
        if (jsonEncode(now.toJson()) != jsonEncode(record.toJson()) ||
            jsonEncode(
                  await ProjectManager.readProjectJson(record.directory),
                ) !=
                jsonEncode(sourceJson) ||
            assets !=
                await cloudProjectAssetsFingerprint(
                  record.directory,
                  includeCompatibility: true,
                )) {
          throw StateError('The device draft changed. Its files are kept.');
        }
        if ((await ProjectManager.listProjects()).length > maxProjects) {
          throw StateError(
            'Remove another device project before recovering this draft.',
          );
        }
        await File(p.join(operation.path, '.replacement.json')).writeAsString(
          jsonEncode({
            'version': 1,
            'cache': record.toJson(),
            'target': target!.absolute.path,
            'copy_id': copyJson['projectId'],
          }),
          flush: true,
        );
        requireCurrent();
        await record.directory.rename(p.join(operation.path, 'cache'));
        requireCurrent();
        await target!
            .delete(); // Only the empty destination owned by this operation.
        requireCurrent();
        await stage.rename(target!.path);
        committed = true;
      });
      // A bookkeeping/cleanup failure cannot turn a committed copy into failure.
      try {
        requireCurrent();
        await recoverReplacement(record, store, requireCurrent: requireCurrent);
        return (directory: target, cleanupPending: false);
      } catch (_) {
        return (directory: target, cleanupPending: true);
      }
    } catch (_) {
      if (!committed) {
        // Restore only through the durable marker. An uncertain state is retained.
        await recoverReplacement(record, store, requireCurrent: requireCurrent);
        if (await operation.exists()) await operation.delete(recursive: true);
        if (target != null &&
            await target.exists() &&
            !await File(p.join(target.path, 'project.json')).exists()) {
          await target.delete();
        }
      }
      rethrow;
    } finally {
      release();
    }
  }

  /// Called before missing bindings are retired and before library enumeration.
  /// A completed destination wins; otherwise the exact old cache is restored.
  static Future<void> recoverReplacement(
    SharedCloudCacheRecord record,
    SharedCloudCacheStore store, {
    required void Function() requireCurrent,
  }) => ProjectFileOperations.exclusive(record.directory, () async {
    final operation = _replacementRoot(record);
    final marker = File(p.join(operation.path, '.replacement.json'));
    if (!await marker.exists()) return;
    requireCurrent();
    final raw = decodeProjectLibraryMetadata(await marker.readAsString(), store.library);
    if (raw is! Map ||
        raw['version'] != 1 ||
        raw['target'] is! String ||
        raw['copy_id'] is! String ||
        (raw['copy_id'] as String).isEmpty) {
      throw const FormatException('Invalid draft replacement. Files are kept.');
    }
    final prior = SharedCloudCacheRecord.parse(raw['cache']);
    final target = Directory(raw['target']);
    if (prior.key != record.key ||
        prior.localProjectId != record.localProjectId ||
        prior.verified.revision != record.verified.revision ||
        prior.verified.effectiveOwnerId != record.verified.effectiveOwnerId ||
        !p.equals(
          prior.directory.absolute.path,
          record.directory.absolute.path,
        ) ||
        !p.equals(target.absolute.parent.path, store.library.absolute.path)) {
      throw const FormatException(
        'Draft replacement binding changed. Files are kept.',
      );
    }
    final backup = Directory(p.join(operation.path, 'cache'));
    final targetJson = File(p.join(target.path, 'project.json'));
    if (await targetJson.exists()) {
      final copy = await ProjectManager.readProjectJson(target);
      if (copy['projectId'] != raw['copy_id'] ||
          copy['cloudGroupId'] != null ||
          copy['cloudProjectId'] != null ||
          await record.directory.exists()) {
        throw const FormatException(
          'Draft replacement outcome is uncertain. Files are kept.',
        );
      }
      if (await backup.exists() &&
          !record.matchesDocument(
            await ProjectManager.readProjectJson(backup),
            requireFingerprint: false,
          )) {
        throw const FormatException('Draft backup changed. Files are kept.');
      }
      requireCurrent();
      // Leave the marker and binding until unused data is removed, so partial
      // cleanup can retry without touching the winning independent project.
      for (final unused in [
        backup,
        Directory(p.join(operation.path, 'candidate')),
      ]) {
        if (await unused.exists()) await unused.delete(recursive: true);
      }
      requireCurrent();
      await store.removeDeleted(record.directory, record.verified.accountId);
    } else {
      if (await backup.exists()) {
        if (await record.directory.exists() ||
            !record.matchesDocument(
              await ProjectManager.readProjectJson(backup),
              requireFingerprint: false,
            )) {
          throw const FormatException(
            'Draft restore is uncertain. Files are kept.',
          );
        }
        requireCurrent();
        await backup.rename(record.directory.path);
      } else if (!await record.directory.exists()) {
        throw const FormatException(
          'Draft replacement is incomplete. Files are kept.',
        );
      }
      if (await target.exists()) {
        // Refuse to delete any unexpected file that appeared in the reservation.
        if (await target.list().isEmpty) {
          await target.delete();
        } else {
          throw const FormatException(
            'Draft destination changed. Files are kept.',
          );
        }
      }
    }
    requireCurrent();
    await operation.delete(recursive: true);
  });
}
