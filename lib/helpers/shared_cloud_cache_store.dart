import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

const _unavailable = CloudDownloadException(
  'CACHE_ACCESS_UNAVAILABLE',
  'This shared copy needs access verification. Its files have been kept.',
);

class SharedCloudCacheRecord {
  SharedCloudCacheRecord(
    this.verified,
    this.directory,
    this.localProjectId,
    this.fingerprint,
    this.ownerDisplayName,
    this.verifiedAt, {
    this.accessRole,
    this.accessVerifiedAt,
    this.baselineTitle,
    this.assetsFingerprint,
    this.assetsFingerprintScope,
    this.publicationId,
  });
  final VerifiedCloudDownload verified;
  final Directory directory;
  final String localProjectId, fingerprint, ownerDisplayName;
  final String verifiedAt;
  final String? accessRole, accessVerifiedAt, baselineTitle, assetsFingerprint;
  final String? publicationId;
  final String? assetsFingerprintScope;
  String get currentRole => accessRole ?? verified.role;
  bool get isEditor => currentRole == 'editor';
  bool get hasEditorProvenance => verified.isEditor || baselineTitle != null;
  String get key =>
      jsonEncode([verified.accountId, verified.groupId, verified.projectId]);

  factory SharedCloudCacheRecord.incoming(
    VerifiedCloudDownload verified,
    Directory directory,
    Map<String, dynamic> json,
    String ownerDisplayName,
  ) => SharedCloudCacheRecord(
    verified,
    directory.absolute,
    json['projectId'] as String,
    ProjectCompatibilityService.cloudChangeFingerprint(json),
    ownerDisplayName,
    DateTime.now().toUtc().toIso8601String(),
  );

  Map<String, dynamic> toJson() => {
    'account': verified.accountId,
    'group': verified.groupId,
    'project': verified.projectId,
    'owner': verified.effectiveOwnerId,
    if (verified.workspaceId.isNotEmpty) 'workspace_id': verified.workspaceId,
    if (verified.workspaceId.isNotEmpty) 'workspace_can_write': verified.workspaceCanWrite,
    if (verified.organizationId.isNotEmpty) 'organization_id': verified.organizationId,
    'role': verified.role,
    if (verified.memberKind == 'frozen') 'member_kind': verified.memberKind,
    if(verified.linkReference!=null) 'access_source':verified.accessSource,
    if(verified.linkReference!=null) 'link_reference':verified.linkReference,
    'revision': verified.revision,
    'size': verified.sizeBytes,
    'md5': verified.contentMd5,
    'etag': verified.etag,
    'directory': p.normalize(directory.absolute.path),
    'local_id': localProjectId,
    'fingerprint': fingerprint,
    'owner_label': ownerDisplayName,
    'verified_at': verifiedAt,
    if (accessRole != null) 'record_version': baselineTitle == null ? 1 : 2,
    if (accessRole != null) 'access_role': accessRole,
    if (accessRole != null) 'access_verified_at': accessVerifiedAt,
    if (baselineTitle != null) 'baseline_title': baselineTitle,
    if (assetsFingerprint != null) 'assets_fingerprint': assetsFingerprint,
    if (assetsFingerprintScope != null) 'assets_fingerprint_scope': assetsFingerprintScope,
    if (publicationId != null) 'publication_id': publicationId,
    if (verified.memberKind == 'frozen') 'record_version': 3,
    if (verified.memberKind == 'frozen') 'access_schema_version': baselineTitle == null ? 1 : 2,
  };

  factory SharedCloudCacheRecord.parse(Object? raw) {
    if (raw is! Map) {
      throw _unavailable;
    }
    final j = Map<String, dynamic>.from(raw);
    if (!validCloudProjectScope(j) ||
        (j['workspace_id'] != null && j['workspace_id'] != '' && j['workspace_can_write'] is! bool)) {
      throw _unavailable;
    }
    if (j['assets_fingerprint_scope'] != null &&
        j['assets_fingerprint_scope'] != 'all_assets_v1') {
      throw _unavailable;
    }
    for (final field in [
      'account',
      'group',
      'project',
      'owner',
      'directory',
      'local_id',
      'fingerprint',
      'md5',
      'etag',
      'verified_at',
    ]) {
      if (j[field] is! String || (j[field] as String).isEmpty) {
        throw _unavailable;
      }
    }
    if((j['access_source']!=null && !{'direct','link'}.contains(j['access_source'])) ||
        (j['link_reference']!=null && !validCloudLinkReference(j['link_reference'])) ||
        (j['access_source']=='link' && (j['role']!='viewer' || j['link_reference']==null))){ throw _unavailable; }
    final recordVersion = j['record_version'] ?? 1;
    final version = recordVersion == 3 ? j['access_schema_version'] : recordVersion;
    final memberKind = recordVersion == 3 ? j['member_kind'] : 'original';
    if (!(recordVersion == 1 || recordVersion == 2 || recordVersion == 3) ||
        (recordVersion == 3 && memberKind != 'frozen') ||
        (recordVersion != 3 && j.containsKey('member_kind') && j['member_kind'] != 'original')) {
      throw _unavailable;
    }
    if ((j['publication_id'] != null &&
            (j['publication_id'] is! String ||
                !RegExp(r'^cloud_project_upload#[0-9a-f]{64}$')
                    .hasMatch(j['publication_id']))) ||
        !(version == 1 || version == 2) ||
        !(version == 1
            ? j['role'] == 'viewer'
            : {'viewer', 'editor'}.contains(j['role'])) ||
        (version == 1 &&
            j.containsKey('access_role') &&
            (!{'viewer', 'none'}.contains(j['access_role']) ||
                j['access_verified_at'] is! String ||
                DateTime.tryParse(j['access_verified_at']) == null)) ||
        (version == 2 &&
            (!{'viewer', 'editor', 'none'}.contains(j['access_role']) ||
                j['access_verified_at'] is! String ||
                DateTime.tryParse(j['access_verified_at']) == null ||
                j['baseline_title'] is! String ||
                j['assets_fingerprint'] is! String ||
                !RegExp(r'^[a-f0-9]{64}$')
                    .hasMatch(j['assets_fingerprint']))) ||
        j['owner'] == j['account'] ||
        j['revision'] is! int ||
        j['revision'] < 1 ||
        j['size'] is! int ||
        j['size'] < 1 ||
        !SharedCloudCachePaths.isManaged(Directory(j['directory']))) {
      throw _unavailable;
    }
    try {
      if (base64Decode(j['md5']).length != 16 ||
          DateTime.tryParse(j['verified_at']) == null) {
        throw _unavailable;
      }
    } catch (_) {
      throw _unavailable;
    }
    return SharedCloudCacheRecord(
      VerifiedCloudDownload(
        accountId: j['account'],
        workspaceId: j['workspace_id'] ?? '',
        workspaceCanWrite: j['workspace_can_write'] ?? true,
        organizationId: j['organization_id'] ?? '',
        groupId: j['group'],
        projectId: j['project'],
        ownerId: j['owner'],
        role: j['role'],
        memberKind: memberKind,
        accessSource:j['access_source'] ?? 'direct',
        linkReference:j['link_reference']==null?null:Map<String,dynamic>.from(j['link_reference']),
        revision: j['revision'],
        sizeBytes: j['size'],
        contentMd5: j['md5'],
        etag: j['etag'],
      ),
      Directory(j['directory']),
      j['local_id'],
      j['fingerprint'],
      j['owner_label'] is String ? j['owner_label'] : j['owner'],
      j['verified_at'],
      accessRole: j['access_role'],
      accessVerifiedAt: j['access_verified_at'],
      baselineTitle: version == 2 ? j['baseline_title'] : null,
      assetsFingerprint: version == 2 ? j['assets_fingerprint'] : null,
      assetsFingerprintScope: j['assets_fingerprint_scope'],
      publicationId: j['publication_id'],
    );
  }

  bool matchesDocument(
    Map<String, dynamic> json, {
    bool requireFingerprint = true,
  }) =>
      json['projectId'] == localProjectId &&
      json['cloudAccountId'] == verified.accountId &&
      json['cloudGroupId'] == verified.groupId &&
      json['cloudProjectId'] == verified.projectId &&
      (json['cloudWorkspaceId'] ?? '') == verified.workspaceId &&
      (json['cloudOrganizationId'] ?? '') == verified.organizationId &&
      (json['cloudMemberKind'] ?? 'original') == verified.memberKind &&
      json['cloudDocumentRevision'] == verified.revision &&
      (!requireFingerprint ||
          ProjectCompatibilityService.cloudChangeFingerprint(json) ==
              fingerprint);

  DawProjectAccessContext context(AuthService auth) {
    if (auth.signedInUser?.userId != verified.accountId || !auth.isSignedIn) {
      throw _unavailable;
    }
    return DawProjectAccessContext.fromRetainedSharedAccess(
      auth: auth,
      ownerId: verified.effectiveOwnerId,
      workspaceId: verified.workspaceId,
      organizationId: verified.organizationId,
      workspaceCanWrite: verified.workspaceCanWrite,
      groupId: verified.groupId,
      projectId: verified.projectId,
      revision: verified.revision,
      ownerDisplayName: ownerDisplayName,
      directory: directory,
      localProjectId: localProjectId,
      role: isEditor ? 'editor' : 'viewer',
      memberKind: verified.memberKind,
    );
  }

  SharedCloudCacheRecord withAccess(String role) => SharedCloudCacheRecord(
    verified,
    directory,
    localProjectId,
    fingerprint,
    ownerDisplayName,
    verifiedAt,
    accessRole: role,
    accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
    baselineTitle: baselineTitle,
    assetsFingerprint: assetsFingerprint,
    assetsFingerprintScope: assetsFingerprintScope,
    publicationId: publicationId,
  );

  Future<bool> hasLocalChanges({bool verifyAssetContents = true}) async {
    final json = await ProjectManager.readProjectJson(directory);
    return !matchesDocument(json) ||
        (baselineTitle != null && json['name'] != baselineTitle) ||
        (assetsFingerprint != null &&
            await cloudProjectAssetsFingerprint(
                  directory,
                  includeCompatibility: true,
                  useCache: !verifyAssetContents, recordBaseline: true,
                ) !=
                assetsFingerprint);
  }
}

/// One registry outside bundle directories. A pending receipt protects the cache
/// before project.json becomes visible and lets existing import markers recover
/// either committed result. No cloud capability or credentials are persisted.
class SharedCloudCacheStore {
  SharedCloudCacheStore(this.library);
  final Directory library;
  Directory get root => SharedCloudCachePaths.container(library);
  File get file => File(p.join(root.path, '.access_v1.json'));

  Future<Map<String, dynamic>> _read() async {
    if (await File(p.join(root.path, 'project.json')).exists()) {
      throw _unavailable;
    }
    if (!await file.exists()) {
      return {};
    }
    try {
      final json = decodeProjectLibraryMetadata(await file.readAsString(), library);
      if (json is! Map || json['version'] != 1 || json['records'] is! Map) {
        throw _unavailable;
      }
      final records = Map<String, dynamic>.from(json['records']);
      for (final entry in records.entries) {
        final row = entry.value;
        if (row is! Map || (row['current'] == null && row['pending'] == null)) {
          throw _unavailable;
        }
        if (!{null, 'import', 'publication'}.contains(row['pending_kind'])) {
          throw _unavailable;
        }
        if (row['pending_kind'] == 'publication' &&
            (row['pending'] == null ||
                row['current'] == null ||
                (row['pending'] as Map)['publication_id'] == null)) {
          throw _unavailable;
        }
        for (final raw in [row['current'], row['pending']]) {
          if (raw == null) {
            continue;
          }
          final record = SharedCloudCacheRecord.parse(raw);
          if (record.key != entry.key) {
            throw _unavailable;
          }
          _validate(record, record.verified.accountId, record.directory);
        }
      }
      return records;
    } catch (_) {
      throw _unavailable;
    }
  }

  Future<void> ensureAvailable() async {
    await _read();
  }

  Future<T> _mutate<T>(Future<T> Function(Map<String, dynamic>) action) =>
      ProjectFileOperations.exclusive(root, () async {
        final records = await _read();
        final before = jsonEncode(records);
        final result = await action(records);
        if (before == jsonEncode(records)) {
          return result;
        }
        await root.create(recursive: true);
        final temporary = File('${file.path}.incoming');
        await temporary.writeAsString(
          jsonEncode({'version': 1, 'records': records}),
          flush: true,
        );
        await temporary.rename(file.path);
        return result;
      });

  void _validate(
    SharedCloudCacheRecord record,
    String account,
    Directory directory,
  ) {
    final expectedRoot = SharedCloudCachePaths.accountRoot(library, account);
    if (record.verified.accountId != account ||
        !{'viewer', 'editor'}.contains(record.verified.role) ||
        record.verified.effectiveOwnerId == account ||
        p.normalize(record.directory.absolute.path) !=
            p.normalize(directory.absolute.path) ||
        p.normalize(directory.absolute.parent.path) !=
            p.normalize(expectedRoot.absolute.path)) {
      throw _unavailable;
    }
  }

  /// Access changes never alter the imported publication or local content.
  Future<SharedCloudCacheRecord> updateAccess(
    SharedCloudCacheRecord record,
    String role, {
    void Function()? requireCurrent,
  }) => _mutate((records) async {
    requireCurrent?.call();
    if (!{'viewer', 'editor', 'none'}.contains(role)) {
      throw _unavailable;
    }
    final row = records[record.key];
    if (row is! Map ||
        row['pending'] != null ||
        jsonEncode(row['current']) != jsonEncode(record.toJson())) {
      throw _unavailable;
    }
    // Legacy Viewer records stay legacy unless a verified import upgrades them.
    if (record.accessRole == null) {
      if (role == 'editor') {
        throw _unavailable;
      }
      return record;
    }
    final updated = record.withAccess(role);
    records[record.key] = {'current': updated.toJson()};
    return updated;
  });

  /// A verified metadata rename does not advance the cached publication base.
  Future<SharedCloudCacheRecord> refreshTitle(
    SharedCloudCacheRecord record,
    VerifiedCloudDownload latest, {
    required void Function() requireCurrent,
  }) async {
    if (latest.displayName.isEmpty || latest.revision != record.verified.revision) return record;
    if (latest.accountId != record.verified.accountId || latest.groupId != record.verified.groupId ||
        latest.projectId != record.verified.projectId || latest.effectiveOwnerId != record.verified.effectiveOwnerId) {
      throw _unavailable;
    }
    var updated = record;
    await ProjectManager.mergeCloudPublication(record.directory, (document) async {
      await _mutate((records) async {
        requireCurrent();
        final row = records[record.key];
        if (row is! Map || row['pending'] != null ||
            jsonEncode(row['current']) != jsonEncode(record.toJson()) ||
            !record.matchesDocument(document, requireFingerprint: false)) {
          throw _unavailable;
        }
        if ((record.baselineTitle != null && document['name'] != record.baselineTitle) ||
            document['name'] == latest.displayName) {
          return;
        }
        document['name'] = document['cloudPublishedName'] = latest.displayName;
        updated = SharedCloudCacheRecord.parse({
          ...record.toJson(),
          if (record.baselineTitle != null) 'baseline_title': latest.displayName,
        });
        records[record.key] = {'current': updated.toJson()};
      });
    }, requireWrite: requireCurrent, skipIfUnchanged: true);
    return updated;
  }

  /// Denial is independent of import success, including a retained pending import.
  /// Historical publication provenance remains intact; legacy Viewer rows stay View.
  Future<void> recordAccessDenied(
    String account,
    String group,
    String project, {
    required void Function() requireCurrent,
  }) {
    requireCurrent();
    if (!file.existsSync()) {
      return Future.value();
    }
    return _mutate((records) async {
      requireCurrent();
      final key = jsonEncode([account, group, project]);
      final row = records[key];
      if (row is! Map) {
        return;
      }
      for (final field in ['current', 'pending']) {
        if (row[field] == null) {
          continue;
        }
        final record = SharedCloudCacheRecord.parse(row[field]);
        _validate(record, account, record.directory);
        row[field] = record.withAccess('none').toJson();
      }
    });
  }

  Future<void> recordGroupAccessDenied(String account, String group, {
    required void Function() requireCurrent,
  }) => _mutate((records) async {
    requireCurrent();
    for (final entry in records.entries) {
      final identity = jsonDecode(entry.key);
      if (identity is! List || identity.length != 3 || identity[0] != account || identity[1] != group) continue;
      final row = entry.value;
      if (row is! Map) throw _unavailable;
      for (final field in ['current', 'pending']) {
        if (row[field] == null) continue;
        final record = SharedCloudCacheRecord.parse(row[field]);
        _validate(record, account, record.directory);
        if (record.verified.groupId != group) throw _unavailable;
        row[field] = record.withAccess('none').toJson();
      }
    }
    requireCurrent();
  });

  /// Refresh may reduce access on both sides of an in-flight commit, but never
  /// upgrade it or replace publication provenance with a manifest's revision.
  Future<String> retainAccessCheck(
    SharedCloudCacheRecord binding,
    String role, {
    required void Function() requireCurrent,
  }) => _mutate((records) async {
    requireCurrent();
    const rank = {'none': 0, 'viewer': 1, 'editor': 2};
    if (!rank.containsKey(role)) throw _unavailable;
    final row = records[binding.key];
    if (row is! Map) throw _unavailable;
    var effective = role;
    final snapshots = <String, SharedCloudCacheRecord>{};
    for (final field in ['current', 'pending']) {
      if (row[field] == null) continue;
      final current = SharedCloudCacheRecord.parse(row[field]);
      _validate(current, binding.verified.accountId, binding.directory);
      if (current.localProjectId != binding.localProjectId ||
          current.verified.effectiveOwnerId !=
              binding.verified.effectiveOwnerId) {
        throw _unavailable;
      }
      snapshots[field] = current;
      // Legacy Viewer records can retain a denial, but never Editor authority.
      if (rank[current.currentRole]! < rank[effective]!) {
        effective = current.currentRole;
      }
    }
    for (final entry in snapshots.entries) {
      final current = entry.value;
      row[entry.key] = current.withAccess(effective).toJson();
    }
    requireCurrent();
    return effective;
  });

  Future<void> prepare(SharedCloudCacheRecord candidate) =>
      _mutate((records) async {
        _validate(candidate, candidate.verified.accountId, candidate.directory);
        final prior = records[candidate.key];
        if (prior != null && prior is! Map) {
          throw _unavailable;
        }
        if (prior is Map && prior['pending'] != null) {
          throw _unavailable;
        }
        if (prior is Map && prior['current'] != null) {
          final current = SharedCloudCacheRecord.parse(prior['current']);
          _validate(current, candidate.verified.accountId, candidate.directory);
          if (current.localProjectId != candidate.localProjectId ||
              current.verified.effectiveOwnerId !=
                  candidate.verified.effectiveOwnerId) {
            throw _unavailable;
          }
        }
        records[candidate.key] = {
          'current': prior is Map ? prior['current'] : null,
          'pending': candidate.toJson(),
        };
      });

  Future<void> complete(SharedCloudCacheRecord candidate) =>
      _mutate((records) async {
        final row = records[candidate.key];
        if (row is! Map ||
            row['pending_kind'] == 'publication' ||
            jsonEncode(row['pending']) != jsonEncode(candidate.toJson())) {
          throw _unavailable;
        }
        if (!candidate.matchesDocument(
          await ProjectManager.readProjectJson(candidate.directory),
        )) {
          throw _unavailable;
        }
        if (candidate.assetsFingerprint != null &&
            candidate.assetsFingerprint !=
                await cloudProjectAssetsFingerprint(
                  candidate.directory,
                  includeCompatibility: true,
                )) {
          throw _unavailable;
        }
        await ProjectBundleImport.clearImportedEditorState(
          candidate.directory,
          strict: true,
        );
        records[candidate.key] = {'current': candidate.toJson()};
      });

  /// A publication advances provenance only. It never imports content or clears
  /// the recipient's private undo/recovery. Both files are fenced by this marker.
  Future<SharedCloudCacheRecord> acknowledgePublication(
    SharedCloudCacheRecord previous,
    SharedCloudCacheRecord candidate, {
    required void Function() requireCurrent,
  }) async {
    await ProjectFileOperations.exclusive(candidate.directory, () async {
      await _mutate((records) async {
        requireCurrent();
        _validate(candidate, candidate.verified.accountId, candidate.directory);
        final row = records[candidate.key];
        if (row is! Map) {
          throw _unavailable;
        }
        if (row['pending'] != null) {
          if (row['pending_kind'] != 'publication' ||
              SharedCloudCacheRecord.parse(row['pending']).publicationId !=
                  candidate.publicationId) {
            throw _unavailable;
          }
          return;
        }
        final current = SharedCloudCacheRecord.parse(row['current']);
        if (current.localProjectId != candidate.localProjectId ||
            current.verified.effectiveOwnerId !=
                candidate.verified.effectiveOwnerId ||
            current.verified.revision != previous.verified.revision ||
            candidate.verified.revision != previous.verified.revision + 1 ||
            candidate.publicationId == null ||
            current.accessRole == null) {
          throw _unavailable;
        }
        records[candidate.key] = {
          'current': current.toJson(),
          'pending': candidate.withAccess(current.currentRole).toJson(),
          'pending_kind': 'publication',
        };
      });
      await _finishPublication(
        candidate.directory,
        candidate.verified.accountId,
        requireCurrent,
      );
    });
    return readFor(candidate.directory, candidate.verified.accountId);
  }

  /// Called with the project lock held, before the registry lock (the existing
  /// import/recovery lock order). Late local saves preserve this accepted base.
  Future<void> _finishPublication(
    Directory directory,
    String account,
    void Function() requireCurrent,
  ) => _mutate((records) async {
    requireCurrent();
    for (final entry in records.entries.toList()) {
      final row = entry.value;
      if (row is! Map || row['pending_kind'] != 'publication') {
        continue;
      }
      var candidate = SharedCloudCacheRecord.parse(row['pending']);
      if (!p.equals(
        candidate.directory.absolute.path,
        directory.absolute.path,
      )) {
        continue;
      }
      final previous = SharedCloudCacheRecord.parse(row['current']);
      _validate(candidate, account, directory);
      if (previous.localProjectId != candidate.localProjectId ||
          previous.verified.effectiveOwnerId !=
              candidate.verified.effectiveOwnerId ||
          candidate.verified.revision != previous.verified.revision + 1 ||
          candidate.publicationId == null) {
        throw _unavailable;
      }
      final json = await ProjectManager.readProjectJson(directory);
      final oldBase = previous.matchesDocument(json, requireFingerprint: false);
      final accepted =
          candidate.matchesDocument(json, requireFingerprint: false) &&
          json['cloudPublicationId'] == candidate.publicationId;
      if (!oldBase && !accepted) {
        throw _unavailable;
      }
      // A denial recorded on either side of the pending commit stays latched.
      if (previous.currentRole != 'editor') {
        candidate = candidate.withAccess(previous.currentRole);
      }
      json.addAll({
        'cloudAccountId': candidate.verified.accountId,
        if (candidate.verified.workspaceId.isNotEmpty) 'cloudWorkspaceId': candidate.verified.workspaceId,
        if (candidate.verified.organizationId.isNotEmpty) 'cloudOrganizationId': candidate.verified.organizationId,
        'cloudGroupId': candidate.verified.groupId,
        'cloudProjectId': candidate.verified.projectId,
        'cloudDocumentRevision': candidate.verified.revision,
        'cloudPublicationId': candidate.publicationId,
        'cloudChangeFingerprint': candidate.fingerprint,
        'cloudSourceFingerprint': candidate.fingerprint,
        'cloudPublishedName': candidate.baselineTitle,
        'cloudPublishedAssetsFingerprint': candidate.assetsFingerprint,
        'cloudSyncedAt': candidate.verifiedAt,
      });
      final primary = File(p.join(directory.path, 'project.json'));
      final incoming = File('${primary.path}.publication.tmp');
      requireCurrent();
      await incoming.writeAsString(jsonEncode(json), flush: true);
      requireCurrent();
      await incoming.rename(primary.path);
      requireCurrent();
      records[entry.key] = {'current': candidate.toJson()};
    }
  });

  Future<SharedCloudCacheRecord> readFor(
    Directory directory,
    String account,
  ) async {
    final records = await _read();
    for (final row in records.values) {
      if (row is! Map) {
        throw _unavailable;
      }
      if (row['pending'] != null) {
        final pending = SharedCloudCacheRecord.parse(row['pending']);
        if (p.equals(
          pending.directory.absolute.path,
          directory.absolute.path,
        )) {
          throw _unavailable;
        }
      }
      if (row['current'] == null) {
        continue;
      }
      final current = SharedCloudCacheRecord.parse(row['current']);
      if (!p.equals(current.directory.absolute.path, directory.absolute.path)) {
        continue;
      }
      _validate(current, account, directory);
      if (!current.matchesDocument(
        await ProjectManager.readProjectJson(directory),
        requireFingerprint: false,
      )) {
        throw _unavailable;
      }
      return current;
    }
    throw _unavailable;
  }

  /// An open editor may finish confirmed provenance, never an incoming import.
  Future<void> recoverPublicationAcknowledgement(
    Directory directory,
    String account, {
    required void Function() requireCurrent,
  }) => ProjectFileOperations.exclusive(
    directory,
    () => _finishPublication(directory, account, requireCurrent),
  );

  Future<void> recover(
    Directory directory,
    String account, {
    void Function()? requireCurrent,
  }) => ProjectFileOperations.exclusive(directory, () async {
    await _finishPublication(directory, account, requireCurrent ?? () {});
    await _mutate((records) async {
      requireCurrent?.call();
      for (final entry in records.entries.toList()) {
        final row = entry.value;
        if (row is! Map || row['pending'] == null) {
          continue;
        }
        final candidate = SharedCloudCacheRecord.parse(row['pending']);
        if (!p.equals(
          candidate.directory.absolute.path,
          directory.absolute.path,
        )) {
          continue;
        }
        _validate(candidate, account, directory);
        final old = row['current'] == null
            ? null
            : SharedCloudCacheRecord.parse(row['current']);
        if (old != null) _validate(old, account, directory);
        final primary = File(p.join(directory.path, 'project.json'));
        final incoming = File(
          p.join(directory.path, ProjectBundleImport.incomingProjectJsonName),
        );
        final document = jsonDecode(
          await (await primary.exists() ? primary : incoming).readAsString(),
        );
        if (document is! Map) {
          throw _unavailable;
        }
        final json = Map<String, dynamic>.from(document);
        if (!candidate.matchesDocument(json) &&
            !(old?.matchesDocument(json, requireFingerprint: false) ?? false)) {
          throw _unavailable;
        }
        requireCurrent?.call();
        await ProjectBundleImport.recoverInterruptedUpdate(directory);
        requireCurrent?.call();
        final recovered = await ProjectManager.readProjectJson(directory);
        if (candidate.matchesDocument(recovered)) {
          if (candidate.assetsFingerprint != null &&
              candidate.assetsFingerprint !=
                  await cloudProjectAssetsFingerprint(
                    directory,
                    includeCompatibility: true,
                  )) {
            throw _unavailable;
          }
          await ProjectBundleImport.clearImportedEditorState(
            directory,
            strict: true,
          );
          records[entry.key] = {'current': candidate.toJson()};
        } else if (old != null &&
            old.matchesDocument(recovered, requireFingerprint: false)) {
          records[entry.key] = {'current': old.toJson()};
        } else {
          throw _unavailable;
        }
      }
    });
  });

  Future<void> recoverIdentity(
    String account,
    String group,
    String project, {
    void Function()? requireCurrent,
  }) async {
    requireCurrent?.call();
    final key = jsonEncode([account, group, project]);
    final row = (await _read())[key];
    if (row is! Map) {
      return;
    }
    if (row['pending'] == null) {
      final current = SharedCloudCacheRecord.parse(row['current']);
      _validate(current, account, current.directory);
      await SharedCloudDraftRecovery.recoverReplacement(
        current,
        this,
        requireCurrent: requireCurrent ?? () {},
      );
      if (!await current.directory.exists()) {
        // Local deletion can succeed before registry replacement fails. Retire
        // that exact missing binding so a fresh verified import can use its name.
        await _mutate((records) async {
          requireCurrent?.call();
          if (!await current.directory.exists() &&
              jsonEncode(records[key]) == jsonEncode(row)) {
            records.remove(key);
          }
        });
      }
      return;
    }
    final candidate = SharedCloudCacheRecord.parse(row['pending']);
    _validate(candidate, account, candidate.directory);
    if (candidate.key != key) {
      throw _unavailable;
    }
    if (!await candidate.directory.exists() && row['current'] == null) {
      await _mutate((records) async {
        requireCurrent?.call();
        if (!await candidate.directory.exists() &&
            jsonEncode(records[key]) == jsonEncode(row)) {
          records.remove(key);
        }
      });
      return;
    }
    await recover(candidate.directory, account, requireCurrent: requireCurrent);
  }

  Future<void> recoverDraftReplacements(
    String account, {
    required void Function() requireCurrent,
  }) async {
    // Ordinary libraries have no recipient registry or replacement to recover.
    if (!file.existsSync()) {
      return;
    }
    for (final row in (await _read()).values) {
      if (row is! Map || row['pending'] != null || row['current'] == null) {
        continue;
      }
      final record = SharedCloudCacheRecord.parse(row['current']);
      if (record.verified.accountId != account) {
        continue;
      }
      _validate(record, account, record.directory);
      final release = await CloudProjectOperations.acquire(
        account,
        record.verified.projectId,
      );
      try {
        await SharedCloudDraftRecovery.recoverReplacement(
          record,
          this,
          requireCurrent: requireCurrent,
        );
      } finally {
        release();
      }
    }
  }

  Future<void> removeDeleted(Directory directory, String account) => _mutate((
    records,
  ) async {
    if (await directory.exists()) {
      throw _unavailable;
    }
    records.removeWhere((_, row) {
      if (row is! Map) {
        return false;
      }
      final raw = row['current'] ?? row['pending'];
      if (raw == null) {
        return false;
      }
      final record = SharedCloudCacheRecord.parse(raw);
      if (!p.equals(record.directory.absolute.path, directory.absolute.path)) {
        return false;
      }
      _validate(record, account, directory);
      return true;
    });
  });
}
