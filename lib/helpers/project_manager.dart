import 'package:mixroom/helpers/cloud_project_audio_encoding.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
/*
class ProjectManager = logic for a creating/saving a project
class ProjectBundle = export; define format for sharing projects
class ProjectBundleImport = import; opening the zipped project

Export usage:
final path = await ProjectBundle.exportMixroomBundle(
  projectDir: _projectDir,
  audioMode: BundleAudioMode.flacLossless, // or preserveAsIs
);

Import usage:
final newDir = await ProjectBundleImport.importMixroomBundle(
  bundleFile: File(pickedPath),
  audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
);

*/

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:archive/archive_io.dart';
import 'package:mixroom/ffmpeg/ffmpeg.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_undo_history_store.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_library_paths.dart';
import 'package:mixroom/helpers/cloud_publication_provenance.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';

class ProjectRenameCancelled implements Exception {
  const ProjectRenameCancelled();
}

class ProjectMeta {
  final Directory dir;
  final String name;
  final String projectId;
  final String? cloudProjectId;
  final String? cloudAccountId;
  final String? libraryAccountId;
  final String? cloudGroupId;
  final String? cloudWorkspaceId;
  final String? cloudOrganizationId;
  final int? cloudDocumentRevision;
  final String? cloudSourceFingerprint;
  final String? cloudPublishedName;
  final String sourceFingerprint;
  final DateTime createdAt;
  final DateTime lastOpenedAt;
  final String? bundledDemoAssetPath;
  final String? familyId;
  final String? mixKind;
  final String? forkedFromProjectId;

  ProjectMeta({
    required this.dir,
    required this.name,
    required this.projectId,
    this.cloudProjectId,
    this.cloudAccountId,
    this.libraryAccountId,
    this.cloudGroupId,
    this.cloudWorkspaceId,
    this.cloudOrganizationId,
    this.cloudDocumentRevision,
    this.cloudSourceFingerprint,
    this.cloudPublishedName,
    this.sourceFingerprint = '',
    required this.createdAt,
    required this.lastOpenedAt,
    this.bundledDemoAssetPath,
    this.familyId,
    this.mixKind,
    this.forkedFromProjectId,
  });
}

enum ProjectCloudFreshness {
  synced,
  localChanges,
  cloudAhead,
  diverged,
  linkedUnknown,
}

ProjectCloudFreshness resolveProjectCloudFreshness({
  required ProjectMeta project,
  required bool cloudStatusAvailable,
  int? latestCloudRevision,
}) {
  final syncedFingerprint = (project.cloudSourceFingerprint ?? '').trim();
  final hasLocalChanges =
      (syncedFingerprint.isNotEmpty && project.sourceFingerprint.isNotEmpty &&
          syncedFingerprint != project.sourceFingerprint) ||
      (project.cloudPublishedName != null && project.cloudPublishedName != project.name);
  if (!cloudStatusAvailable) return ProjectCloudFreshness.linkedUnknown;
  final cloudAhead =
      latestCloudRevision != null &&
      (project.cloudDocumentRevision == null ||
          latestCloudRevision != project.cloudDocumentRevision);
  if (syncedFingerprint.isEmpty) {
    if (cloudAhead) return ProjectCloudFreshness.cloudAhead;
    return ProjectCloudFreshness.linkedUnknown;
  }
  if (cloudAhead && hasLocalChanges) return ProjectCloudFreshness.diverged;
  if (cloudAhead) return ProjectCloudFreshness.cloudAhead;
  if (hasLocalChanges) return ProjectCloudFreshness.localChanges;
  return ProjectCloudFreshness.synced;
}

class BundledDemoProjectAsset {
  final String assetPath;
  final String name;

  const BundledDemoProjectAsset({required this.assetPath, required this.name});
}

class BundledDemoProjectPreviewRow {
  const BundledDemoProjectPreviewRow({
    required this.rowId,
    required this.name,
    required this.iconId,
    required this.kind,
    required this.color,
  });

  final int rowId;
  final String name;
  final int iconId;
  final String kind;
  final int color;
}

class BundledDemoProjectPreviewClip {
  const BundledDemoProjectPreviewClip({
    required this.label,
    required this.rowId,
    required this.rowIndex,
    required this.offsetSeconds,
    required this.durationSeconds,
    required this.waveformPeaks,
  });

  final String label;
  final int rowId;
  final int rowIndex;
  final double offsetSeconds;
  final double durationSeconds;
  final List<double> waveformPeaks;
}

class BundledDemoProjectPreview {
  const BundledDemoProjectPreview({
    required this.name,
    required this.tempoBpm,
    required this.rows,
    required this.clips,
  });

  final String name;
  final double tempoBpm;
  final List<BundledDemoProjectPreviewRow> rows;
  final List<BundledDemoProjectPreviewClip> clips;
}

class ProjectManager {
  static const int maxProjects = 10000;
  static const int maxFreeProjects = 10;
  static const String _bundledDemoAssetPrefix = 'assets/demo_projects/';
  static const String _bundledDemoDismissedStateFileName =
      '.bundled_demo_dismissed_v1.json';
  static final ValueNotifier<int> projectLibraryRevision = ValueNotifier<int>(
    0,
  );
  static final ValueNotifier<Set<String>> cloudProjectSyncInFlight =
      ValueNotifier<Set<String>>(const <String>{});
  static final Map<String, int> _cloudProjectSyncActivityCounts =
      <String, int>{};
  static final Map<String, Future<BundledDemoProjectPreview?>>
  _bundledDemoPreviewCache = <String, Future<BundledDemoProjectPreview?>>{};
  static Directory? _rootDirectoryOverrideForTesting;
  static String? Function()? _libraryAccount;
  static Future<Directory>? _libraryRoot;

  /// Bind once at app startup. Tests and file utilities may use an unscoped root.
  static void bindLibraryAccount(String? Function() account) {
    _libraryAccount = account;
  }

  static String? get libraryAccountId => _libraryAccount?.call();
  static bool get accountLibraryEnabled => _libraryAccount != null;

  @visibleForTesting
  static void setRootDirectoryForTesting(Directory? directory) {
    _rootDirectoryOverrideForTesting = directory;
    _libraryAccount = null;
    _libraryRoot = null;
  }

  static String _nextProjectId() =>
      DateTime.now().microsecondsSinceEpoch.toString();

  static void notifyProjectLibraryChanged() {
    projectLibraryRevision.value += 1;
  }

  static void beginCloudProjectSync(String projectId) {
    final normalized = projectId.trim();
    if (normalized.isEmpty) return;
    _cloudProjectSyncActivityCounts[normalized] =
        (_cloudProjectSyncActivityCounts[normalized] ?? 0) + 1;
    cloudProjectSyncInFlight.value = Set<String>.unmodifiable(
      _cloudProjectSyncActivityCounts.keys,
    );
  }

  static void endCloudProjectSync(String projectId) {
    final normalized = projectId.trim();
    if (normalized.isEmpty) return;
    final remaining = (_cloudProjectSyncActivityCounts[normalized] ?? 0) - 1;
    if (remaining > 0) {
      _cloudProjectSyncActivityCounts[normalized] = remaining;
    } else {
      _cloudProjectSyncActivityCounts.remove(normalized);
    }
    cloudProjectSyncInFlight.value = Set<String>.unmodifiable(
      _cloudProjectSyncActivityCounts.keys,
    );
  }

  static Future<Directory> _rootDir() async {
    final override = _rootDirectoryOverrideForTesting;
    if (override != null) {
      if (!override.existsSync()) override.createSync(recursive: true);
      return override;
    }
    if (!accountLibraryEnabled) {
      final docs = await getApplicationDocumentsDirectory();
      return Directory(p.join(docs.path, 'mixroom_projects'))
          .create(recursive: true);
    }
    return _libraryRoot ??= _openPrivateLibrary();
  }

  static Future<Directory> _openPrivateLibrary() async {
    try {
      final support = await getApplicationSupportDirectory();
      final docs = await getApplicationDocumentsDirectory();
      return await openPrivateProjectLibrary(
        Directory(p.join(docs.path, 'mixroom_projects')),
        Directory(p.join(support.path, 'mixroom_projects')),
      );
    } catch (_) {
      _libraryRoot = null;
      rethrow;
    }
  }

  static Future<Directory> ownedProjectsDirectory({String? accountId}) async {
    final account = accountId ?? libraryAccountId;
    final root = await _rootDir();
    if (!accountLibraryEnabled) return root;
    if (account == null || account.isEmpty) {
      throw StateError('Sign in to access your project library.');
    }
    final dir = _accountDirectory(root, account);
    await dir.create(recursive: true);
    return dir;
  }

  static Directory _accountDirectory(Directory root, String account) =>
      Directory(
        p.join(
          root.path,
          'accounts',
          p.basename(SharedCloudCachePaths.accountRoot(root, account).path),
        ),
      );

  static Future<Directory> libraryDirectory() => _rootDir();

  static File _projectJsonFile(Directory dir) =>
      File(p.join(dir.path, "project.json"));
  static Directory _audioDir(Directory dir) =>
      Directory(p.join(dir.path, "audio"));

  static String _sanitizeFolderName(String name) {
    final cleaned = name
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_') // safe cross-platform
        .replaceAll(RegExp(r'\s+'), ' ');
    final safe = cleaned.isEmpty ? "Untitled Project" : cleaned;
    return safe.length > 60 ? safe.substring(0, 60).trim() : safe;
  }

  static Future<Directory> _nextAvailableProjectDirName(
    String preferredName,
    {Directory? rootOverride}
  ) async {
    final root = rootOverride ?? await ownedProjectsDirectory();
    final base = _sanitizeFolderName(preferredName);

    Directory candidate = Directory(p.join(root.path, base));
    if (!await candidate.exists()) return candidate;

    int i = 1;
    while (true) {
      candidate = Directory(p.join(root.path, "$base #$i"));
      if (!await candidate.exists()) return candidate;
      i++;
    }
  }

  static bool _hasLibraryOwner(Map<String, dynamic> project) => const [
    'libraryAccountId',
    'cloudAccountId',
    'cloud_account_id',
  ].any((key) => (project[key] ?? '').toString().trim().isNotEmpty);

  static bool _isUnownedLocalProject(Map<String, dynamic> project) =>
      !_hasLibraryOwner(project) &&
      const [
        'cloudProjectId',
        'cloud_project_id',
        'cloudGroupId',
        'cloud_group_id',
        'cloudOwnerId',
        'cloud_owner_id',
      ].every((key) => (project[key] ?? '').toString().trim().isEmpty);

  // Retain the first account even if an interrupted migration resumes after
  // someone else signs in. This marker and project updates contain metadata only.
  static Future<String> _legacyLocalOwner(Directory root, String account) =>
      ProjectFileOperations.exclusive(root, () async {
        final marker = File(p.join(root.path, '.legacy-local-owner.v1.json'));
        if (await marker.exists()) {
          final saved = jsonDecode(await marker.readAsString()) as Map;
          final owner = saved['accountId'] as String;
          if (owner.trim().isEmpty) {
            throw const FormatException('Invalid legacy owner');
          }
          return owner;
        }
        final temporary = File('${marker.path}.tmp');
        await temporary.writeAsString(
          jsonEncode({'accountId': account}),
          flush: true,
        );
        await temporary.rename(marker.path);
        return account;
      });

  static Future<List<ProjectMeta>> listProjects({bool includeUnassigned = false}) async {
    final scoped = accountLibraryEnabled;
    final account = libraryAccountId;
    final root = await _rootDir();
    final metas = <ProjectMeta>[];
    final useSynchronousTestIo = _rootDirectoryOverrideForTesting != null;
    String? legacyOwner;
    final entities = <FileSystemEntity>[...(useSynchronousTestIo
        ? root.listSync(followLinks: false)
        : await root.list(followLinks: false).toList()),
      if (scoped && account != null && account.isNotEmpty)
        ...(_accountDirectory(root, account).existsSync()
            ? _accountDirectory(root, account).listSync(followLinks: false) : <FileSystemEntity>[]),
      ...await SharedCloudCachePaths.projectDirectories(root,
          synchronousIo: useSynchronousTestIo)];
    for (final entity in entities) {
      if (entity is! Directory) continue;
      final d = entity;
      if (scoped && SharedCloudCachePaths.isManaged(d) &&
          !SharedCloudCachePaths.belongsToAccount(d, account ?? '')) {
        continue;
      }
      final f = _projectJsonFile(d);
      final exists = useSynchronousTestIo ? f.existsSync() : await f.exists();
      if (!exists) continue;
      try {
        final contents = useSynchronousTestIo
            ? f.readAsStringSync()
            : await f.readAsString();
        var json = jsonDecode(contents) as Map<String, dynamic>;
        if (scoped && account != null && account.isNotEmpty && !_hasLibraryOwner(json)) {
          // A private account directory remains authoritative if an older editor
          // save dropped its owner field. Never infer membership from cloud access.
          final inAccountDirectory = p.equals(d.parent.path, _accountDirectory(root, account).path);
          final unownedLegacy = p.equals(d.parent.path, root.path) && _isUnownedLocalProject(json);
          if (inAccountDirectory || unownedLegacy) {
            final recoveredOwner = inAccountDirectory
                ? account : (legacyOwner ??= await _legacyLocalOwner(root, account));
            json = await ProjectFileOperations.exclusive(d, () async {
              final current = await readProjectJson(d);
              if (!_hasLibraryOwner(current) &&
                  (inAccountDirectory || _isUnownedLocalProject(current))) {
                current['libraryAccountId'] = recoveredOwner;
                await _writeProjectJson(d, current);
              }
              return current;
            });
          }
        }
        final owner = (json['libraryAccountId'] ?? json['cloudAccountId'] ?? '').toString();
        if (scoped) {
          if (SharedCloudCachePaths.isManaged(d)) {
            if (!SharedCloudCachePaths.belongsToAccount(d, account ?? '')) continue;
          } else if (includeUnassigned ? owner.isNotEmpty : owner != account || owner.isEmpty) {
            continue;
          }
        }
        final bundledDemoAssetPath = (json['bundledDemoAssetPath'] as String?)
            ?.trim();
        final cloudProjectId =
            (json["cloudProjectId"] ?? json["cloud_project_id"])
                ?.toString()
                .trim();
        final cloudWorkspaceId =
            (json["cloudWorkspaceId"] ?? json["cloud_workspace_id"])
                ?.toString()
                .trim();
        final cloudOrganizationId =
            (json["cloudOrganizationId"] ?? json["cloud_organization_id"])
                ?.toString()
                .trim();
        final cloudChangeFingerprint = (json['cloudChangeFingerprint'] ?? '')
            .toString()
            .trim();
        final familyId = (json['familyId'] ?? '').toString().trim();
        final mixKind = (json['mixKind'] ?? '').toString().trim();
        final forkedFromProjectId = (json['forkedFromProjectId'] ?? '')
            .toString()
            .trim();
        metas.add(
          ProjectMeta(
            dir: d,
            name: (json["name"] ?? "Untitled") as String,
            projectId: (json["projectId"] ?? json["project_id"] ?? '')
                .toString(),
            cloudProjectId: cloudProjectId == null || cloudProjectId.isEmpty
                ? null
                : cloudProjectId,
            cloudAccountId: json['cloudAccountId']?.toString(),
            libraryAccountId: owner.isEmpty ? null : owner,
            cloudGroupId: json['cloudGroupId']?.toString(),
            cloudWorkspaceId:
                cloudWorkspaceId == null || cloudWorkspaceId.isEmpty
                ? null
                : cloudWorkspaceId,
            cloudOrganizationId:
                cloudOrganizationId == null || cloudOrganizationId.isEmpty
                ? null
                : cloudOrganizationId,
            cloudDocumentRevision: (json["cloudDocumentRevision"] as num?)
                ?.toInt(),
            cloudPublishedName: json['cloudPublishedName'] is String ? json['cloudPublishedName'] as String : null,
            cloudSourceFingerprint: cloudChangeFingerprint.isEmpty
                ? null
                : cloudChangeFingerprint,
            sourceFingerprint:
                ProjectCompatibilityService.cloudChangeFingerprint(json),
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              (json["createdAt"] ?? 0) as int,
            ),
            lastOpenedAt: DateTime.fromMillisecondsSinceEpoch(
              (json["lastOpenedAt"] ?? 0) as int,
            ),
            bundledDemoAssetPath: bundledDemoAssetPath?.isEmpty == true
                ? null
                : bundledDemoAssetPath,
            familyId: familyId.isEmpty ? null : familyId,
            mixKind: mixKind.isEmpty ? null : mixKind,
            forkedFromProjectId: forkedFromProjectId.isEmpty
                ? null
                : forkedFromProjectId,
          ),
        );
      } catch (_) {}
    }

    metas.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    return metas;
  }

  static Future<bool> canCreateNew({
    int maxProjects = ProjectManager.maxProjects,
  }) async {
    final list = await listProjects();
    return list.length < maxProjects;
  }

  static Future<Directory> createNewProjectDir({
    String name = "Untitled Project",
    Directory? managedCacheRoot,
    String? cloudWorkspaceId,
    String? cloudOrganizationId,
  }) async {
    final account = libraryAccountId;
    final dir = await reserveProjectDirectory(name: name, root: managedCacheRoot);

    final audio = _audioDir(dir);
    if (!await audio.exists()) await audio.create(recursive: true);

    final now = DateTime.now().millisecondsSinceEpoch;

    // IMPORTANT: the real project name must match the final folder name
    final folderName = p.basename(dir.path);

    final json = <String, dynamic>{
      "version": 1,
      "name": folderName,
      "createdAt": now,
      "lastOpenedAt": now,
      "tempoBpm": 120,
      "tracks": [],
      "rowEffects": [],
      "master": {
        "gain": 1.0,
        "pan": 0.5,
        "effects": {"effects": []},
      },
      "masterEffects": {"effects": []},
      "projectId": _nextProjectId(),
      if (account != null) 'libraryAccountId': account,
      if (cloudWorkspaceId != null && cloudWorkspaceId.isNotEmpty) 'cloudWorkspaceId': cloudWorkspaceId,
      if (cloudOrganizationId != null && cloudOrganizationId.isNotEmpty) 'cloudOrganizationId': cloudOrganizationId,
    };

    await _projectJsonFile(dir).writeAsString(jsonEncode(json));
    return dir;
  }

  /// Reserve a destination without exposing an unfinished library project.
  static Future<Directory> reserveProjectDirectory({
    required String name,
    Directory? root,
  }) async {
    final parent = root ?? await ownedProjectsDirectory();
    await parent.create(recursive: true);
    final canonical = Directory(await parent.resolveSymbolicLinks());
    // Different cloud identities have different operation queues, but share a
    // destination namespace. Reserve it before either importer can own cleanup.
    return ProjectFileOperations.exclusive(canonical, () async {
      final dir = await _nextAvailableProjectDirName(name, rootOverride: parent);
      await dir.create();
      return dir;
    });
  }

  static Future<void> deleteProject(Directory dir) async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static Future<Directory> renameProject(Directory dir, String newName, {
    void Function()? requireWrite,
    Future<bool> Function(String proposedName)? onNameConflict,
  }) => ProjectFileOperations.exclusive(dir, () => _renameProject(dir, newName,
      requireWrite: requireWrite, onNameConflict: onNameConflict));

  static Future<Directory> _renameProject(Directory dir, String newName, {
    void Function()? requireWrite,
    Future<bool> Function(String proposedName)? onNameConflict,
  }) async {
    requireWrite?.call();
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw const FormatException("Project name can't be empty.");
    }

    final jsonFileOld = _projectJsonFile(dir);
    if (!await jsonFileOld.exists()) {
      throw FileSystemException("project.json missing", jsonFileOld.path);
    }

    // Find a collision-safe folder name inside the same parent using folder
    // names only. This keeps rename fast even with many projects.
    final parent = dir.parent;
    final base = _sanitizeFolderName(trimmed);
    final selfPathNorm = p.normalize(dir.path);
    final siblingFolderNamesLower = <String>{};
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final sibling = entity;
      final siblingNorm = p.normalize(sibling.path);
      if (siblingNorm == selfPathNorm) continue;
      siblingFolderNamesLower.add(p.basename(sibling.path).toLowerCase());
    }

    String resolved = base;
    int i = 1;
    while (true) {
      final desiredPath = p.join(parent.path, resolved);
      final desiredNorm = p.normalize(desiredPath);
      final desiredDir = Directory(desiredPath);
      final desiredExists = await desiredDir.exists();
      final takenByOtherDir = desiredExists && desiredNorm != selfPathNorm;
      final takenBySiblingFolder = siblingFolderNamesLower.contains(
        resolved.toLowerCase(),
      );
      if (!takenByOtherDir && !takenBySiblingFolder) break;
      resolved = "$base #$i";
      i++;
    }
    if (resolved != base && onNameConflict != null &&
        !await onNameConflict(resolved)) {
      throw const ProjectRenameCancelled();
    }
    requireWrite?.call();
    final desired = Directory(p.join(parent.path, resolved));
    if (p.normalize(desired.path) != selfPathNorm && await desired.exists()) {
      return _renameProject(dir, newName,
          requireWrite: requireWrite, onNameConflict: onNameConflict);
    }

    // 1) Rename folder FIRST (so folder+json will match)
    Directory finalDir = dir;
    if (p.normalize(dir.path) != p.normalize(desired.path)) {
      requireWrite?.call();
      finalDir = await dir.rename(
        desired.path,
      ); // IMPORTANT: capture returned Directory
    }

    // 2) Update JSON name INSIDE the NEW folder.
    // If you want json name to match folder name exactly (including #1), use folderName:
    final folderName = p.basename(finalDir.path);

    final jsonFileNew = _projectJsonFile(finalDir);
    final json =
        jsonDecode(await jsonFileNew.readAsString()) as Map<String, dynamic>;
    json["name"] = folderName; // guarantees match
    requireWrite?.call();
    await jsonFileNew.writeAsString(jsonEncode(json));

    return finalDir;
  }

  static Future<Directory> duplicateProject(Directory dir, {Directory? destinationRoot, ProjectCommentsPortableSnapshot? commentsSnapshot, String? cloudWorkspaceId, String? cloudOrganizationId}) async {
    final account = libraryAccountId;
    final root = destinationRoot ?? await ownedProjectsDirectory(accountId: account);
    commentsSnapshot?.validateFor(dir);
    final sourceJson = await readProjectJson(dir);
    commentsSnapshot?.validateProject(sourceJson);
    final sharedSource = (sourceJson['cloudGroupId'] ?? '').toString().isNotEmpty;
    final sourceName = (sourceJson["name"] ?? p.basename(dir.path))
        .toString()
        .trim();
    if (accountLibraryEnabled && libraryAccountId != account) {
      throw StateError('The account changed. Please try again.');
    }
    final duplicateDir = await createNewProjectDir(
      name: sourceName.isEmpty ? "Untitled Project Copy" : "$sourceName Copy",
      managedCacheRoot: root,
    );
    try {
      await _copyProjectContentsForDuplicate(
        source: dir,
        destination: duplicateDir,
        omitSourceHistory: sharedSource,
      );

      final now = DateTime.now().millisecondsSinceEpoch;
      final duplicateJson = Map<String, dynamic>.from(sourceJson);
      final commentNamespace = (sourceJson['projectId'] ?? sourceJson['project_id'] ?? 'legacy').toString();
      normalizeCommentClipIdentities((duplicateJson['tracks'] as List?) ?? [], commentNamespace,
          cloudProjectId: (sourceJson['cloudProjectId'] ?? sourceJson['cloud_project_id'])?.toString());
      await copyPortableProjectComments(source: dir, destination: duplicateDir, independent: true, snapshot: commentsSnapshot);
      stripCloudSyncMetadata(duplicateJson);
      if (cloudWorkspaceId?.isNotEmpty == true) duplicateJson['cloudWorkspaceId'] = cloudWorkspaceId;
      if (cloudOrganizationId?.isNotEmpty == true) duplicateJson['cloudOrganizationId'] = cloudOrganizationId;
      duplicateJson.remove('libraryAccountId');
      if (account != null) duplicateJson['libraryAccountId'] = account;
      stripFamilyMetadata(duplicateJson);
      duplicateJson.remove('bundledDemoAssetPath');
      if (sharedSource) duplicateJson.remove('undoHistory');
      duplicateJson["name"] = p.basename(duplicateDir.path);
      assignFreshProjectId(duplicateJson);
      duplicateJson["createdAt"] = now;
      duplicateJson["lastOpenedAt"] = now;
      await writeProjectJson(duplicateDir, duplicateJson);
      if (sharedSource) {
        final projectionFile = ProjectCompatibilityService.projectionFileFor(duplicateDir);
        if (await projectionFile.exists()) {
          try {
            final decoded = jsonDecode(await projectionFile.readAsString());
            if (decoded is! Map) throw const FormatException('Invalid optional projection');
            final projection = Map<String, dynamic>.from(decoded);
            stripCloudSyncMetadata(projection);
            stripFamilyMetadata(projection);
            projection.remove('bundledDemoAssetPath');
            projection.remove('undoHistory');
            for (final field in ['projectId', 'name', 'createdAt', 'lastOpenedAt']) {
              projection[field] = duplicateJson[field];
            }
            await ProjectCompatibilityService.writeCompatibleProjection(projectDir: duplicateDir, project: projection);
          } on FormatException {
            await ProjectCompatibilityService.directoryFor(duplicateDir).delete(recursive: true);
            duplicateJson.remove('compatibility');
            await writeProjectJson(duplicateDir, duplicateJson);
          }
        }
      }
      if (commentsSnapshot != null) {
        commentsSnapshot.validateProject(await readProjectJson(dir));
        commentsSnapshot.validateFor(dir);
      }
      return duplicateDir;
    } catch (_) {
      if (await duplicateDir.exists()) await duplicateDir.delete(recursive: true);
      rethrow;
    }
  }

  static Future<void> _copyProjectContentsForDuplicate({
    required Directory source,
    required Directory destination,
    bool omitSourceHistory = false,
  }) async {
    await for (final entity in source.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name == "project.json" || name == ".mixroom_versions" ||
          name == 'comments.json' || name.startsWith('comments.json.')) continue;
      if (omitSourceHistory && (name == '.mixroom_recovery' || name == '.mixroom_undo')) continue;
      final targetPath = p.join(destination.path, name);
      if (entity is File) {
        await entity.copy(targetPath);
      } else if (entity is Directory) {
        await _copyDirectoryContents(
          source: entity,
          destination: Directory(targetPath),
        );
      }
    }
  }

  static Future<void> _copyDirectoryContents({
    required Directory source,
    required Directory destination,
  }) async {
    if (!await destination.exists()) {
      await destination.create(recursive: true);
    }
    await for (final entity in source.list(followLinks: false)) {
      final targetPath = p.join(destination.path, p.basename(entity.path));
      if (entity is File) {
        await entity.copy(targetPath);
      } else if (entity is Directory) {
        await _copyDirectoryContents(
          source: entity,
          destination: Directory(targetPath),
        );
      }
    }
  }

  static Future<Map<String, dynamic>> readProjectJson(Directory dir) async {
    final f = _projectJsonFile(dir);
    final useSynchronousTestIo = _rootDirectoryOverrideForTesting != null;
    final exists = useSynchronousTestIo ? f.existsSync() : await f.exists();
    if (!exists) {
      throw Exception("project.json missing in ${dir.path}");
    }
    final contents = useSynchronousTestIo
        ? f.readAsStringSync()
        : await f.readAsString();
    return jsonDecode(contents) as Map<String, dynamic>;
  }

  static String assignFreshProjectId(Map<String, dynamic> json) {
    final next = _nextProjectId();
    json['projectId'] = next;
    json.remove('project_id');
    return next;
  }

  static String ensureProjectIdInJson(Map<String, dynamic> json) {
    final existing = (json['projectId'] ?? json['project_id'] ?? '')
        .toString()
        .trim();
    if (existing.isNotEmpty) return existing;
    return assignFreshProjectId(json);
  }

  static Map<int, int> persistedRowOrderIndexById(
    List<Map<String, dynamic>> rows,
  ) {
    final byId = <int, int>{};
    for (var i = 0; i < rows.length; i++) {
      final rowId = (rows[i]['rowId'] as num?)?.toInt() ?? -1;
      if (rowId >= 0) {
        byId[rowId] = i;
      }
    }
    return byId;
  }

  static int resolveSavedTrackRowIndex({
    required Map<String, dynamic> track,
    required Map<int, int> persistedRowIndexById,
  }) {
    final fallbackRowIndex = (track['rowIndex'] as num?)?.toInt() ?? 0;
    final storedRowId = (track['rowId'] as num?)?.toInt() ?? -1;
    if (persistedRowIndexById.isEmpty || storedRowId < 0) {
      return fallbackRowIndex;
    }
    return persistedRowIndexById[storedRowId] ?? fallbackRowIndex;
  }

  static String uniqueAudioFileName({
    required String preferredName,
    required Set<String> usedNamesLower,
  }) {
    final ext = p.extension(preferredName);
    final stem = ext.isEmpty
        ? preferredName
        : preferredName.substring(0, preferredName.length - ext.length);
    var candidate = preferredName;
    var suffix = 1;
    while (usedNamesLower.contains(candidate.toLowerCase())) {
      candidate = '$stem #$suffix$ext';
      suffix++;
    }
    usedNamesLower.add(candidate.toLowerCase());
    return candidate;
  }

  static Future<String> ensureProjectId(Directory dir) async {
    final json = await readProjectJson(dir);
    final before = (json['projectId'] ?? json['project_id'] ?? '')
        .toString()
        .trim();
    final projectId = ensureProjectIdInJson(json);
    if (before != projectId) {
      await writeProjectJson(dir, json);
    }
    return projectId;
  }

  static int extractTrackCount(Map<String, dynamic> json) {
    final tracks = json['tracks'];
    if (tracks is List) return tracks.length;
    return 0;
  }

  /// Freeze legacy local clip identities before the first cloud snapshot. This
  /// also covers comments posted while that snapshot is uploading. Association
  /// must not change the identity used by the working copy and published music.
  static Future<void> prepareFirstPublicationClipIdentities(
    Directory dir, {required void Function() requireWrite}) =>
      ProjectFileOperations.exclusive(dir, () async {
        requireWrite();
        if (SharedCloudCachePaths.isManaged(dir)) return;
        // Let each publication caller retain its existing missing-source error.
        if (!await _projectJsonFile(dir).exists()) return;
        final json = await readProjectJson(dir);
        if ((json['cloudProjectId'] ?? json['cloud_project_id'] ?? '').toString().isNotEmpty ||
            (json['cloudGroupId'] ?? json['cloud_group_id'] ?? '').toString().isNotEmpty) return;
        final before = jsonEncode(json);
        normalizeCommentClipIdentities((json['tracks'] as List?) ?? [],
          (json['projectId'] ?? json['project_id'] ?? 'legacy').toString());
        if (jsonEncode(json) != before) {
          final hadCurrentCompatibility = await ProjectCompatibilityService.isCurrent(dir);
          await _writeProjectJson(dir, json, requireWrite: requireWrite);
          if (hadCurrentCompatibility) {
            // Only identity metadata changed. Reuse the existing metadata
            // rebase; never make an already-stale render appear current. Once
            // committed, finish this finite update against the same directory.
            await ProjectCompatibilityService.rebaseForImportedProject(
              projectDir: dir, sourceProject: json, strict: true);
          }
        }
      });

  static Future<void> writeProjectJson(
    Directory dir,
    Map<String, dynamic> json, {
    void Function()? requireWrite,
  }) => ProjectFileOperations.exclusive(dir, () => _writeProjectJson(dir, json, requireWrite: requireWrite));

  static Future<void> _writeProjectJson(
    Directory dir,
    Map<String, dynamic> json, {
    void Function()? requireWrite,
  }) async {
    requireWrite?.call();
    final f = _projectJsonFile(dir);
    final synchronousIo = _rootDirectoryOverrideForTesting != null;
    if (synchronousIo ? f.existsSync() : await f.exists()) {
      try {
        final current = jsonDecode(synchronousIo ? f.readAsStringSync() : await f.readAsString());
        if (current is Map) {
          final owner = current['libraryAccountId'] ?? current['cloudAccountId'];
          if (owner is String && owner.isNotEmpty) json['libraryAccountId'] = owner;
          if ((current['cloudPublicationId'] ?? '').toString().isNotEmpty) {
            preserveCloudPublication(json, current);
          }
        }
      } on FormatException { /* recovery may replace a damaged primary */ }
    }
    final temp = File('${f.path}.tmp');
    if (_rootDirectoryOverrideForTesting != null) {
      requireWrite?.call();
      temp.writeAsStringSync(jsonEncode(json), flush: true);
      try {
        temp.renameSync(f.path);
      } on FileSystemException {
        if (f.existsSync()) {
          f.deleteSync();
        }
        temp.renameSync(f.path);
      }
      return;
    }
    try {
      requireWrite?.call();
      await temp.writeAsString(jsonEncode(json), flush: true);
      requireWrite?.call();
      try {
        await temp.rename(f.path);
      } on FileSystemException {
        requireWrite?.call();
        if (await f.exists()) {
          requireWrite?.call();
          await f.delete();
        }
        requireWrite?.call();
        await temp.rename(f.path);
      }
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  /// Caller validation and metadata merge run under the same project lock.
  static Future<void> mergeCloudPublication(Directory dir,
      FutureOr<void> Function(Map<String,dynamic>) merge, {required void Function() requireWrite,
      bool skipIfUnchanged = false}) =>
    ProjectFileOperations.exclusive(dir, () async {
      requireWrite();
      final json = await readProjectJson(dir);
      final before = skipIfUnchanged ? jsonEncode(json) : null;
      await merge(json);
      if (skipIfUnchanged && jsonEncode(json) == before) return;
      // Publication intentionally advances the provenance; the normal queued
      // save guard is bypassed only within this already-held lock.
      final file = _projectJsonFile(dir), tmp = File('${_projectJsonFile(dir).path}.publication.tmp');
      requireWrite();
      await tmp.writeAsString(jsonEncode(json), flush:true);
      requireWrite();
      await tmp.rename(file.path);
    });

  /// Managed member titles never rename their directory or imported base.
  static Future<void> renameManagedProject(Directory dir, String name, {
    required String localProjectId, required int revision, required void Function() requireWrite,
  }) => ProjectFileOperations.exclusive(dir, () async {
    requireWrite();
    if (!SharedCloudCachePaths.isManaged(dir) || name.trim().isEmpty || name.trim().runes.length > 512) {
      throw const FormatException('Invalid managed project rename');
    }
    final json = await readProjectJson(dir);
    requireWrite();
    if (json['projectId'] != localProjectId || json['cloudDocumentRevision'] != revision) {
      throw const FormatException('Project changed while renaming');
    }
    json['name'] = name.trim();
    await _writeProjectJson(dir, json, requireWrite: requireWrite);
  });

  static void stripCloudSyncMetadata(Map<String, dynamic> json) {
    json.remove('libraryAccountId');
    json.remove('cloudProjectId');
    json.remove('cloud_project_id');
    json.remove('cloudWorkspaceId');
    json.remove('cloud_workspace_id');
    json.remove('cloudOrganizationId');
    json.remove('cloud_organization_id');
    json.remove('cloudDocumentRevision');
    json.remove('cloudPublishedAssetsFingerprint');
    json.remove('cloudPublishedName');
    json.remove('cloudSourceFingerprint');
    json.remove('cloudChangeFingerprint');
    json.remove('cloudAccountId');
    json.remove('cloudGroupId');
    json.remove('cloudMemberKind');
    json.remove('cloud_account_id');
    json.remove('cloud_group_id');
    json.remove('cloud_document_revision');
    json.remove('cloudSyncedAt');
    json.remove('cloud_synced_at');
    for (final key in ['cloudOwnerId', 'cloudRole', 'cloudAccessVersion',
      'cloudShareLink', 'cloudRequestId', 'cloudPublicationId',
      'cloud_owner_id', 'cloud_role', 'cloud_access_version',
      'cloud_share_link', 'cloud_request_id', 'cloud_publication_id']) {
      json.remove(key);
    }
  }

  static const String mixKindOriginal = 'original';
  static const String mixKindFrozen = 'frozen';

  static void stripFamilyMetadata(Map<String, dynamic> json) {
    json.remove('familyId');
    json.remove('mixKind');
    json.remove('forkedFromProjectId');
  }

  static const String frozenMixSuffix = 'Frozen mix';

  /// Default name for the [index]-th Frozen mix of [originalName].
  ///
  /// The first one is `Song Frozen mix`; later ones are `Song Frozen mix 2`,
  /// `Song Frozen mix 3`, and so on, like Finder's "copy 2".
  static String frozenMixDisplayName(String originalName, {int index = 1}) {
    final trimmed = originalName.trim();
    final base = trimmed.isEmpty
        ? frozenMixSuffix
        : trimmed.toLowerCase().endsWith(frozenMixSuffix.toLowerCase())
        ? trimmed
        : '$trimmed $frozenMixSuffix';
    return index <= 1 ? base : '$base $index';
  }

  /// Returns the number of a Frozen mix that still follows the default name
  /// for [originalName], or null when the user gave it a custom name.
  ///
  /// `Song Frozen mix` returns 1, `Song Frozen mix 3` returns 3.
  static int? frozenMixIndexFromName({
    required String originalName,
    required String frozenName,
  }) {
    final base = frozenMixDisplayName(originalName).toLowerCase();
    final candidate = frozenName.trim().toLowerCase();
    if (candidate == base) return 1;
    if (!candidate.startsWith('$base ')) return null;
    final index = int.tryParse(candidate.substring(base.length + 1));
    if (index == null || index < 2) return null;
    return index;
  }

  /// Smallest number not used by the Frozen mixes already in the family, so
  /// deleting "Frozen mix 2" and making another one gives "2" back.
  ///
  /// [allProjectNames] are the names of every local project. A number whose
  /// default name is already taken by any of them is skipped too, so the copy
  /// never collides with an unrelated project (or with an Original that
  /// itself ends in "Frozen mix") and falls back to a "#1" folder name.
  static int nextFrozenMixIndex({
    required String originalName,
    required Iterable<String> existingFrozenNames,
    required Iterable<String> allProjectNames,
  }) {
    final used = <int>{};
    for (final name in existingFrozenNames) {
      final index = frozenMixIndexFromName(
        originalName: originalName,
        frozenName: name,
      );
      if (index != null) used.add(index);
    }
    final takenNames = <String>{
      for (final name in allProjectNames) name.trim().toLowerCase(),
    };
    var next = 1;
    while (used.contains(next) ||
        takenNames.contains(
          frozenMixDisplayName(originalName, index: next).toLowerCase(),
        )) {
      next++;
    }
    return next;
  }

  /// Short label for a Frozen mix row: `Frozen mix` or `Frozen mix N`.
  /// Works from the project name alone so a renamed copy that still ends in
  /// "Frozen mix 3" keeps its number.
  static String frozenMixLabel(String frozenName) {
    final match = RegExp(
      r'frozen mix(?:\s+(\d+))?\s*$',
      caseSensitive: false,
    ).firstMatch(frozenName.trim());
    final number = match?.group(1);
    if (number == null || number == '1') return frozenMixSuffix;
    return '$frozenMixSuffix $number';
  }

  static void applyFrozenMixFamily({
    required Map<String, dynamic> originalJson,
    required Map<String, dynamic> forkJson,
  }) {
    final originalProjectId = ensureProjectIdInJson(originalJson);
    originalJson['familyId'] = originalProjectId;
    if ((originalJson['mixKind'] ?? '').toString().trim().isEmpty) {
      originalJson['mixKind'] = mixKindOriginal;
    }
    forkJson['familyId'] = originalProjectId;
    forkJson['mixKind'] = mixKindFrozen;
    forkJson['forkedFromProjectId'] = originalProjectId;
  }

  /// Points every local Frozen mix of [oldFamilyId] at [newProjectId].
  ///
  /// Used when the Original gets a fresh id (Keep both) so the copies made on
  /// this device stay grouped with the local Original instead of the fresh
  /// Cloud download. Returns how many Frozen mixes were rewritten.
  static Future<int> relinkFrozenMixFamily({
    required String oldFamilyId,
    required String newProjectId,
    required Iterable<ProjectMeta> projects,
  }) async {
    final from = oldFamilyId.trim();
    final to = newProjectId.trim();
    if (from.isEmpty || to.isEmpty || from == to) return 0;
    var relinked = 0;
    for (final meta in projects) {
      if ((meta.familyId ?? '').trim() != from) continue;
      if ((meta.mixKind ?? '').trim() != mixKindFrozen) continue;
      final json = await readProjectJson(meta.dir);
      json['familyId'] = to;
      json['mixKind'] = mixKindFrozen;
      json['forkedFromProjectId'] = to;
      await writeProjectJson(meta.dir, json);
      relinked++;
    }
    return relinked;
  }

  static Directory audioDir(Directory dir) => _audioDir(dir);

  static bool isBundledDemoAssetPath(String assetPath) {
    return assetPath.startsWith(_bundledDemoAssetPrefix) &&
        assetPath.toLowerCase().endsWith('.mixroom');
  }

  static Future<List<BundledDemoProjectAsset>>
  listBundledDemoProjectAssets() async {
    final paths = await _discoverBundledDemoAssetPaths();
    return paths
        .map(
          (path) => BundledDemoProjectAsset(
            assetPath: path,
            name: p.basenameWithoutExtension(path),
          ),
        )
        .toList(growable: false);
  }

  static Future<BundledDemoProjectPreview?> readBundledDemoProjectPreview(
    String assetPath,
  ) {
    if (!isBundledDemoAssetPath(assetPath)) {
      return Future<BundledDemoProjectPreview?>.value(null);
    }
    return _bundledDemoPreviewCache.putIfAbsent(
      assetPath,
      () => _readBundledDemoProjectPreviewUncached(assetPath),
    );
  }

  static Future<BundledDemoProjectPreview?>
  _readBundledDemoProjectPreviewUncached(String assetPath) async {
    try {
      dynamic decoded;
      try {
        decoded = jsonDecode(
          await rootBundle.loadString('$assetPath.preview.json'),
        );
      } catch (_) {
        final data = await rootBundle.load(assetPath);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final archive = ZipDecoder().decodeBytes(bytes, verify: false);
        final projectFile = archive.findFile('project.json');
        if (projectFile == null || !projectFile.isFile) return null;
        decoded = jsonDecode(utf8.decode(projectFile.content));
      }
      if (decoded is! Map) return null;
      final project = Map<String, dynamic>.from(decoded);
      final rowsJson = project['rows'];
      final tracksJson = project['tracks'];
      final rows = rowsJson is List
          ? rowsJson
                .whereType<Map>()
                .map((value) {
                  final row = Map<String, dynamic>.from(value);
                  return BundledDemoProjectPreviewRow(
                    rowId: (row['rowId'] as num?)?.toInt() ?? 0,
                    name: (row['name'] as String?)?.trim() ?? '',
                    iconId: (row['iconId'] as num?)?.toInt() ?? 0,
                    kind: (row['kind'] as String?)?.trim() ?? 'audio',
                    color: (row['color'] as num?)?.toInt() ?? 0,
                  );
                })
                .toList(growable: false)
          : const <BundledDemoProjectPreviewRow>[];
      final clips = tracksJson is List
          ? tracksJson
                .whereType<Map>()
                .map((value) {
                  final track = Map<String, dynamic>.from(value);
                  final trimStart =
                      (track['trimStartMs'] as num?)?.toDouble() ?? 0.0;
                  final trimEnd =
                      (track['trimEndMs'] as num?)?.toDouble() ?? trimStart;
                  return BundledDemoProjectPreviewClip(
                    label: (track['label'] as String?)?.trim() ?? '',
                    rowId: (track['rowId'] as num?)?.toInt() ?? 0,
                    rowIndex: (track['rowIndex'] as num?)?.toInt() ?? 0,
                    offsetSeconds:
                        (track['offset'] as num?)?.toDouble().clamp(0.0, 1e9) ??
                        0.0,
                    durationSeconds: ((trimEnd - trimStart) / 1000).clamp(
                      0.15,
                      1e9,
                    ),
                    waveformPeaks:
                        (track['waveformPeaks'] as List?)
                            ?.whereType<num>()
                            .map((value) => value.toDouble().clamp(0.0, 1.0))
                            .toList(growable: false) ??
                        const <double>[],
                  );
                })
                .toList(growable: false)
          : const <BundledDemoProjectPreviewClip>[];
      return BundledDemoProjectPreview(
        name: (project['name'] as String?)?.trim() ?? '',
        tempoBpm: (project['tempoBpm'] as num?)?.toDouble() ?? 120.0,
        rows: rows,
        clips: clips,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Set<String>> listDismissedBundledDemoAssetPaths() async {
    final stateFile = await _bundledDemoDismissedStateFile();
    return _readDismissedBundledDemoAssetPaths(stateFile);
  }

  static Future<void> dismissBundledDemoAsset(String assetPath) async {
    await dismissBundledDemoAssets(<String>[assetPath]);
  }

  static Future<void> dismissBundledDemoAssets(
    Iterable<String> assetPaths,
  ) async {
    final normalized = assetPaths
        .map((path) => path.trim())
        .where((path) => isBundledDemoAssetPath(path))
        .toSet();
    if (normalized.isEmpty) return;

    final stateFile = await _bundledDemoDismissedStateFile();
    final dismissed = await _readDismissedBundledDemoAssetPaths(stateFile);
    dismissed.addAll(normalized);

    await stateFile.writeAsString(
      jsonEncode(<String, dynamic>{
        'dismissedAssets': dismissed.toList()..sort(),
        'updatedAt': DateTime.now().toIso8601String(),
      }),
    );
  }

  static Future<Directory> importBundledDemoProjectAsset({
    required String assetPath,
    ImportAudioStrategy audioStrategy = ImportAudioStrategy.convertFlacToWav48k,
  }) async {
    if (!isBundledDemoAssetPath(assetPath)) {
      throw FormatException('Unsupported bundled demo asset path: $assetPath');
    }

    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );

    final tempDir = await getTemporaryDirectory();
    final outName =
        '${DateTime.now().microsecondsSinceEpoch}_${p.basename(assetPath)}';
    final bundleFile = File(p.join(tempDir.path, outName));
    await bundleFile.writeAsBytes(bytes, flush: true);

    try {
      final importedDir = await ProjectBundleImport.importMixroomBundle(
        bundleFile: bundleFile,
        audioStrategy: audioStrategy,
      );
      final json = await readProjectJson(importedDir);
      json['bundledDemoAssetPath'] = assetPath;
      await writeProjectJson(importedDir, json);
      return importedDir;
    } finally {
      if (await bundleFile.exists()) {
        await bundleFile.delete();
      }
    }
  }

  static Future<List<String>> _discoverBundledDemoAssetPaths() async {
    final discovered = <String>{};

    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      discovered.addAll(
        manifest.listAssets().where(
          (path) =>
              path.startsWith(_bundledDemoAssetPrefix) &&
              path.toLowerCase().endsWith('.mixroom'),
        ),
      );
    } catch (_) {
      // Continue with legacy fallback below.
    }

    if (discovered.isEmpty) {
      try {
        final manifestRaw = await rootBundle.loadString('AssetManifest.json');
        final decoded = jsonDecode(manifestRaw);
        if (decoded is Map) {
          discovered.addAll(
            decoded.keys.whereType<String>().where(
              (path) =>
                  path.startsWith(_bundledDemoAssetPrefix) &&
                  path.toLowerCase().endsWith('.mixroom'),
            ),
          );
        }
      } catch (_) {
        // Ignore and return empty when no manifest format is available.
      }
    }

    final sorted = discovered.toList()..sort();
    return sorted;
  }

  static Future<File> _bundledDemoDismissedStateFile() async {
    final root = await _rootDir();
    return File(p.join(root.path, _bundledDemoDismissedStateFileName));
  }

  static Future<Set<String>> _readDismissedBundledDemoAssetPaths(
    File stateFile,
  ) async {
    if (!await stateFile.exists()) return <String>{};
    try {
      final decoded = jsonDecode(await stateFile.readAsString());
      if (decoded is! Map<String, dynamic>) return <String>{};
      final raw = decoded['dismissedAssets'];
      if (raw is! List) return <String>{};
      return raw.whereType<String>().toSet();
    } catch (_) {
      return <String>{};
    }
  }
}

enum BundleAudioMode {
  preserveAsIs, // copy whatever files are in project/audio/ in their respective formats
  flacLossless, // convert everything to .flac (lossless)
}

// File reads and ZIP compression can take seconds for a music project. Keep
// both, plus the output buffer, in the worker rather than blocking the editor.
String _writeProjectBundleArchive(Map<String, String> paths) {
  final stagingPath = paths['staging']!;
  final output = OutputFileStream(paths['output']!);
  final encoder = ZipEncoder()..startEncode(output);
  void addFile(File file, String name) {
    final input = InputFileStream(file.path);
    try {
      // FLAC/MP3/AAC already compress audio. Deflating them again adds CPU
      // work with little size benefit. WAV and JSON retain ZIP compression.
      final compressedAudio = {'.flac', '.mp3', '.m4a', '.aac', '.ogg'}
          .contains(p.extension(file.path).toLowerCase());
      final entry = ArchiveFile.stream(name, input);
      if (compressedAudio) entry.compression = CompressionType.none;
      encoder.add(entry);
    } finally {
      input.closeSync();
    }
  }
  try {
    addFile(File(p.join(stagingPath, 'project.json')), 'project.json');
    final metaFile = File(p.join(stagingPath, 'meta.json'));
    final comments = File(p.join(stagingPath, 'comments.json'));
    if (comments.existsSync()) {
      final meta = jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
      meta['projectComments'] = jsonDecode(comments.readAsStringSync());
      final bytes = utf8.encode(jsonEncode(meta));
      encoder.add(ArchiveFile('meta.json', bytes.length, bytes));
    } else {
      addFile(metaFile, 'meta.json');
    }
    for (final folder in ['audio', ProjectCompatibilityService.directoryName]) {
      final directory = Directory(p.join(stagingPath, folder));
      if (!directory.existsSync()) continue;
      for (final entry in directory.listSync(recursive: true, followLinks: false)) {
        if (entry is File) {
          addFile(entry, p.relative(entry.path, from: stagingPath).replaceAll('\\', '/'));
        }
      }
    }
    encoder.endEncode();
  } finally {
    output.closeSync();
  }
  final bundle = File(paths['output']!);
  if (bundle.lengthSync() <= 0) throw StateError('Export resulted in empty file');
  return bundle.path;
}

class ProjectBundle {
  static Future<String> exportMixroomBundle({
    required Directory projectDir,
    required BundleAudioMode audioMode,
    bool requireCurrentCompatibility = true,
    bool independent = false,
    Directory? outputDirectory,
    ProjectCommentsPortableSnapshot? commentsSnapshot,
    Directory? audioEncodingCache,
  }) async {
    commentsSnapshot?.validateFor(projectDir);
    final projectJson = File(p.join(projectDir.path, "project.json"));
    if (!await projectJson.exists()) {
      throw Exception("Missing project.json in ${projectDir.path}");
    }

    final jsonMap =
        jsonDecode(await projectJson.readAsString()) as Map<String, dynamic>;
    commentsSnapshot?.validateProject(jsonMap);
    final commentCloudProjectId = (jsonMap['cloudProjectId'] ?? jsonMap['cloud_project_id'])?.toString();
    final projectName = (jsonMap["name"] as String?) ?? "Mixroom Project";
    final compatibility = ProjectCompatibilityService.inspect(jsonMap);
    final hasCurrentCompatibility =
        compatibility.needsPluginAudio &&
        await ProjectCompatibilityService.isCurrent(projectDir);
    if (requireCurrentCompatibility &&
        compatibility.needsPluginAudio &&
        !hasCurrentCompatibility) {
      throw StateError(
        'This project needs an up-to-date compatible version. Open it on the desktop that has its plugins, then choose Prepare under Project Settings before sharing it with devices that do not have those plugins.',
      );
    }
    ProjectManager.stripCloudSyncMetadata(jsonMap);
    if (independent) {
      ProjectManager.stripFamilyMetadata(jsonMap);
      jsonMap.remove('undoHistory');
    }

    final tmpDir = outputDirectory ?? await getTemporaryDirectory();
    final base = _sanitizeFileName(projectName);
    String bundlePath = p.join(tmpDir.path, "$base.mixroom");

    // staging folders
    final staging = Directory(
      p.join(
        tmpDir.path,
        "mixroom_bundle_staging_${DateTime.now().millisecondsSinceEpoch}",
      ),
    );
    await staging.create(recursive: true);

    try {
      await copyPortableProjectComments(source: projectDir, destination: staging,
          independent: independent, snapshot: commentsSnapshot);
      // Only a shipped discussion needs derived legacy clip IDs. Adding them
      // to an ordinary cloud snapshot would change its music fingerprint.
      if (await File(p.join(staging.path, 'comments.json')).exists()) {
        normalizeCommentClipIdentities((jsonMap['tracks'] as List?) ?? [],
            (jsonMap['projectId'] ?? jsonMap['project_id'] ?? 'legacy').toString(),
            cloudProjectId: commentCloudProjectId);
      }
    } catch (_) {
      await staging.delete(recursive: true);
      rethrow;
    }

    // copy/convert audio
    final srcAudioDir = Directory(p.join(projectDir.path, "audio"));
    final dstAudioDir = Directory(p.join(staging.path, "audio"));
    await dstAudioDir.create(recursive: true);
    final fileNameRemap = <String, String>{};
    final usedEncodings = <String>{};

    if (await srcAudioDir.exists()) {
      final audioFiles = await srcAudioDir
          .list()
          .where((file) => file is File)
          .cast<File>()
          .toList();

      for (final f in audioFiles) {
        final ext = p.extension(f.path).toLowerCase();

        if (audioMode == BundleAudioMode.preserveAsIs) {
          final outName = p.basename(f.path);
          await f.copy(p.join(dstAudioDir.path, outName));
          fileNameRemap[p.basename(f.path)] = outName;
        } else {
          final outName = "${p.basenameWithoutExtension(f.path)}.flac";
          final outPath = p.join(dstAudioDir.path, outName);

          if (ext == ".flac") {
            await f.copy(outPath);
          } else {
            if (audioEncodingCache == null) {
              await _convertToFlacLossless(inPath: f.path, outPath: outPath);
            } else {
              final encoded = await cachedCloudAudioEncoding(
                source: f, cache: audioEncodingCache,
                convert: (output) => _convertToFlacLossless(inPath: f.path, outPath: output),
              );
              usedEncodings.add(p.basenameWithoutExtension(encoded.path));
              await encoded.copy(outPath);
            }
          }
          fileNameRemap[p.basename(f.path)] = outName;
        }
      }
    }

    final tracks = (jsonMap["tracks"] as List?) ?? const [];
    for (final t in tracks) {
      final track = (t as Map).cast<String, dynamic>();
      final original = track["fileName"] as String?;
      if (original == null) continue;
      final remapped = fileNameRemap[original];
      if (remapped != null) {
        track["fileName"] = remapped;
      }
    }

    await File(
      p.join(staging.path, "project.json"),
    ).writeAsString(jsonEncode(jsonMap));

    final sourceCompatibilityDir = ProjectCompatibilityService.directoryFor(
      projectDir,
    );
    final stagedCompatibilityDir = Directory(
      p.join(staging.path, ProjectCompatibilityService.directoryName),
    );
    // Cloud autosave may publish the canonical editable source before the
    // producer explicitly prepares portable audio. Never package a stale
    // projection beside a newer source revision.
    if (hasCurrentCompatibility && await sourceCompatibilityDir.exists()) {
      await _copyDirectory(sourceCompatibilityDir, stagedCompatibilityDir);
      final projectionFile = ProjectCompatibilityService.projectionFileFor(staging);
      if (await projectionFile.exists()) {
        final projection = Map<String, dynamic>.from(jsonDecode(await projectionFile.readAsString()) as Map);
          ProjectManager.stripCloudSyncMetadata(projection);
          if (independent) {
            ProjectManager.stripFamilyMetadata(projection);
            projection.remove('undoHistory');
          }
        await ProjectCompatibilityService.writeCompatibleProjection(projectDir: staging, project: projection);
      }
    }

    // meta.json
    final meta = {
      "bundleVersion": 2,
      "audioMode": audioMode.name,
      "exportedAt": DateTime.now().toIso8601String(),
      "hasCompatibilityAudio": await stagedCompatibilityDir.exists(),
    };
    await File(
      p.join(staging.path, "meta.json"),
    ).writeAsString(jsonEncode(meta));

    await compute<Map<String, String>, String>(
      _writeProjectBundleArchive,
      <String, String>{'staging': staging.path, 'output': bundlePath},
      debugLabel: 'project-bundle-zip',
    );

    // Cleanup staging
    try {
      await staging.delete(recursive: true);
    } catch (_) {}

    try {
      if (commentsSnapshot != null) {
        commentsSnapshot.validateProject(await ProjectManager.readProjectJson(projectDir));
        commentsSnapshot.validateFor(projectDir);
      }
    } catch (_) {
      await File(bundlePath).delete();
      rethrow;
    }
    if (audioEncodingCache != null) {
      await pruneCloudAudioEncodings(audioEncodingCache, usedEncodings);
    }
    return bundlePath;
  }

  /// Reads only the canonical source document from a downloaded bundle.
  /// This is used to distinguish a real concurrent edit from a harmless cloud
  /// revision that changed only local/session metadata.
  static Future<Map<String, dynamic>?> readCanonicalProjectJsonFromBundle(
    File bundleFile,
  ) async {
    if (!await bundleFile.exists()) return null;
    final input = InputFileStream(bundleFile.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final item in archive) {
        if (item.isDirectory || item.name != 'project.json') continue;
        final decoded = jsonDecode(utf8.decode(item.content));
        return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
      }
    } catch (_) {
      return null;
    } finally {
      input.closeSync();
    }
    return null;
  }

  static Future<void> _convertToFlacLossless({
    required String inPath,
    required String outPath,
  }) async {
    // FLAC is lossless. This preserves audio quality; it just compresses storage.
    // You can add -ar 48000 if you WANT to standardize, but it’s not required.
    final cmd = '-y -i "$inPath" -c:a flac "$outPath"';
    await _runFfmpegOrThrow(command: cmd, outputPath: outPath);
  }

  static Future<void> _runFfmpegOrThrow({
    required String command,
    required String outputPath,
  }) async {
    final session = await FFmpegKit.execute(command);
    final code = await session.getReturnCode();
    final output = File(outputPath);
    // A header-only file is still a valid conversion of a silent or empty
    // clip, so only a failed return code, a missing file, or zero bytes count
    // as a failure here.
    if (!ReturnCode.isSuccess(code) ||
        !output.existsSync() ||
        output.lengthSync() == 0) {
      throw ProcessException(
        'ffmpeg',
        <String>[],
        'Failed to convert audio for the project bundle.',
      );
    }
  }

  static String _sanitizeFileName(String s) {
    final cleaned = s.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return cleaned.isEmpty ? "MixroomProject" : cleaned;
  }

  static Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      final relative = p.relative(entity.path, from: source.path);
      final destination = p.join(target.path, relative);
      if (entity is Directory) {
        await Directory(destination).create(recursive: true);
      } else if (entity is File) {
        await File(destination).parent.create(recursive: true);
        await entity.copy(destination);
      }
    }
  }
}

enum ImportAudioStrategy {
  keepAsBundled, // if bundle has flac, keep flac; if wav keep wav
  convertFlacToWav48k, // if bundle has flac, convert to wav 48k (useful if your engine expects wav)
}

class ProjectBundleImport {
  static const int _maxBundleCompressedBytes =
      ProjectBundleLimits.compressedBytes;
  static const int _maxBundleUncompressedBytes =
      ProjectBundleLimits.extractedBytes;
  static const int _maxArchiveEntries = ProjectBundleLimits.entries;
  static const Set<String> _allowedRootFiles = <String>{
    'project.json',
    'meta.json',
    'comments.json',
  };

  static const String incomingUpdateDirectoryName = '.incoming_update';
  static const String outgoingUpdateSuffix = '.outgoing_update';
  static const String incomingProjectJsonName = 'project.json.incoming';
  static const String _stagedAudioReadyDirectoryName = '_audio_ready';

  static Future<Directory> importMixroomBundle({
    required File bundleFile,
    required ImportAudioStrategy audioStrategy,
    CloudProjectImportContext? cloudContext,
    bool isCloudDownload = false,
    Directory? managedCacheRoot,
    String? cloudWorkspaceId,
    String? cloudOrganizationId,
  }) async {
    if (!bundleFile.existsSync()) throw Exception("Bundle file missing");
    final account = cloudContext?.operation.accountId ?? ProjectManager.libraryAccountId;
    cloudContext?.operation.check();
    final destinationRoot = managedCacheRoot ?? await ProjectManager.ownedProjectsDirectory(accountId: account);

    final tmpDir = await getTemporaryDirectory();
    final unpackDir = await tmpDir.createTemp('mixroom_unpacked_');

    Directory? destProjectDir;
    var importCompleted = false;

    try {
      await _extractValidatedArchive(
        bundleFile: bundleFile,
        unpackDir: unpackDir,
      );
      final jsonMap = await _readIncomingProjectJson(unpackDir);
      if (cloudContext != null) await _validateIncomingCompatibility(unpackDir);
      final incomingName = (jsonMap["name"] as String?) ?? "Imported Project";

      destProjectDir = await ProjectManager.createNewProjectDir(
        name: incomingName,
        managedCacheRoot: destinationRoot,
      );

      if (cloudContext != null) {
        // Hide the allocated directory until its verified content is complete.
        await File(p.join(destProjectDir.path, 'project.json')).delete();
        ProjectManager.assignFreshProjectId(jsonMap);
        ProjectManager.stripFamilyMetadata(jsonMap);
      }
      final resolvedName = p.basename(destProjectDir.path);
      jsonMap["name"] = cloudContext == null ? resolvedName : incomingName;
      jsonMap["lastOpenedAt"] = DateTime.now().millisecondsSinceEpoch;
      ProjectManager.stripCloudSyncMetadata(jsonMap);
      if (account != null) jsonMap['libraryAccountId'] = account;
      if (!isCloudDownload && cloudContext == null) {
        if (cloudWorkspaceId?.isNotEmpty == true) jsonMap['cloudWorkspaceId'] = cloudWorkspaceId;
        if (cloudOrganizationId?.isNotEmpty == true) jsonMap['cloudOrganizationId'] = cloudOrganizationId;
        ProjectManager.assignFreshProjectId(jsonMap);
        ProjectManager.stripFamilyMetadata(jsonMap);
      }

      await _materializeImportedAudio(
        unpackDir: unpackDir,
        destProjectDir: destProjectDir,
        jsonMap: jsonMap,
        audioStrategy: audioStrategy,
      );

      // Imported local bundles are independent discussions. Device state is
      // never adopted from an attached project file.
      await importProjectComments(source: unpackDir, destination: destProjectDir,
          independent: cloudContext == null, localHistorySource: !isCloudDownload && cloudContext == null);
      cloudContext?.apply(jsonMap);

      await _copyIncomingCompatibilityIfPresent(
        unpackDir: unpackDir,
        destProjectDir: destProjectDir,
        sourceProject: jsonMap,
        strict: cloudContext != null,
      );
      await cloudContext?.prepareCommit(directory: destProjectDir, document: jsonMap);
      cloudContext?.operation.check();
      final completedJson = File(
        p.join(
          destProjectDir.path,
          cloudContext == null ? 'project.json' : 'project.json.incoming',
        ),
      );
      await completedJson.writeAsString(jsonEncode(jsonMap), flush: true);
      if (cloudContext != null) {
        cloudContext.operation.check();
        completedJson.renameSync(p.join(destProjectDir.path, 'project.json'));
      }
      // The completed JSON is authoritative, even if account state changes next.
      importCompleted = true;
      await cloudContext?.didCommit();
      return destProjectDir;
    } finally {
      try {
        await unpackDir.delete(recursive: true);
      } catch (_) {}
      if (!importCompleted && destProjectDir != null) {
        try {
          await destProjectDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<void> updateProjectFromMixroomBundle({
    required Directory projectDir,
    required File bundleFile,
    required ImportAudioStrategy audioStrategy,
    CloudProjectImportContext? cloudContext,
  }) async {
    if (!bundleFile.existsSync()) throw Exception("Bundle file missing");
    if (!await projectDir.exists()) {
      throw Exception("Project folder missing");
    }
    final existingJsonFile = File(p.join(projectDir.path, "project.json"));
    if (!await existingJsonFile.exists()) {
      throw Exception("project.json missing in ${projectDir.path}");
    }

    await recoverInterruptedUpdate(projectDir);

    final localJson = await ProjectManager.readProjectJson(projectDir);
    final liveAudioDir = ProjectManager.audioDir(projectDir);
    final liveCompatibilityDir = ProjectCompatibilityService.directoryFor(
      projectDir,
    );
    final stagingDir = Directory(
      p.join(projectDir.path, incomingUpdateDirectoryName),
    );
    await stagingDir.create(recursive: true);
    final incomingJsonFile = File(
      p.join(projectDir.path, incomingProjectJsonName),
    );

    // Commit point: renaming project.json.incoming over project.json. Until
    // then every step can be undone from the *.outgoing_update folders; after
    // it the new project is the truth and only cleanup remains.
    var committed = false;
    try {
      await _extractValidatedArchive(
        bundleFile: bundleFile,
        unpackDir: stagingDir,
      );
      final jsonMap = await _readIncomingProjectJson(stagingDir);
      if (cloudContext != null) {
        await _validateIncomingCompatibility(stagingDir);
      }

      final stagedReadyRoot = Directory(
        p.join(stagingDir.path, _stagedAudioReadyDirectoryName),
      );
      final shippedFileNames = await _materializeImportedAudio(
        unpackDir: stagingDir,
        destProjectDir: stagedReadyRoot,
        jsonMap: jsonMap,
        audioStrategy: audioStrategy,
      );
      final stagedAudioDir = Directory(p.join(stagedReadyRoot.path, 'audio'));
      await _verifyImportedTrackFiles(
        audioDir: stagedAudioDir,
        jsonMap: jsonMap,
        shippedFileNames: shippedFileNames,
      );

      final localProjectId = (localJson['projectId'] ?? localJson['project_id'])
          ?.toString()
          .trim();
      if (localProjectId != null && localProjectId.isNotEmpty) {
        jsonMap['projectId'] = localProjectId;
        jsonMap.remove('project_id');
      } else {
        ProjectManager.ensureProjectIdInJson(jsonMap);
      }
      jsonMap['name'] = p.basename(projectDir.path);
      if (localJson.containsKey('createdAt')) {
        jsonMap['createdAt'] = localJson['createdAt'];
      }
      jsonMap['lastOpenedAt'] = DateTime.now().millisecondsSinceEpoch;
      // Frozen mixes never sync, so the family link between this project and
      // a Frozen mix made on this device only exists here. Keep it, otherwise
      // the Cloud copy would split the pair back into two unrelated projects.
      _preserveLocalFamilyMetadata(localJson: localJson, incoming: jsonMap);
      ProjectManager.stripCloudSyncMetadata(jsonMap);

      cloudContext?.apply(jsonMap);
      if (localJson['libraryAccountId'] != null) {
        jsonMap['libraryAccountId'] = localJson['libraryAccountId'];
      }
      if (cloudContext != null) {
        await ProjectCompatibilityService.rebaseForImportedProject(
          projectDir: stagingDir,
          sourceProject: jsonMap,
          strict: true,
        );
        final assets = await CloudProjectAssetIndex.read(stagingDir,
            audioDirectory: stagedAudioDir);
        final fingerprint = await assets.fingerprint();
        await cloudContext.prepareCommit(directory: projectDir,
            document: jsonMap, assetsFingerprint: fingerprint);
        cloudContext.operation.check();
        // The swap preserves these files' stats. A failed swap leaves a
        // conservative baseline mismatch rather than marking old work synced.
        await assets.saveBaseline(fingerprint, destination: projectDir);
      }
      await incomingJsonFile.writeAsString(jsonEncode(jsonMap), flush: true);

      await ProjectFileOperations.exclusive(projectDir, () async {
        try {
          await cloudContext?.checkLocal(projectDir);
          await _swapDirectory(incoming: stagedAudioDir, dest: liveAudioDir);
          await _swapDirectory(
            incoming: Directory(
              p.join(stagingDir.path, ProjectCompatibilityService.directoryName),
            ),
            dest: liveCompatibilityDir,
          );
          cloudContext?.operation.check();
          if (cloudContext == null) {
            await _renameOver(incomingJsonFile, existingJsonFile);
          } else {
            // Do not delete the old JSON as a fallback after a failed commit.
            await incomingJsonFile.rename(existingJsonFile.path);
          }
          committed = true;
          await cloudContext?.didCommit();
          // Only committed updates can invalidate editor recovery state.
          await clearImportedEditorState(projectDir);
        } catch (_) {
          if (!committed) {
            await _restoreOutgoingDirectory(liveCompatibilityDir);
            await _restoreOutgoingDirectory(liveAudioDir);
          }
          rethrow;
        }
      });

      // The update is committed. Undo history and recovery snapshots still
      // describe the old project, so an undo or a recovery prompt could put
      // it back over the new one. Only clear them after the commit so a
      // failed update leaves them intact.
      // Past the commit the project is already the new one, so a problem
      // here must not be reported as a failed update. A stale manifest only
      // makes the compatibility copy look unprepared until the next Prepare.
      try {
        if (cloudContext == null && await liveCompatibilityDir.exists()) {
          await ProjectCompatibilityService.rebaseForImportedProject(
            projectDir: projectDir,
            sourceProject: jsonMap,
          );
        }
      } catch (error) {
        debugPrint('Compatibility rebase after cloud update failed: $error');
      }
    } catch (error) {
      if (!committed) {
        await _restoreOutgoingDirectory(liveCompatibilityDir);
        await _restoreOutgoingDirectory(liveAudioDir);
        try {
          if (await incomingJsonFile.exists()) {
            await incomingJsonFile.delete();
          }
        } catch (_) {}
      }
      if (!committed) rethrow;
      debugPrint(
        'Cloud update committed; editor cleanup will be retried on open.',
      );
    } finally {
      if (committed) {
        for (final dir in [liveAudioDir, liveCompatibilityDir]) {
          try {
            await _deleteOutgoingDirectory(dir);
          } catch (_) {
            debugPrint(
              'Cloud update committed; an old asset directory awaits cleanup.',
            );
          }
        }
      }
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  static Future<void> _renameOver(File source, File target) async {
    try {
      await source.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) {
        await target.delete();
      }
      await source.rename(target.path);
    }
  }

  static Future<void> _extractValidatedArchive({
    required File bundleFile,
    required Directory unpackDir,
  }) async {
    final archive = _decodeValidatedArchive(bundleFile);
    for (final item in archive) {
      final outPath = _resolveExtractPath(unpackDir, item.name);
      if (item.isDirectory) {
        await Directory(outPath).create(recursive: true);
        continue;
      }

      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      final output = OutputFileStream(outFile.path);
      try {
        item.writeContent(output);
      } finally {
        await output.close();
        item.clear();
      }
    }
  }

  static void _preserveLocalFamilyMetadata({
    required Map<String, dynamic> localJson,
    required Map<String, dynamic> incoming,
  }) {
    final localFamilyId = (localJson['familyId'] ?? '').toString().trim();
    if (localFamilyId.isEmpty) return;
    incoming['familyId'] = localFamilyId;
    final localMixKind = (localJson['mixKind'] ?? '').toString().trim();
    if (localMixKind.isNotEmpty) {
      incoming['mixKind'] = localMixKind;
    } else {
      incoming.remove('mixKind');
    }
    final localForkedFrom = (localJson['forkedFromProjectId'] ?? '')
        .toString()
        .trim();
    if (localForkedFrom.isNotEmpty) {
      incoming['forkedFromProjectId'] = localForkedFrom;
    } else {
      incoming.remove('forkedFromProjectId');
    }
  }

  static Future<Map<String, dynamic>> _readIncomingProjectJson(
    Directory unpackDir,
  ) async {
    final incomingJsonFile = File(p.join(unpackDir.path, "project.json"));
    if (!incomingJsonFile.existsSync()) {
      throw Exception("Bundle missing project.json");
    }
    final decoded = jsonDecode(incomingJsonFile.readAsStringSync());
    if (decoded is! Map) {
      throw Exception("Bundle project.json is invalid");
    }
    return Map<String, dynamic>.from(decoded);
  }

  /// Copies or converts the bundle's audio files into [destProjectDir] and
  /// returns the file names that now exist there.
  static Future<Set<String>> _materializeImportedAudio({
    required Directory unpackDir,
    required Directory destProjectDir,
    required Map<String, dynamic> jsonMap,
    required ImportAudioStrategy audioStrategy,
  }) async {
    final srcAudioDir = Directory(p.join(unpackDir.path, "audio"));
    final dstAudioDir = Directory(p.join(destProjectDir.path, "audio"));
    await dstAudioDir.create(recursive: true);
    final fileNameRemap = <String, String>{};

    if (await srcAudioDir.exists()) {
      final files = srcAudioDir.listSync(followLinks: false).whereType<File>();
      for (final f in files) {
        final ext = p.extension(f.path).toLowerCase();
        final base = p.basenameWithoutExtension(f.path);

        if (audioStrategy == ImportAudioStrategy.convertFlacToWav48k &&
            ext == ".flac") {
          final outName = "$base.wav";
          final outWav = File(p.join(dstAudioDir.path, outName));
          final cmd =
              '-y -i "${f.path}" -c:a pcm_s16le -ar 48000 "${outWav.path}"';
          await ProjectBundle._runFfmpegOrThrow(
            command: cmd,
            outputPath: outWav.path,
          );
          fileNameRemap[p.basename(f.path)] = outName;
        } else {
          final outName = p.basename(f.path);
          await f.copy(p.join(dstAudioDir.path, outName));
          fileNameRemap[p.basename(f.path)] = outName;
        }
      }
    }

    final shipped = fileNameRemap.values.toSet();
    if (fileNameRemap.isEmpty) return shipped;
    final tracks = (jsonMap["tracks"] as List?) ?? const [];
    for (final t in tracks) {
      final track = (t as Map).cast<String, dynamic>();
      final original = track["fileName"] as String?;
      if (original == null) continue;
      final remapped = fileNameRemap[original];
      if (remapped != null) {
        track["fileName"] = remapped;
      }
    }
    return shipped;
  }

  /// Confirms every audio clip the bundle shipped landed in [audioDir].
  ///
  /// MIDI clips are skipped: their `fileName` is a placeholder for a render
  /// that is produced on demand and never travels inside the bundle. Files
  /// the bundle never contained are skipped too, so a clip that was already
  /// missing on the source device keeps importing the same way it always has.
  static Future<void> _verifyImportedTrackFiles({
    required Directory audioDir,
    required Map<String, dynamic> jsonMap,
    required Set<String> shippedFileNames,
  }) async {
    final tracks = (jsonMap['tracks'] as List?) ?? const [];
    for (final t in tracks) {
      if (t is! Map) continue;
      if (ClipKindWire.fromWire(t['clipType']?.toString()) == ClipKind.midi) {
        continue;
      }
      final fileName = (t['fileName'] ?? '').toString().trim();
      if (fileName.isEmpty) continue;
      if (!shippedFileNames.contains(p.basename(fileName))) continue;
      final file = File(p.join(audioDir.path, p.basename(fileName)));
      if (!await file.exists() || file.lengthSync() <= 0) {
        throw Exception('Bundle audio is missing $fileName');
      }
    }
  }

  /// A verified recipient import must not expose old undo/recovery against its
  /// new base. Strict callers retain pending access bookkeeping on failure.
  static Future<void> clearImportedEditorState(
    Directory projectDir, {
    bool strict = false,
  }) async {
    for (final dir in <Directory>[
      ProjectUndoHistoryStore.directoryFor(projectDir),
      JsonAudioProjectPersistence.recoveryDirectoryFor(projectDir),
    ]) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (error) {
        if (strict) rethrow;
        debugPrint('Could not clear ${p.basename(dir.path)}: $error');
      }
    }
  }

  /// Repairs a project folder after a Cloud update was interrupted (crash,
  /// kill, power loss). Safe to call on a healthy folder: it does nothing.
  ///
  /// - `project.json.incoming` still present -> the update never committed:
  ///   put every `*.outgoing_update` folder back and drop the incoming file.
  /// - no incoming file -> the update committed (or never started): drop any
  ///   leftover `*.outgoing_update` folders.
  /// - incoming present but `project.json` missing -> the commit rename was
  ///   cut in half; the folders are already the new ones, so finish it.
  static Future<void> recoverInterruptedUpdate(Directory projectDir) async {
    if (!await projectDir.exists()) return;
    final stagingDir = Directory(
      p.join(projectDir.path, incomingUpdateDirectoryName),
    );
    try {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    } catch (_) {}

    final liveDirs = <Directory>[
      ProjectManager.audioDir(projectDir),
      ProjectCompatibilityService.directoryFor(projectDir),
    ];
    final incomingJsonFile = File(
      p.join(projectDir.path, incomingProjectJsonName),
    );
    final projectJsonFile = File(p.join(projectDir.path, 'project.json'));

    if (await incomingJsonFile.exists()) {
      if (await projectJsonFile.exists()) {
        for (final dir in liveDirs) {
          await _restoreOutgoingDirectory(dir);
        }
        await incomingJsonFile.delete();
      } else {
        await incomingJsonFile.rename(projectJsonFile.path);
      }
    }
    for (final dir in liveDirs) {
      try {
        await _deleteOutgoingDirectory(dir);
      } catch (_) {
        // The current JSON/content already committed; retain the old assets
        // for another cleanup attempt without blocking the current project.
        debugPrint(
          'Committed project opened with old assets awaiting cleanup.',
        );
      }
    }
  }

  static Future<void> _swapDirectory({
    required Directory incoming,
    required Directory dest,
  }) async {
    final outgoing = Directory('${dest.path}$outgoingUpdateSuffix');
    if (await outgoing.exists()) {
      await outgoing.delete(recursive: true);
    }

    if (!await incoming.exists()) {
      if (await dest.exists()) {
        await dest.rename(outgoing.path);
      }
      return;
    }

    if (await dest.exists()) {
      await dest.rename(outgoing.path);
    }
    try {
      await incoming.rename(dest.path);
    } catch (_) {
      if (await outgoing.exists() && !await dest.exists()) {
        await outgoing.rename(dest.path);
      }
      rethrow;
    }
  }

  static Future<void> _restoreOutgoingDirectory(Directory dest) async {
    final outgoing = Directory('${dest.path}$outgoingUpdateSuffix');
    if (!await outgoing.exists()) return;
    if (await dest.exists()) {
      await dest.delete(recursive: true);
    }
    await outgoing.rename(dest.path);
  }

  static Future<void> _deleteOutgoingDirectory(Directory dest) async {
    final outgoing = Directory('${dest.path}$outgoingUpdateSuffix');
    if (await outgoing.exists()) {
      await outgoing.delete(recursive: true);
    }
  }

  static Future<void> _copyIncomingCompatibilityIfPresent({
    required Directory unpackDir,
    required Directory destProjectDir,
    required Map<String, dynamic> sourceProject,
    bool strict = false,
  }) async {
    final sourceCompatibilityDir = Directory(
      p.join(unpackDir.path, ProjectCompatibilityService.directoryName),
    );
    if (!await sourceCompatibilityDir.exists()) return;
    final destinationCompatibilityDir =
        ProjectCompatibilityService.directoryFor(destProjectDir);
    await ProjectBundle._copyDirectory(
      sourceCompatibilityDir,
      destinationCompatibilityDir,
    );
    await ProjectCompatibilityService.rebaseForImportedProject(
      projectDir: destProjectDir,
      sourceProject: sourceProject,
      strict: strict,
    );
  }

  static Future<void> _validateIncomingCompatibility(
    Directory unpackDir,
  ) async {
    final compatibility = ProjectCompatibilityService.directoryFor(unpackDir);
    if (await compatibility.exists() &&
        !await ProjectCompatibilityService.isCurrent(unpackDir)) {
      // Keep canonical plugin state; never rebase stale renders into current ones.
      await compatibility.delete(recursive: true);
    }
  }

  static Archive _decodeValidatedArchive(File bundleFile) {
    final bundleLength = bundleFile.lengthSync();
    if (bundleLength <= 0) {
      throw Exception("Bundle is empty");
    }
    if (bundleLength > _maxBundleCompressedBytes) {
      throw Exception("Bundle is too large to import safely");
    }

    final input = InputFileStream(bundleFile.path);
    late final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } finally {
      input.closeSync();
    }

    if (archive.isEmpty) {
      throw Exception("Bundle archive is empty");
    }

    var totalUncompressedBytes = 0;
    var entryCount = 0;
    var hasProjectJson = false;
    final seenPaths = <String>{};

    for (final item in archive) {
      entryCount += 1;
      if (entryCount > _maxArchiveEntries) {
        throw Exception("Bundle contains too many files");
      }

      final normalizedName = _normalizeArchiveEntryName(item.name);
      if (!seenPaths.add(normalizedName)) {
        throw Exception("Bundle contains duplicate files");
      }
      if (item.isSymbolicLink) {
        throw Exception("Bundle contains unsupported symbolic links");
      }
      if (!_isAllowedArchivePath(
        normalizedName,
        isDirectory: item.isDirectory,
      )) {
        throw Exception("Bundle contains unsupported files");
      }

      item.name = normalizedName;
      if (item.isFile) {
        if (item.size < 0) {
          throw Exception("Bundle contains an invalid file entry");
        }
        totalUncompressedBytes += item.size;
        if (totalUncompressedBytes > _maxBundleUncompressedBytes) {
          throw Exception("Bundle expands beyond the safe import limit");
        }
        if (normalizedName == "project.json") {
          hasProjectJson = true;
        }
      }
    }

    if (!hasProjectJson) {
      throw Exception("Bundle missing project.json");
    }
    return archive;
  }

  static String _normalizeArchiveEntryName(String rawName) {
    final normalized = p.posix.normalize(rawName.replaceAll('\\', '/').trim());
    final withoutLeadingSlash = normalized.startsWith('/')
        ? normalized.substring(1)
        : normalized;
    if (withoutLeadingSlash.isEmpty ||
        withoutLeadingSlash == '.' ||
        withoutLeadingSlash == '..' ||
        p.posix.isAbsolute(withoutLeadingSlash) ||
        withoutLeadingSlash.startsWith('../') ||
        withoutLeadingSlash.contains('/../')) {
      throw Exception("Bundle contains an invalid path");
    }
    return withoutLeadingSlash;
  }

  static bool _isAllowedArchivePath(
    String normalizedPath, {
    required bool isDirectory,
  }) {
    if (_allowedRootFiles.contains(normalizedPath)) {
      return !isDirectory;
    }
    if (normalizedPath == 'audio') {
      return isDirectory;
    }
    if (normalizedPath.startsWith('audio/')) {
      final relative = normalizedPath.substring('audio/'.length);
      if (relative.isEmpty) return isDirectory;
      return !isDirectory &&
          !relative.contains('/') &&
          !relative.contains('\\') &&
          p.basename(relative) == relative;
    }
    final root = ProjectCompatibilityService.directoryName;
    if (normalizedPath == root ||
        normalizedPath ==
            '$root/${ProjectCompatibilityService.audioDirectoryName}') {
      return isDirectory;
    }
    if (normalizedPath ==
            '$root/${ProjectCompatibilityService.projectionFileName}' ||
        normalizedPath ==
            '$root/${ProjectCompatibilityService.manifestFileName}') {
      return !isDirectory;
    }
    final prefix = '$root/${ProjectCompatibilityService.audioDirectoryName}/';
    if (!normalizedPath.startsWith(prefix)) return false;
    final relative = normalizedPath.substring(prefix.length);
    return !isDirectory &&
        relative.isNotEmpty &&
        !relative.contains('/') &&
        !relative.contains('\\') &&
        p.basename(relative) == relative;
  }

  static String _resolveExtractPath(Directory unpackDir, String archivePath) {
    final resolved = p.normalize(
      p.joinAll(<String>[unpackDir.path, ...p.posix.split(archivePath)]),
    );
    final root = p.normalize(unpackDir.path);
    if (resolved != root && !p.isWithin(root, resolved)) {
      throw Exception("Bundle attempted to write outside the import directory");
    }
    return resolved;
  }
}
