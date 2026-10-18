import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Refresh extends CognitoAuthClient {
  var calls = 0;
  @override
  Future<CognitoSession> refreshSession({
    required String refreshToken,
    required String fallbackIdToken,
  }) async {
    calls++;
    return CognitoSession(
      tokens: downloadTokens(access: 'fresh'),
      user: const CognitoUserAttributes(
        sub: 'owner',
        email: 'owner@example.com',
        emailVerified: true,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late _Refresh refresh;
  final operations = <CommentAssistanceOperation>[];
  final services = <ProjectCommentAssistanceService>[];
  final fixture = jsonDecode(
    File('test/fixtures/comment_assistance_v1.json').readAsStringSync(),
  ) as Map;
  CommentAssistanceProjectSnapshot project() =>
      CommentAssistanceProjectSnapshot(
        tempo: 122,
        meterNumerator: 4,
        meterDenominator: 4,
        musicDigest: 'current-music',
        laneLabels: const {'lane-1': 'Drums current'},
      );
  CommentAssistanceRequest capture([ProjectCommentsDocument? doc]) =>
      CommentAssistanceRequest.capture(
        document: doc ?? commentDocument(),
        threadId: 'thread-1',
        messageId: 'thread-1-root',
        project: project(),
        canLocate: true,
        outputLanguage: 'ko',
        requestId: '22222222-2222-4222-8222-222222222222',
      );
  CommentAssistanceOperation operation({
    bool Function()? current,
    CommentAssistanceRequest? request,
  }) {
    final op = CommentAssistanceOperation(
      auth: auth,
      request: request ?? capture(),
      isCurrent: current ?? () => true,
    );
    operations.add(op);
    return op;
  }

  ProjectCommentAssistanceService service(
    FutureOr<http.Response> Function(http.Request) respond, {
    String base = 'https://proxy.test/prod',
    Duration timeout = const Duration(seconds: 2),
  }) {
    final s = ProjectCommentAssistanceService(
      baseUrl: base,
      timeout: timeout,
      httpClient: MockClient((request) async => await respond(request)),
    );
    services.add(s);
    return s;
  }

  http.Response success([Map<String, dynamic> changes = const {}]) =>
      http.Response(
        jsonEncode({
          ...Map<String, dynamic>.from(fixture['response'] as Map),
          ...changes,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
  Matcher failure(CommentAssistanceFailure expected) =>
      isA<CommentAssistanceException>().having(
        (e) => e.failure,
        'failure',
        expected,
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = AuthService(
      cognitoClient: refresh = _Refresh(),
      restoreSessionOnInit: false,
    )..debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
  });
  tearDown(() {
    for (final o in operations) {
      o.dispose();
    }
    for (final s in services) {
      s.close();
    }
    operations.clear();
    services.clear();
    auth.dispose();
  });

  test('proxy request uses existing bearer auth and exactly the immutable shared contract', () async {
    var calls = 0;
    final s = service((request) {
      calls++;
      expect(
        request.url.toString(),
        'https://proxy.test/prod/v1/llm/comment-assistance',
      );
      expect(request.followRedirects, false);
      expect(request.headers['Authorization'], 'Bearer access');
      expect(jsonDecode(request.body), fixture['request']);
      return success();
    });
    final op = operation();
    final result = await s.suggest(op);
    expect(result.text, fixture['response']['text']);
    expect(result.sourceFingerprint, op.request.sourceFingerprint);
    expect(calls, 1);
  });

  test('existing bearer refresh replays only an unauthenticated request with the same immutable ID/body', () async {
    final sent = <String>[];
    final s = service((request) {
      sent.add(request.body);
      return request.headers['Authorization'] == 'Bearer fresh'
          ? success()
          : http.Response('{}', 401);
    });
    expect((await s.suggest(operation())).text, fixture['response']['text']);
    expect(refresh.calls, 1);
    expect(sent, hasLength(3));
    expect(sent.toSet(), hasLength(1));
  });

  for (final actor in [
    'owner',
    'team-member',
    'team-admin',
    'shared-viewer',
    'shared-editor',
  ]) {
    test(
      '$actor can request private suggestions without source-write or comment capabilities',
      () async {
        auth.debugPrimeSession(
          user: downloadUser(actor),
          tokens: downloadTokens(session: actor),
        );
        expect(
          (await service((_) => success()).suggest(operation())).text,
          isNotEmpty,
        );
      },
    );
  }

  test('signed-out use fails before networking and does not require cloud association', () {
    final signedOut = AuthService(restoreSessionOnInit: false);
    addTearDown(signedOut.dispose);
    expect(
      () => CommentAssistanceOperation(
        auth: signedOut,
        request: capture(),
        isCurrent: () => true,
      ),
      throwsA(failure(CommentAssistanceFailure.authentication)),
    );
  });

  for (final pair in {
    400: CommentAssistanceFailure.invalidRequest,
    401: CommentAssistanceFailure.authentication,
    403: CommentAssistanceFailure.authentication,
    404: CommentAssistanceFailure.unavailable,
    413: CommentAssistanceFailure.invalidRequest,
    429: CommentAssistanceFailure.limit,
    502: CommentAssistanceFailure.unavailable,
    504: CommentAssistanceFailure.timeout,
    302: CommentAssistanceFailure.unavailable,
  }.entries) {
    test(
      'HTTP ${pair.key} returns a typed failure and never falls back to chat',
      () async {
        var calls = 0;
        final s = service((_) {
          calls++;
          return http.Response('{}', pair.key);
        });
        await expectLater(s.suggest(operation()), throwsA(failure(pair.value)));
        expect(calls, pair.key == 401 ? 4 : 1);
      },
    );
  }

  test(
    'optional prompt limits reuse the current typed AI limit display model',
    () async {
      final s = service(
        (_) => success({
          'prompt_rate_limit': {
            'daily': {'used': 1, 'limit': 10, 'remaining': 9},
            'weekly': {'used': 1, 'limit': 20, 'remaining': 19},
            'can_submit': true,
          },
        }),
      );
      expect((await s.suggest(operation())).promptLimit!.daily.remaining, 9);
    },
  );

  test('malformed, mismatched, oversized and executable-shaped responses are rejected', () async {
    for (final body in [
      'not JSON',
      '[]',
      jsonEncode({...fixture['response'] as Map, 'request_id': 'wrong'}),
      jsonEncode({...fixture['response'] as Map, 'schema_version': 1.0}),
      jsonEncode({...fixture['response'] as Map, 'task': 'translate'}),
      jsonEncode({...fixture['response'] as Map, 'text': 'x' * 4001}),
      jsonEncode({
        ...fixture['response'] as Map,
        'commands': [
          {'type': 'transport.play'},
        ],
      }),
      'x' * (64 * 1024 + 1),
    ]) {
      await expectLater(
        service(
          (_) => http.Response(
            body,
            200,
            headers: {'content-type': 'application/json'},
          ),
        ).suggest(operation()),
        throwsA(failure(CommentAssistanceFailure.invalidResponse)),
        reason: body.length > 256 ? 'oversized response' : body,
      );
    }
  });

  test('transport failure is not automatically retried', () async {
    var calls = 0;
    final s = service((_) {
      calls++;
      throw const SocketException('offline');
    });
    await expectLater(
      s.suggest(operation()),
      throwsA(failure(CommentAssistanceFailure.unavailable)),
    );
    expect(calls, 1);
  });

  test('timeout cancels its independent operation with no replay', () async {
    final held = Completer<http.Response>();
    final s = service(
      (_) => held.future,
      timeout: const Duration(milliseconds: 30),
    );
    final op = operation();
    await expectLater(
      s.suggest(op),
      throwsA(failure(CommentAssistanceFailure.timeout)),
    );
    expect(op.check, throwsA(failure(CommentAssistanceFailure.cancelled)));
    held.complete(success());
    await Future<void>.delayed(const Duration(milliseconds: 10));
  });

  for (final change in ['cancel', 'account', 'session', 'opening', 'source']) {
    test('$change during a request rejects its late response', () async {
      var currentOpening = true;
      var doc = commentDocument();
      final req = capture(doc);
      final op = operation(
        request: req,
        current: () =>
            currentOpening &&
            req.matchesCurrent(
              document: doc,
              project: project(),
              canLocate: true,
            ),
      );
      final entered = Completer<void>(), held = Completer<http.Response>();
      final s = service((_) {
        entered.complete();
        return held.future;
      });
      final result = s.suggest(op);
      final assertion = expectLater(
        result,
        throwsA(failure(CommentAssistanceFailure.cancelled)),
      );
      await entered.future;
      switch (change) {
        case 'cancel':
          op.cancel();
        case 'account':
          auth.debugPrimeSession(
            user: downloadUser('another'),
            tokens: downloadTokens(session: 'another'),
          );
        case 'session':
          auth.debugPrimeSession(
            user: downloadUser('owner'),
            tokens: downloadTokens(session: 'new-session'),
          );
        case 'opening':
          currentOpening = false;
        case 'source':
          final raw = commentDocumentJson();
          (((raw['threads'] as List).first as Map)['messages'] as List)
                  .first['originalText'] =
              'New edit';
          doc = ProjectCommentsDocument.fromJson(raw);
      }
      held.complete(success());
      await assertion;
    });
  }

  test('HTTPS is required and insecure/misconfigured origins never receive credentials', () async {
    for (final base in [
      'http://remote.test',
      '',
      'https://user:password@proxy.test',
      'https://proxy.test?token=secret',
    ]) {
      final s = service(
        (_) => fail('Credentials must not leave this service'),
        base: base,
      );
      await expectLater(
        s.suggest(operation()),
        throwsA(failure(CommentAssistanceFailure.unavailable)),
      );
    }
  });

  test('success preserves music, local discussion, durable journal and both composers byte-for-byte', () async {
    final dir = await Directory.systemTemp.createTemp(
      'pro11_assistance_private_',
    );
    final music = File('${dir.path}/project.json'),
        journal = File('${dir.path}/canonical-journal.json');
    await music.writeAsString('{"tracks": [], "private": "MUSIC"}');
    await journal.writeAsString(
      '{"pendingOperations": ["RETAIN"], "draft": "PRIVATE"}',
    );
    await const ProjectCommentsStore().update(
      dir,
      (_) => ProjectCommentsState(document: commentDocument()),
    );
    final c = ProjectCommentsController(
      directory: dir,
      authorRef: 'local-author-1',
      originalLanguage: 'ko',
      authorDisplaySnapshot: const {'displayName': 'User'},
      enabled: true,
    );
    try {
      await c.load();
      final thread = c.threads.single;
      c.beginDraft(thread.anchor, thread.creationContext);
      c.composer.text = 'PRIVATE MAIN DRAFT';
      c.openThread(thread.id);
      c.replyComposer.text = 'PRIVATE REPLY DRAFT';
      await c.flushDrafts();
      final comments = File('${dir.path}/comments.json');
      final before = [
        await music.readAsBytes(),
        await journal.readAsBytes(),
        await comments.readAsBytes(),
      ];
      final op = operation(request: capture(c.document));
      await service((request) {
        expect(request.body, isNot(contains('PRIVATE')));
        return success();
      }).suggest(op);
      expect(await music.readAsBytes(), before[0]);
      expect(await journal.readAsBytes(), before[1]);
      expect(await comments.readAsBytes(), before[2]);
      expect(c.composer.text, 'PRIVATE MAIN DRAFT');
      expect(c.replyComposer.text, 'PRIVATE REPLY DRAFT');
    } finally {
      c.dispose();
      await dir.delete(recursive: true);
    }
  });
}
