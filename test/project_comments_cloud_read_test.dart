import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late Directory library;
  final operations = <CloudDownloadOperation>[];
  final services = <ProjectCommentsService>[];
  final controllers = <ProjectCommentsController>[];
  CloudDownloadOperation operation() {
    final value = CloudDownloadOperation(auth);
    operations.add(value);
    return value;
  }

  CloudProjectCommentsTarget target({
    String project = 'cp-1',
    String scope = 'personal',
    String? group,
    DawProjectAccessContext? access,
  }) => CloudProjectCommentsTarget.fromProject(
    {
      'cloudProjectId': project,
      'cloudAccountId': auth.signedInUser!.userId,
      if (group != null) 'cloudGroupId': group,
      if (scope == 'workspace') ...{
        'cloudWorkspaceId': 'ws-1',
        'cloudOrganizationId': 'org-1',
      },
    },
    accountId: auth.signedInUser!.userId,
    access: access,
  );
  ProjectCommentsService service(
    DownloadTestClient client, {
    bool enabled = true,
  }) {
    final value = ProjectCommentsService(
      httpClient: client,
      baseUrl: 'https://api.test/prod',
      enabled: enabled,
      createThreadsEnabled: false,
      repliesEnabled: false,
      resolutionEnabled: false,
      messageChangesEnabled: false,
      historyImportsEnabled: false,
    );
    services.add(value);
    return value;
  }

  ProjectCommentsCloudReader reader(
    ProjectCommentsService api, {
    CloudProjectCommentsTarget? source,
  }) => ProjectCommentsCloudReader(
    library: library,
    operation: operation(),
    target: source ?? target(),
    service: api,
  );
  ProjectCommentsController controller(ProjectCommentsCloudReader source) {
    final value = ProjectCommentsController(
      directory: Directory('${library.path}/project'),
      authorRef: 'owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'en',
      enabled: true,
      cloudReader: source,
    );
    controllers.add(value);
    return value;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth();
    library = await Directory.systemTemp.createTemp('pro11_cloud_read_');
  });
  tearDown(() async {
    for (final value in controllers) {
      value.dispose();
    }
    controllers.clear();
    for (final value in operations) {
      value.dispose();
    }
    operations.clear();
    for (final value in services) {
      value.close();
    }
    services.clear();
    auth.dispose();
    await library.delete(recursive: true);
  });

  test('complete pages use the existing bearer and install one validated discussion', () async {
    final entries = cloudCommentEntries();
    final client = DownloadTestClient((request) {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.headers['Authorization'], startsWith('Bearer '));
      return downloadJson(
        request.url.queryParameters['cursor'] == null
            ? cloudCommentPage(entries: [entries.first], cursor: 'page-2')
            : cloudCommentPage(entries: [entries.last]),
      );
    });
    final result = await service(client).read(operation(), target());
    expect(result.document.documentId, cloudCommentDocumentId('cp-1'));
    expect(
      result.document.threads.single.messages.single.originalText,
      contains('drums'),
    );
    expect(result.revision, 1);
    expect(client.requests, hasLength(2));
  });

  test(
    'snapshot conflict restarts from the first page without mixing revisions',
    () async {
      var requests = 0;
      final entries = cloudCommentEntries(text: 'Current text');
      final client = DownloadTestClient((request) {
        requests++;
        if (requests == 1) {
          return downloadJson(
            cloudCommentPage(entries: [entries.first], cursor: 'old-page'),
          );
        }
        if (requests == 2) {
          return downloadJson({
            'code': 'COMMENT_SNAPSHOT_CHANGED',
          }, status: 409);
        }
        expect(request.url.queryParameters['cursor'], isNull);
        return downloadJson(cloudCommentPage(entries: entries, revision: 2));
      });
      final result = await service(client).read(operation(), target());
      expect(result.revision, 2);
      expect(result.document.threads, hasLength(1));
      expect(requests, 3);
    },
  );

  test('changing snapshots have a bounded retry count', () async {
    final client = DownloadTestClient(
      (_) => downloadJson({'code': 'COMMENT_SNAPSHOT_CHANGED'}, status: 409),
    );
    await expectLater(
      service(client).read(operation(), target()),
      throwsA(isA<ProjectCommentsCloudException>()),
    );
    expect(client.requests, hasLength(3));
  });

  test('empty authorized pages still follow their continuation', () async {
    final client = DownloadTestClient(
      (request) => downloadJson(
        request.url.queryParameters['cursor'] == null
            ? cloudCommentPage(entries: [], cursor: 'filtered-page')
            : cloudCommentPage(),
      ),
    );
    final snapshot = await service(client).read(operation(), target());
    expect(snapshot.document.threads, hasLength(1));
    expect(client.requests, hasLength(2));
  });

  test(
    'a linked cache directory cannot redirect writes outside the cache',
    () async {
      final outside = await Directory.systemTemp.createTemp('pro11_outside_');
      try {
        await Link('${library.path}/.project_comments_v1').create(outside.path);
        final source = reader(
          service(DownloadTestClient((_) => downloadJson(cloudCommentPage()))),
        );
        await expectLater(source.fetchAndCache(), throwsFormatException);
        expect(await outside.list().toList(), isEmpty);
      } finally {
        await outside.delete(recursive: true);
      }
    },
  );

  test('mismatched accounts, document IDs, scopes and malformed entries are rejected', () async {
    final variants = [
      cloudCommentPage(binding: cloudCommentBinding(account: 'another')),
      {
        ...cloudCommentPage(),
        'document_id': '54b48241-4497-47f5-9fb0-b84f8c1b58b4',
      },
      cloudCommentPage(binding: cloudCommentBinding(scope: 'workspace')),
      cloudCommentPage(entries: [cloudCommentEntries().last]),
      cloudCommentPage(
        entries: [...cloudCommentEntries(), ...cloudCommentEntries()],
      ),
      {...cloudCommentPage(), 'schema_version': 2},
    ];
    for (final page in variants) {
      final client = DownloadTestClient((_) => downloadJson(page));
      await expectLater(
        service(client).read(operation(), target()),
        throwsFormatException,
      );
    }
  });

  test('repeated cursors and a partial final thread are rejected', () async {
    final loop = DownloadTestClient(
      (_) => downloadJson(cloudCommentPage(entries: [], cursor: 'same')),
    );
    await expectLater(
      service(loop).read(operation(), target()),
      throwsFormatException,
    );
    expect(loop.requests, hasLength(2));
    final missing = DownloadTestClient(
      (_) => downloadJson(
        cloudCommentPage(entries: [cloudCommentEntries().first]),
      ),
    );
    await expectLater(
      service(missing).read(operation(), target()),
      throwsFormatException,
    );
  });

  test(
    'feature off makes no requests and HTTP origins are rejected by default',
    () async {
      final client = DownloadTestClient(
        (_) => throw StateError('No request expected'),
      );
      await expectLater(
        service(client, enabled: false).read(operation(), target()),
        throwsA(isA<ProjectCommentsCloudException>()),
      );
      final insecure = ProjectCommentsService(
        httpClient: client,
        baseUrl: 'http://127.0.0.1:1234',
        enabled: true,
      );
      services.add(insecure);
      await expectLater(
        insecure.read(operation(), target()),
        throwsA(isA<ProjectCommentsCloudException>()),
      );
      expect(client.requests, isEmpty);
    },
  );

  test(
    'personal, shared owner and workspace routes use explicit bindings',
    () async {
      for (final scope in ['personal', 'shared', 'workspace']) {
        final source = target(
          scope: scope,
          group: scope == 'shared' ? 'cp-1' : null,
        );
        final result = await service(
          DownloadTestClient(
            (_) => downloadJson(
              cloudCommentPage(binding: cloudCommentBinding(scope: scope)),
            ),
          ),
        ).read(operation(), source);
        expect(result.binding.scope, scope);
        expect(result.binding.documentId, cloudCommentDocumentId('cp-1'));
      }
    },
  );

  test(
    'shared Viewer and Editor bindings require the verified opening context',
    () async {
      auth.debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
      for (final role in ['viewer', 'editor']) {
        final access = DawProjectAccessContext.fromAuthorization(
          auth: auth,
          ownerDisplayName: 'Owner',
          authorization: {
            'owner_user_id': 'owner',
            'project_id': 'frozen',
            'group_id': 'cp-1',
            'revision': 4,
            'member_kind': 'frozen',
            'role': role,
          },
        );
        final page = cloudCommentPage(
          binding: cloudCommentBinding(
            account: 'recipient',
            project: 'frozen',
            scope: 'shared',
          ),
        );
        final result =
            await service(DownloadTestClient((_) => downloadJson(page))).read(
              operation(),
              target(project: 'frozen', group: 'cp-1', access: access),
            );
        expect(result.document.documentId, cloudCommentDocumentId('cp-1'));
        await expectLater(
          service(DownloadTestClient((_) => downloadJson(page)))
              .read(operation(), target(project: 'frozen', group: 'cp-1')),
          throwsFormatException,
        );
      }
    },
  );

  test('reopening loads a complete cache if the server fails; toggles never refresh', () async {
    var online = true;
    final client = DownloadTestClient(
      (_) => online
          ? downloadJson(cloudCommentPage())
          : downloadJson({'code': 'COMMENTS_UNAVAILABLE'}, status: 503),
    );
    final api = service(client);
    final first = controller(reader(api));
    await first.load();
    expect(first.threads, hasLength(1));
    expect(first.canPost, isFalse);
    online = false;
    final reopened = controller(reader(api));
    await reopened.load();
    expect(reopened.threads, hasLength(1));
    expect(reopened.lastError, isNotNull);
    reopened.setEnabled(false);
    reopened.setEnabled(true);
    reopened.showList();
    await reopened.load();
    expect(client.requests, hasLength(2));
  });

  test(
    'a partial failed read cannot replace the prior committed cache',
    () async {
      var broken = false;
      final entries = cloudCommentEntries();
      final client = DownloadTestClient(
        (request) => !broken
            ? downloadJson(cloudCommentPage())
            : request.url.queryParameters['cursor'] == null
            ? downloadJson(
                cloudCommentPage(
                  entries: [entries.first],
                  revision: 2,
                  cursor: 'page-2',
                ),
              )
            : downloadJson({'code': 'COMMENTS_UNAVAILABLE'}, status: 503),
      );
      final api = service(client), first = reader(service(client));
      await first.fetchAndCache();
      final binding = CloudProjectCommentsBinding.fromJson(
        cloudCommentBinding(),
      );
      final file = File('${first.directoryFor(binding).path}/comments.json');
      final before = await file.readAsBytes();
      broken = true;
      final reopened = controller(reader(api));
      await reopened.load();
      expect(reopened.threads, hasLength(1));
      expect(await file.readAsBytes(), before);
    },
  );

  test('project folder replacement and independent copies cannot replace canonical cache', () async {
    final source = reader(
      service(DownloadTestClient((_) => downloadJson(cloudCommentPage()))),
    );
    final saved = await source.fetchAndCache();
    final project = Directory('${library.path}/project');
    await project.create();
    await File('${project.path}/comments.json')
        .writeAsString('untrusted bundle content');
    await project.delete(recursive: true);
    expect(
      (await source.loadCached()).state!.document.toJson(),
      saved.document.toJson(),
    );
    final copy = reader(
      source.service,
      source: target(project: 'independent-copy'),
    );
    expect((await copy.loadCached()).state, isNull);
  });

  test('converting a personal project to sharing refreshes its existing discussion', () async {
    final personal = reader(
      service(DownloadTestClient((_) => downloadJson(cloudCommentPage()))),
    );
    await personal.fetchAndCache();
    final shared = controller(
      reader(
        service(
          DownloadTestClient(
            (_) => downloadJson(
              cloudCommentPage(
                binding: cloudCommentBinding(scope: 'shared'),
                entries: cloudCommentEntries(text: 'Shared after publication'),
                revision: 2,
              ),
            ),
          ),
        ),
        source: target(group: 'cp-1'),
      ),
    );
    await shared.load();
    expect(shared.lastError, isNull);
    expect(
      shared.threads.single.messages.single.originalText,
      'Shared after publication',
    );
    expect(shared.document.documentId, cloudCommentDocumentId('cp-1'));
  });

  test('Original and Frozen share identity while restricted views preserve each others cache', () async {
    final client = DownloadTestClient((request) {
      final project =
          request.url.pathSegments[request.url.pathSegments.length - 2];
      return downloadJson(
        cloudCommentPage(
          binding: cloudCommentBinding(project: project, scope: 'shared'),
          entries: project == 'frozen'
              ? cloudCommentEntries(
                  project: 'frozen',
                  id: '22222222-2222-4222-8222-222222222222',
                )
              : cloudCommentEntries(),
        ),
      );
    });
    final api = service(client);
    final original = reader(api, source: target(group: 'cp-1'));
    final frozen = reader(
      api,
      source: target(project: 'frozen', group: 'cp-1'),
    );
    await original.fetchAndCache();
    await frozen.fetchAndCache();
    expect(
      original
          .canonicalDirectoryFor(
            CloudProjectCommentsBinding.fromJson(
              cloudCommentBinding(scope: 'shared'),
            ),
          )
          .path,
      frozen
          .canonicalDirectoryFor(
            CloudProjectCommentsBinding.fromJson(
              cloudCommentBinding(project: 'frozen', scope: 'shared'),
            ),
          )
          .path,
    );
    expect(
      (await original.loadCached()).state!.document.threads.single.memberRef,
      'cp-1',
    );
    final cached = (await frozen.loadCached()).state!;
    expect(cached.document.threads.map((thread) => thread.memberRef), [
      'frozen',
    ]);
  });

  test('cached comments and late responses cannot cross an account or session boundary', () async {
    final response = Completer<Map<String, dynamic>>();
    final client = DownloadTestClient(
      (_) async => downloadJson(await response.future),
    );
    final api = service(client), source = reader(service(client));
    final active = controller(source);
    final opening = active.load();
    while (client.requests.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'another'),
    );
    response.complete(cloudCommentPage());
    await opening;
    expect(active.ready, isFalse);
    expect(active.threads, isEmpty);
    expect(await library.list().toList(), isEmpty);
    expect((await reader(api).loadCached()).state, isNull);
  });

  test('cloud mutations are disabled and existing pending data is never overwritten', () async {
    final source = reader(
      service(DownloadTestClient((_) => downloadJson(cloudCommentPage()))),
    );
    final active = controller(source);
    await active.load();
    final thread = active.threads.single;
    active.composer.text = 'Not published';
    expect(await active.post(), isFalse);
    expect(await active.setResolved(thread.id, true), isFalse);
    expect(
      await active.editMessage(thread.id, thread.messages.first.id, 'changed'),
      isFalse,
    );
    final binding = CloudProjectCommentsBinding.fromJson(cloudCommentBinding());
    final directory = source.directoryFor(binding);
    await const ProjectCommentsStore().update(
      directory,
      (current) => ProjectCommentsState(
        document: current!.document,
        device: {
          ...current.device,
          'pendingOperations': [
            {'operation_id': 'keep-me'},
          ],
        },
      ),
    );
    final before = await File('${directory.path}/comments.json').readAsBytes();
    await expectLater(
      source.fetchAndCache(),
      throwsA(isA<ProjectCommentsCloudException>()),
    );
    expect(await File('${directory.path}/comments.json').readAsBytes(), before);
  });

  test('other-member comments remain readable without locating identical clip IDs here', () async {
    final page = cloudCommentPage(
      binding: cloudCommentBinding(scope: 'shared'),
      entries: cloudCommentEntries(project: 'frozen'),
    );
    final active = controller(
      reader(
        service(DownloadTestClient((_) => downloadJson(page))),
        source: target(group: 'cp-1'),
      ),
    );
    await active.load();
    final thread = active.threads.single;
    expect(active.canLocateThread(thread), isFalse);
    active.openThread(thread.id);
    expect(active.surface, CommentSurface.list);
  });

  test(
    'newer cached revisions and corrupt storage cannot be silently replaced',
    () async {
      var revision = 2;
      final source = reader(
        service(
          DownloadTestClient(
            (_) => downloadJson(cloudCommentPage(revision: revision)),
          ),
        ),
      );
      await source.fetchAndCache();
      revision = 1;
      await expectLater(
        source.fetchAndCache(),
        throwsA(isA<ProjectCommentsCloudException>()),
      );
      final directory = source.directoryFor(
        CloudProjectCommentsBinding.fromJson(cloudCommentBinding()),
      );
      await File('${directory.path}/comments.json').writeAsString('{broken');
      await expectLater(
        source.fetchAndCache(),
        throwsA(isA<ProjectCommentsRecoveryRequired>()),
      );
      expect(
        await File('${directory.path}/comments.json').readAsString(),
        '{broken',
      );
    },
  );
  test('live profiles hydrate faces and access without changing portable snapshots or cached permissions', () async {
    final client = DownloadTestClient(
      (_) => downloadJson({
        ...cloudCommentPage(),
        'author_profiles': {
          'owner': {
            'displayName': 'Current owner',
            'username': 'current',
            'avatarUrl': 'https://photo.test/avatar?signature=ephemeral',
            'accessLabel': 'Owner',
          },
        },
      }),
    );
    final source = reader(service(client));
    final value = controller(source);
    await value.load();
    final message = value.document.threads.single.messages.single;
    expect(value.displayFor(message)['displayName'], 'Current owner');
    expect(value.displayFor(message)['accessLabel'], 'Owner');
    expect(value.displayFor(message)['avatarUrl'], contains('ephemeral'));
    expect(
      message.authorDisplaySnapshot['displayName'],
      isNot('Current owner'),
    );
    final stored = await File(
      '${source.directoryFor(source.binding!).path}/comments.json',
    ).readAsString();
    expect(stored, isNot(contains('ephemeral')));
    final reopened = ProjectCommentsCloudReader(
      library: library,
      operation: operation(),
      target: target(),
      service: source.service,
    );
    await reopened.loadCached();
    expect(reopened.authorProfiles, isEmpty);
    reopened.dispose();
  });
}
