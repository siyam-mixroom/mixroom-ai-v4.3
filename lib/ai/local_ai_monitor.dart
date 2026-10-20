import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/config/llm_config.dart';

/// Compile-time switch. Debug builds do nothing unless this is true.
const bool kLocalAiMonitorEnabled = bool.fromEnvironment(
  'MIXROOM_AI_MONITOR',
  defaultValue: false,
);

const String _kLocalAiMonitorEndpoint = String.fromEnvironment(
  'MIXROOM_AI_MONITOR_URL',
  defaultValue: 'http://127.0.0.1:8799/events',
);

/// Sends one AI turn to the local monitor page.
///
/// A closed page or a bad payload never changes the AI request.
abstract final class LocalAiMonitor {
  static String? currentRunId;
  static final Stopwatch _clock = Stopwatch();
  static http.Client? _client;

  static bool isEnabled({
    required bool debugMode,
    required bool monitorRequested,
    required bool localPlannerRequested,
  }) => debugMode && (monitorRequested || localPlannerRequested);

  static bool get enabled => isEnabled(
    debugMode: kDebugMode,
    monitorRequested: kLocalAiMonitorEnabled,
    localPlannerRequested: LlmConfig.aiV3LocalPlanner,
  );

  static void beginRun({required String userText, String? promptTraceId}) {
    if (!enabled) return;
    try {
      if (!_clock.isRunning) _clock.start();
      currentRunId = 'local-${DateTime.now().microsecondsSinceEpoch}';
      _send('request_started', <String, Object?>{
        'user_text': userText,
        'prompt_trace_id': (promptTraceId ?? '').trim(),
      });
    } catch (_) {}
  }

  static void event(String kind, Map<String, Object?> fields) {
    if (!enabled) return;
    try {
      _send(kind, fields);
    } catch (_) {}
  }

  static void pipelineResult({
    required String message,
    Map<String, dynamic>? meta,
    Map<String, dynamic>? handoff,
    List<Map<String, dynamic>>? mixActions,
    List<Map<String, dynamic>>? assistantActions,
    String? errorCode,
    String? errorType,
  }) {
    if (!enabled) return;
    try {
      final resolvedError =
          _firstText(<Object?>[
            errorCode,
            handoff?['error_code'],
            meta?['error_code'],
            meta?['preparation_error_code'],
          ]) ??
          '';
      event('app_result', <String, Object?>{
        'message': message,
        'decision': handoff?['decision']?.toString() ?? '',
        'error_code': resolvedError,
        if ((errorType ?? '').isNotEmpty) 'error_type': errorType,
        'planner_elapsed_ms': meta?['v3_planner_request_ms'],
        'preparation_elapsed_ms': meta?['preparation_elapsed_ms'],
        'preparation_stage': meta?['preparation_failure_stage'],
        'mix_plan_ms': meta?['mix_plan_ms'],
        'tool': meta?['tool'],
        'usage': meta?['usage'],
        'plan': handoff?['plan'],
        'handoff': handoff,
        'mix_actions': mixActions,
        'assistant_actions': assistantActions,
      });
    } catch (_) {}
  }

  static String? _firstText(List<Object?> values) {
    for (final value in values) {
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty && text != 'null') return text;
    }
    return null;
  }

  static void _send(String kind, Map<String, Object?> fields) {
    final runId = currentRunId;
    if (runId == null || runId.isEmpty) return;
    if (!_clock.isRunning) _clock.start();
    final body = <String, Object?>{
      'run_id': runId,
      'kind': kind,
      'at': DateTime.now().toIso8601String(),
      'mono_ms': _clock.elapsedMilliseconds,
      'fields': _sanitize(fields),
    };
    unawaited(_post(body));
  }

  static Future<void> _post(Map<String, Object?> body) async {
    final endpoint = Uri.tryParse(_kLocalAiMonitorEndpoint);
    if (endpoint == null ||
        endpoint.scheme != 'http' ||
        !const {'127.0.0.1', 'localhost', '::1'}.contains(endpoint.host)) {
      return;
    }
    try {
      final client = _client ??= http.Client();
      await client
          .post(
            Uri.parse(_kLocalAiMonitorEndpoint),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  static Object? _sanitize(Object? value, {int depth = 0}) {
    if (depth > 14) return '<too deep>';
    if (value == null || value is num || value is bool) return value;
    if (value is String) return _redactString(value);
    if (value is Map) {
      final out = <String, Object?>{};
      value.forEach((key, item) {
        final name = key.toString();
        if (_secretKey(name)) {
          out[name] = '<redacted>';
          return;
        }
        out[name] = _sanitize(item, depth: depth + 1);
      });
      return out;
    }
    if (value is Iterable) {
      return value.map((item) => _sanitize(item, depth: depth + 1)).toList();
    }
    return value.toString();
  }

  static bool _secretKey(String name) {
    final key = name.trim().toLowerCase().replaceAll('-', '_');
    const names = <String>{
      'authorization',
      'api_key',
      'apikey',
      'password',
      'secret',
      'token',
      'access_token',
      'refresh_token',
      'id_token',
      'auth_token',
      'bearer',
      'openai_api_key',
    };
    return names.contains(key) ||
        key.contains('authorization') ||
        key.contains('api_key') ||
        key.contains('password') ||
        key.contains('secret');
  }

  static String _redactString(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('sk-') ||
        trimmed.toLowerCase().startsWith('bearer ')) {
      return '<redacted>';
    }
    return value;
  }
}
