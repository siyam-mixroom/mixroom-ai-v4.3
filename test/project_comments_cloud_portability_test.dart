import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Existing platform seam keeps all bundle output in this operation's temp root.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, library, source;
  late AuthService auth;
  late PathProviderPlatform paths;
  final operations = <CloudDownloadOperation>[];
  final services = <ProjectCommentsService>[];
  CloudDownloadOperation operation() {
    final value = CloudDownloadOperation(auth);
    operations.add(value);
    return value;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth();
    root = await Directory.systemTemp.createTemp('pro11_cloud_portable_');
    await Directory('${root.path}/tmp').create();
    paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    library = Directory('${root.path}/projects');
    ProjectManager.setRootDirectoryForTesting(library);
    source = await ProjectManager.createNewProjectDir(
      name: 'Cloud discussion export',
    );
    await File('${source.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    await File('${source.path}/comments.json')
        .writeAsString('untrusted downloaded sidecar');
  });
  tearDown(() async {
    for (final op in operations) {
      op.dispose();
    }
    operations.clear();
    for (final service in services) {
      service.close();
    }
    services.clear();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = paths;
    await root.delete(recursive: true);
  });

  Future<Map<String, dynamic>> project({
    String scope = 'personal',
    String member = 'cp-1',
  }) async {
    final json = await ProjectManager.readProjectJson(source);
    json.addAll({
      'cloudProjectId': member,
      'cloudAccountId': auth.signedInUser!.userId,
      if (scope == 'shared') 'cloudGroupId': 'cp-1',
      if (scope == 'workspace') ...{
        'cloudWorkspaceId': 'ws-1',
        'cloudOrganizationId': 'org-1',
      },
      'tracks': [
        {
          'clipId': 'clip-1',
          'clipType': 'audio',
          'rowIndex': 0,
          'fileName': 'tone.wav',
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': 50,
        },
      ],
    });
    await ProjectManager.writeProjectJson(source, json);
    return json;
  }

  Future<ProjectCommentsCloudReader> seed(
    Map<String, dynamic> json, {
    String scope = 'personal',
    String member = 'cp-1',
    DawProjectAccessContext? context,
    List<Map<String, dynamic>>? entries,
  }) async {
    final actualEntries = (entries ?? cloudCommentEntries(project: member))
        .map(
          (entry) => entry['kind'] != 'message'
              ? entry
              : <String, dynamic>{
                  ...entry,
                  'message': <String, dynamic>{
                    ...entry['message'] as Map<String, dynamic>,
                    'id': (entry['message']['id'] as String).replaceFirst(
                      RegExp(r'-root$'),
                      '',
                    ),
                  },
                },
        )
        .toList();
    final api = ProjectCommentsService(
      enabled: true,
      baseUrl: 'https://api.test',
      httpClient: DownloadTestClient((request) async {
        expect(request.method, 'GET');
        return downloadJson(
          cloudCommentPage(
            binding: cloudCommentBinding(
              account: auth.signedInUser!.userId,
              scope: scope,
              project: member,
            ),
            entries: actualEntries,
            revision: 7,
          ),
        );
      }),
    );
    services.add(api);
    final reader = ProjectCommentsCloudReader(
      library: library,
      operation: operation(),
      service: api,
      target: CloudProjectCommentsTarget.fromProject(
        json,
        accountId: auth.signedInUser!.userId,
        access: context,
      ),
    );
    await reader.fetchAndCache();
    return reader;
  }

  Future<ProjectCommentsPortableSnapshot> snapshot(
    Map<String, dynamic> json, {
    DawProjectAccessContext? context,
  }) => cachedCloudCommentsPortableSnapshot(
    source: source,
    library: library,
    project: json,
    operation: operation(),
    context: context,
  );

  Future<Map<String, Object?>> files(Directory directory) async => {
    await for (final file in directory.list(
      recursive: true,
      followLinks: false,
    ))
      if (file is File)
        file.path.substring(directory.path.length): base64Encode(
          await file.readAsBytes(),
        ),
  };
  Future<Map> metadata(String path) async {
    final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
    expect(archive.findFile('comments.json'), isNull);
    expect(
      archive.files.any(
        (f) =>
            f.name.contains('.project_comments_v1') ||
            f.name.startsWith('comments.json.'),
      ),
      false,
    );
    return jsonDecode(
      utf8.decode(archive.findFile('meta.json')!.content as List<int>),
    ) as Map;
  }

  Future<String> export(
    ProjectCommentsPortableSnapshot value, {
    bool independent = false,
  }) => ProjectBundle.exportMixroomBundle(
    projectDir: source,
    audioMode: BundleAudioMode.preserveAsIs,
    independent: independent,
    commentsSnapshot: value,
  );

  for (final scope in [
    'personal',
    'workspace',
    'shared-viewer',
    'shared-editor',
  ]) {
    test(
      '$scope cached discussion exports and copies with independent attribution',
      () async {
        final shared = scope.startsWith('shared');
        if (shared) {
          auth.debugPrimeSession(
            user: downloadUser('recipient'),
            tokens: downloadTokens(session: 'recipient'),
          );
        }
        final json = await project(scope: shared ? 'shared' : scope);
        final context = !shared
            ? null
            : DawProjectAccessContext.fromAuthorization(
                auth: auth,
                ownerDisplayName: 'Owner',
                authorization: {
                  'owner_user_id': 'owner',
                  'project_id': 'cp-1',
                  'group_id': 'cp-1',
                  'role': scope == 'shared-viewer' ? 'viewer' : 'editor',
                  'revision': 1,
                },
              );
        await seed(json, scope: shared ? 'shared' : scope, context: context);
        final before = await files(library);
        final value = await snapshot(json, context: context);
        final meta = await metadata(await export(value));
        expect(meta['bundleVersion'], 2);
        final doc = ProjectCommentsDocument.fromJson(
          Map<String, Object?>.from(meta['projectComments'] as Map),
        );
        expect(doc.documentId, cloudCommentDocumentId('cp-1'));
        expect(
          doc.threads.single.messages.single.originalText,
          'Keep the drums clear. 🎵',
        );
        expect(meta['projectComments'].containsKey('_device'), false);
        final copy = await ProjectManager.duplicateProject(
          source,
          commentsSnapshot: value,
        );
        final copied = (await const ProjectCommentsStore().load(copy)).state!;
        expect(copied.document.documentId, isNot(doc.documentId));
        expect(copied.document.threads.single.id, isNot(doc.threads.single.id));
        expect(
          copied.document.threads.single.messages.single.provenance,
          ProjectCommentProvenance.imported,
        );
        expect(
          copied.document.threads.single.creationContext.toJson(),
          doc.threads.single.creationContext.toJson(),
        );
        expect(copied.device, {'localHistorySource': true});
        expect(
          (await ProjectManager.readProjectJson(copy)).keys
              .any((k) => k.startsWith('cloud')),
          false,
        );
        expect(
          await File('${copy.path}/audio/tone.wav').readAsBytes(),
          await File('${source.path}/audio/tone.wav').readAsBytes(),
        );
        await copy.delete(recursive: true);
        expect(await files(library), before);
        final detached = await ProjectBundleImport.importMixroomBundle(
          bundleFile: File(await export(value, independent: true)),
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final imported = (await const ProjectCommentsStore().load(detached))
            .state!;
        expect(imported.document.documentId, isNot(doc.documentId));
        expect(
          imported.document.threads.single.messages.single.provenance,
          ProjectCommentProvenance.imported,
        );
      },
    );
  }

  test('missing binding explicitly omits untrusted sidecar without creating cache storage', () async {
    final json = await project();
    final before = await files(library);
    final value = await snapshot(json);
    expect(value.document, isNull);
    expect(
      (await metadata(await export(value))).containsKey('projectComments'),
      false,
    );
    final copy = await ProjectManager.duplicateProject(
      source,
      commentsSnapshot: value,
    );
    expect(await File('${copy.path}/comments.json').exists(), false);
    await copy.delete(recursive: true);
    expect(await files(library), before);
    expect(
      await Directory('${library.path}/.project_comments_v1').exists(),
      false,
    );
  });

  test(
    'account-specific cache is never exported by a different signed-in account',
    () async {
      final json = await project();
      await seed(json);
      auth.debugPrimeSession(
        user: downloadUser('another'),
        tokens: downloadTokens(session: 'another'),
      );
      final value = await snapshot(json);
      expect(value.document, isNull);
      expect(
        (await metadata(await export(value))).containsKey('projectComments'),
        false,
      );
    },
  );

  test(
    'pending root/reply are portable but drafts and command metadata never are',
    () async {
      final json = await project();
      final reader = await seed(json);
      final fetched = (await reader.loadCached()).state!.document;
      final rootThread = ProjectCommentThread.fromJson({
        ...fetched.threads.single.toJson(),
        'id': '44444444-4444-4444-8444-444444444444',
        'creator': 'owner',
        'version': 0,
        'messages': [
          {
            ...fetched.threads.single.messages.single.toJson(),
            'id': '55555555-5555-4555-8555-555555555555',
            'version': 0,
            'authorRef': 'owner',
            'provenance': 'local',
            'originalText': 'Own offline root',
          },
        ],
      });
      final reply = ProjectCommentMessage(
        id: '66666666-6666-4666-8666-666666666666',
        authorRef: 'owner',
        authorDisplaySnapshot: const {'displayName': 'Owner'},
        originalText: '오프라인 답글 🎵',
        createdAtUtc: rootThread.createdAtUtc,
      );
      final rootPayload = cloudCommentCreatePayload(
        '77777777-7777-4777-8777-777777777777',
        rootThread,
      );
      final replyPayload = cloudCommentReplyPayload(
        '88888888-8888-4888-8888-888888888888',
        rootThread.id,
        reply,
      );
      final withReply = ProjectCommentThread.fromJson({
        ...rootThread.toJson(),
        'messages': [rootThread.messages.single.toJson(), reply.toJson()],
      });
      await reader.prepareCanonicalDirectory();
      await const ProjectCommentsStore().update(
        reader.canonicalDirectoryFor(reader.binding!),
        (_) => ProjectCommentsState(
          document: ProjectCommentsDocument(
            documentId: reader.binding!.documentId,
            threads: [withReply],
          ),
          device: {
            'outgoingSchema': 2,
            'cloudIdentity': reader.binding!.canonicalIdentity,
            'ackRevisions': <String, Object?>{},
            'draftsByMember': {
              'cp-1': {'text': 'DO NOT EXPORT private draft'},
            },
            'pendingOperations': [
              for (final p in [rootPayload, replyPayload])
                {
                  'operationId': p['operation_id'],
                  'threadId': p['thread_id'],
                  'type': p['type'],
                  'projectId': 'cp-1',
                  'payload': p,
                  'attempts': 0,
                  'paused': false,
                  'dispatched': false,
                  if (p['type'] == 'add_reply')
                    'dependsOn': rootPayload['operation_id'],
                },
            ],
          },
        ),
      );
      final before = await files(library);
      final value = await snapshot(json);
      expect(value.document!.threads, hasLength(2));
      final meta = await metadata(await export(value));
      final text = jsonEncode(meta['projectComments']);
      expect(text, contains('Own offline root'));
      expect(text, contains('오프라인 답글 🎵'));
      for (final private in [
        'DO NOT EXPORT',
        'pendingOperations',
        'ackRevisions',
        'outgoingSchema',
        'operation_id',
        'dispatched',
      ]) {
        expect(text, isNot(contains(private)));
      }
      expect(await files(library), before);
    },
  );

  test(
    'a pending edit overlays canonical text without exporting its journal',
    () async {
      final json = await project();
      final reader = await seed(json);
      final doc = (await reader.loadCached()).state!.document;
      final thread = doc.threads.single;
      final payload = cloudCommentMessageChangePayload(
        '77777777-7777-4777-8777-777777777777',
        thread.id,
        thread.messages.single,
        'Edited offline',
        delete: false,
      );
      await reader.prepareCanonicalDirectory();
      await const ProjectCommentsStore().update(
        reader.canonicalDirectoryFor(reader.binding!),
        (_) => ProjectCommentsState(
          document: doc,
          device: {
            'outgoingSchema': 2,
            'cloudIdentity': reader.binding!.canonicalIdentity,
            'ackRevisions': <String, Object?>{},
            'pendingOperations': [
              {
                'operationId': payload['operation_id'],
                'threadId': thread.id,
                'type': payload['type'],
                'projectId': 'cp-1',
                'payload': payload,
                'attempts': 0,
                'paused': false,
                'queuedAtUtc': DateTime.now().toUtc().toIso8601String(),
              },
            ],
          },
        ),
      );
      final meta = await metadata(await export(await snapshot(json)));
      expect(
        meta['projectComments']['threads']
            .single['messages']
            .single['originalText'],
        'Edited offline',
      );
      expect(meta['projectComments'].containsKey('_device'), false);
    },
  );

  test('cross-member history stays readable but never pins to coincidentally matching geometry in a copy', () async {
    final json = await project(scope: 'shared');
    final entries = [
      ...cloudCommentEntries(),
      ...cloudCommentEntries(
        project: 'cp-2',
        id: '22222222-2222-4222-8222-222222222222',
      ),
    ];
    await seed(json, scope: 'shared', entries: entries);
    final c = ProjectCommentsController(
      directory: source,
      authorRef: 'owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'en',
      cloudReader: ProjectCommentsCloudReader(
        library: library,
        operation: operation(),
        target: CloudProjectCommentsTarget.fromProject(
          json,
          accountId: 'owner',
        ),
        service: services.last,
      ),
    );
    try {
      await c.load();
      expect(c.threads, hasLength(2));
      final current = await c.portableSnapshot();
      expect(
        current.document!.threads
            .singleWhere((t) => t.memberRef == 'cp-2')
            .toJson()['locationUnavailable'],
        true,
      );
      final cached = await snapshot(json);
      expect(cached.document!.threads, hasLength(1));
      final copy = await ProjectManager.duplicateProject(
        source,
        commentsSnapshot: current,
      );
      final local = ProjectCommentsController(
        directory: copy,
        authorRef: 'local-author',
        authorDisplaySnapshot: const {'displayName': 'Local'},
        originalLanguage: 'en',
      );
      await local.load();
      expect(
        local.canLocateThread(
          local.threads.singleWhere((t) => t.memberRef == 'cp-2'),
        ),
        false,
      );
      expect(
        local.canLocateThread(
          local.threads.singleWhere((t) => t.memberRef == 'cp-1'),
        ),
        true,
      );
      local.dispose();
    } finally {
      c.dispose();
    }
  });

  for (final kind in ['cache', 'journal']) {
    test(
      'damaged $kind is preserved and cannot silently export partial discussion',
      () async {
        final json = await project();
        final reader = await seed(json);
        final directory = kind == 'cache'
            ? reader.directoryFor(reader.binding!)
            : reader.canonicalDirectoryFor(reader.binding!);
        if (kind == 'journal') await reader.prepareCanonicalDirectory();
        await File('${directory.path}/comments.json').writeAsString('{damaged');
        final before = await files(library);
        await expectLater(
          snapshot(json),
          throwsA(
            anyOf(
              isA<ProjectCommentsRecoveryRequired>(),
              isA<FormatException>(),
            ),
          ),
        );
        expect(await files(library), before);
      },
    );
  }

  test('account changes invalidate a captured snapshot and leave no copy or bundle', () async {
    final json = await project();
    await seed(json);
    final value = await snapshot(json);
    final before = await files(library);
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'another'),
    );
    await expectLater(
      ProjectManager.duplicateProject(source, commentsSnapshot: value),
      throwsA(isA<CloudDownloadException>()),
    );
    await expectLater(export(value), throwsA(isA<CloudDownloadException>()));
    expect(await files(library), before);
  });

  test('snapshot rejects a changed source binding and a different source directory', () async {
    final json = await project();
    await seed(json);
    final value = await snapshot(json);
    json['cloudProjectId'] = 'other-project';
    await ProjectManager.writeProjectJson(source, json);
    await expectLater(
      ProjectManager.duplicateProject(source, commentsSnapshot: value),
      throwsStateError,
    );
    await expectLater(export(value), throwsStateError);
    final other = await ProjectManager.createNewProjectDir(name: 'Other');
    await expectLater(
      ProjectManager.duplicateProject(other, commentsSnapshot: value),
      throwsStateError,
    );
  });

  test('late validation failure removes prepared destinations without changing source', () async {
    final json = await project();
    await seed(json);
    final captured = await snapshot(json);
    final before = await files(library);
    var checks = 0;
    final value = ProjectCommentsPortableSnapshot(
      source: source,
      document: captured.document,
      sourceBinding: captured.sourceBinding,
      requireCurrent: () {
        if (++checks >= 4) throw StateError('Session ended');
      },
    );
    await expectLater(
      ProjectManager.duplicateProject(source, commentsSnapshot: value),
      throwsStateError,
    );
    expect(await files(library), before);
    checks = 0;
    await expectLater(export(value), throwsStateError);
    expect(await files(library), before);
    expect(
      await Directory('${root.path}/tmp')
          .list()
          .where((e) => e is File && e.path.endsWith('.mixroom'))
          .isEmpty,
      true,
    );
  });
  test('resolved history, edited text and deleted replies retain context and historical attribution', () async {
    final json = await project();
    final entries = cloudCommentEntries();
    final thread = entries.first['thread'] as Map<String, dynamic>;
    thread.addAll({
      'status': 'resolved',
      'version': 3,
      'resolvedBy': 'owner',
      'resolvedAtUtc': '2026-10-16T00:00:00Z',
      'resolutionProvenance': 'serverVerified',
    });
    final message = entries.last['message'] as Map<String, dynamic>;
    message.addAll({
      'version': 2,
      'originalText': '수정된 원문 🎵',
      'editedAtUtc': '2026-10-16T00:00:00Z',
    });
    entries.add({
      'kind': 'message',
      'thread_id': thread['id'],
      'message': <String, dynamic>{
        ...message,
        'id': '44444444-4444-4444-8444-444444444444',
        'authorRef': 'another',
        'originalText': '',
        'deletedAtUtc': '2026-10-16T00:00:00Z',
      },
    });
    await seed(json, entries: entries);
    final value = await snapshot(json);
    final copy = await ProjectManager.duplicateProject(
      source,
      commentsSnapshot: value,
    );
    final copied = (await const ProjectCommentsStore().load(copy))
        .state!
        .document
        .threads
        .single;
    expect(copied.status, ProjectCommentStatus.resolved);
    expect(copied.toJson()['resolutionProvenance'], 'imported');
    expect(copied.messages.first.originalText, '수정된 원문 🎵');
    expect(copied.messages.last.isDeleted, true);
    expect(copied.messages.last.originalText, '');
    expect(
      copied.creationContext.toJson(),
      value.document!.threads.single.creationContext.toJson(),
    );
    expect(
      copied.messages.every(
        (m) => m.provenance == ProjectCommentProvenance.imported,
      ),
      true,
    );
  });

  test('legacy clip identities materialize into export without writing the cloud source', () async {
    final json = await project();
    json['tracks'] = [
      {'clipType': 'audio', 'fileName': 'tone.wav', 'rowIndex': 0},
      {'clipType': 'midi', 'clipId': 'duplicate', 'rowIndex': 1},
      {'clipType': 'midi', 'clipId': 'duplicate', 'rowIndex': 1},
    ];
    await ProjectManager.writeProjectJson(source, json);
    final normalized = jsonDecode(jsonEncode(json['tracks'])) as List;
    normalizeCommentClipIdentities(normalized, json['projectId'] as String,
      cloudProjectId: json['cloudProjectId'] as String);
    final entries = cloudCommentEntries();
    final thread = entries.first['thread'] as Map<String, dynamic>;
    thread['anchor'] = {
      'type': 'clip',
      'clipRef': normalized.first['clipId'],
      'sourcePosition': {'unit': 'microseconds', 'value': 10000},
    };
    (thread['creationContext'] as Map)['clipRef'] = normalized.first['clipId'];
    await seed(json, entries: entries);
    final before = await File('${source.path}/project.json').readAsBytes();
    final value = await snapshot(json);
    final bundle = await export(value);
    final music = (await ProjectBundle.readCanonicalProjectJsonFromBundle(
      File(bundle),
    ))!;
    expect(
      (music['tracks'] as List).map((t) => t['clipId']).toList(),
      normalized.map((t) => t['clipId']).toList(),
    );
    expect(
      (await metadata(
        bundle,
      ))['projectComments']['threads'].single['anchor']['clipRef'],
      normalized.first['clipId'],
    );
    expect(await File('${source.path}/project.json').readAsBytes(), before);
    final copy = await ProjectManager.duplicateProject(source, commentsSnapshot: value);
    expect((await ProjectManager.readProjectJson(copy))['tracks'][0]['clipId'], normalized.first['clipId']);
    expect((await const ProjectCommentsStore().load(copy)).state!.document.threads.single.anchor.toJson(), thread['anchor']);
  });
}
