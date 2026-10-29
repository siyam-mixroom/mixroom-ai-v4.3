import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/ai/v3/ai_v3_context.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/ai/v3/ai_v3_planner_service.dart';

AiV3CoreContext _context({
  List<Map<String, String>> conversation = const [],
  int libraryAssetCountTotal = 0,
  int libraryAssetCountIncluded = 0,
  int libraryAssetCountOmitted = 0,
}) => AiV3CoreContext(
  profile: AiV3ContextProfile.essential,
  stateDigest: 'digest-1',
  libraryAssetCountTotal: libraryAssetCountTotal,
  libraryAssetCountIncluded: libraryAssetCountIncluded,
  libraryAssetCountOmitted: libraryAssetCountOmitted,
  data: <String, dynamic>{
    'schema_version': 'core_context_v3_prototype_1',
    'original_request': 'duplicate must be removed',
    'conversation': conversation,
    'project': <String, dynamic>{'project_id': 'project-1', 'bpm': 120},
    'rows': const <Object>[],
    'clips': const <Object>[],
  },
);

Map<String, dynamic> _respondPlan() => <String, dynamic>{
  'schema_version': aiV3PlanVersion,
  'outcome': 'respond',
  'user_message': 'The project is at 120 BPM.',
  'commands': const <Object>[],
  'question_options': const <Object>[],
};

Map<String, dynamic> _serverResponse(
  Map<String, dynamic> plan, {
  Map<String, dynamic> extra = const <String, dynamic>{},
  Map<String, dynamic> traceExtra = const <String, dynamic>{},
}) => <String, dynamic>{
  'schema_version': aiV3ServerResponseVersion,
  'plan': plan,
  'trace': <String, dynamic>{
    'contract_version': 'mixroom_v3_server_contract_6',
    'contract_fingerprint': 'abcdef0123456789',
    'request_id': 'request-1',
    ...traceExtra,
  },
  ...extra,
};

AiV3PlannerService _service(
  http.Client client, {
  Future<String?> Function()? authTokenProvider,
  Future<String?> Function()? refreshAuthTokenProvider,
  Set<String> commandTypes = aiV3CommandTypes,
  bool resourceRefsEnabled = false,
  Duration timeout = const Duration(seconds: 2),
  AiV3PlannerDiagnosticCallback? onDiagnostic,
  AiV3RequestLifecycle Function()? requestLifecycle,
}) => AiV3PlannerService(
  proxyApiBaseUrl: 'https://proxy.example/',
  proxyPath: 'v1/llm/v3/responses',
  authTokenProvider: authTokenProvider ?? () async => 'session-token',
  refreshAuthTokenProvider: refreshAuthTokenProvider,
  commandTypes: commandTypes,
  resourceRefsEnabled: resourceRefsEnabled,
  requestTimeout: timeout,
  onDiagnostic: onDiagnostic,
  requestLifecycle: requestLifecycle,
  httpClient: client,
);

void main() {
  test('retries an older server without optional chat session telemetry', () async {
    final requests = <http.Request>[];
    final service = _service(MockClient((request) async {
      requests.add(request);
      final body = jsonDecode(request.body) as Map;
      if (body.containsKey('conversation_session_id')) {
        return http.Response(jsonEncode({'error': {
          'code': 'v3_context_unknown_fields',
          'message': 'V3 context request contains unknown fields.',
        }}), 400);
      }
      return http.Response(jsonEncode(_serverResponse({
        ..._respondPlan(),
        'outcome': 'plan',
        'user_message': 'Added reverb to the commented track.',
        'commands': [{
          'command_id': 'reverb',
          'type': 'effect.ensure_configured',
          'arguments': {'row_id': 101, 'effect_id': 'Reverb', 'parameters': []},
        }],
      })), 200);
    }));
    final context = _context();
    context.data['comment_assistance'] = {
      'source': {'text': 'put some reverb'},
      'execution_target': {'scope': 'row', 'row_id': 101},
    };
    final result = await service.plan(context: context,
      originalRequest: 'Apply this suggestion', promptTraceId: 'suggestion-trace',
      conversationSessionId: 'chat-session');
    expect(result.plan.outcome, 'plan');
    expect(result.plan.commands.single.type, 'effect.ensure_configured');
    expect(result.plan.commands.single.arguments['row_id'], 101);
    expect(requests, hasLength(2));
    final original = jsonDecode(requests.first.body) as Map;
    final retried = jsonDecode(requests.last.body) as Map;
    expect(original.remove('conversation_session_id'), 'chat-session');
    expect(retried, original);
    expect(requests.last.headers['Idempotency-Key'],
      requests.first.headers['Idempotency-Key']);
    expect(requests.last.headers['authorization'], 'Bearer session-token');
    service.close();
  });

  for (final code in ['v3_context_unknown_fields', 'invalid_v3_context_request']) {
    test('session compatibility retry is bounded for $code', () async {
      var calls = 0;
      final service = _service(MockClient((request) async {
        calls++;
        return http.Response(jsonEncode({'error': {'code': code}}), 400);
      }));
      await expectLater(service.plan(context: _context(),
        originalRequest: 'Apply this suggestion', conversationSessionId: 'session'),
        throwsA(isA<AiV3PlannerException>()));
      expect(calls, code == 'v3_context_unknown_fields' ? 2 : 1);
      service.close();
    });
  }

  testWidgets(
    'PRO-167 ten-minute suspension replays a lost response without a timeout failure',
    (tester) async {
      final resume = Completer<void>();
      final lostResponse = Completer<http.Response>();
      final requests = <http.Request>[];
      var epoch = 0;
      var background = false;
      var completions = 0;
      Object? failure;
      final service = _service(
        MockClient((request) async {
          requests.add(request);
          if (requests.length == 1) {
            background = true;
            epoch++;
            return lostResponse.future;
          }
          return http.Response(
            jsonEncode(_serverResponse(_respondPlan())),
            200,
          );
        }),
        requestLifecycle: () => AiV3RequestLifecycle(
          waitUntilForeground: () =>
              background ? resume.future : Future.value(),
          suspensionEpoch: () => epoch,
        ),
      );
      final plan = service.plan(
        context: _context(),
        originalRequest: 'tempo?',
        promptTraceId: 'ten-minute-lock',
      );
      plan.then(
        (_) {
          completions++;
        },
        onError: (Object error) {
          failure = error;
        },
      );
      await tester.pump();
      expect(requests, hasLength(1));
      await tester.pump(const Duration(minutes: 10));
      expect(completions, 0);
      expect(failure, isNull);
      expect(requests, hasLength(1));
      background = false;
      resume.complete();
      await tester.pump();
      expect((await plan).plan.userMessage, isNotEmpty);
      expect(completions, 1);
      expect(failure, isNull);
      expect(requests, hasLength(2));
      expect(requests.map((request) => request.body).toSet(), hasLength(1));
      expect(
        requests.map((request) => request.headers['Idempotency-Key']).toSet(),
        {'ten-minute-lock'},
      );
      // A late original reply must not publish a second result or issue a POST.
      lostResponse.complete(
        http.Response(jsonEncode(_serverResponse(_respondPlan())), 200),
      );
      await tester.pump();
      expect(requests, hasLength(2));
      expect(completions, 1);
    },
  );

  test(
    'PRO-167 response arriving in background is retained until foreground',
    () async {
      final foreground = Completer<void>();
      var epoch = 0;
      var calls = 0;
      var finished = false;
      final service = _service(
        MockClient((request) async {
          calls++;
          epoch++;
          expect(request.headers['Idempotency-Key'], 'request-167');
          return http.Response(
            jsonEncode(_serverResponse(_respondPlan())),
            200,
          );
        }),
        requestLifecycle: () => AiV3RequestLifecycle(
          waitUntilForeground: () =>
              epoch == 0 ? Future.value() : foreground.future,
          suspensionEpoch: () => epoch,
        ),
      );
      final request =
          service.plan(
            context: _context(),
            originalRequest: 'tempo?',
            promptTraceId: 'request-167',
          )..then((_) {
            finished = true;
          });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(finished, isFalse);
      foreground.complete();
      expect((await request).plan.userMessage, isNotEmpty);
      expect(calls, 1);
    },
  );

  test('PRO-167 a lost response reuses the logical request without duplicating messages', () async {
    final foreground = Completer<void>();
    var epoch = 0;
    final requests = <http.Request>[];
    final service = _service(
      MockClient((request) async {
        requests.add(request);
        if (requests.length == 1) {
          epoch++;
          throw http.ClientException('suspended');
        }
        return http.Response(jsonEncode(_serverResponse(_respondPlan())), 200);
      }),
      requestLifecycle: () => AiV3RequestLifecycle(
        waitUntilForeground: () =>
            epoch == 0 ? Future.value() : foreground.future,
        suspensionEpoch: () => epoch,
      ),
    );
    final request = service.plan(
      context: _context(),
      originalRequest: 'tempo?',
      promptTraceId: 'request-167',
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(requests, hasLength(1));
    foreground.complete();
    await request;
    expect(requests, hasLength(2));
    expect(requests[1].body, requests[0].body);
    expect(
      requests[1].headers['Idempotency-Key'],
      requests[0].headers['Idempotency-Key'],
    );
  });

  test('PRO-167 an ordinary foreground network failure is not automatically replayed', () async {
    var calls = 0;
    final service = _service(
      MockClient((request) async {
        calls++;
        throw http.ClientException('offline');
      }),
    );
    await expectLater(
      service.plan(
        context: _context(),
        originalRequest: 'tempo?',
        promptTraceId: 'request-167',
      ),
      throwsA(isA<AiV3PlannerException>()),
    );
    expect(calls, 1);
  });

  test('PRO-167 pending retrieval survives repeated suspensions with one request key', () async {
    var epoch = 0;
    final requests = <http.Request>[];
    final service = _service(
      MockClient((request) async {
        requests.add(request);
        if (requests.length == 1) {
          return http.Response('{}', 202, headers: {'Retry-After': '2'});
        }
        if (requests.length < 4) {
          epoch++;
          throw http.ClientException('suspended');
        }
        return http.Response(jsonEncode(_serverResponse(_respondPlan())), 200);
      }),
      timeout: const Duration(seconds: 10),
      requestLifecycle: () => AiV3RequestLifecycle(
        waitUntilForeground: () async {},
        suspensionEpoch: () => epoch,
      ),
    );
    await service.plan(
      context: _context(),
      originalRequest: 'tempo?',
      promptTraceId: 'request-167',
    );
    expect(requests, hasLength(4));
    expect(requests.map((r) => r.body).toSet(), hasLength(1));
    expect(requests.map((r) => r.headers['Idempotency-Key']).toSet(), {
      'request-167',
    });
  });

  test('PRO-167 cancellation during suspension prevents replay', () async {
    final foreground = Completer<void>();
    var epoch = 0;
    var calls = 0;
    final service = _service(
      MockClient((request) async {
        calls++;
        epoch++;
        throw http.ClientException('suspended');
      }),
      requestLifecycle: () => AiV3RequestLifecycle(
        waitUntilForeground: () async {
          if (epoch > 0) {
            await foreground.future;
            throw StateError('cancelled');
          }
        },
        suspensionEpoch: () => epoch,
      ),
    );
    final request = service.plan(
      context: _context(),
      originalRequest: 'tempo?',
      promptTraceId: 'request-167',
    );
    final expectation = expectLater(
      request,
      throwsA(isA<AiV3PlannerException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    foreground.complete();
    await expectation;
    expect(calls, 1);
  });

  test('private planner rechecks session after token resolution before sending', () async {
    final token = Completer<String?>(), abort = Completer<void>();
    var active = true, sends = 0;
    final service = AiV3PlannerService(proxyApiBaseUrl: 'https://proxy.test',
      authTokenProvider: () => token.future, abortTrigger: abort.future,
      requireCurrent: () { if (!active) throw StateError('session changed'); },
      httpClient: MockClient((request) async { sends++; return http.Response(jsonEncode(_serverResponse(_respondPlan())), 200); }));
    final pending = service.plan(context: _context(), originalRequest: 'private suggestion');
    await Future<void>.delayed(Duration.zero);
    active = false; abort.complete(); token.complete('other-account-token');
    await expectLater(pending, throwsA(isA<AiV3PlannerException>()));
    expect(sends, 0); service.close();
  });

  test('private comment planning does not adopt normal suspension replay', () async {
    var sends = 0, foregroundWaits = 0;
    final abort = Completer<void>();
    final service = AiV3PlannerService(
      proxyApiBaseUrl: 'https://proxy.test',
      authTokenProvider: () async => 'token',
      abortTrigger: abort.future,
      requestLifecycle: () => AiV3RequestLifecycle(
        waitUntilForeground: () async { foregroundWaits++; },
        suspensionEpoch: () => 1,
      ),
      httpClient: MockClient((request) async {
        sends++;
        expect(request.followRedirects, isFalse);
        return http.Response('{}', 202);
      }),
    );
    try {
      await expectLater(
        service.plan(
          context: _context(),
          originalRequest: 'private suggestion',
          promptTraceId: 'private-no-replay',
        ),
        throwsA(isA<AiV3PlannerException>()),
      );
      expect(sends, 1);
      expect(foregroundWaits, 0);
    } finally {
      service.close();
    }
  });

  test('private planner cannot send refreshed credentials after its session changes', () async {
    final refresh = Completer<String?>(), entered = Completer<void>(), abort = Completer<void>();
    var active = true, sends = 0;
    final service = AiV3PlannerService(proxyApiBaseUrl: 'https://proxy.test',
      authTokenProvider: () async => 'old-token',
      refreshAuthTokenProvider: () { entered.complete(); return refresh.future; },
      abortTrigger: abort.future, requireCurrent: () { if (!active) throw StateError('session changed'); },
      httpClient: MockClient((request) async { sends++; expect(request.followRedirects, isFalse); return http.Response('{}', 401); }));
    final pending = service.plan(context: _context(), originalRequest: 'private suggestion');
    await entered.future; active = false; abort.complete(); refresh.complete('new-token');
    await expectLater(pending, throwsA(isA<AiV3PlannerException>()));
    expect(sends, 1); service.close();
  });

  test('private planner bounds response reads and does not retry provider failures', () async {
    for (final oversized in [false, true]) {
      var sends = 0;
      final abort = Completer<void>();
      final service = AiV3PlannerService(proxyApiBaseUrl: 'https://proxy.test',
        authTokenProvider: () async => 'token', abortTrigger: abort.future,
        httpClient: MockClient((request) async {
          sends++; expect(request.followRedirects, isFalse);
          return http.Response(oversized ? 'x' * (1024 * 1024 + 1) : '{}', oversized ? 200 : 503);
        }));
      await expectLater(service.plan(context: _context(), originalRequest: 'private suggestion'), throwsA(isA<AiV3PlannerException>()));
      expect(sends, 1); service.close();
    }
  });
  test(
    'emits privacy-safe lifecycle diagnostics with the prompt trace',
    () async {
      final diagnostics = <AiV3PlannerDiagnostic>[];
      final service = _service(
        MockClient(
          (_) async =>
              http.Response(jsonEncode(_serverResponse(_respondPlan())), 200),
        ),
        onDiagnostic: diagnostics.add,
      );

      await service.plan(
        context: _context(
          libraryAssetCountTotal: 300,
          libraryAssetCountIncluded: 275,
          libraryAssetCountOmitted: 25,
        ),
        originalRequest: 'Edit.',
        promptTraceId: 'trace-118',
      );

      expect(
        diagnostics.map((entry) => entry.stage),
        containsAllInOrder(<String>[
          'request_prepared',
          'auth',
          'proxy_roundtrip',
          'response_received',
          'response_parse',
        ]),
      );
      expect(
        diagnostics.every((entry) => entry.promptTraceId == 'trace-118'),
        isTrue,
      );
      final parsed = diagnostics.last;
      expect(parsed.status, 'success');
      expect(parsed.fields['plan_outcome'], 'respond');
      expect(parsed.fields['plan_command_count'], 0);
      expect(parsed.fields['server_request_id'], 'request-1');
      final prepared = diagnostics.firstWhere(
        (entry) => entry.stage == 'request_prepared',
      );
      expect(prepared.fields['library_asset_count_total'], 300);
      expect(prepared.fields['library_asset_count_included'], 275);
      expect(prepared.fields['library_asset_count_omitted'], 25);
      expect(prepared.fields['library_asset_compacted'], isTrue);
      expect(prepared.fields['row_count'], 0);
      expect(prepared.fields['clip_count'], 0);
      expect(prepared.fields['conversation_turn_count'], 0);
      expect(prepared.fields['request_contract'], aiV3ContextRequestContract);
      expect(
        diagnostics.expand((entry) => entry.fields.keys),
        isNot(contains('original_request')),
      );
    },
  );

  test('backend context rejection retains actionable capacity code', () async {
    final service = _service(
      MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'code': 'v3_context_request_limit'},
          }),
          400,
        ),
      ),
    );
    await expectLater(
      service.plan(context: _context(), originalRequest: 'Edit.'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (e) => e.code,
          'code',
          'v3_context_request_limit',
        ),
      ),
    );
  });
  test(
    'oversized UTF-8 context or request never authenticates or posts',
    () async {
      for (final oversizedContext in [true, false]) {
        final context = _context();
        if (oversizedContext) context.data['padding'] = '界' * 47000;
        final service = _service(
          MockClient((_) async {
            fail('Oversized input must not reach the network');
          }),
          authTokenProvider: () async {
            fail('Oversized input must not authenticate');
          },
        );
        await expectLater(
          service.plan(
            context: context,
            originalRequest: oversizedContext ? 'Rebalance.' : '界' * 61000,
          ),
          throwsA(
            isA<AiV3PlannerException>().having(
              (e) => e.code,
              'code',
              'v3_context_request_limit',
            ),
          ),
        );
      }
    },
  );

  test(
    'recognized capacity policy uses the expanded request envelope',
    () async {
      final context = _context();
      context.data['project'] = <String, dynamic>{
        'project_id': 'project-1',
        'bpm': 120,
        'project_capacity_policy': aiV3ProjectCapacityPolicy,
        'row_capacity': <String, dynamic>{
          'current_rows': 0,
          'creation_limit': null,
          'can_create': true,
        },
      };
      context.data['padding'] = <String>['x' * 30000, 'y' * 30000];
      var calls = 0;
      final service = _service(
        MockClient((request) async {
          calls++;
          expect(utf8.encode(request.body).length, greaterThan(180000));
          return http.Response(
            jsonEncode(_serverResponse(_respondPlan())),
            200,
          );
        }),
      );

      await service.plan(context: context, originalRequest: '界' * 41000);
      expect(calls, 1);
    },
  );

  test('expanded envelope overflow never authenticates or posts', () async {
    final context = _context();
    context.data['project'] = <String, dynamic>{
      'project_id': 'project-1',
      'bpm': 120,
      'project_capacity_policy': aiV3ProjectCapacityPolicy,
      'row_capacity': <String, dynamic>{
        'current_rows': 0,
        'creation_limit': null,
        'can_create': true,
      },
    };
    context.data['padding'] = '界' * 1400000;
    final service = _service(
      MockClient(
        (_) async => fail('Oversized input must not reach the network'),
      ),
      authTokenProvider: () async {
        fail('Oversized input must not authenticate');
      },
    );

    await expectLater(
      service.plan(context: context, originalRequest: 'Inspect.'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (error) => error.code,
          'code',
          'v3_context_request_limit',
        ),
      ),
    );
  });

  test(
    'expanded complete-request overflow never authenticates or posts',
    () async {
      final context = _context();
      context.data['project'] = <String, dynamic>{
        'project_id': 'project-1',
        'bpm': 120,
        'project_capacity_policy': aiV3ProjectCapacityPolicy,
        'row_capacity': <String, dynamic>{
          'current_rows': 0,
          'creation_limit': null,
          'can_create': true,
        },
      };
      context.data['padding'] = List<String>.generate(
        120,
        (index) => '${index.toString().padLeft(3, '0')}${'x' * 31997}',
      );
      expect(
        utf8.encode(context.canonicalJson).length,
        lessThan(AiV3CoreContextBuilder.maxCanonicalBytes),
      );
      final service = _service(
        MockClient(
          (_) async => fail('Oversized input must not reach the network'),
        ),
        authTokenProvider: () async {
          fail('Oversized input must not authenticate');
        },
      );

      await expectLater(
        service.plan(context: context, originalRequest: 'y' * 700000),
        throwsA(
          isA<AiV3PlannerException>().having(
            (error) => error.code,
            'code',
            'v3_context_request_limit',
          ),
        ),
      );
    },
  );

  test('complete input above 512 notes reaches proxy unchanged', () async {
    final context = _context();
    final notes = List.generate(
      1024,
      (i) => {
        'pitch': 60,
        'start_beat': i / 1024,
        'length_beats': 0.01,
        'velocity': 0.8,
      },
    );
    context.data['clips'] = [
      {'clip_id': 'clip-1', 'midi_notes': notes},
    ];
    var calls = 0;
    final service = _service(
      MockClient((request) async {
        calls++;
        final body = jsonDecode(request.body) as Map;
        expect(body['core_context']['clips'][0]['midi_notes'], notes);
        return http.Response(jsonEncode(_serverResponse(_respondPlan())), 200);
      }),
    );
    await service.plan(context: context, originalRequest: 'Rebalance.');
    expect(calls, 1);
  });
  test(
    'local validation diagnostics contain only codes and numeric metadata',
    () async {
      final messages = <String>[];
      final previous = foundation.debugPrint;
      foundation.debugPrint = (String? message, {int? wrapWidth}) {
        messages.add(message ?? '');
      };
      addTearDown(() => foundation.debugPrint = previous);
      final plan = _respondPlan()..['user_message'] = '';
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode(
            _serverResponse(
              plan,
              traceExtra: {'prompt_trace_id': 'SECRET_TRACE'},
            ),
          ),
          200,
        ),
      );
      await expectLater(
        _service(client)
            .plan(context: _context(), originalRequest: 'SECRET_PROMPT'),
        throwsA(
          isA<AiV3PlannerException>()
              .having((e) => e.code, 'code', 'v3_planner_contract_invalid')
              .having((e) => e.detail, 'detail', 'v3_user_message_invalid'),
        ),
      );
      const enabled = bool.fromEnvironment(
        'AI_V3_LOCAL_VALIDATION_DIAGNOSTICS',
      );
      if (enabled) {
        expect(messages, hasLength(1));
        final data = jsonDecode(
          messages.single.split('[AI.v3-validation] ').last,
        ) as Map;
        expect(data.keys.toSet(), {
          'code',
          'contract_error_code',
          'http_status',
          'elapsed_ms',
          'request_timeout_ms',
        });
        expect(data['contract_error_code'], 'v3_user_message_invalid');
        expect(data['http_status'], 200);
      } else {
        expect(messages, isEmpty);
      }
      expect(messages.join(), isNot(contains('SECRET_')));
    },
  );
  test('builds only the context request contract with sorted capabilities', () {
    final conversation = List<Map<String, String>>.generate(
      14,
      (index) => <String, String>{
        'role': index.isEven ? 'user' : 'assistant',
        'content': 'turn-$index',
      },
    );
    final body = buildAiV3ContextRequestBody(
      contextData: _context(conversation: conversation).data,
      originalRequest: ' Keep everything unchanged. ',
      promptTraceId: 'trace-1',
      commandTypes: const <String>{'transport.stop', 'transport.play'},
      resourceRefsEnabled: true,
    );

    expect(body.keys.toSet(), <String>{
      'request_contract',
      'original_request',
      'conversation',
      'core_context',
      'plan_schema_version',
      'supported_command_types',
      'resource_refs_enabled',
      'project_id',
      'prompt_trace_id',
    });
    expect(aiV3ContextRequestContract, 'mixroom_v3_context_v2');
    expect(body['request_contract'], aiV3ContextRequestContract);
    expect(body['original_request'], 'Keep everything unchanged.');
    expect(body['plan_schema_version'], aiV3PlanVersion);
    expect(body['supported_command_types'], <String>[
      'transport.play',
      'transport.stop',
    ]);
    expect(body['resource_refs_enabled'], isTrue);
    expect(body['project_id'], 'project-1');
    expect(body['prompt_trace_id'], 'trace-1');
    expect(body.containsKey('conversation_session_id'), isFalse);

    final withSession = buildAiV3ContextRequestBody(
      contextData: _context(conversation: conversation).data,
      originalRequest: 'Group this chat',
      conversationSessionId: ' assistant_chat_1_abc ',
    );
    expect(withSession['conversation_session_id'], 'assistant_chat_1_abc');
    expect(body['conversation'], hasLength(12));
    expect((body['conversation'] as List).first['content'], 'turn-2');
    final core = body['core_context'] as Map;
    expect(core.containsKey('original_request'), isFalse);
    expect(core.containsKey('conversation'), isFalse);
    for (final forbidden in <String>{
      'model',
      'reasoning',
      'instructions',
      'tools',
      'tool_choice',
      'parallel_tool_calls',
      'max_output_tokens',
      'store',
      'input',
      'messages',
      'ai_feature',
      'client_context',
    }) {
      expect(body.containsKey(forbidden), isFalse, reason: forbidden);
    }
  });

  test(
    'authenticated proxy sends context only and parses sanitized envelope',
    () async {
      late http.Request sentRequest;
      late Map<String, dynamic> sentBody;
      final client = MockClient((request) async {
        sentRequest = request;
        sentBody = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        return http.Response(
          jsonEncode(
            _serverResponse(
              _respondPlan(),
              extra: <String, dynamic>{
                'prompt_rate_limit': <String, dynamic>{'can_submit': true},
              },
              traceExtra: <String, dynamic>{'prompt_trace_id': 'trace-1'},
            ),
          ),
          200,
        );
      });

      final result = await _service(client).plan(
        context: _context(),
        originalRequest: 'What is the BPM?',
        promptTraceId: 'trace-1',
      );

      expect(
        sentRequest.url.toString(),
        'https://proxy.example/v1/llm/v3/responses',
      );
      expect(sentRequest.headers['authorization'], 'Bearer session-token');
      expect(sentBody['request_contract'], aiV3ContextRequestContract);
      expect(sentBody.containsKey('instructions'), isFalse);
      expect(sentBody.containsKey('tools'), isFalse);
      expect(sentBody.containsKey('model'), isFalse);
      expect(result.plan.outcome, 'respond');
      expect(result.meta.containsKey('model'), isFalse);
      expect(result.meta.containsKey('reasoning_effort'), isFalse);
      expect(result.meta.containsKey('provider_response_id'), isFalse);
      expect(result.meta['v3_planner_request_ms'], isA<int>());
      expect(
        result.meta['v3_request_body_bytes'],
        sentRequest.bodyBytes.length,
      );
      expect(result.meta['prompt_rate_limit'], <String, dynamic>{
        'can_submit': true,
      });
    },
  );

  test(
    'refreshes rejected authentication exactly once with the same body',
    () async {
      var calls = 0;
      final authorizations = <String>[];
      final bodies = <String>[];
      final client = MockClient((request) async {
        calls += 1;
        authorizations.add(request.headers['authorization'] ?? '');
        bodies.add(request.body);
        if (calls == 1) {
          return http.Response('{"error":{"code":"expired"}}', 401);
        }
        return http.Response(jsonEncode(_serverResponse(_respondPlan())), 200);
      });

      await _service(
        client,
        authTokenProvider: () async => 'expired-token',
        refreshAuthTokenProvider: () async => 'refreshed-token',
      ).plan(context: _context(), originalRequest: 'What is the BPM?');

      expect(calls, 2);
      expect(authorizations, <String>[
        'Bearer expired-token',
        'Bearer refreshed-token',
      ]);
      expect(bodies[0], bodies[1]);
    },
  );

  test('does not call HTTP without app authentication', () async {
    final service = _service(
      MockClient((_) async {
        fail('HTTP must not run without authentication.');
      }),
      authTokenProvider: () async => null,
    );
    await expectLater(
      service.plan(context: _context(), originalRequest: 'What is the BPM?'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (error) => error.code,
          'code',
          'v3_proxy_auth_token_missing',
        ),
      ),
    );
  });

  test('uses at most one token refresh for the entire request', () async {
    var httpCalls = 0;
    var refreshCalls = 0;
    final service = _service(
      MockClient((_) async {
        httpCalls += 1;
        return http.Response('{"error":{"code":"expired"}}', 401);
      }),
      authTokenProvider: () async => null,
      refreshAuthTokenProvider: () async {
        refreshCalls += 1;
        return 'refreshed-token';
      },
    );

    await expectLater(
      service.plan(context: _context(), originalRequest: 'What is the BPM?'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (error) => error.code,
          'code',
          'v3_planner_http_error',
        ),
      ),
    );
    expect(refreshCalls, 1);
    expect(httpCalls, 1);
  });

  test('sends one client request for an align-only plan', () async {
    var calls = 0;
    final plan = <String, dynamic>{
      'schema_version': aiV3PlanVersion,
      'outcome': 'plan',
      'user_message': 'The clip was aligned.',
      'commands': <Map<String, dynamic>>[
        <String, dynamic>{
          'command_id': 'align-1',
          'type': 'clip.align_tempo_to_project',
          'arguments': <String, dynamic>{
            'clip_id': 'clip-1',
            'mode': 'preserve_pitch',
          },
        },
      ],
      'question_options': const <Object>[],
    };
    final client = MockClient((_) async {
      calls += 1;
      return http.Response(jsonEncode(_serverResponse(plan)), 200);
    });

    await _service(
      client,
      commandTypes: const <String>{'clip.align_tempo_to_project'},
    ).plan(context: _context(), originalRequest: 'Make this a remix.');

    expect(calls, 1);
  });

  test('rejects commands outside the declared client surface', () async {
    final plan = <String, dynamic>{
      'schema_version': aiV3PlanVersion,
      'outcome': 'plan',
      'user_message': 'Playback started.',
      'commands': <Map<String, dynamic>>[
        <String, dynamic>{
          'command_id': 'play-1',
          'type': 'transport.play',
          'arguments': const <String, dynamic>{},
        },
      ],
      'question_options': const <Object>[],
    };
    final client = MockClient(
      (_) async => http.Response(jsonEncode(_serverResponse(plan)), 200),
    );
    await expectLater(
      _service(
        client,
        commandTypes: const <String>{'transport.stop'},
      ).plan(context: _context(), originalRequest: 'Play.'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (error) => error.code,
          'code',
          'v3_planner_contract_invalid',
        ),
      ),
    );
  });

  test('rejects provider-shaped and unknown response fields', () async {
    for (final payload in <Map<String, dynamic>>[
      <String, dynamic>{'output': const <Object>[]},
      _serverResponse(
        _respondPlan(),
        extra: <String, dynamic>{'model': 'secret'},
      ),
      _serverResponse(
        _respondPlan(),
        traceExtra: <String, dynamic>{'provider_response_id': 'secret'},
      ),
      <String, dynamic>{
        ..._serverResponse(_respondPlan()),
        'schema_version': 'v3_plan_response_server_v99',
      },
    ]) {
      final client = MockClient(
        (_) async => http.Response(jsonEncode(payload), 200),
      );
      await expectLater(
        _service(client)
            .plan(context: _context(), originalRequest: 'Question.'),
        throwsA(
          isA<AiV3PlannerException>().having(
            (error) => error.code,
            'code',
            'v3_server_response_contract_invalid',
          ),
        ),
      );
    }
  });

  test('does not retain arbitrary server error messages', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode(<String, dynamic>{
          'error': <String, dynamic>{
            'code': 'v3_server_contract_disabled',
            'message': 'secret prompt and sk-sensitive',
          },
        }),
        503,
      ),
    );
    try {
      await _service(client)
          .plan(context: _context(), originalRequest: 'Question.');
      fail('Expected a planner exception.');
    } on AiV3PlannerException catch (error) {
      expect(error.code, 'v3_planner_http_error');
      expect(error.detail, 'http_503:v3_server_contract_disabled');
      expect(error.toString(), isNot(contains('secret prompt')));
      expect(error.diagnostic['stage'], 'proxy_response');
      expect(error.diagnostic['http_status'], 503);
      expect(
        error.diagnostic['server_error_code'],
        'v3_server_contract_disabled',
      );
      expect(error.diagnostic['request_body_bytes'], greaterThan(0));
      expect(error.diagnostic.toString(), isNot(contains('secret prompt')));
    }
  });

  test('maps a server-rejected plan to its own code', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode(<String, dynamic>{
          'error': <String, dynamic>{
            'code': 'v3_invalid_provider_output',
            'message': 'AI V3 could not produce a valid plan.',
          },
        }),
        502,
      ),
    );
    try {
      await _service(client)
          .plan(context: _context(), originalRequest: 'Question.');
      fail('Expected a planner exception.');
    } on AiV3PlannerException catch (error) {
      expect(error.code, 'v3_planner_plan_invalid');
      expect(error.diagnostic['http_status'], 502);
      expect(
        error.diagnostic['server_error_code'],
        'v3_invalid_provider_output',
      );
    }
  });

  test(
    'captures fixed capability validation reason and safe response metadata',
    () async {
      final diagnostics = <AiV3PlannerDiagnostic>[];
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{
              'code': 'v3_capability_context_invalid',
              'message': 'A clip references an unknown row.',
            },
          }),
          400,
          headers: <String, String>{
            'content-type': 'application/json',
            'x-request-id': 'request-safe-123',
          },
        ),
      );

      try {
        await _service(client, onDiagnostic: diagnostics.add).plan(
          context: _context(),
          originalRequest: 'Question.',
          promptTraceId: 'trace-validation',
        );
        fail('Expected a planner exception.');
      } on AiV3PlannerException catch (error) {
        expect(error.code, 'v3_planner_http_error');
        expect(
          error.diagnostic['server_error_code'],
          'v3_capability_context_invalid',
        );
        expect(
          error.diagnostic['server_validation_reason'],
          'A clip references an unknown row.',
        );
        expect(error.diagnostic['server_request_id'], 'request-safe-123');
        expect(error.diagnostic['response_body_bytes'], greaterThan(0));
      }

      final failedParse = diagnostics.firstWhere(
        (entry) => entry.stage == 'response_parse' && entry.status == 'failed',
      );
      expect(
        failedParse.fields['server_validation_reason'],
        'A clip references an unknown row.',
      );
      expect(failedParse.fields['server_request_id'], 'request-safe-123');
      expect(failedParse.fields['response_content_type'], 'application/json');
    },
  );

  test('maps gateway and V3 upstream deadline responses to timeout', () async {
    for (final response in <http.Response>[
      http.Response('{"message":"Internal Server Error"}', 504),
      http.Response(
        jsonEncode(<String, dynamic>{
          'error': <String, dynamic>{'code': 'v3_upstream_timeout'},
        }),
        502,
      ),
    ]) {
      try {
        await _service(MockClient((_) async => response)).plan(
          context: _context(),
          originalRequest: 'Question.',
          promptTraceId: 'gateway-timeout-trace',
        );
        fail('Expected a planner timeout.');
      } on AiV3PlannerException catch (error) {
        expect(error.code, 'v3_planner_timeout');
        expect(error.diagnostic['stage'], 'proxy_response');
        expect(error.diagnostic['prompt_trace_id'], 'gateway-timeout-trace');
        expect(error.diagnostic['http_status'], response.statusCode);
        expect(error.diagnostic['request_body_bytes'], greaterThan(0));
      }
    }
  });

  test('maps invalid JSON and timeout to safe failures', () async {
    try {
      await _service(MockClient((_) async => http.Response('not-json', 200)))
          .plan(context: _context(), originalRequest: 'Question.');
      fail('Expected invalid JSON to fail.');
    } on AiV3PlannerException catch (error) {
      expect(error.code, 'v3_planner_response_invalid_json');
      expect(error.diagnostic['stage'], 'proxy_response');
      expect(error.diagnostic['http_status'], 200);
      expect(error.diagnostic['request_body_bytes'], greaterThan(0));
      expect(error.diagnostic.toString(), isNot(contains('not-json')));
    }

    final timeoutClient = MockClient((_) async {
      await Completer<void>().future;
      return http.Response('{}', 200);
    });
    try {
      await _service(
        timeoutClient,
        timeout: const Duration(milliseconds: 1),
      ).plan(
        context: _context(),
        originalRequest: 'Question.',
        promptTraceId: 'timeout-trace',
      );
      fail('Expected a planner timeout.');
    } on AiV3PlannerException catch (error) {
      expect(error.code, 'v3_planner_timeout');
      expect(error.detail, isEmpty);
      expect(error.diagnostic['stage'], 'proxy_roundtrip');
      expect(error.diagnostic['prompt_trace_id'], 'timeout-trace');
      expect(error.diagnostic['elapsed_ms'], isA<int>());
      expect(error.diagnostic['request_timeout_ms'], 1);
      expect(error.diagnostic['request_body_bytes'], greaterThan(0));
      expect(error.diagnostic, isNot(contains('request_body')));
    }

    await expectLater(
      _service(
        MockClient((_) async => http.Response('{}', 200)),
        authTokenProvider: () => throw TimeoutException('auth timeout'),
      ).plan(context: _context(), originalRequest: 'Question.'),
      throwsA(
        isA<AiV3PlannerException>()
            .having((error) => error.code, 'code', 'v3_planner_timeout')
            .having(
              (error) => error.diagnostic['stage'],
              'diagnostic stage',
              'auth',
            ),
      ),
    );
  });

  test('does not resubmit a request after its client deadline', () async {
    var calls = 0;
    final timeoutClient = MockClient((_) async {
      calls += 1;
      await Completer<void>().future;
      return http.Response('{}', 200);
    });

    await expectLater(
      _service(
        timeoutClient,
        timeout: const Duration(milliseconds: 1),
      ).plan(context: _context(), originalRequest: 'Make one change.'),
      throwsA(
        isA<AiV3PlannerException>().having(
          (error) => error.code,
          'code',
          'v3_planner_timeout',
        ),
      ),
    );
    expect(calls, 1);
  });

  test('does not cross-route retry or resubmit throttled requests', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls += 1;
      expect(
        request.url,
        Uri.parse('https://proxy.example/v1/llm/v3/responses'),
      );
      return http.Response(
        jsonEncode(<String, dynamic>{
          'error': <String, dynamic>{'code': 'too_many_requests'},
        }),
        429,
      );
    });

    await expectLater(
      _service(
        client,
        refreshAuthTokenProvider: () async => 'unused-refresh-token',
      ).plan(context: _context(), originalRequest: 'Make one change.'),
      throwsA(
        isA<AiV3PlannerException>()
            .having((error) => error.code, 'code', 'v3_planner_http_error')
            .having(
              (error) => error.diagnostic['http_status'],
              'http status',
              429,
            ),
      ),
    );
    expect(calls, 1);
  });
}
