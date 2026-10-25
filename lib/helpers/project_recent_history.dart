import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:path/path.dart' as p;

/// Discovery history on this device. It deliberately contains no permission
/// or publication state; every opening uses the existing access boundary.
class RecentProjectReference {
  const RecentProjectReference({
    required this.kind,
    required this.localProjectId,
    required this.directory,
    required this.openedAt,
    this.accountId,
    this.cloudProjectId,
    this.groupId,
  });
  final String kind, localProjectId, directory;
  final String? accountId, cloudProjectId, groupId;
  final DateTime openedAt;
  bool get isCloud => cloudProjectId != null;
  String get key => isCloud
      ? 'cloud:$accountId:${groupId ?? cloudProjectId}'
      : 'local:$localProjectId:$directory';
  bool matchesLocal(ProjectMeta project) =>
      project.projectId == localProjectId &&
      p.normalize(project.dir.absolute.path) == directory;
  Map<String, Object?> toJson() => {
    'kind': kind,
    'local_project_id': localProjectId,
    'directory': directory,
    'opened_at': openedAt.toUtc().toIso8601String(),
    if (accountId != null) 'account_id': accountId,
    if (cloudProjectId != null) 'cloud_project_id': cloudProjectId,
    if (groupId != null) 'group_id': groupId,
  };
  factory RecentProjectReference.parse(Map data, Directory library) {
    String text(String field) {
      final value = data[field];
      if (value is! String || value.isEmpty || value.trim() != value) {
        throw const FormatException();
      }
      return value;
    }

    final kind = text('kind'), directory = relocateIosLibraryPath(text('directory'), library);
    final cloud = data['cloud_project_id'];
    if (!{'local', 'demo', 'owner', 'shared', 'link'}.contains(kind) ||
        !p.isWithin(library.absolute.path, directory) ||
        p.normalize(directory) != directory ||
        (cloud != null) != {'owner', 'shared', 'link'}.contains(kind) ||
        (cloud == null && data['group_id'] != null)) {
      throw const FormatException();
    }
    return RecentProjectReference(
      kind: kind,
      localProjectId: text('local_project_id'),
      directory: directory,
      openedAt: DateTime.parse(text('opened_at')).toUtc(),
      accountId: cloud != null ? text('account_id') : data['account_id'] == null ? null : text('account_id'),
      cloudProjectId: cloud == null ? null : text('cloud_project_id'),
      groupId: data['group_id'] == null ? null : text('group_id'),
    );
  }
}

class ProjectRecentHistory {
  ProjectRecentHistory(this.library);
  final Directory library;
  Directory get _container =>
      Directory(p.join(library.path, '.project-library'));
  File get _file => File(p.join(_container.path, 'recent-v1.json'));

  Future<({List<RecentProjectReference> rows, bool bootstrapped})>
  _read() async {
    if (!await _file.exists()) {
      return (rows: <RecentProjectReference>[], bootstrapped: false);
    }
    final data = jsonDecode(await _file.readAsString());
    if (data is! Map ||
        !{1, 2}.contains(data['version']) ||
        data['entries'] is! List ||
        data['bootstrapped'] is! bool) {
      throw const FormatException('Recent history is unavailable.');
    }
    final rows = <RecentProjectReference>[];
    for (final row in data['entries']) {
      if (row is! Map) throw const FormatException();
      rows.add(RecentProjectReference.parse(row, library));
    }
    final grouped = <String, RecentProjectReference>{};
    for (final row in rows) {
      final prior = grouped[row.key];
      if (prior != null && data['version'] != 1) throw const FormatException();
      if (prior == null || row.openedAt.isAfter(prior.openedAt)) grouped[row.key] = row;
    }
    return (rows: grouped.values.toList(), bootstrapped: data['bootstrapped'] as bool);
  }

  Future<List<RecentProjectReference>> list(String? accountId) async {
    if (ProjectManager.accountLibraryEnabled &&
        (accountId == null || accountId.isEmpty))
      return [];
    final data = await _read();
    final rows = data.rows
        .where(
          (row) =>
              row.accountId == accountId ||
              (!row.isCloud &&
                  row.accountId == null &&
                  !ProjectManager.accountLibraryEnabled),
        )
        .toList();
    if (ProjectManager.accountLibraryEnabled) {
      // Recover legacy local history only after its project has an owner.
      for (final row in data.rows.where(
        (r) => !r.isCloud && r.accountId == null,
      )) {
        try {
          final json = await ProjectManager.readProjectJson(
            Directory(row.directory),
          );
          if ((json['libraryAccountId'] ?? json['cloudAccountId']) ==
                  accountId &&
              accountId != null)
            rows.add(row);
        } on FileSystemException {
          /* Deleted files do not reappear. */
        } catch (_) {
          /* A damaged history entry cannot expose another library. */
        }
      }
    }
    rows.sort((a, b) => b.openedAt.compareTo(a.openedAt));
    return rows;
  }

  Future<void> _write(
    List<RecentProjectReference> rows, {
    required bool bootstrapped,
    Set<String>? deleted,
  }) async {
    await _container.create(recursive: true);
    final next = File('${_file.path}.next');
    await next.writeAsString(
      jsonEncode({
        'version': 2,
        'bootstrapped': bootstrapped,
        'entries': rows.map((row) => row.toJson()).toList(),
        'deleted_cloud_references': (deleted ?? await _deleted()).toList(),
      }),
      flush: true,
    );
    await next.rename(_file.path);
  }

  Future<Set<String>> _deleted() async {
    if (!await _file.exists()) return {};
    try {
      final json = jsonDecode(await _file.readAsString());
      final values = json is Map ? json['deleted_cloud_references'] : null;
      if (values == null) return {};
      if (values is! List || values.any((value) => value is! String)) throw const FormatException();
      return values.cast<String>().toSet();
    } on FormatException { return {}; }
  }

  Future<void> recordOpened(RecentProjectReference reference) =>
      ProjectFileOperations.exclusive(_container, () async {
        // Validate bindings even for in-process callers. Corruption is isolated
        // from project loading; a new successful open may start fresh history.
        var row = RecentProjectReference.parse(reference.toJson(), library);
        final deleted = await _deleted();
        if (row.isCloud && (deleted.contains(jsonEncode(['member', row.accountId, row.cloudProjectId])) ||
            deleted.contains(jsonEncode(['group', row.accountId, row.groupId])))) {
          if (row.kind != 'owner' || SharedCloudCachePaths.isManaged(Directory(row.directory))) return;
          row = RecentProjectReference(kind: 'local', localProjectId: row.localProjectId,
              directory: row.directory, openedAt: row.openedAt, accountId: row.accountId);
        }
        List<RecentProjectReference> rows;
        bool bootstrapped;
        try {
          final data = await _read();
          rows = data.rows;
          bootstrapped = data.bootstrapped;
        } on FormatException {
          rows = [];
          bootstrapped = true;
        }
        rows.removeWhere(
          (old) =>
              old.key == row.key ||
              (old.localProjectId == row.localProjectId &&
                  old.directory == row.directory &&
                  (!old.isCloud || old.accountId == row.accountId)),
        );
        rows.add(row);
        await _write(rows, bootstrapped: bootstrapped);
      });

  Future<void> bootstrap(
    List<ProjectMeta> projects, {
    Map<String, String> ownerAccounts = const {},
  }) => ProjectFileOperations.exclusive(_container, () async {
    final data = await _read();
    if (data.bootstrapped && !ProjectManager.accountLibraryEnabled) return;
    final rows = data.rows;
    final deleted = await _deleted();
    var unresolvedOwner = false;
    for (final project in projects) {
      if (SharedCloudCachePaths.isManaged(project.dir) ||
          !project.lastOpenedAt.isAfter(project.createdAt)) {
        continue;
      }
      final cloud = project.cloudProjectId;
      final account = cloud == null || cloud.isEmpty
          ? null
          : ((project.cloudAccountId ?? '').isNotEmpty
                ? project.cloudAccountId
                : ownerAccounts[cloud]);
      if (cloud != null &&
          cloud.isNotEmpty &&
          (account == null || account.isEmpty)) {
        unresolvedOwner = true;
        continue;
      }
      final row = RecentProjectReference(
        kind: cloud != null && cloud.isNotEmpty
            ? 'owner'
            : project.bundledDemoAssetPath != null
            ? 'demo'
            : 'local',
        localProjectId: project.projectId,
        directory: p.normalize(project.dir.absolute.path),
        openedAt: project.lastOpenedAt.toUtc(),
        accountId: account ?? project.libraryAccountId,
        cloudProjectId: account == null ? null : cloud,
        groupId: project.cloudGroupId,
      );
      if (row.isCloud &&
          (deleted.contains(jsonEncode(['member', row.accountId, row.cloudProjectId])) ||
           deleted.contains(jsonEncode(['group', row.accountId, row.groupId])))) {
        continue;
      }
      if (!rows.any((old) => old.key == row.key || old.matchesLocal(project))) {
        rows.add(row);
      }
    }
    // Local rows can paint before cloud discovery supplies an older file's
    // missing account association. A later pass adds that reference once.
    await _write(rows, bootstrapped: !unresolvedOwner);
  });

  /// A publication updates identity but never the time the DAW was opened.
  Future<void> associate({
    required Directory directory,
    required String localProjectId,
    required String accountId,
    required String cloudProjectId,
    required String groupId,
  }) => ProjectFileOperations.exclusive(_container, () async {
    final data = await _read();
    final rows = data.rows;
    final index = rows.indexWhere(
      (row) =>
          row.localProjectId == localProjectId &&
          row.directory == p.normalize(directory.absolute.path) &&
          (!row.isCloud || row.accountId == accountId),
    );
    if (index < 0) return;
    final old = rows.removeAt(index);
    final updated = RecentProjectReference(
      kind: 'owner',
      localProjectId: localProjectId,
      directory: old.directory,
      openedAt: old.openedAt,
      accountId: accountId,
      cloudProjectId: cloudProjectId,
      groupId: groupId,
    );
    final matching = rows.where((row) => row.key == updated.key).toList();
    if (matching.isEmpty || !matching.single.openedAt.isAfter(updated.openedAt)) {
      rows.removeWhere((row) => row.key == updated.key);
      rows.add(updated);
    }
    await _write(rows, bootstrapped: data.bootstrapped);
  });

  Future<void> removeCloud(String accountId, String projectId) =>
      ProjectFileOperations.exclusive(_container, () async {
        final data = await _read();
        data.rows.removeWhere(
          (row) =>
              row.accountId == accountId && row.cloudProjectId == projectId,
        );
        final deleted = await _deleted();
        deleted.add(jsonEncode(['member', accountId, projectId]));
        await _write(data.rows, bootstrapped: data.bootstrapped, deleted: deleted);
      });

  Future<void> removeGroup(String accountId, String groupId) =>
      ProjectFileOperations.exclusive(_container, () async {
        final data = await _read();
        data.rows.removeWhere((row) => row.accountId == accountId && row.groupId == groupId);
        final deleted = await _deleted();
        deleted.add(jsonEncode(['group', accountId, groupId]));
        await _write(data.rows, bootstrapped: data.bootstrapped, deleted: deleted);
      });
}
