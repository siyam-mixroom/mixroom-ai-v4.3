import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory library;
  late AuthService auth;
  late ProjectCommentAssistanceCache cache;

  CommentAssistanceRequest request({
    ProjectCommentsDocument? document,
    String id = 'thread-1',
    String language = 'en',
    String digest = 'opening-json',
    bool dirty = false,
    double tempo = 120,
    String? revision,
    bool locate = true,
  }) => CommentAssistanceRequest.capture(
    document: document ?? commentDocument(),
    threadId: id,
    messageId: '$id-root',
    outputLanguage: language,
    canLocate: locate,
    project: CommentAssistanceProjectSnapshot(
      tempo: tempo,
      meterNumerator: 4,
      meterDenominator: 4,
      musicDigest: digest,
      musicRevision: revision,
      hasUnsavedChanges: dirty,
    ),
  );
  CommentAssistanceResult answer(
    CommentAssistanceRequest r, {
    String text = 'Compare a lower drum level. 한국어 🎵',
  }) => CommentAssistanceResult(
    requestId: r.requestId,
    sourceFingerprint: r.sourceFingerprint,
    text: text,
  );
  ProjectCommentAssistanceCache local({
    String project = 'local-project',
    String? account,
    String document = commentDocumentId,
  }) => ProjectCommentAssistanceCache.local(
    library: library,
    accountId: account ?? 'owner',
    projectId: project,
    documentId: document,
  );
  Future<CommentAssistanceCacheLookup> lookup(
    CommentAssistanceRequest r, [
    ProjectCommentAssistanceCache? target,
  ]) async {
    final operation = CommentAssistanceOperation(
      auth: auth,
      request: r,
      isCurrent: () => true,
    );
    try {
      return await (target ?? cache).lookup(r, operation);
    } finally {
      operation.dispose();
    }
  }

  File primary() => File('${cache.directory.path}/comments.json');
  Future<List> savedEntries() async =>
      (jsonDecode(await primary().readAsString())['_device']['entries']
          as List);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    library = await Directory.systemTemp.createTemp('pro11_private_cache_');
    auth = downloadAuth();
    cache = local();
  });
  tearDown(() async {
    auth.dispose();
    await library.delete(recursive: true);
  });

  test('missing cache lookup is read-only; a fresh instance restores after save and login', () async {
    final first = request(dirty: true);
    expect((await lookup(first)).status, CommentAssistanceCacheStatus.missing);
    expect(await library.list().toList(), isEmpty);
    expect(await cache.save(first, answer(first), auth), isTrue);
    auth.debugPrimeSession(
      user: downloadUser('owner'),
      tokens: downloadTokens(session: 'new-login'),
    );
    final nextOpening = request(digest: 'saved-json', dirty: false);
    expect(first.sourceFingerprint, isNot(nextOpening.sourceFingerprint));
    final restored = await lookup(nextOpening, local());
    expect(restored.status, CommentAssistanceCacheStatus.hit);
    expect(restored.result!.requestId, first.requestId);
    expect(restored.result!.sourceFingerprint, nextOpening.sourceFingerprint);
    expect(restored.result!.text, answer(first).text);
    expect(restored.result!.promptLimit, isNull);
  });

  test('locale-based cached advice is stale until regenerated with source language', () async {
    final r = request();
    expect(await cache.save(r, answer(r), auth), isTrue);
    final legacy = r.toJson()..remove('request_id');
    final current = legacy['current_context'] as Map;
    current.remove('musicDigest');
    (current['facts'] as Map).remove('musicHasUnsavedChanges');
    Object? canonical(Object? value) => value is Map
        ? {
            for (final key in value.keys.cast<String>().toList()..sort())
              key: canonical(value[key]),
          }
        : value is List
        ? value.map(canonical).toList()
        : value;
    final legacyFingerprint = sha256
        .convert(utf8.encode(jsonEncode(canonical(legacy))))
        .toString();
    await const ProjectCommentsStore().update(cache.directory, (state) {
      final entries = (state!.device['entries'] as List)
          .map(
            (entry) => <String, Object?>{
              ...Map<String, Object?>.from(entry as Map),
              'fingerprint': legacyFingerprint,
            },
          )
          .toList();
      return ProjectCommentsState(
        document: state.document,
        device: {...state.device, 'entries': entries},
      );
    });
    expect((await lookup(r)).status, CommentAssistanceCacheStatus.stale);
    final regenerated = request();
    expect(await cache.save(regenerated, answer(regenerated), auth), isTrue);
    final restored = await lookup(regenerated, local());
    expect(restored.status, CommentAssistanceCacheStatus.hit);
    expect(restored.result!.text, answer(regenerated).text);
  });

  test('immediate reopening waits for an accepted save instead of reporting a cache miss', () async {
    final r = request();
    final saving = cache.save(r, answer(r), auth);
    final restored = await lookup(r, local());
    expect(await saving, isTrue);
    expect(restored.status, CommentAssistanceCacheStatus.hit);
  });

  test('cache stores only generated text and matching metadata outside project folders', () async {
    final r = request();
    expect(await cache.save(r, answer(r), auth), isTrue);
    final json = jsonDecode(await primary().readAsString());
    expect(json['threads'], isEmpty);
    expect(json['_device']['entries'].single.keys.toSet(), {
      'threadId',
      'messageId',
      'language',
      'fingerprint',
      'requestId',
      'generatedAt',
      'text',
    });
    final body = jsonEncode(json);
    for (final excluded in [
      'originalText',
      'creation_context',
      'current_context',
      'authorDisplaySnapshot',
      'refreshToken',
      'prompt_rate_limit',
      'drafts',
      'opening-json',
    ]) {
      expect(body, isNot(contains(excluded)));
    }
    expect(await File('${library.path}/comments.json').exists(), isFalse);
  });

  test('new messages and languages coexist; replacement and repeated acceptance are idempotent', () async {
    final en = request(), ko = request(language: 'ko');
    expect(await cache.save(en, answer(en), auth), isTrue);
    final bytes = await primary().readAsBytes();
    expect(await cache.save(en, answer(en), auth), isTrue);
    expect(await primary().readAsBytes(), bytes);
    expect(await cache.save(ko, answer(ko), auth), isTrue);
    final other = ProjectCommentsDocument.fromJson({
      ...commentDocumentJson(),
      'threads': [commentThreadJson(id: 'another')],
    });
    final second = request(document: other, id: 'another');
    expect(await cache.save(second, answer(second), auth), isTrue);
    final updated = request();
    expect(
      await cache.save(
        updated,
        answer(updated, text: 'A newer suggestion'),
        auth,
      ),
      isTrue,
    );
    expect(await savedEntries(), hasLength(3));
    expect((await lookup(updated)).result!.text, 'A newer suggestion');
    expect((await lookup(ko)).status, CommentAssistanceCacheStatus.hit);
  });

  test('source/context/locale/acknowledgement changes are stale; strict in-flight matching remains', () async {
    final initial = request();
    expect(await cache.save(initial, answer(initial), auth), isTrue);
    for (final changed in [
      request(tempo: 121),
      request(locate: false),
      request(revision: 'new-revision'),
    ]) {
      expect(
        (await lookup(changed)).status,
        CommentAssistanceCacheStatus.stale,
      );
    }
    expect(
      (await lookup(request(language: 'ja'))).status,
      CommentAssistanceCacheStatus.missing,
    );
    for (final field in ['version', 'originalText']) {
      final raw = commentDocumentJson();
      final message =
          ((raw['threads'] as List).first as Map)['messages'] as List;
      (message.first as Map)[field] = field == 'version'
          ? 1
          : 'Edited Korean 한국어';
      expect(
        (await lookup(request(document: ProjectCommentsDocument.fromJson(raw))))
            .status,
        CommentAssistanceCacheStatus.stale,
      );
    }
    expect(
      initial.matchesCurrent(
        document: commentDocument(),
        canLocate: true,
        project: CommentAssistanceProjectSnapshot(
          tempo: 120,
          meterNumerator: 4,
          meterDenominator: 4,
          musicDigest: 'different-opening',
        ),
      ),
      isFalse,
    );
  });

  test('independent projects/discussions/accounts cannot read each other; signed-out access fails', () async {
    final r = request();
    expect(await cache.save(r, answer(r), auth), isTrue);
    expect(
      (await lookup(r, local(project: 'copy'))).status,
      CommentAssistanceCacheStatus.missing,
    );
    expect(
      (await lookup(
        r,
        local(document: '64b48241-4497-47f5-9fb0-b84f8c1b58b4'),
      )).status,
      CommentAssistanceCacheStatus.unavailable,
    );
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    expect((await lookup(r)).status, CommentAssistanceCacheStatus.unavailable);
    expect(
      (await lookup(r, local(account: 'other'))).status,
      CommentAssistanceCacheStatus.missing,
    );
    auth.debugPrimeSession();
    expect(
      () => CommentAssistanceOperation(
        auth: auth,
        request: r,
        isCurrent: () => true,
      ),
      throwsA(isA<CommentAssistanceException>()),
    );
  });

  for (final large in [false, true]) {
    test(
      'bounded eviction by ${large ? 'UTF-8 bytes' : 'entry count'} retains newest answers',
      () async {
        final total = large ? 24 : 36;
        CommentAssistanceRequest? last;
        for (var i = 0; i < total; i++) {
          final id = 'thread-$i';
          last = request(
            id: id,
            document: ProjectCommentsDocument.fromJson({
              ...commentDocumentJson(),
              'threads': [commentThreadJson(id: id)],
            }),
          );
          expect(
            await cache.save(
              last,
              answer(
                last,
                text: large ? List.filled(4000, '🎵').join() : 'Advice $i',
              ),
              auth,
            ),
            isTrue,
          );
        }
        final entries = await savedEntries();
        expect(entries.length, lessThanOrEqualTo(32));
        expect(entries.length, lessThan(total));
        expect(entries.where((e) => e['threadId'] == 'thread-0'), isEmpty);
        expect(
          await primary().length(),
          lessThanOrEqualTo(ProjectCommentAssistanceCache.maxBytes),
        );
        expect((await lookup(last!)).status, CommentAssistanceCacheStatus.hit);
      },
    );
  }

  test(
    'concurrent helper instances retain all distinct accepted answers',
    () async {
      final results = await Future.wait(
        List.generate(12, (i) {
          final r = request(
            id: 'thread-$i',
            document: ProjectCommentsDocument.fromJson({
              ...commentDocumentJson(),
              'threads': [commentThreadJson(id: 'thread-$i')],
            }),
          );
          return local().save(r, answer(r), auth);
        }),
      );
      expect(results, everyElement(isTrue));
      expect(await savedEntries(), hasLength(12));
    },
  );

  for (final damage in [
    'malformed',
    'unsupported',
    'major-schema',
    'cache-bytes',
    'oversized',
    'identity',
    'record',
    'symlink',
  ]) {
    test(
      '$damage cache remains preserved and cannot cause a comment write',
      () async {
        final r = request();
        await cache.save(r, answer(r), auth);
        final state = jsonDecode(await primary().readAsString());
        await File('${cache.directory.path}/comments.json.recovery').delete();
        if (damage == 'malformed') {
          await primary().writeAsString('{broken');
        } else if (damage == 'oversized') {
          await primary().writeAsString(
            ' ' * (ProjectCommentLimits.fileBytes + 1),
          );
        } else if (damage == 'symlink') {
          final outside = File('${library.path}/outside')
            ..writeAsStringSync('private');
          await primary().delete();
          await Link(primary().path).create(outside.path);
        } else {
          if (damage == 'unsupported') {
            state['_device']['assistanceCacheVersion'] = 2;
          }
          if (damage == 'major-schema') {
            state['schemaVersion'] = 2;
          }
          if (damage == 'cache-bytes') {
            state['_device']['entries'][0]['text'] = 'x' * (256 * 1024);
          }
          if (damage == 'identity') {
            state['_device']['identity']['account'] = 'someone-else';
          }
          if (damage == 'record') state['_device']['entries'][0]['text'] = '';
          await primary().writeAsString(jsonEncode(state));
        }
        final before = await primary().readAsBytes();
        expect(
          (await lookup(r)).status,
          CommentAssistanceCacheStatus.unavailable,
        );
        final next = request();
        expect(await cache.save(next, answer(next), auth), isFalse);
        expect(await primary().readAsBytes(), before);
        expect(await File('${library.path}/comments.json').exists(), isFalse);
      },
    );
  }

  test(
    'valid matching recovery is read-only and cannot silently repair cache',
    () async {
      final r = request();
      await cache.save(r, answer(r), auth);
      await primary().writeAsString('{damaged');
      expect((await lookup(r)).status, CommentAssistanceCacheStatus.hit);
      expect(await primary().readAsString(), '{damaged');
      final fresh = request();
      expect(await cache.save(fresh, answer(fresh), auth), isFalse);
      expect(await primary().readAsString(), '{damaged');
    },
  );

  test(
    'failed commit and account/session change preserve the last saved answer',
    () async {
      final first = request();
      await cache.save(first, answer(first), auth);
      final before = await primary().readAsBytes();
      await Directory('${primary().path}.tmp').create();
      final second = request();
      expect(await cache.save(second, answer(second), auth), isFalse);
      expect(await primary().readAsBytes(), before);
      await Directory('${primary().path}.tmp').delete();
      late Future<bool> pending;
      await ProjectFileOperations.exclusive(cache.directory, () async {
        pending = cache.save(second, answer(second), auth);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        auth.debugPrimeSession(
          user: downloadUser('owner'),
          tokens: downloadTokens(session: 'changed'),
        );
      });
      expect(await pending, isFalse);
      expect(await primary().readAsBytes(), before);
    },
  );

  test(
    'cancelled lookup cannot be mistaken for a missing saved answer',
    () async {
      final r = request();
      final op = CommentAssistanceOperation(
        auth: auth,
        request: r,
        isCurrent: () => true,
      );
      op.cancel();
      await expectLater(
        cache.lookup(r, op),
        throwsA(isA<CommentAssistanceException>()),
      );
      op.dispose();
    },
  );

  test('Original and Frozen retain separate private caches under the same canonical namespace', () async {
    final api = ProjectCommentsService(
      baseUrl: 'https://comments.test',
      enabled: true,
      httpClient: DownloadTestClient((request) {
        final member =
            request.url.pathSegments[request.url.pathSegments.length - 2];
        return downloadJson(
          cloudCommentPage(
            binding: cloudCommentBinding(project: member, scope: 'shared'),
          ),
        );
      }),
    );
    final members = <ProjectCommentsCloudReader>[];
    try {
      for (final member in ['cp-1', 'frozen']) {
        final reader = ProjectCommentsCloudReader(
          library: library,
          operation: CloudDownloadOperation(auth),
          service: api,
          target: CloudProjectCommentsTarget.fromProject({
            'cloudProjectId': member,
            'cloudGroupId': 'cp-1',
            'cloudAccountId': 'owner',
          }, accountId: 'owner'),
        );
        members.add(reader);
        final snapshot = await reader.fetchAndCache();
        final r = request(
          document: snapshot.document,
          id: snapshot.document.threads.single.id,
        );
        final target = ProjectCommentAssistanceCache.cloud(reader);
        if (member == 'cp-1') {
          expect(await target.save(r, answer(r), auth), isTrue);
        } else {
          expect(
            (await lookup(r, target)).status,
            CommentAssistanceCacheStatus.missing,
          );
          expect(
            target.directory.path,
            isNot(
              ProjectCommentAssistanceCache.cloud(members.first).directory.path,
            ),
          );
        }
      }
      expect(
        members.first.canonicalDirectoryFor(members.first.binding!).path,
        members.last.canonicalDirectoryFor(members.last.binding!).path,
      );
    } finally {
      for (final reader in members) {
        reader.dispose();
      }
      api.close();
    }
  });

  for (final role in ['personal', 'workspace', 'viewer', 'editor']) {
    test(
      '$role cache follows verified canonical/member binding without touching discussion',
      () async {
        final shared = role == 'viewer' || role == 'editor';
        final account = shared ? 'member' : 'owner';
        auth.debugPrimeSession(
          user: downloadUser(account),
          tokens: downloadTokens(),
        );
        final apiClient = DownloadTestClient(
          (_) => downloadJson(
            cloudCommentPage(
              binding: cloudCommentBinding(
                account: account,
                scope: shared ? 'shared' : role,
              ),
            ),
          ),
        );
        final api = ProjectCommentsService(
          baseUrl: 'https://comments.test',
          httpClient: apiClient,
          enabled: true,
        );
        final access = shared
            ? DawProjectAccessContext.fromAuthorization(
                auth: auth,
                authorization: {
                  'owner_user_id': 'owner',
                  'group_id': 'cp-1',
                  'project_id': 'cp-1',
                  'revision': 1,
                  'role': role,
                },
                ownerDisplayName: 'Owner',
              )
            : null;
        final reader = ProjectCommentsCloudReader(
          library: library,
          operation: CloudDownloadOperation(auth),
          service: api,
          target: CloudProjectCommentsTarget.fromProject(
            {
              'cloudProjectId': 'cp-1',
              'cloudAccountId': account,
              if (shared) 'cloudGroupId': 'cp-1',
              if (role == 'workspace') ...{
                'cloudWorkspaceId': 'ws-1',
                'cloudOrganizationId': 'org-1',
              },
            },
            accountId: account,
            access: access,
          ),
        );
        try {
          final snapshot = await reader.fetchAndCache();
          final view = File(
            '${reader.directoryFor(reader.binding!).path}/comments.json',
          );
          final before = await view.readAsBytes();
          cache = ProjectCommentAssistanceCache.cloud(reader);
          final thread = snapshot.document.threads.single;
          final r = request(document: snapshot.document, id: thread.id);
          expect(await cache.save(r, answer(r), auth), isTrue);
          expect(
            (await lookup(
              r,
              ProjectCommentAssistanceCache.cloud(reader),
            )).status,
            CommentAssistanceCacheStatus.hit,
          );
          expect(await view.readAsBytes(), before);
          expect(apiClient.requests, hasLength(1));
          expect(
            await File(
              '${reader.canonicalDirectoryFor(reader.binding!).path}/comments.json',
            ).exists(),
            isFalse,
          );
          if (role == 'personal') {
            final oldPath = cache.directory.path;
            await reader.acknowledgeOwnerAssociation({
              'cloudProjectId': 'cp-1',
              'cloudAccountId': 'owner',
              'cloudGroupId': 'cp-1',
            }, downloadProject({'can_write': true}));
            expect(
              ProjectCommentAssistanceCache.cloud(reader).directory.path,
              oldPath,
            );
            expect(
              (await lookup(
                r,
                ProjectCommentAssistanceCache.cloud(reader),
              )).status,
              CommentAssistanceCacheStatus.hit,
            );
          }
        } finally {
          reader.dispose();
          api.close();
        }
      },
    );
  }
}
