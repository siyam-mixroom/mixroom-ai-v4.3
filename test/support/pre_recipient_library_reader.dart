// Exact flat library reader from PRO-117 pre-recipient commit 5f63eeb0.
// Only root/path dependencies are supplied by this fixture; the reader is unchanged.
import 'dart:convert';
import 'dart:io';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';

class PreRecipientLibraryReader {
  static Directory? _rootDirectoryOverrideForTesting;
  static Future<Directory> _rootDir() async => _rootDirectoryOverrideForTesting!;
  static File _projectJsonFile(Directory dir) => File('${dir.path}/project.json');
  static Future<List<ProjectMeta>> read(Directory root) {
    _rootDirectoryOverrideForTesting = root;
    return listProjects();
  }
  static Future<List<ProjectMeta>> listProjects() async {
    final root = await _rootDir();
    final metas = <ProjectMeta>[];
    final useSynchronousTestIo = _rootDirectoryOverrideForTesting != null;
    final entities = useSynchronousTestIo
        ? root.listSync(followLinks: false)
        : await root.list(followLinks: false).toList();
    for (final entity in entities) {
      if (entity is! Directory) continue;
      final d = entity;
      final f = _projectJsonFile(d);
      final exists = useSynchronousTestIo ? f.existsSync() : await f.exists();
      if (!exists) continue;
      try {
        final contents = useSynchronousTestIo
            ? f.readAsStringSync()
            : await f.readAsString();
        final json = jsonDecode(contents) as Map<String, dynamic>;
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

}
