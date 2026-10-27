import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';

class CloudProjectImportContext {
  const CloudProjectImportContext({
    required this.verified,
    required this.operation,
    this.expectedLocalFingerprint,
    this.expectedAssetsFingerprint,
    this.expectedLocalTitle,
    this.beforeCommit,
    this.prepareCache,
    this.prepareCacheAssets,
    this.commitCache,
  });
  final VerifiedCloudDownload verified;
  final CloudDownloadOperation operation;
  final String? expectedLocalFingerprint,
      expectedAssetsFingerprint,
      expectedLocalTitle;
  final Future<void> Function()? beforeCommit;
  final Future<void> Function(Directory, Map<String, dynamic>)? prepareCache;
  final Future<void> Function()? commitCache;
  final Future<void> Function(Directory, Map<String, dynamic>, String)?
  prepareCacheAssets;

  void apply(Map<String, dynamic> json) {
    operation.check();
    if (operation.accountId != verified.accountId) {
      throw const CloudDownloadException(
        'ACCESS_DENIED',
        'This cloud project belongs to a different account.',
      );
    }
    if (verified.isEditor) json.remove('undoHistory');
    if (verified.displayName.isNotEmpty) json['name'] = verified.displayName;
    for (final entry in {
      'cloudWorkspaceId': verified.workspaceId,
      'cloudOrganizationId': verified.organizationId,
    }.entries) {
      if (entry.value.isEmpty) { json.remove(entry.key); }
      else { json[entry.key] = entry.value; }
    }
    json['cloudProjectId'] = verified.projectId;
    json['cloudGroupId'] = verified.groupId;
    json['cloudMemberKind'] = verified.memberKind;
    json['mixKind'] = verified.memberKind;
    json['cloudAccountId'] = verified.accountId;
    json['libraryAccountId'] = verified.accountId;
    json['cloudDocumentRevision'] = verified.revision;
    json.remove('cloudPublicationId');
    json.remove('cloudPublishedAssetsFingerprint');
    json['cloudPublishedName'] = json['name'];
    json['cloudSyncedAt'] = DateTime.now().toUtc().toIso8601String();
    json['cloudChangeFingerprint'] =
        ProjectCompatibilityService.cloudChangeFingerprint(json);
  }

  Future<void> prepareCommit({
    required Directory directory,
    required Map<String, dynamic> document,
    String? assetsFingerprint,
  }) async {
    operation.check();
    await beforeCommit?.call();
    operation.check();
    final preparedAssets = assetsFingerprint ?? await cloudProjectAssetsFingerprint(
        directory, includeCompatibility: true, recordBaseline: true);
    if (verified.role == 'owner') document['cloudPublishedAssetsFingerprint'] = preparedAssets;
    await prepareCacheAssets?.call(
      directory,
      document,
      preparedAssets,
    );
    operation.check();
    await prepareCache?.call(directory, document);
    operation.check();
  }

  Future<void> didCommit() async {
    // Content has committed. Failure retains the pending cache receipt and is
    // reported as a bookkeeping failure, never as an unchanged project.
    try {
      await commitCache?.call();
    } catch (_) {
      throw const CloudDownloadException(
        'CACHE_COMMITTED_ACCESS_PENDING',
        'The download was imported. Access bookkeeping needs recovery; reopen to retry.',
      );
    }
  }

  Future<void> checkLocal(Directory directory) async {
    operation.check();
    final source = jsonDecode(
      await File('${directory.path}/project.json').readAsString(),
    );
    operation.check();
    if (source is! Map) throw const FormatException('Invalid local project');
    final json = Map<String, dynamic>.from(source);
    final account = (json['libraryAccountId'] ?? json['cloudAccountId'] ?? '').toString();
    final group = (json['cloudGroupId'] ?? '').toString();
    final project = (json['cloudProjectId'] ?? json['cloud_project_id'] ?? '')
        .toString();
    if ((account.isNotEmpty && account != verified.accountId) ||
        (group.isNotEmpty && group != verified.groupId) ||
        (project.isNotEmpty && project != verified.projectId) ||
        (expectedLocalTitle != null && json['name'] != expectedLocalTitle) ||
        (expectedAssetsFingerprint != null &&
            await cloudProjectAssetsFingerprint(
                  directory,
                  includeCompatibility: true,
                ) !=
                expectedAssetsFingerprint) ||
        (expectedLocalFingerprint != null &&
            ProjectCompatibilityService.cloudChangeFingerprint(json) !=
                expectedLocalFingerprint)) {
      throw const CloudDownloadException(
        'LOCAL_WORK_CHANGED',
        'Your local project changed during the download. It was kept. Please reopen it to choose which version to use.',
      );
    }
  }
}
