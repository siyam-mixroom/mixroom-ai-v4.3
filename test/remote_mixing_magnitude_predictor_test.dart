import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/ai/remote_mixing_magnitude_predictor.dart';
import 'package:mixroom/models/goal_vector.dart';
import 'package:mixroom/models/mixing_result.dart';
import 'package:mixroom/models/project_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final project = ProjectState(
    bpm: 120,
    masterGain0to3: 1,
    maxRows: 0,
    rows: [],
    overlapMatrix: [],
  );
  final goal = GoalVector.fromJson({});
  final actions = [
    MixAction('gain', {'value': 1}),
  ];

  test('disposal while waiting for auth does not reuse the client', () async {
    final token = Completer<String?>();
    var requests = 0;
    final predictor = RemoteMixingMagnitudePredictor(
      enabled: true,
      proxyApiBaseUrl: 'https://example.com',
      proxyPath: '',
      requestTimeout: const Duration(seconds: 1),
      authTokenProvider: () => token.future,
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );
    final result = predictor.refine(
      project: project,
      goal: goal,
      actions: actions,
      strict: true,
    );
    await predictor.dispose();
    token.complete('token');
    final fallback = await result;
    expect(fallback.actions, same(actions));
    expect(fallback.fallbackReason, 'predictor_disposed');
    expect(requests, 0);
  });

  test('transport failures fall back to the original actions', () async {
    final predictor = RemoteMixingMagnitudePredictor(
      enabled: true,
      proxyApiBaseUrl: 'https://example.com',
      proxyPath: '',
      requestTimeout: const Duration(seconds: 1),
      authTokenProvider: () async => 'token',
      httpClient: MockClient((_) async => throw http.ClientException('closed')),
    );
    final result = await predictor.refine(
      project: project,
      goal: goal,
      actions: actions,
      strict: true,
    );
    expect(result.actions, same(actions));
    expect(result.fallbackReason, 'remote_refine_failed');
    await predictor.dispose();
  });

  test('a request can retry with a refreshed token', () async {
    final tokens = <String?>[];
    final predictor = RemoteMixingMagnitudePredictor(
      enabled: true,
      proxyApiBaseUrl: 'https://example.com',
      proxyPath: '',
      requestTimeout: const Duration(seconds: 1),
      authTokenProvider: () async => 'old',
      refreshAuthTokenProvider: () async => 'new',
      httpClient: MockClient((request) async {
        tokens.add(request.headers['Authorization']);
        return tokens.length == 1
            ? http.Response('', 401)
            : http.Response('{"actions":[]}', 200);
      }),
    );
    final result = await predictor.refine(
      project: project,
      goal: goal,
      actions: actions,
      strict: true,
    );
    expect(tokens, ['Bearer old', 'Bearer new']);
    expect(result.fallbackUsed, isFalse);
    await predictor.dispose();
  });

  test('disposal while refreshing auth prevents a retry', () async {
    final refresh = Completer<String?>();
    final refreshStarted = Completer<void>();
    var requests = 0;
    final predictor = RemoteMixingMagnitudePredictor(
      enabled: true,
      proxyApiBaseUrl: 'https://example.com',
      proxyPath: '',
      requestTimeout: const Duration(seconds: 1),
      authTokenProvider: () async => 'old',
      refreshAuthTokenProvider: () {
        refreshStarted.complete();
        return refresh.future;
      },
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('', 401);
      }),
    );
    final result = predictor.refine(
      project: project,
      goal: goal,
      actions: actions,
      strict: true,
    );
    await refreshStarted.future;
    await predictor.dispose();
    refresh.complete('new');
    expect((await result).fallbackReason, 'predictor_disposed');
    expect(requests, 1);
  });
}
