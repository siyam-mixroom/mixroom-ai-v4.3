import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/core/privacy/comment_capture_privacy.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/project_comment_capture_delivery.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AuthService auth;
  final deliveries = <ProjectCommentCaptureDelivery>[];
  final controllers = <ProjectCommentsController>[];
  const store = ProjectCommentsStore();
  ProjectCommentThread getThread() => commentThread();
  Future<ProjectCommentsState> saved() async => (await store.load(root)).state!;
  Future<void> seed({
    String actor = 'account:owner',
    String type = 'created',
  }) async {
    final t = getThread();
    final e = commentCaptureEvent(
      actorRef: actor,
      documentId: commentDocumentId,
      type: type,
      thread: t,
    );
    await store.update(
      root,
      (current) => appendCommentCapture(
        current ?? ProjectCommentsState(document: commentDocument()),
        e,
        actor,
      ),
    );
  }

  ProjectCommentCaptureDelivery delivery(
    FutureOr<http.Response> Function(http.Request) respond,
  ) {
    final d = ProjectCommentCaptureDelivery(
      auth: auth,
      directory: () => root,
      isCurrent: () => true,
      baseUrl: 'https://capture.test',
      retryDelay: const Duration(hours: 1),
      client: MockClient((r) async => await respond(r)),
    );
    deliveries.add(d);
    return d;
  }

  http.Response ack(http.Request r, {bool accepted = true}) => http.Response(
    jsonEncode({
      'event_id': jsonDecode(r.body)['event']['event_id'],
      'accepted': accepted,
      'discarded': !accepted,
    }),
    202,
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CommentTrainingConsent.setEnabled(true, accountId: 'owner');
    root = await Directory.systemTemp.createTemp('pro11_capture_');
    auth = downloadAuth();
  });
  tearDown(() async {
    for (final d in deliveries) {
      d.close();
    }
    deliveries.clear();
    for (final c in controllers) {
      await c.flushDrafts();
      c.dispose();
    }
    controllers.clear();
    auth.dispose();
    await root.delete(recursive: true);
  });
  test('local mutations commit versioned capture atomically and preserve original facts', () async {
    final c = ProjectCommentsController(
      directory: root,
      authorRef: 'account:owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'ko',
      enabled: true,
    );
    controllers.add(c);
    await c.load();
    final original = getThread();
    c.beginDraft(original.anchor, original.creationContext);
    c.composer.text = '드럼을 줄여주세요 🎵';
    expect(await c.post(), true);
    final thread = c.threads.single;
    expect(
      await c.editMessage(
        thread.id,
        thread.messages.single.id,
        'Please make it clearer.',
      ),
      true,
    );
    await c.setResolved(thread.id, true);
    await c.setResolved(thread.id, false);
    expect(
      await c.editMessage(
        thread.id,
        thread.messages.single.id,
        '',
        delete: true,
      ),
      true,
    );
    final state = await saved();
    final events = (state.device[commentCaptureQueueKey] as List)
        .map((r) => (r as Map)['event'] as Map)
        .toList();
    expect(events.map((e) => e['event_type']), [
      'created',
      'edited',
      'resolved',
      'reopened',
      'thread_deleted',
    ]);
    expect(events.first['original_text'], '드럼을 줄여주세요 🎵');
    expect(events[1]['original_text'], 'Please make it clearer.');
    expect(events[2].containsKey('original_text'), false);
    expect(
      events.every(
        (e) => e['creation_context']['musicDigest'] == 'original-music-digest',
      ),
      true,
    );
    expect(
      jsonEncode(state.document.toJson()),
      isNot(contains('commentCapture')),
    );
  });
  test('capture off leaves comment and drafts fully functional', () async {
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(false);
    final c = ProjectCommentsController(
      directory: root,
      authorRef: 'account:owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'en',
      enabled: true,
    );
    controllers.add(c);
    await c.load();
    c.beginDraft(getThread().anchor, getThread().creationContext);
    c.composer.text = 'Works without training.';
    expect(await c.post(), true);
    expect((await saved()).device.containsKey(commentCaptureQueueKey), false);
  });
  test('foreign/imported author text is excluded and own text removes paths/credentials/email', () {
    final t = getThread();
    final foreign = commentCaptureEvent(
      actorRef: 'another',
      documentId: commentDocumentId,
      type: 'resolved',
      thread: t,
    );
    expect(foreign['own_source'], false);
    expect(foreign.containsKey('original_text'), false);
    final own = commentCaptureEvent(
      actorRef: t.creator,
      documentId: commentDocumentId,
      type: 'edited',
      thread: t,
      text: 'Contact a@example.com /Users/owner/music.wav Bearer secret',
    );
    expect(own['original_text'], isNot(contains('example.com')));
    expect(own['original_text'], isNot(contains('/Users/')));
    expect(own['original_text'], isNot(contains('secret')));
  });
  test('successful delivery clears only acknowledged event and retains discussion/drafts', () async {
    await seed();
    final original = await saved();
    var calls = 0;
    final d = delivery((r) {
      calls++;
      expect(r.followRedirects, false);
      return ack(r);
    });
    await d.drain();
    expect(calls, 1);
    final state = await saved();
    expect(state.device[commentCaptureQueueKey], isEmpty);
    expect(state.document.toJson(), original.document.toJson());
  });
  test(
    'lost ack persists same event id, deadlines and account across restart',
    () async {
      await seed();
      final ids = <String>[];
      final d = delivery((r) {
        ids.add(jsonDecode(r.body)['event']['event_id']);
        throw const SocketException('lost ack');
      });
      await d.drain();
      expect(ids.length, 1);
      final row =
          ((await saved()).device[commentCaptureQueueKey] as List).single
              as Map;
      expect(row['attempts'], 1);
      expect(row['account'], 'owner');
      expect(row['next_attempt_at'], isNotNull);
      final next = delivery((r) {
        ids.add(jsonDecode(r.body)['event']['event_id']);
        return ack(r);
      });
      await next.drain();
      expect(ids.length, 1);
      await store.update(
        root,
        (s) => ProjectCommentsState(
          document: s!.document,
          device: {
            ...s.device,
            commentCaptureQueueKey: [
              {
                ...Map<String, Object?>.from(row),
                'next_attempt_at': '2020-01-01T00:00:00Z',
              },
            ],
          },
        ),
      );
      await next.drain();
      expect(ids, [ids.first, ids.first]);
      expect((await saved()).device[commentCaptureQueueKey], isEmpty);
    },
  );
  test('privacy revocation discards pending work without HTTP; server revocation is acknowledged as discarded', () async {
    await seed();
    var calls = 0;
    final d = delivery((r) {
      calls++;
      return ack(r, accepted: false);
    });
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(false);
    await d.drain();
    expect(calls, 0);
    expect((await saved()).device[commentCaptureQueueKey], isEmpty);
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(true);
    await seed();
    await d.drain();
    expect(calls, 1);
    expect((await saved()).device[commentCaptureQueueKey], isEmpty);
  });
  test('another account cannot adopt pending events; logout discards late acknowledgements', () async {
    await seed();
    var calls = 0;
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    final d = delivery((r) {
      calls++;
      return ack(r);
    });
    await d.drain();
    expect(calls, 0);
    auth.debugPrimeSession(
      user: downloadUser('owner'),
      tokens: downloadTokens(),
    );
    final held = Completer<http.Response>(), sent = Completer<http.Request>();
    final late = delivery((r) {
      sent.complete(r);
      return held.future;
    });
    final pending = late.drain();
    final request = await sent.future;
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    held.complete(ack(request));
    await pending;
    expect((await saved()).device[commentCaptureQueueKey], hasLength(1));
  });
  test('anonymous offline author can bind once to this device author, never another account', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('project_comments_local_author_v1', 'local:device');
    await seed(actor: 'local:device');
    var calls = 0;
    final d = delivery((r) {
      calls++;
      throw const SocketException('offline');
    });
    await d.drain();
    expect(calls, 1);
    expect(
      (((await saved()).device[commentCaptureQueueKey] as List).single
          as Map)['account'],
      'owner',
    );
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    await delivery((r) {
      calls++;
      return ack(r);
    }).drain();
    expect(calls, 1);
  });
  test('AI/apply/Undo/Redo joins survive fresh controllers and stay out of portable files', () async {
    await store.update(
      root,
      (_) => ProjectCommentsState(document: commentDocument()),
    );
    ProjectCommentsController controller() {
      final c = ProjectCommentsController(
        directory: root,
        authorRef: 'account:owner',
        authorDisplaySnapshot: const {'displayName': 'Owner'},
        originalLanguage: 'en',
        enabled: true,
      )..captureAuth = auth;
      controllers.add(c);
      return c;
    }

    final c = controller();
    await c.load();
    final thread = c.threads.single;
    final refs = {
      'suggestion_request_id': '11111111-1111-4111-8111-111111111111',
      'planning_request_id': '22222222-2222-4222-8222-222222222222',
      'application_id': '33333333-3333-4333-8333-333333333333',
      'transaction_id': 'undo_123',
    };
    await c.capturePrivateOutcome(
      'ai_applied',
      thread,
      thread.messages.first,
      refs,
      undoRecordId: 'undo_123',
    );
    final reopened = controller();
    await reopened.load();
    await reopened.captureUndoOutcome('undo_123', undo: true);
    await reopened.captureUndoOutcome('undo_123', undo: false);
    final state = await saved();
    final events = (state.device[commentCaptureQueueKey] as List)
        .map((e) => (e as Map)['event'] as Map)
        .toList();
    expect(events.map((e) => e['event_type']), [
      'ai_applied',
      'ai_undone',
      'ai_redone',
    ]);
    expect(
      events.every((e) => e['application_id'] == refs['application_id']),
      true,
    );
    expect(events.every((e) => !e.containsKey('original_text')), true);
    final destination = Directory('${root.path}/copy')..createSync();
    await copyPortableProjectComments(
      source: root,
      destination: destination,
      independent: true,
    );
    expect(
      await File('${destination.path}/comments.json').readAsString(),
      isNot(contains('commentCapture')),
    );
  });
  test('recursive snapshot privacy excludes nested discussions and translated/private text', () {
    expect(
      redactCommentCaptureData({
        'tracks': [
          {
            'gain': .3,
            'meta': {
              'projectComments': {'originalText': 'secret'},
              'translations': ['private'],
              'comment_assistance': {'text': 'private'},
            },
          },
        ],
      }),
      {
        'tracks': [
          {'gain': .3, 'meta': {}},
        ],
      },
    );
  });
}
