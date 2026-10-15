import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory library;
  late ProjectRecentHistory history;
  final opened = DateTime.utc(2026, 10, 13);
  RecentProjectReference row(
    String id, {
    String kind = 'local',
    String? account,
    String? cloud,
    DateTime? at,
  }) => RecentProjectReference(
    kind: kind,
    localProjectId: id,
    directory: '${library.path}/$id',
    openedAt: at ?? opened,
    accountId: account,
    cloudProjectId: cloud,
    groupId: cloud == null ? null : 'group',
  );
  setUp(() async {
    library = await Directory.systemTemp.createTemp('project-recent-test-');
    history = ProjectRecentHistory(library);
    ProjectManager.setRootDirectoryForTesting(library);
  });
  test('a group remembers its last opened member without advancing time on association', () async {
    await history.recordOpened(row('original', at: opened));
    await history.recordOpened(row('frozen', at: opened.add(const Duration(minutes: 1))));
    await history.associate(directory: Directory('${library.path}/frozen'), localProjectId: 'frozen',
        accountId: 'account', cloudProjectId: 'member-frozen', groupId: 'group');
    await history.associate(directory: Directory('${library.path}/original'), localProjectId: 'original',
        accountId: 'account', cloudProjectId: 'member-original', groupId: 'group');
    final cloud = (await history.list('account')).where((reference) => reference.isCloud).single;
    expect(cloud.cloudProjectId, 'member-frozen'); expect(cloud.localProjectId, 'frozen');
    expect(cloud.openedAt, opened.add(const Duration(minutes: 1)));
    await history.removeGroup('account', 'group');
    expect(await history.list('account'), isEmpty);
  });
  tearDown(() async {
    ProjectManager.setRootDirectoryForTesting(null);
    await library.delete(recursive: true);
  });
  test('confirmed deletion is retained when device files are opened again', () async {
    await history.removeGroup('account', 'group');
    await history.recordOpened(row('owner', kind: 'owner', account: 'account', cloud: 'original'));
    await history.recordOpened(row('recipient', kind: 'shared', account: 'account', cloud: 'frozen'));
    final references = await ProjectRecentHistory(library).list('account');
    expect(references.map((reference) => reference.localProjectId), ['owner']);
    expect(references.single.isCloud, false);
    expect(references.single.openedAt, opened);
  });
  test('history starts empty and its support directory is skipped by the flat library', () async {
    expect(await history.list(null), isEmpty);
    await history.recordOpened(row('one'));
    expect(await ProjectManager.listProjects(), isEmpty);
    expect(
      await File('${library.path}/.project-library/project.json').exists(),
      false,
    );
  });
  test(
    'device recency orders successful opens and deduplicates repeated opening',
    () async {
      await history.recordOpened(
        row('one', at: opened.subtract(const Duration(hours: 1))),
      );
      await history.recordOpened(row('two'));
      await history.recordOpened(
        row('one', at: opened.add(const Duration(minutes: 1))),
      );
      expect((await history.list(null)).map((row) => row.localProjectId), [
        'one',
        'two',
      ]);
    },
  );
  test('cloud references are account-scoped while independent locals remain visible', () async {
    await history.recordOpened(row('local'));
    await history.recordOpened(
      row('owner', kind: 'owner', account: 'account-1', cloud: 'cloud-1'),
    );
    await history.recordOpened(
      row('shared', kind: 'shared', account: 'account-2', cloud: 'cloud-2'),
    );
    expect((await history.list(null)).map((row) => row.localProjectId), [
      'local',
    ]);
    expect(
      (await history.list('account-1')).map((row) => row.localProjectId),
      containsAll(['local', 'owner']),
    );
    expect(
      (await history.list('account-1'))
          .any((row) => row.localProjectId == 'shared'),
      false,
    );
  });
  test('first publication changes reference without changing recency or creating another row', () async {
    await history.recordOpened(row('one'));
    await history.associate(
      directory: Directory('${library.path}/one'),
      localProjectId: 'one',
      accountId: 'account',
      cloudProjectId: 'cloud',
      groupId: 'group',
    );
    final rows = await history.list('account');
    expect(rows, hasLength(1));
    expect(rows.single.openedAt, opened);
    expect(rows.single.kind, 'owner');
    expect(rows.single.cloudProjectId, 'cloud');
    expect(await history.list('other'), isEmpty);
  });
  test(
    'publication without an earlier DAW open creates no Recent entry',
    () async {
      await history.associate(
        directory: Directory('${library.path}/one'),
        localProjectId: 'one',
        accountId: 'account',
        cloudProjectId: 'cloud',
        groupId: 'group',
      );
      expect(await history.list('account'), isEmpty);
    },
  );
  test('reimport updates the cloud binding and an independent copy gets its own identity', () async {
    await history.recordOpened(
      row('old-cache', kind: 'shared', account: 'account', cloud: 'cloud'),
    );
    await history.recordOpened(
      row('new-cache', kind: 'shared', account: 'account', cloud: 'cloud'),
    );
    await history.recordOpened(row('copy'));
    final rows = await history.list('account');
    expect(rows, hasLength(2));
    expect(rows.any((row) => row.localProjectId == 'old-cache'), false);
    expect(rows.any((row) => row.localProjectId == 'copy'), true);
  });
  test('simultaneous writers use serialized atomic replacement', () async {
    await Future.wait([
      for (var i = 0; i < 20; i++)
        ProjectRecentHistory(library).recordOpened(row('project-$i')),
    ]);
    expect(await history.list(null), hasLength(20));
    expect(
      await File('${library.path}/.project-library/recent-v1.json.next')
          .exists(),
      false,
    );
  });
  test('history contains identifiers and timestamps without publication or access authority', () async {
    await history.recordOpened(
      row('one', kind: 'link', account: 'account', cloud: 'cloud'),
    );
    final data = jsonDecode(
      await File('${library.path}/.project-library/recent-v1.json')
          .readAsString(),
    );
    expect((data['entries'] as List).single.keys.toSet(), {
      'kind',
      'local_project_id',
      'directory',
      'opened_at',
      'account_id',
      'cloud_project_id',
      'group_id',
    });
  });
  test(
    'confirmed cloud deletion removes only that history reference',
    () async {
      await Directory('${library.path}/one').create();
      await File('${library.path}/one/project.json').writeAsString('{}');
      await history.recordOpened(
        row('one', kind: 'owner', account: 'account', cloud: 'cloud'),
      );
      await history.recordOpened(row('copy'));
      await history.removeCloud('account', 'cloud');
      expect((await history.list('account')).single.localProjectId, 'copy');
      expect(await File('${library.path}/one/project.json').exists(), true);
    },
  );
  test('bootstrap uses actual legacy opens and excludes recipient/bundled timestamps', () async {
    ProjectMeta meta(
      String id, {
      DateTime? last,
      String? cloud,
      String? account,
      Directory? dir,
    }) => ProjectMeta(
      dir: dir ?? Directory('${library.path}/$id'),
      name: id,
      projectId: id,
      createdAt: opened,
      lastOpenedAt: last ?? opened,
      cloudProjectId: cloud,
      cloudAccountId: account,
    );
    final managed = SharedCloudCachePaths.accountRoot(library, 'recipient');
    await history.bootstrap([
      meta('never-opened'),
      meta('opened', last: opened.add(const Duration(seconds: 1))),
      meta(
        'owner',
        last: opened.add(const Duration(seconds: 2)),
        cloud: 'cloud',
        account: 'account',
      ),
      meta(
        'recipient',
        last: opened.add(const Duration(days: 1)),
        cloud: 'shared',
        account: 'recipient',
        dir: Directory('${managed.path}/recipient'),
      ),
    ]);
    expect((await history.list('account')).map((row) => row.localProjectId), [
      'owner',
      'opened',
    ]);
    expect((await history.list('recipient')).map((row) => row.localProjectId), [
      'opened',
    ]);
    await history.bootstrap([
      meta('new-old', last: opened.add(const Duration(days: 2))),
    ]);
    expect((await history.list(null)).map((row) => row.localProjectId), [
      'opened',
    ]);
  });
  test('local-first bootstrap retains unresolved legacy cloud history for the authoritative listing', () async {
    final local = ProjectMeta(dir: Directory('${library.path}/local'), name: 'Local', projectId: 'local',
        createdAt: opened, lastOpenedAt: opened.add(const Duration(seconds: 1)));
    final legacy = ProjectMeta(dir: Directory('${library.path}/legacy'), name: 'Legacy', projectId: 'legacy',
        cloudProjectId: 'cloud', createdAt: opened, lastOpenedAt: opened.add(const Duration(seconds: 2)));
    await history.bootstrap([local, legacy]);
    expect((await history.list('account')).map((r) => r.localProjectId), ['local']);
    await history.bootstrap([local, legacy], ownerAccounts: {'cloud': 'account'});
    await history.bootstrap([local, legacy], ownerAccounts: {'cloud': 'account'});
    final rows = await history.list('account');
    expect(rows.map((r) => r.localProjectId), ['legacy', 'local']);
    expect(rows.first.openedAt, legacy.lastOpenedAt.toUtc());
    expect(rows.first.accountId, 'account');
    expect((await history.list('another')).map((r) => r.localProjectId), ['local']);
  });
  test('a deferred bootstrap never resurrects a confirmed cloud deletion', () async {
    final legacy = ProjectMeta(dir: Directory('${library.path}/legacy'), name: 'Legacy', projectId: 'legacy',
        cloudProjectId: 'cloud', createdAt: opened, lastOpenedAt: opened.add(const Duration(seconds: 2)));
    await history.bootstrap([legacy]);
    await history.removeCloud('account', 'cloud');
    await history.bootstrap([legacy], ownerAccounts: {'cloud': 'account'});
    expect(await history.list('account'), isEmpty);
  });
  test(
    'corruption is isolated and a new successful open may restore Recent',
    () async {
      final file = File('${library.path}/.project-library/recent-v1.json');
      await file.parent.create();
      await file.writeAsString('{broken');
      await expectLater(history.list(null), throwsFormatException);
      await history.recordOpened(row('one'));
      expect((await history.list(null)).single.localProjectId, 'one');
    },
  );
  test(
    'invalid history bindings and unscoped cloud references confer no access',
    () async {
      for (final reference in [
        RecentProjectReference(
          kind: 'shared',
          localProjectId: 'one',
          directory: '${library.path}/one',
          openedAt: opened,
          cloudProjectId: 'cloud',
        ),
        RecentProjectReference(
          kind: 'local',
          localProjectId: 'one',
          directory: '/private/tmp/foreign-project',
          openedAt: opened,
        ),
      ]) {
        await expectLater(
          history.recordOpened(reference),
          throwsFormatException,
        );
      }
      expect(await history.list(null), isEmpty);
    },
  );
}
