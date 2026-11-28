import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:mixroom/ai_agent/ai_agent_protocol.dart';
import 'package:mixroom/config/llm_config.dart';

class AiAgentException implements Exception {
  const AiAgentException(this.message, {this.code = 'connection'});
  final String message;
  final String code;

  @override
  String toString() => message;
}

class AiAgentUserReply {
  const AiAgentUserReply(this.text) : cancelled = false;
  const AiAgentUserReply.cancelled() : text = '', cancelled = true;

  final String text;
  final bool cancelled;
}

typedef AiAgentQueryHandler = Future<Object> Function(
  String name,
  Map<String, dynamic> args,
);
typedef AiAgentBatchHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> frame,
);
typedef AiAgentAskHandler = Future<AiAgentUserReply> Function(
  Map<String, dynamic> frame,
);

/// One websocket to the local agent for the open project.
class AiAgentSession {
  AiAgentSession({
    required this.url,
    required this.tokenProvider,
    required this.projectId,
    required this.locale,
    required this.manifest,
    required this.onQuery,
    required this.onBatch,
    required this.onAsk,
    this.onStatus,
    this.onDelta,
    this.idleLimit = const Duration(minutes: 3),
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String url;
  final Future<String?> Function() tokenProvider;
  final String projectId;
  final String locale;
  final Map<String, dynamic> manifest;
  final AiAgentQueryHandler onQuery;
  final AiAgentBatchHandler onBatch;
  final AiAgentAskHandler onAsk;
  final void Function(Map<String, dynamic> frame)? onStatus;
  final void Function(String messageId, String text)? onDelta;

  /// How long the server may stay silent during a turn before it is stopped.
  final Duration idleLimit;
  final http.Client _http;

  WebSocket? _socket;
  final AiAgentInboundQueue _inbound = AiAgentInboundQueue();
  late final AiAgentIdleWatchdog _watchdog = AiAgentIdleWatchdog(
    limit: idleLimit,
    onIdle: _timedOut,
  );
  Completer<String>? _turn;
  Completer<Map<String, dynamic>>? _ready;
  String? _runId;
  final Set<String> _stoppedRuns = <String>{};
  final StringBuffer _deltas = StringBuffer();

  /// One turn on the chat [conversationId]. The server picks what to do.
  /// [selection] is what was selected when the user sent it, so "this clip"
  /// resolves.
  Future<String> send(
    String text, {
    required String conversationId,
    Map<String, dynamic>? selection,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const AiAgentException('Say what you want changed.');
    }
    await _ensureConnected();
    if (_turn != null && !_turn!.isCompleted) {
      throw const AiAgentException('The assistant is still working.');
    }
    final done = Completer<String>();
    _turn = done;
    _deltas.clear();
    _socket!.add(
      jsonEncode(<String, dynamic>{
        'type': 'user.message',
        'v': 1,
        'message_id': const Uuid().v4(),
        'mode': 'auto',
        'conversation_id': conversationId,
        'text': trimmed,
        if (selection != null && selection.isNotEmpty) 'selection': selection,
      }),
    );
    _watchdog.start();
    return done.future;
  }

  bool get hasActiveTurn => _turn != null && !_turn!.isCompleted;

  void _timedOut() {
    cancelActiveRun();
    _failTurn(
      const AiAgentException(
        'The assistant stopped responding, so I stopped this request. Nothing else will be applied.',
        code: 'timeout',
      ),
    );
  }

  /// Stops the current run. Its later batches are refused, not applied.
  void cancelActiveRun() {
    final runId = _runId;
    final socket = _socket;
    if (runId == null || socket == null) return;
    _stoppedRuns.add(runId);
    socket.add(
      jsonEncode(<String, dynamic>{
        'type': 'run.cancel',
        'v': 1,
        'run_id': runId,
      }),
    );
  }

  Future<void> close() async {
    final turn = _turn;
    if (turn != null && !turn.isCompleted) {
      turn.completeError(
        const AiAgentException('The assistant connection closed.'),
      );
    }
    final ready = _ready;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(
        const AiAgentException('The assistant connection closed.'),
      );
    }
    await _socket?.close();
    _socket = null;
    _http.close();
  }

  Future<void> _ensureConnected() async {
    final existing = _socket;
    if (existing != null && existing.readyState == WebSocket.open) return;
    final token = await _accessToken();
    final socket = await WebSocket.connect(url).timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw AiAgentException(
        'Could not reach the local assistant at $url.',
      ),
    );
    _socket = socket;
    socket.listen(
      _enqueue,
      onError: (Object error, StackTrace stack) => _failSocket(),
      onDone: _failSocket,
    );
    final ready = Completer<Map<String, dynamic>>();
    _ready = ready;
    socket.add(
      jsonEncode(<String, dynamic>{
        'type': 'hello',
        'v': 1,
        'access_token': token,
        'project_id': projectId,
        'locale': locale,
        'capability_manifest': manifest,
      }),
    );
    final frame = await ready.future.timeout(const Duration(seconds: 15));
    if (frame['type'] != 'session.ready') {
      final error = frame['error'];
      final message = error is Map
          ? error['message']?.toString() ??
                'The assistant rejected the connection.'
          : 'The assistant rejected the connection.';
      throw AiAgentException(message, code: 'unauthorized');
    }
  }

  Future<String> _accessToken() async {
    final override = LlmConfig.aiAgentAccessToken.trim();
    if (override.isNotEmpty) return override;
    if (kDebugMode) {
      final minted = await _mintDevToken();
      if (minted != null && minted.isNotEmpty) return minted;
    }
    final appToken = (await tokenProvider())?.trim() ?? '';
    if (appToken.isEmpty) {
      throw const AiAgentException('Sign in before using the assistant.');
    }
    return appToken;
  }

  Future<String?> _mintDevToken() async {
    final base = aiAgentHttpBase(url);
    try {
      final response = await _http
          .post(base.replace(path: '/v1/ai/dev/token'))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      final token = body['access_token']?.toString().trim() ?? '';
      return token.isEmpty ? null : token;
    } catch (_) {
      return null;
    }
  }

  void _enqueue(dynamic raw) {
    _inbound.add(_frameType(raw), () => _handle(raw), onError: _failTurn);
  }

  String _frameType(dynamic raw) {
    try {
      final decoded = jsonDecode(
        raw is String ? raw : utf8.decode(raw as List<int>),
      );
      if (decoded is Map) return decoded['type']?.toString() ?? '';
    } catch (_) {}
    return '';
  }

  Future<void> _handle(dynamic raw) async {
    final decoded = jsonDecode(
      raw is String ? raw : utf8.decode(raw as List<int>),
    );
    if (decoded is! Map) return;
    final frame = Map<String, dynamic>.from(decoded);
    final type = frame['type']?.toString() ?? '';
    final runId = frame['run_id']?.toString();
    final stopped = runId != null && _stoppedRuns.contains(runId);
    if (runId != null && runId.isNotEmpty && !stopped) _runId = runId;
    if (type == 'session.ready' ||
        (type == 'error' && _ready != null && !_ready!.isCompleted)) {
      _ready?.complete(frame);
      _ready = null;
      return;
    }
    if (_turn != null) _watchdog.touch();
    switch (type) {
      case 'assistant.delta':
        if (_turn == null) return;
        _deltas.write(frame['text']?.toString() ?? '');
        onDelta?.call(
          frame['message_id']?.toString() ?? '',
          _deltas.toString(),
        );
      case 'assistant.done':
        final text = frame['text']?.toString().trim() ?? '';
        _finish(text.isNotEmpty ? text : _deltas.toString().trim());
      case 'run.status':
        if (_turn == null) return;
        onStatus?.call(frame);
      case 'ask.user':
        final reply = stopped
            ? const AiAgentUserReply.cancelled()
            : await _watchdog.hold(() => onAsk(frame));
        if (reply.cancelled && !stopped) cancelActiveRun();
        _socket?.add(
          jsonEncode(<String, dynamic>{
            'type': 'user.choice',
            'v': 1,
            'run_id': frame['run_id'],
            'question_id': frame['question_id'],
            'answer': aiAgentChoiceAnswer(
              frame,
              reply.text,
              cancelled: reply.cancelled,
            ),
          }),
        );
      case 'query.exec':
        await _watchdog.hold(() => _answerQuery(frame, stopped: stopped));
      case 'command.exec_batch':
        await _watchdog.hold(() => _answerBatch(frame, stopped: stopped));
      case 'ping':
        _socket?.add(
          jsonEncode(<String, dynamic>{
            'type': 'pong',
            'v': 1,
            if (frame['t'] is int) 't': frame['t'],
          }),
        );
      case 'error':
        final error = frame['error'];
        final message = error is Map
            ? error['message']?.toString() ?? 'The assistant hit an error.'
            : 'The assistant hit an error.';
        final code = error is Map ? error['code']?.toString() : null;
        _failTurn(AiAgentException(message, code: code ?? 'job_failed'));
    }
  }

  Future<void> _answerBatch(
    Map<String, dynamic> frame, {
    required bool stopped,
  }) async {
    final batchId = frame['batch_id']?.toString() ?? '';
    if (stopped) {
      _socket?.add(
        jsonEncode(
          aiAgentCommandResult(
            batchId: batchId,
            ok: false,
            stateDigest: '',
            rolledBack: true,
            userDeclined: true,
            errorCode: 'user_declined',
            errorMessage: 'The request was stopped.',
          ),
        ),
      );
      return;
    }
    try {
      final result = await onBatch(frame);
      _socket?.add(jsonEncode(result));
    } catch (error) {
      _socket?.add(
        jsonEncode(
          aiAgentCommandResult(
            batchId: batchId,
            ok: false,
            stateDigest: '',
            rolledBack: true,
            errorCode: 'apply_failed',
            errorMessage: error.toString(),
          ),
        ),
      );
    }
  }

  Future<void> _answerQuery(
    Map<String, dynamic> frame, {
    required bool stopped,
  }) async {
    final queryId = frame['query_id']?.toString() ?? '';
    if (stopped) {
      _socket?.add(
        jsonEncode(<String, dynamic>{
          'type': 'query.result',
          'v': 1,
          'query_id': queryId,
          'ok': false,
          'error': <String, Object>{
            'code': 'cancelled',
            'message': 'The request was stopped.',
            'retryable': false,
          },
        }),
      );
      return;
    }
    try {
      final args = frame['args'] is Map
          ? Map<String, dynamic>.from(frame['args'] as Map)
          : const <String, dynamic>{};
      final result = await onQuery(frame['name']?.toString() ?? '', args);
      _socket?.add(
        jsonEncode(<String, dynamic>{
          'type': 'query.result',
          'v': 1,
          'query_id': queryId,
          'ok': true,
          'result': result,
        }),
      );
    } catch (error) {
      _socket?.add(
        jsonEncode(<String, dynamic>{
          'type': 'query.result',
          'v': 1,
          'query_id': queryId,
          'ok': false,
          'error': <String, Object>{
            'code': 'query_failed',
            'message': error is AiAgentQueryException
                ? error.message
                : 'The project could not answer that.',
            'retryable': false,
          },
        }),
      );
    }
  }

  void _finish(String text) {
    final turn = _turn;
    _turn = null;
    _watchdog.stop();
    if (turn != null && !turn.isCompleted) turn.complete(text);
  }

  void _failTurn(Object error, [StackTrace? _]) {
    final turn = _turn;
    _turn = null;
    _watchdog.stop();
    if (turn != null && !turn.isCompleted) turn.completeError(error);
  }

  void _failSocket([Object? _]) {
    _socket = null;
    _failTurn(const AiAgentException('The assistant connection closed.'));
  }
}

Uri aiAgentHttpBase(String wsUrl) {
  final uri = Uri.parse(wsUrl.trim());
  final scheme = uri.scheme == 'wss' ? 'https' : 'http';
  return uri.replace(scheme: scheme, path: '');
}

String aiAgentPlatform() {
  if (Platform.isMacOS) return 'macos';
  if (Platform.isIOS) return 'ios';
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  return 'linux';
}

Future<String> aiAgentAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = info.version.trim();
    final build = info.buildNumber.trim();
    if (version.isEmpty) return '1.4.4+74';
    return build.isEmpty ? version : '$version+$build';
  } catch (_) {
    return '1.4.4+74';
  }
}

String aiAgentLocale(String languageCode) {
  return switch (languageCode) {
    'ko' => 'ko',
    'ja' => 'ja',
    _ => 'en',
  };
}
