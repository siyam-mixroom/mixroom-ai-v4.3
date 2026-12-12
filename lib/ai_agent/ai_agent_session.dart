import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:mixroom/ai_agent/ai_agent_api_gateway_transport.dart';
import 'package:mixroom/ai_agent/ai_agent_completion.dart';
import 'package:mixroom/ai_agent/ai_agent_contract.g.dart';
import 'package:mixroom/ai_agent/ai_agent_journal.dart';
import 'package:mixroom/ai_agent/ai_agent_operation_executor.dart';
import 'package:mixroom/ai_agent/ai_agent_protocol.dart';
import 'package:mixroom/config/llm_config.dart';

export 'ai_agent_operation_executor.dart'
    show AiAgentBatchHandler, AiAgentQueryHandler;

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
    this.refreshTokenProvider,
    this.stateDigestProvider,
    this.journal,
    this.accountScope = '',
    this.apiGateway = false,
    this.onDelta,
    this.onSteeringRejected,
    this.idleLimit = const Duration(minutes: 3),
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String url;
  final bool apiGateway;
  final Future<String?> Function() tokenProvider;
  final Future<String?> Function()? refreshTokenProvider;
  final String Function()? stateDigestProvider;
  final AiAgentJournal? journal;
  final String accountScope;
  final String projectId;
  final String locale;
  final Map<String, dynamic> manifest;
  final AiAgentQueryHandler onQuery;
  final AiAgentBatchHandler onBatch;
  final AiAgentAskHandler onAsk;
  final void Function(Map<String, dynamic> frame)? onStatus;
  final void Function(String messageId, String text)? onDelta;
  final void Function(String text, String reason)? onSteeringRejected;

  /// How long the server may stay silent during a turn before it is stopped.
  final Duration idleLimit;
  final http.Client _http;

  late final _operations = AiAgentOperationExecutor(
    onQuery: onQuery,
    onBatch: _applyTurnBatch,
    journal: journal,
    stateDigestProvider: stateDigestProvider,
  );
  WebSocket? _socket;
  AiAgentApiGatewayTransport? _bridge;
  Timer? _bridgeGap;
  final AiAgentInboundQueue _inbound = AiAgentInboundQueue();
  late final AiAgentIdleWatchdog _watchdog = AiAgentIdleWatchdog(
    limit: idleLimit,
    onIdle: _timedOut,
  );
  Completer<String>? _turn;
  Completer<Map<String, dynamic>>? _ready;
  String? _runId;
  String? _runState;
  String _cursor = '0-0';
  String? _scope;
  Map<String, dynamic>? _request;
  bool _midiReference = false;
  bool _cancelled = false;
  bool _closed = false;
  bool _finishing = false;
  bool _authenticated = false;
  bool _refresh = false;
  bool _supportsSteering = false;
  Future<void>? _reconnect;
  Future<void> _journalWrites = Future<void>.value();
  final _replies = <String, Map<String, dynamic>>{};
  final _pendingSteering = <String, String>{};
  final _random = Random();
  final StringBuffer _deltas = StringBuffer();
  AiAgentCompletion? _lastCompletion;

  AiAgentCompletion? get lastCompletion => _lastCompletion;

  /// One turn on the chat [conversationId]. The server picks what to do.
  /// [selection] is what was selected when the user sent it, so "this clip"
  /// resolves.
  Future<String> send(
    String text, {
    required String conversationId,
    Map<String, dynamic>? selection,
    bool midiReference = false,
  }) async {
    _checkAvailable();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const AiAgentException('Say what you want changed.');
    }
    final done = _startTurn(conversationId);
    _midiReference = midiReference;
    _request = <String, dynamic>{
      'type': 'user.message',
      'v': aiAgentWireVersion,
      'message_id': const Uuid().v4(),
      'mode': 'auto',
      'conversation_id': conversationId,
      'text': trimmed,
      if (selection != null && selection.isNotEmpty) 'selection': selection,
    };
    unawaited(_submit());
    return done.future;
  }

  static String journalScope({
    required String url,
    required String accountScope,
    required String projectId,
    required String conversationId,
  }) => jsonEncode([url, accountScope, projectId, conversationId]);

  String scopeFor(String conversationId) => journalScope(
    url: url,
    accountScope: accountScope,
    projectId: projectId,
    conversationId: conversationId,
  );

  Future<Map<String, dynamic>?> _savedRun(String conversationId) async {
    final saved = await journal?.readTurn(scopeFor(conversationId));
    final request = saved?['request'];
    if (saved?['run_id'] is String ||
        (request is Map &&
            request['type'] == 'user.message' &&
            request['message_id'] is String &&
            request['conversation_id'] == conversationId &&
            request['text'] is String)) {
      return saved;
    }
    return null;
  }

  Future<bool> hasSavedRun(String conversationId) async =>
      await _savedRun(conversationId) != null;

  Future<List<AiAgentCompletion>> pendingCompletions(
    String conversationId,
  ) async {
    final values = await journal?.pendingCompletions(scopeFor(conversationId));
    return [for (final value in values ?? []) AiAgentCompletion.fromJson(value)]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<void> acknowledgeCompletion(
    String conversationId,
    AiAgentCompletion completion,
  ) async {
    final scope = scopeFor(conversationId);
    await journal?.clearTurn(scope, completion.deliveryId);
    await journal?.acknowledgeCompletion(scope, completion.deliveryId);
  }

  Future<String> resume(String conversationId) async {
    _checkAvailable();
    final saved = await _savedRun(conversationId);
    _checkAvailable();
    if (saved == null) {
      throw const AiAgentException('The saved request is unavailable.');
    }
    final runId = saved['run_id'];
    final pending = saved['request'];
    final deliveryId =
        runId ??
        saved['request_id'] ??
        (pending is Map ? pending['message_id'] : null);
    final completion = deliveryId is String
        ? await journal?.readCompletion(scopeFor(conversationId), deliveryId)
        : null;
    _checkAvailable();
    final done = _startTurn(conversationId);
    _runId = runId is String ? runId : null;
    if (pending is Map) _request = Map<String, dynamic>.from(pending);
    _cursor = saved['cursor'] as String? ?? '0-0';
    _cancelled = saved['cancelled'] == true;
    _midiReference = saved['midi_reference'] == true;
    final steering = saved['pending_steering'];
    if (steering is Map)
      _pendingSteering.addAll(Map<String, String>.from(steering));
    if (completion != null) {
      final restored = AiAgentCompletion.fromJson(completion);
      unawaited(_deliverCompletion(done, restored, alreadySaved: true));
    } else {
      unawaited(_submit(resume: true));
    }
    return done.future;
  }

  // A reference request authorizes composing on a new instrument track.
  // Check the entire batch before dispatching any command to the editor.
  Future<Map<String, dynamic>> _applyTurnBatch(Map<String, dynamic> frame) async {
    if (!_midiReference) return onBatch(frame);
    final commands = frame['commands'];
    if (commands is List && _writesOnlyNewMidiTracks(commands)) {
      return onBatch(frame);
    }
    return aiAgentCommandResult(
      batchId: frame['batch_id'] as String,
      ok: false,
      stateDigest: stateDigestProvider?.call() ?? '',
      rolledBack: true,
      errorCode: 'prepare_failed',
      errorMessage: 'This MIDI reference request allows creating a clip on a new instrument track only.',
    );
  }

  // Composer can split one part over multiple clips on a row it creates
  // earlier in the same batch. The editor validates notes and instruments.
  static bool _writesOnlyNewMidiTracks(List<dynamic> commands) {
    final created = <String>{};
    final populated = <String>{};
    var hasClip = false;
    for (final command in commands) {
      if (command is! Map || command['args'] is! Map) return false;
      final args = command['args'] as Map;
      if (command['name'] == 'row.create') {
        final id = command['command_id'];
        final lane = args['lane'];
        final position = args['position'];
        if (id is! String || id.isEmpty || !created.add(id) ||
            lane is! Map || lane['kind'] != 'midi' ||
            position is! Map || position['kind'] != 'end') {
          return false;
        }
        continue;
      }
      if (command['name'] != 'midi.create_clip') return false;
      final destination = args['destination'];
      if (destination is! Map || destination.length != 1) return false;
      if (destination['new_row'] is! Map) {
        final ref = destination['row_ref'];
        if (ref is! Map || ref['output'] != 'row' ||
            !created.contains(ref['command_id'])) {
          return false;
        }
        populated.add(ref['command_id'] as String);
      }
      hasClip = true;
    }
    return hasClip && populated.length == created.length;
  }

  void _checkAvailable() {
    if (_closed) {
      throw const AiAgentException('The assistant connection closed.');
    }
    if (hasActiveTurn || _finishing) {
      throw const AiAgentException('The assistant is still working.');
    }
  }

  Completer<String> _startTurn(String conversationId) {
    final done = Completer<String>();
    _turn = done;
    _scope = scopeFor(conversationId);
    _runId = null;
    _runState = null;
    _cursor = '0-0';
    _cancelled = false;
    _midiReference = false;
    _request = null;
    _lastCompletion = null;
    _pendingSteering.clear();
    _replies.clear();
    _deltas.clear();
    _watchdog.start();
    return done;
  }

  Future<void> _submit({bool resume = false}) async {
    final turn = _turn;
    try {
      await _saveRun(requireDurable: _runId == null);
    } catch (_) {
      if (_turn == turn) {
        _failTurn(
          const AiAgentException(
            'The assistant could not save the request on this device.',
            code: 'journal_unavailable',
          ),
        );
      }
      return;
    }
    if (_closed || _turn != turn || !hasActiveTurn) return;
    try {
      if (resume && _authenticated && _runId != null) {
        _write({
          'type': 'run.resume',
          'v': aiAgentWireVersion,
          'last_applied_batch_id': null,
          'run_id': _runId,
          'cursor': _cursor,
        });
        if (_cancelled) _sendCancellation();
        _sendPendingSteering();
      } else {
        final alreadyConnected = _authenticated;
        await _ensureConnected();
        if (alreadyConnected && hasActiveTurn && _request != null) {
          _write(_request!);
        }
      }
    } catch (error) {
      if (_turn != turn) return;
      if (error is AiAgentException && error.code == 'unauthorized') {
        _failTurn(error);
      } else {
        _scheduleReconnect();
      }
    }
  }

  bool get hasActiveTurn => _turn != null && !_turn!.isCompleted;

  bool get queryActive =>
      hasActiveTurn && !_closed && !_cancelled && !_finishing;

  bool get canSteerActiveRun => _runState == 'running' && _canSendSteering;

  bool get _canSendSteering =>
      hasActiveTurn &&
      _runId != null &&
      !_finishing &&
      !_cancelled &&
      _supportsSteering;

  Future<bool> steer(String text) async {
    final trimmed = text.trim();
    if (!canSteerActiveRun || trimmed.isEmpty || trimmed.runes.length > 1000)
      return false;
    final turn = _turn;
    final id = const Uuid().v4();
    _pendingSteering[id] = trimmed;
    try {
      await _saveRun(requireDurable: true);
    } catch (_) {
      _pendingSteering.remove(id);
      return false;
    }
    if (_turn != turn || !_canSendSteering) return false;
    _sendPendingSteering();
    return true;
  }

  void _sendPendingSteering() {
    if (!_canSendSteering || !_authenticated) return;
    for (final entry in _pendingSteering.entries) {
      _write({
        'type': AiAgentFrameType.userSteer.wireName,
        'v': aiAgentWireVersion,
        'run_id': _runId,
        'project_id': projectId,
        'steering_id': entry.key,
        'text': entry.value,
      });
    }
  }

  void _timedOut() {
    cancelActiveRun();
    _failTurn(
      const AiAgentException(
        'The assistant stopped responding. Check the project for any changes already applied.',
        code: 'timeout',
      ),
    );
  }

  void cancelActiveRun() {
    if (!hasActiveTurn || _finishing) return;
    _cancelled = true;
    unawaited(_saveRun());
    _sendCancellation();
  }

  void _sendCancellation() {
    if (_runId != null) {
      _write({'type': 'run.cancel', 'v': aiAgentWireVersion, 'run_id': _runId});
    }
  }

  Future<void> close() async {
    _closed = true;
    _failTurn(const AiAgentException('The assistant connection closed.'));
    final ready = _ready;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(
        const AiAgentException('The assistant connection closed.'),
      );
    }
    final socket = _socket;
    _socket = null;
    _bridgeGap?.cancel();
    _bridgeGap = null;
    _bridge = null;
    await socket?.close();
    _http.close();
  }

  void _write(Map<String, dynamic> frame) {
    final socket = _socket;
    if (_authenticated && socket?.readyState == WebSocket.open) {
      _sendFrame(socket!, frame);
    }
  }

  void _sendFrame(WebSocket socket, Map<String, dynamic> frame) {
    final raw = jsonEncode(frame);
    final bridge = _bridge;
    if (bridge == null) {
      socket.add(raw);
      return;
    }
    for (final part in bridge.encode(raw)) {
      socket.add(part);
    }
  }

  void _receiveFrame(WebSocket socket, dynamic raw) {
    final bridge = _bridge;
    if (_socket != socket) return;
    if (bridge == null) {
      _enqueue(socket, raw);
      return;
    }
    try {
      if (raw is! String) throw const FormatException('Expected a text frame.');
      for (final message in bridge.receive(raw)) {
        _enqueue(socket, message);
      }
      if (!bridge.hasGap) {
        _bridgeGap?.cancel();
        _bridgeGap = null;
      } else {
        _bridgeGap ??= Timer(const Duration(seconds: 8), () {
          _bridgeGap = null;
          if (_socket == socket && bridge.hasGap) {
            unawaited(socket.close());
          }
        });
      }
    } on FormatException {
      unawaited(socket.close());
    }
  }

  Future<void> _ensureConnected() async {
    if (_authenticated && _socket?.readyState == WebSocket.open) return;
    final turn = _turn;
    final target = Uri.parse(url);
    if (target.scheme != 'wss' && !(kDebugMode && target.scheme == 'ws')) {
      throw const AiAgentException(
        'The assistant requires a secure connection.',
        code: 'unauthorized',
      );
    }
    final token = await _accessToken();
    if (_closed || _turn != turn || !hasActiveTurn) return;
    final socket = await WebSocket.connect(
      url,
      headers: apiGateway ? {'Authorization': 'Bearer $token'} : null,
    ).timeout(const Duration(seconds: 8));
    if (_closed || _turn != turn || !hasActiveTurn) {
      await socket.close();
      return;
    }
    socket.pingInterval = const Duration(seconds: 20);
    _socket = socket;
    _bridgeGap?.cancel();
    _bridgeGap = null;
    _bridge = apiGateway ? AiAgentApiGatewayTransport() : null;
    final ready = Completer<Map<String, dynamic>>();
    _ready = ready;
    socket.listen(
      (raw) => _receiveFrame(socket, raw),
      onError: (Object error, StackTrace stack) => _socketLost(socket),
      onDone: () => _socketLost(socket),
    );
    _sendFrame(socket, <String, dynamic>{
      'type': 'hello',
      'v': aiAgentWireVersion,
      'access_token': token,
      'project_id': projectId,
      'locale': locale,
      'capability_manifest': manifest,
      'replay': true,
      if (_runId != null)
        'resume': {
          'run_id': _runId,
          'last_applied_command_id': null,
          'cursor': _cursor,
        },
    });
    try {
      final frame = await ready.future.timeout(const Duration(seconds: 15));
      if (_socket != socket || _turn != turn) {
        throw const AiAgentException('The connection closed during setup.');
      }
      if (frame['type'] != 'session.ready') {
        final error = frame['error'];
        if (error is Map &&
            (error['code'] == 'token_expired' ||
                error['code'] == 'reauth_required') &&
            !_refresh) {
          _refresh = true;
          throw const AiAgentException(
            'The assistant token expired.',
            code: 'token_expired',
          );
        }
        throw const AiAgentException(
          'The assistant rejected the connection.',
          code: 'unauthorized',
        );
      }
      _refresh = false;
      if (frame['replay'] != true) {
        throw const AiAgentException(
          'The assistant server needs a protocol update.',
          code: 'unauthorized',
        );
      }
      _authenticated = true;
      _supportsSteering = frame['steering'] == true;
      if (_runId != null) {
        final restored = frame['resumed_run'];
        if (restored is! Map<String, dynamic> || restored['run_id'] != _runId) {
          await _finishTurn(
            const AiAgentException(
              'This request could not be resumed. Check the project for changes.',
              code: 'run_not_found',
            ),
          );
        } else {
          _runState = restored['state'] as String?;
          onStatus?.call(restored);
          if (_cancelled) _sendCancellation();
          _sendPendingSteering();
        }
      } else if (_request != null) {
        _write(_request!);
      }
    } catch (_) {
      if (_socket == socket) {
        _socket = null;
        _authenticated = false;
      }
      unawaited(socket.close());
      rethrow;
    } finally {
      if (_ready == ready) _ready = null;
    }
  }

  Future<String> _accessToken() => _agentToken(
    url: url,
    client: _http,
    provider: _refresh ? refreshTokenProvider ?? tokenProvider : tokenProvider,
  );

  void _enqueue(WebSocket socket, dynamic raw) {
    if (_socket != socket ||
        _closed ||
        raw is! String ||
        raw.length > 1024 * 1024) {
      return;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final frame = decoded;
    final type = frame['type'];
    final remaining = frame['delivery_ttl_ms'];
    final deliveryClock = remaining is int ? (Stopwatch()..start()) : null;
    final ready = _ready;
    if (!_authenticated && ready != null && !ready.isCompleted) {
      if (type == 'session.ready' || type == 'error') ready.complete(decoded);
      // Frames already sent behind session.ready must survive its async wakeup.
      if (type == 'session.ready' || type == 'error') return;
    }
    if (type == 'error' &&
        decoded['error'] is Map &&
        (decoded['error'] as Map)['code'] == 'reauth_required') {
      _refresh = true;
      _socketLost(socket);
      unawaited(socket.close());
      return;
    }
    if (type == 'error' &&
        _runId != null &&
        decoded['run_id'] == _runId &&
        decoded['error'] is Map &&
        (decoded['error'] as Map)['code'] == 'busy' &&
        (decoded['error'] as Map)['retryable'] == true) {
      _socketLost(socket);
      unawaited(socket.close(WebSocketStatus.goingAway));
      return;
    }
    if (type == 'run.status' &&
        (frame['project_id'] == null || frame['project_id'] == projectId) &&
        _request != null &&
        decoded['request_id'] == _request?['message_id']) {
      final runId = decoded['run_id'];
      if (runId is String && _runId == null && hasActiveTurn) {
        _runId = runId;
        unawaited(_saveRun());
        if (_cancelled) _sendCancellation();
      }
    }
    final turn = _turn;
    final accepted = _inbound.add(
      decoded['cursor'] == null ? type.toString() : 'ordered-event',
      () async {
        if (_socket == socket && _turn == turn) {
          await _handle(
            frame,
            expired: () =>
                remaining is int &&
                deliveryClock != null &&
                deliveryClock.elapsedMilliseconds >= remaining,
          );
        }
      },
      onError: (error, stack) {
        if (_turn == turn) _failTurn(error, stack);
      },
    );
    if (!accepted) {
      _socketLost(socket);
      unawaited(socket.close(WebSocketStatus.goingAway));
    }
  }

  Future<void> _handle(
    Map<String, dynamic> frame, {
    required bool Function() expired,
  }) async {
    if (!hasActiveTurn || _finishing) return;
    final type = AiAgentFrameType.decode(frame['type']);
    final runId = frame['run_id'];
    if (runId != null && (runId != _runId || !_authenticated)) return;
    if (frame['project_id'] != null && frame['project_id'] != projectId) return;
    if ((type == AiAgentFrameType.commandExecBatch ||
            type == AiAgentFrameType.queryExec ||
            type == AiAgentFrameType.askUser ||
            type == AiAgentFrameType.assistantDone) &&
        (runId == null || frame['project_id'] != projectId)) {
      return;
    }
    final cursor = frame['cursor'];
    if (cursor is String && !_isAfter(cursor, _cursor)) return;
    if (type != AiAgentFrameType.pong) _watchdog.touch();
    switch (type) {
      case AiAgentFrameType.assistantDelta:
        if (_cancelled) return;
        _deltas.write(frame['text']?.toString() ?? '');
        onDelta?.call(
          frame['message_id']?.toString() ?? '',
          _deltas.toString(),
        );
      case AiAgentFrameType.assistantDone:
        final text = frame['text']?.toString().trim() ?? '';
        await _finishTurn(
          text.isNotEmpty ? text : _deltas.toString().trim(),
          messageId: frame['message_id'] as String?,
        );
      case AiAgentFrameType.runStatus:
        _runState = frame['state'] as String?;
        onStatus?.call(frame);
        if (frame['state'] == 'cancelled' || frame['state'] == 'abandoned') {
          await _finishTurn(
            AiAgentException(
              frame['message']?.toString() ?? 'Request stopped.',
              code: 'cancelled',
            ),
          );
        }
      case AiAgentFrameType.steeringAck:
        final id = frame['steering_id'];
        final steered = id is String ? _pendingSteering.remove(id) : null;
        if (steered != null) {
          await _saveRun();
          if (frame['accepted'] != true) {
            onSteeringRejected?.call(
              steered,
              frame['reason']?.toString() ?? 'unavailable',
            );
          }
        }
      case AiAgentFrameType.askUser:
        _runState = 'waiting_user';
        await _respond(frame, 'question_id', () async {
          final reply = _cancelled
              ? const AiAgentUserReply.cancelled()
              : await _watchdog.hold(() => onAsk(frame));
          return {
            'type': 'user.choice',
            'v': aiAgentWireVersion,
            'question_id': frame['question_id'],
            'answer': aiAgentChoiceAnswer(
              frame,
              reply.text,
              cancelled: reply.cancelled,
            ),
          };
        });
      case AiAgentFrameType.queryExec:
        _runState = 'running';
        await _respond(
          frame,
          'query_id',
          () => _watchdog.hold(
            () =>
                _operations.answerQuery(frame, stopped: _closed || _cancelled),
          ),
        );
      case AiAgentFrameType.commandExecBatch:
        final receivingTurn = _turn;
        _runState = 'running';
        await _respond(
          frame,
          'batch_id',
          () => _watchdog.hold(
            () => _operations.answerBatch(
              frame,
              scope: jsonEncode([_scope, _runId]),
              // The journal can wait while a terminal status ends this turn.
              stopped: () => !queryActive || _turn != receivingTurn,
              expired: expired,
            ),
          ),
        );
      case AiAgentFrameType.ping:
        _write({
          'type': 'pong',
          'v': aiAgentWireVersion,
          if (frame['t'] is int) 't': frame['t'],
        });
      case AiAgentFrameType.error:
        final error = frame['error'];
        final message = error is Map ? error['message']?.toString() : null;
        final code = error is Map ? error['code']?.toString() : null;
        await _finishTurn(
          AiAgentException(
            message ?? 'The assistant hit an error.',
            code: code ?? 'job_failed',
          ),
        );
      default:
        return;
    }
    if (hasActiveTurn && _runId == runId && cursor is String) {
      _cursor = cursor;
      await _saveRun();
    }
  }

  bool _isAfter(String candidate, String previous) {
    final next = candidate.split('-');
    final current = previous.split('-');
    if (next.length != 2 || current.length != 2) return false;
    final nextMs = BigInt.tryParse(next[0]);
    final nextSerial = BigInt.tryParse(next[1]);
    final currentMs = BigInt.tryParse(current[0]);
    final currentSerial = BigInt.tryParse(current[1]);
    if (nextMs == null ||
        nextSerial == null ||
        currentMs == null ||
        currentSerial == null) {
      return false;
    }
    return nextMs > currentMs ||
        (nextMs == currentMs && nextSerial > currentSerial);
  }

  Future<void> _respond(
    Map<String, dynamic> frame,
    String idField,
    Future<Map<String, dynamic>> Function() handle,
  ) async {
    final key = frame[idField];
    final runId = frame['run_id'];
    if (key is! String || runId != _runId) return;
    final reply = _replies[key] ?? await handle();
    if (_closed || !hasActiveTurn || runId != _runId) return;
    if (_replies.length >= 128) _replies.remove(_replies.keys.first);
    _replies[key] = reply;
    _write({...reply, 'run_id': runId, 'project_id': projectId});
  }

  Future<void> _saveRun({bool requireDurable = false}) async {
    final localJournal = journal;
    final scope = _scope;
    final runId = _runId;
    final request = _request;
    if (localJournal == null ||
        (runId == null && request == null) ||
        scope == null) {
      return;
    }
    final value = {
      'run_id': runId,
      'cursor': _cursor,
      'cancelled': _cancelled,
      if (_midiReference) 'midi_reference': true,
      if (request != null) 'request_id': request['message_id'],
      if (runId == null) 'request': request,
      if (_pendingSteering.isNotEmpty)
        'pending_steering': Map.of(_pendingSteering),
    };
    final write = _journalWrites.then(
      (_) => localJournal.saveTurn(scope, value),
    );
    _journalWrites = write.catchError((Object _) {});
    // Only the initial send requires a write-ahead request record. The
    // gateway can recover later progress using the original request ID.
    await (requireDurable ? write : _journalWrites);
  }

  Future<void> _finishTurn(Object result, {String? messageId}) async {
    final turn = _turn;
    if (turn == null || _finishing) return;
    final requestId = _request?['message_id'] as String?;
    final deliveryId = _runId ?? requestId ?? const Uuid().v4();
    final error = result is AiAgentException ? result : null;
    await _deliverCompletion(
      turn,
      AiAgentCompletion(
        deliveryId: deliveryId,
        messageId: error == null
            ? messageId ?? requestId ?? deliveryId
            : 'ai-agent-error-$deliveryId',
        text: error?.message ?? result.toString(),
        createdAt: DateTime.now().toUtc(),
        errorCode: error?.code,
      ),
    );
  }

  Future<void> _deliverCompletion(
    Completer<String> turn,
    AiAgentCompletion completion, {
    bool alreadySaved = false,
  }) async {
    _finishing = true;
    _watchdog.stop();
    final scope = _scope;
    try {
      await _journalWrites;
      if (scope != null && journal != null) {
        if (!alreadySaved) {
          await journal!.saveCompletion(
            scope,
            completion.deliveryId,
            completion.toJson(),
          );
        }
        await journal!.clearTurn(scope, completion.deliveryId);
      }
    } catch (_) {
      // The original run remains recoverable unless the completion was saved.
    }
    _finishing = false;
    if (_turn == turn) _turn = null;
    if (turn.isCompleted) return;
    _lastCompletion = completion;
    final errorCode = completion.errorCode;
    if (errorCode == null) {
      turn.complete(completion.text);
    } else {
      turn.completeError(AiAgentException(completion.text, code: errorCode));
    }
  }

  void _failTurn(Object error, [StackTrace? stack]) {
    final turn = _turn;
    _turn = null;
    _watchdog.stop();
    if (turn != null && !turn.isCompleted) turn.completeError(error, stack);
  }

  void _socketLost(WebSocket socket) {
    if (_socket != socket) return;
    _socket = null;
    _authenticated = false;
    final ready = _ready;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(
        const AiAgentException('The assistant connection closed.'),
      );
    }
    if (ready == null) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_closed || _finishing || !hasActiveTurn || _reconnect != null) return;
    _reconnect = _retry().whenComplete(() => _reconnect = null);
  }

  Future<void> _retry() async {
    final turn = _turn;
    for (var attempt = 0; attempt < 7 && !_closed && hasActiveTurn; attempt++) {
      final delay = min(8000, 250 * (1 << attempt)) + _random.nextInt(250);
      await Future<void>.delayed(Duration(milliseconds: delay));
      if (_closed || _turn != turn || !hasActiveTurn) return;
      try {
        await _ensureConnected();
        return;
      } on AiAgentException catch (error) {
        if (_turn != turn) return;
        if (error.code == 'unauthorized') {
          _failTurn(error);
          return;
        }
      } catch (_) {
        // The next attempt uses a new socket and the same request ID.
      }
    }
    if (_turn != turn) return;
    _failTurn(
      const AiAgentException(
        'The assistant could not reconnect. Check the project for any changes already applied.',
        code: 'connection',
      ),
    );
  }
}

Future<String> _agentToken({
  required String url,
  required http.Client client,
  required Future<String?> Function() provider,
}) async {
  if (kDebugMode) {
    final override = LlmConfig.aiAgentAccessToken.trim();
    if (override.isNotEmpty) return override;
    final host = Uri.parse(url).host;
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      final minted = await _mintDevToken(url, client);
      if (minted != null && minted.isNotEmpty) return minted;
    }
  }
  final endpoint = Uri.parse(url);
  final local =
      endpoint.host == 'localhost' ||
      endpoint.host == '127.0.0.1' ||
      endpoint.host == '::1';
  if (endpoint.scheme != 'wss' && !local) {
    throw const AiAgentException(
      'App authentication requires a secure assistant connection.',
      code: 'unauthorized',
    );
  }
  final appToken = (await provider())?.trim() ?? '';
  if (appToken.isEmpty) {
    throw const AiAgentException(
      'Sign in before using the assistant.',
      code: 'unauthorized',
    );
  }
  return appToken;
}

Future<String?> _mintDevToken(String url, http.Client client) async {
  final base = aiAgentHttpBase(url);
  try {
    final response = await client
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

/// Reads the same prompt counters that admit V4 chat turns.
Future<Map<String, dynamic>?> fetchAiAgentQuota({
  required String url,
  required Future<String?> Function() tokenProvider,
  required Future<String?> Function() refreshTokenProvider,
}) async {
  final socket = Uri.parse(url);
  final local = const {'127.0.0.1', 'localhost', '::1'}.contains(socket.host);
  if (socket.scheme != 'wss' &&
      !(kDebugMode && local && socket.scheme == 'ws')) {
    return null;
  }
  final client = http.Client();
  try {
    final endpoint = Uri.parse(aiAgentHttpBase(url).origin)
        .resolve('/v1/ai/me/quota');
    for (final refresh in [false, true]) {
      final token = await _agentToken(
        url: url,
        client: client,
        provider: refresh ? refreshTokenProvider : tokenProvider,
      );
      final request = http.Request('GET', endpoint)
        ..followRedirects = false
        ..headers['Authorization'] = 'Bearer $token';
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 401 && !refresh) continue;
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic> ||
          data['daily'] is! Map ||
          data['weekly'] is! Map ||
          data['can_submit'] is! bool) {
        return null;
      }
      return data;
    }
    return null;
  } finally {
    client.close();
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
