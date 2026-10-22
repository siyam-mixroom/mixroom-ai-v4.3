import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comment_translations.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AuthService auth;
  late ProjectCommentsDocument doc;
  late ProjectCommentAssistanceService service;
  final helpers = <ProjectCommentTranslations>[];
  var calls = 0, visible = true, available = true;
  Completer<void>? hold;
  ProjectCommentTranslations helper({bool readable = true}) {
    final h = ProjectCommentTranslations(
      auth: auth,
      document: () => doc,
      isCurrent: () => true,
      isVisible: () => visible,
      cache: () async => readable
          ? ProjectCommentAssistanceCache.local(
              library: root,
              accountId: 'owner',
              projectId: 'project',
              documentId: doc.documentId,
              translations: true,
            )
          : null,
      service: service,
    );
    helpers.add(h);
    return h;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pro11_translation_');
    auth = AuthService(
      restoreSessionOnInit: false,
    )..debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
    doc = commentDocument();
    calls = 0;
    visible = true;
    available = true;
    hold = null;
    service = ProjectCommentAssistanceService(
      baseUrl: 'https://fixture.test',
      httpClient: MockClient((r) async {
        calls++;
        if (hold != null) await hold!.future;
        if (!available) throw const SocketException('offline');
        final body = jsonDecode(r.body) as Map;
        expect(body['task'], 'translate');
        expect(body.containsKey('current_context'), false);
        return http.Response(
          jsonEncode({
            'schema_version': 1,
            'task': 'translate',
            'request_id': body['request_id'],
            'text': '드럼을 조절해 주세요 🎵\nKeep the name.',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
  });
  tearDown(() async {
    for (final h in helpers) {
      h.dispose();
    }
    helpers.clear();
    service.close();
    auth.dispose();
    await root.delete(recursive: true);
  });
  test('visible AI source follows translation visibility and language override', () async {
    final h = helper();
    await h.initialize();
    final r = h.request('thread-1', 'thread-1-root', 'en');
    final original = doc.threads.first.messages.first.originalText;
    expect(h.visibleSource('thread-1', 'thread-1-root', 'en'), (text: original, language: null));
    h.entry(r).text = 'Lower these drums';
    expect(h.visibleSource('thread-1', 'thread-1-root', 'en'),
      (text: 'Lower these drums', language: 'en'));
    h.toggleOriginal(r);
    expect(h.visibleSource('thread-1', 'thread-1-root', 'en'), (text: original, language: null));
    await h.configure(language: 'ja', auto: false);
    final japanese = h.request('thread-1', 'thread-1-root', 'en');
    h.entry(japanese).text = 'ドラムを下げてください';
    expect(h.visibleSource('thread-1', 'thread-1-root', 'en'),
      (text: 'ドラムを下げてください', language: 'ja'));
  });

  test('signed-out passive lookup stays quiet until translation is requested', () async {
    auth.dispose();
    auth = AuthService(restoreSessionOnInit: false);
    final h = helper();
    await h.initialize();
    final r = h.request('thread-1', 'thread-1-root', 'ko');
    await h.load(r);
    expect(h.entry(r).notice, isNull);
    expect(calls, 0);
    await h.load(r, generate: true);
    expect(h.entry(r).notice, 'Sign in to translate comments.');
    expect(calls, 0);
  });
  test('default off, manual translation preserves originals and restores offline with zero requests', () async {
    final h = helper();
    await h.initialize();
    final r = h.request('thread-1', 'thread-1-root', 'ko');
    await h.load(r);
    expect(calls, 0);
    final original = jsonEncode(doc.toJson());
    await h.load(r, generate: true);
    expect(calls, 1);
    expect(h.entry(r).text, contains('드럼'));
    expect(jsonEncode(doc.toJson()), original);
    h.toggleOriginal(r);
    expect(h.entry(r).showOriginal, true);
    available = false;
    calls = 0;
    final reopened = helper();
    await reopened.initialize();
    final r2 = reopened.request('thread-1', 'thread-1-root', 'ko');
    await reopened.load(r2);
    expect(reopened.entry(r2).text, h.entry(r).text);
    expect(calls, 0);
  });
  test('edits and acknowledgement versions invalidate cached text; music is irrelevant', () async {
    final h = helper(),
        r = CommentAssistanceRequest.translation(
          document: doc,
          threadId: 'thread-1',
          messageId: 'thread-1-root',
          outputLanguage: 'ja',
        );
    await h.load(r, generate: true);
    final t = doc.threads.first;
    doc = doc.withThreads([
      ProjectCommentThread.fromJson({
        ...t.toJson(),
        'messages': [
          {
            ...t.messages.first.toJson(),
            'version': 2,
            'originalText': 'Different text',
          },
        ],
      }),
    ]);
    final changed = h.request(t.id, t.messages.first.id, 'ja');
    expect(changed.persistenceFingerprint, isNot(r.persistenceFingerprint));
    await h.load(changed);
    expect(h.entry(changed).text, isNull);
    expect(calls, 1);
    await h.load(changed, generate: true);
    expect(calls, 2);
  });
  test(
    'language override and opt-in automatic setting survive fresh instances',
    () async {
      final h = helper();
      await h.configure(language: 'ja', auto: true);
      final reopened = helper();
      await reopened.initialize();
      expect(reopened.automatic, true);
      expect(reopened.languageOverride, 'ja');
      final r = reopened.request('thread-1', 'thread-1-root', 'en');
      expect(r.toJson()['output_language'], 'ja');
      await reopened.load(r);
      expect(calls, 1);
      await reopened.configure(language: null, auto: false);
      final next = helper();
      await next.initialize();
      expect(next.automatic, false);
      expect(next.languageOverride, isNull);
    },
  );
  test('unreadable cache requires explicit action before generation', () async {
    final cache = ProjectCommentAssistanceCache.local(
      library: root,
      accountId: 'owner',
      projectId: 'project',
      documentId: doc.documentId,
      translations: true,
    );
    await cache.directory.create(recursive: true);
    await File('${cache.directory.path}/comments.json')
        .writeAsString('{broken');
    final h = helper();
    await h.configure(language: 'ko', auto: true);
    final r = h.request('thread-1', 'thread-1-root', 'en');
    await h.load(r);
    expect(calls, 0);
    expect(h.entry(r).notice, contains('could not be read'));
    await h.load(r, generate: true);
    expect(calls, 1);
    expect(h.entry(r).text, isNotNull);
    expect(h.entry(r).notice, contains('could not be saved'));
    expect(
      await File('${cache.directory.path}/comments.json').readAsString(),
      '{broken',
    );
  });
  test('late responses after comment edit or comments off cannot be accepted or cached', () async {
    final h = helper(), wait = Completer<void>();
    hold = wait;
    final r = h.request('thread-1', 'thread-1-root', 'ko');
    final pending = h.load(r, generate: true);
    while (calls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    visible = false;
    h.suspend();
    wait.complete();
    await pending;
    expect(h.entry(r).text, isNull);
    expect(await root.list().isEmpty, true);
  });
  test('sign-out clears private in-memory translations', () async {
    final h = helper(), r = h.request('thread-1', 'thread-1-root', 'ko');
    await h.load(r, generate: true);
    expect(h.entry(r).text, isNotNull);
    auth.debugPrimeSession(
      user: downloadUser('different'),
      tokens: downloadTokens(),
    );
    expect(h.entry(r).text, isNull);
  });
  test('deleted selected messages cannot translate; reply under deleted root remains eligible', () {
    final t = doc.threads.first;
    final reply = ProjectCommentMessage(
      id: 'reply',
      authorRef: 'local-owner',
      authorDisplaySnapshot: const {'displayName': 'Me'},
      originalText: 'Reply 日本語',
      createdAtUtc: DateTime.utc(2026),
    );
    doc = doc.withThreads([
      ProjectCommentThread.fromJson({
        ...t.toJson(),
        'messages': [
          {
            ...t.messages.first.toJson(),
            'originalText': '',
            'deletedAtUtc': DateTime.utc(2026).toIso8601String(),
          },
          reply.toJson(),
        ],
      }),
    ]);
    final h = helper();
    expect(
      () => h.request(t.id, t.messages.first.id, 'en'),
      throwsFormatException,
    );
    expect(
      h.request(t.id, 'reply', 'en').toJson()['source']['text'],
      'Reply 日本語',
    );
  });
  test(
    'queued automatic work cannot start after its source row closes',
    () async {
      final h = helper();
      await h.configure(language: 'ja', auto: true);
      final gate = Completer<void>();
      hold = gate;
      final root = h.request('thread-1', 'thread-1-root', 'en');
      final first = h.load(root);
      while (calls == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      final parent = doc.threads.first;
      final second = ProjectCommentThread.fromJson({
        ...parent.toJson(),
        'id': 'thread-2',
        'messages': [
          {...parent.messages.first.toJson(), 'id': 'thread-2-root'},
        ],
      });
      doc = doc.withThreads([...doc.threads, second]);
      var visible = true;
      final queued = h.load(
        h.request('thread-2', 'thread-2-root', 'en'),
        isSourceVisible: () => visible,
      );
      visible = false;
      gate.complete();
      await first;
      await queued;
      expect(calls, 1);
    },
  );
  for (final sample in const [
    ('en', '한국어 with English'),
    ('ko', 'More reverb please'),
    ('ja', 'More キック'),
  ]) {
    test(
      'automatic translation handles mixed writing despite a ${sample.$1} creation hint',
      () async {
        final thread = doc.threads.first;
        doc = doc.withThreads([
          ProjectCommentThread.fromJson({
            ...thread.toJson(),
            'messages': [
              {
                ...thread.messages.first.toJson(),
                'originalLanguage': sample.$1,
                'originalText': sample.$2,
              },
            ],
          }),
        ]);
        final h = helper();
        await h.configure(language: sample.$1, auto: true);
        await h.load(h.request(thread.id, thread.messages.first.id, sample.$1));
        expect(calls, 1);
      },
    );
  }
}
