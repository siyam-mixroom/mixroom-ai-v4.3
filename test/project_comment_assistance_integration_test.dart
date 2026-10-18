import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_assistance.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _RealLoopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (_) => 'DIRECT';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const endpoint = String.fromEnvironment('PRO11_ASSISTANCE_URL');
  test(
    'real assistance handler and atomic quota repository interoperate with the Dart client',
    () async {
      final client = IOClient(_RealLoopback().createHttpClient(null));
      final service = ProjectCommentAssistanceService(
        baseUrl: endpoint,
        httpClient: client,
        allowLoopbackForTesting: true,
      );
      final auth = downloadAuth();
      final ops = <CommentAssistanceOperation>[];
      Future<Map<String, dynamic>> control([String? mode]) async {
        final uri = Uri.parse('$endpoint/control');
        final r = mode == null
            ? await client.get(uri)
            : await client.post(uri, body: jsonEncode({'mode': mode}));
        expect(r.statusCode, 200);
        return jsonDecode(r.body) as Map<String, dynamic>;
      }

      CommentAssistanceOperation op(String actor) {
        auth.debugPrimeSession(
          user: downloadUser(actor),
          tokens: downloadTokens(access: actor, session: actor),
        );
        final request = CommentAssistanceRequest.capture(
          document: commentDocument(),
          threadId: 'thread-1',
          messageId: 'thread-1-root',
          project: CommentAssistanceProjectSnapshot(
            tempo: 120,
            meterNumerator: 4,
            meterDenominator: 4,
            musicDigest: 'current-music',
          ),
          outputLanguage: 'ko',
          canLocate: true,
        );
        final o = CommentAssistanceOperation(
          auth: auth,
          request: request,
          isCurrent: () => true,
        );
        ops.add(o);
        return o;
      }

      try {
        for (final actor in [
          'owner',
          'shared-viewer',
          'shared-editor',
          'team-member',
          'student',
        ]) {
          final result = await service.suggest(op(actor));
          expect(result.text, contains('드럼'));
          expect(result.promptLimit!.daily.used, 1);
          expect(
            result.promptLimit!.daily.limit,
            actor == 'student' ? 400 : 100,
          );
        }
        var stats = await control();
        expect(stats['provider_calls'], hasLength(5));
        await expectLater(
          service.suggest(op('limited')),
          throwsA(
            isA<CommentAssistanceException>().having(
              (e) => e.failure,
              'failure',
              CommentAssistanceFailure.limit,
            ),
          ),
        );
        expect((await control())['provider_calls'], hasLength(5));
        for (final mode in ['invalid', 'timeout']) {
          await control(mode);
          await expectLater(
            service.suggest(op('owner')),
            throwsA(
              isA<CommentAssistanceException>().having(
                (e) => e.failure,
                'failure',
                mode == 'invalid'
                    ? CommentAssistanceFailure.unavailable
                    : CommentAssistanceFailure.timeout,
              ),
            ),
          );
          stats = await control();
          expect(stats['usage']['owner']['ai_prompts_used_today'], 1);
          expect(stats['usage']['owner']['ai_prompts_used_week'], 1);
        }
        await control('normal');
        stats = await control();
        final calls = stats['provider_calls'] as List;
        expect(calls, hasLength(7));
        expect(
          calls.every(
            (c) =>
                c['has_tools'] == false &&
                c['store'] == false &&
                c['has_conversation'] == false &&
                c['timeout_seconds'] <= 20,
          ),
          true,
        );
        expect(jsonEncode(stats['events']), isNot(contains('이 부분')));
        expect(jsonEncode(stats['events']), isNot(contains('original-music')));
        // ignore: avoid_print
        print(
          '[CommentAssistanceAcceptance] realHandler=true atomicQuota=true callerEntitlements=true viewerEditorTeam=true educationAllowance=true quotaDenial=true failureRefund=true privateText=true providerCalls=7 noExecution=true',
        );
      } finally {
        for (final o in ops) {
          o.dispose();
        }
        service.close();
        auth.dispose();
      }
    },
    skip: endpoint.isEmpty
        ? 'Requires isolated real-handler/DynamoDB bridge.'
        : false,
  );
}
