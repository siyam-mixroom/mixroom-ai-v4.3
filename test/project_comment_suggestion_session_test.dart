import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comment_suggestion_session.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

CommentAssistanceRequest _request({
  bool locate = true,
  bool lane = true,
  String? anchorLane = 'lane-1',
}) {
  final document = commentDocumentJson();
  ((document['threads'] as List).first as Map)['anchor'] = {
    'type': 'timeline',
    'timeUs': 4500000,
    if (anchorLane != null) 'laneRef': anchorLane,
  };
  if (anchorLane == null) {
    final creation =
        ((document['threads'] as List).first as Map)['creationContext'] as Map;
    creation.remove('laneRef');
    creation.remove('laneLabel');
  }
  return CommentAssistanceRequest.capture(
    document: ProjectCommentsDocument.fromJson(document),
    threadId: 'thread-1',
    messageId: 'thread-1-root',
    canLocate: locate,
    outputLanguage: 'ko',
    project: CommentAssistanceProjectSnapshot(
      musicDigest: 'music-1',
      tempo: 120,
      meterNumerator: 4,
      meterDenominator: 4,
      laneLabels: lane ? const {'lane-1': 'Drums'} : const {},
    ),
  );
}

CommentSuggestionIntent _intent([CommentAssistanceRequest? captured]) {
  final request = captured ?? _request();
  return CommentSuggestionIntent(
    request,
    CommentAssistanceResult(
      requestId: request.requestId,
      sourceFingerprint: request.sourceFingerprint,
      text: '드럼 볼륨을 2dB 낮추세요。',
    ),
  );
}

Map<String, dynamic> _handoff({String policy = 'auto_apply'}) => {
  'schema_version': 'ai_v3_handoff_prototype_1',
  'decision': policy == 'confirm' ? 'ask_confirmation' : 'execute_now',
  'prepared_bundle': {
    'execution_policy': policy,
    'state_digest': 'state-1',
    'preview': 'Lower Drums by 2 dB',
    'actions': [
      {'type': 'v3_mix_actions', 'data': {}},
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late CommentSuggestionSession session;
  var prepares = 0, executions = 0, undos = 0;
  var current = true,
      digestCurrent = true,
      undoCurrent = true,
      undoFails = false;
  String? denied;
  final undoToken = Object();
  Completer<Map<String, dynamic>>? planning;
  Completer<CommentSuggestionExecutionResult>? execution;
  Map<String, dynamic> response = _handoff();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = AuthService(
      restoreSessionOnInit: false,
    )..debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
    prepares = executions = undos = 0;
    current = digestCurrent = undoCurrent = true;
    undoFails = false;
    denied = null;
    planning = null;
    execution = null;
    response = _handoff();
    session = CommentSuggestionSession(
      auth: auth,
      intent: _intent(),
      isCurrent: (_) => current,
      unavailableReason: () => denied,
      isPreparedCurrent: (_) => digestCurrent,
      prepare: (_, operation) async {
        prepares++;
        return planning == null ? response : await planning!.future;
      },
      execute: (_, operation) async {
        executions++;
        return execution == null
            ? CommentSuggestionExecutionResult(
                CommentSuggestionOutcome.applied,
                'Applied.',
                undoToken: undoToken,
              )
            : await execution!.future;
      },
      canUndo: (token) => identical(token, undoToken) && undoCurrent,
      undo: (_) async {
        if (undoFails) throw StateError('synthetic undo failure');
        undos++;
        undoCurrent = false;
      },
    );
  });
  tearDown(() {
    session.dispose();
    auth.dispose();
  });

  test(
    'intent is immutable, bounded and preserves typed source/location/language',
    () {
      final intent = session.intent;
      final original = jsonEncode(intent.context);
      (intent.context['source'] as Map)['text'] = 'mutated';
      expect(jsonEncode(intent.context), original);
      expect(intent.context['execution_target'], {
        'scope': 'timeline',
        'time_ms': 4500.0,
        'time_beat': 9.0,
      });
      expect(intent.context['source']['message_version'], 0);
      expect(intent.context['output_language'], 'ko');
      expect(intent.text.runes.length, lessThan(8000));
      expect(original, isNot(contains('authorDisplaySnapshot')));
    },
  );

  test(
    'missing required lane cannot apply; lane-free timeline remains eligible',
    () {
      expect(_intent(_request(lane: false)).locationAvailable, isFalse);
      expect(
        _intent(_request(lane: false, anchorLane: null)).locationAvailable,
        isTrue,
      );
      expect(_intent(_request(locate: false)).locationAvailable, isFalse);
    },
  );

  for (final policy in ['auto_apply', 'confirm']) {
    test(
      '$policy waits for explicit Apply, runs once, and Undo stays on its own entry',
      () async {
        response = _handoff(policy: policy);
        await session.use();
        expect(session.phase, CommentSuggestionPhase.preview);
        expect(executions, 0);
        expect(prepares, 1);
        await session.apply();
        await session.apply();
        await session.use();
        expect(executions, 1);
        expect(prepares, 1);
        expect(session.phase, CommentSuggestionPhase.completed);
        expect(session.undoAvailable, isTrue);
        undoCurrent = false;
        await session.undoApplied();
        expect(undos, 0);
        undoCurrent = true;
        await session.undoApplied();
        await session.undoApplied();
        expect(undos, 1);
        expect(session.lastOutcome, CommentSuggestionOutcome.undone);
      },
    );
  }

  test('duplicate Use while preparing makes one request; Cancel discards late response', () async {
    planning = Completer();
    final pending = session.use();
    await session.use();
    expect(prepares, 1);
    session.cancel();
    await pending;
    planning!.complete(_handoff());
    await Future<void>.delayed(Duration.zero);
    expect(session.preparation, isNull);
    expect(executions, 0);
    planning = null;
    await session.use();
    expect(prepares, 2);
  });

  test('state or permission changes discard preview without execution or another request', () async {
    await session.use();
    digestCurrent = false;
    session.validate();
    await session.apply();
    expect(executions, 0);
    expect(prepares, 1);
    expect(session.preparation, isNull);
    digestCurrent = true;
    await session.use();
    denied = 'View only';
    session.validate();
    await session.apply();
    expect(executions, 0);
  });

  test('unavailable source and denied access spend no prompt', () async {
    denied = 'View only';
    await session.use();
    expect(prepares, 0);
    denied = null;
    current = false;
    await session.use();
    expect(prepares, 0);
  });

  test('changed account cannot accept delayed preparation', () async {
    planning = Completer();
    final pending = session.use();
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    await pending;
    planning!.complete(_handoff());
    await Future<void>.delayed(Duration.zero);
    expect(session.preparation, isNull);
    expect(executions, 0);
  });

  test('Cancel during execution waits for the executor to settle', () async {
    execution = Completer();
    await session.use();
    final pending = session.apply();
    expect(session.applying, isTrue);
    session.cancel();
    expect(session.applying, isTrue);
    expect(session.undoAvailable, isFalse);
    execution!.complete(
      const CommentSuggestionExecutionResult(
        CommentSuggestionOutcome.failed,
        'Rolled back.',
      ),
    );
    await pending;
    expect(session.phase, CommentSuggestionPhase.completed);
    expect(session.lastOutcome, CommentSuggestionOutcome.failed);
    expect(executions, 1);
  });

  for (final decision in ['clarify', 'unsupported', 'respond', 'blocked']) {
    test('$decision stays private and has no executable preview', () async {
      response = {'decision': decision, 'message': 'Nothing was changed.'};
      await session.use();
      await session.apply();
      expect(session.preparation, isNull);
      expect(executions, 0);
      expect(session.message, 'Nothing was changed.');
    });
  }

  test('invalid prepared output cannot reach execution', () async {
    response = _handoff();
    (response['prepared_bundle'] as Map)['actions'] = [];
    await session.use();
    await session.apply();
    expect(executions, 0);
    expect(session.preparation, isNull);
  });

  test('disposed opening cannot accept delayed preparation', () async {
    planning = Completer();
    final pending = session.use();
    session.dispose();
    await pending;
    planning!.complete(_handoff());
    expect(executions, 0);
    // The fixture teardown owns a fresh session; the disposed one is never reused.
    session = CommentSuggestionSession(
      auth: auth,
      intent: _intent(),
      isCurrent: (_) => true,
      unavailableReason: () => null,
      prepare: (_, operation) async => _handoff(),
      execute: (_, operation) async => const CommentSuggestionExecutionResult(
        CommentSuggestionOutcome.failed,
        '',
      ),
      isPreparedCurrent: (_) => true,
      canUndo: (_) => false,
      undo: (_) async {},
    );
  });
  test('a rejected preflight allows explicit replanning without replaying its bundle', () async {
    execution = Completer()
      ..complete(
        const CommentSuggestionExecutionResult(
          CommentSuggestionOutcome.rejected,
          'The project changed after the plan was prepared. Use the suggestion again.',
        ),
      );
    await session.use();
    await session.apply();
    expect(session.phase, CommentSuggestionPhase.ready);
    expect(session.preparation, isNull);
    expect(session.undoAvailable, isFalse);
    execution = null;
    await session.use();
    await session.apply();
    expect(prepares, 2);
    expect(session.lastOutcome, CommentSuggestionOutcome.applied);
  });

  test('Undo failure remains a private status instead of an unhandled asynchronous error', () async {
    await session.use();
    await session.apply();
    undoFails = true;
    await session.undoApplied();
    expect(session.message, 'Undo could not finish. Review the project state.');
    expect(session.lastOutcome, CommentSuggestionOutcome.applied);
  });
}
