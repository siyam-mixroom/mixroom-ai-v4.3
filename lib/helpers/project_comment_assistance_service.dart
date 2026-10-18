import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/ai/cloud_llm_service.dart' show AiPromptRateLimitStatus;
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/models/project_comment_assistance.dart';

enum CommentAssistanceFailure {
  authentication,
  limit,
  unavailable,
  timeout,
  cancelled,
  invalidRequest,
  invalidResponse,
}

class CommentAssistanceException implements Exception {
  const CommentAssistanceException(
    this.failure, {
    this.status,
    this.promptLimit,
  });
  final CommentAssistanceFailure failure;
  final int? status;
  final AiPromptRateLimitStatus? promptLimit;
  @override
  String toString() => 'Comment assistance: ${failure.name}';
}

class CommentAssistanceResult {
  const CommentAssistanceResult({
    required this.requestId,
    required this.sourceFingerprint,
    required this.text,
    this.promptLimit,
  });
  final String requestId, sourceFingerprint, text;
  final AiPromptRateLimitStatus? promptLimit;
}

/// Own this for one explicit action. The caller's guard must check its opening
/// identity and request.matchesCurrent(...), and cancel on navigation/disposal.
class CommentAssistanceOperation {
  CommentAssistanceOperation({
    required AuthService auth,
    required this.request,
    required this.isCurrent,
  }) {
    if (auth.signedInUser == null) {
      throw const CommentAssistanceException(
        CommentAssistanceFailure.authentication,
      );
    }
    _session = CloudDownloadOperation(auth);
    try {
      check();
    } catch (_) {
      _session.dispose();
      rethrow;
    }
  }
  late final CloudDownloadOperation _session;
  final CommentAssistanceRequest request;
  final bool Function() isCurrent;
  AuthService get auth => _session.auth;
  Future<void> get aborted => _session.aborted;
  void check() {
    try {
      _session.check();
      bool current;
      try {
        current = isCurrent();
      } catch (_) {
        current = false;
      }
      if (!current) {
        cancel();
        throw const CommentAssistanceException(
          CommentAssistanceFailure.cancelled,
        );
      }
    } on CloudDownloadException {
      throw const CommentAssistanceException(
        CommentAssistanceFailure.cancelled,
      );
    }
  }

  void cancel() => _session.cancel();
  void dispose() => _session.dispose();
}

/// Text-only proxy access. This service has no persistence or execution hooks.
class ProjectCommentAssistanceService {
  ProjectCommentAssistanceService({
    String? baseUrl,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 25),
    this.allowLoopbackForTesting = false,
  }) : _base = Uri.parse(baseUrl ?? LlmConfig.effectiveProxyApiBaseUrl),
       _client = httpClient ?? http.Client();
  final Uri _base;
  final http.Client _client;
  @visibleForTesting
  final Duration timeout;
  @visibleForTesting
  final bool allowLoopbackForTesting;
  static const _responseBytes = 64 * 1024;

  Future<CommentAssistanceResult> suggest(
    CommentAssistanceOperation operation,
  ) => _perform(operation, 'suggest');

  Future<CommentAssistanceResult> translate(
    CommentAssistanceOperation operation,
  ) => _perform(operation, 'translate');

  Future<CommentAssistanceResult> _perform(
    CommentAssistanceOperation operation,
    String task,
  ) async {
    try {
      operation.check();
      if (operation.request.toJson()['task'] != task) {
        throw const CommentAssistanceException(
          CommentAssistanceFailure.invalidRequest,
        );
      }
      if ((_base.scheme != 'https' &&
              !(allowLoopbackForTesting &&
                  _base.scheme == 'http' &&
                  {'127.0.0.1', '::1', 'localhost'}.contains(_base.host))) ||
          _base.host.isEmpty ||
          _base.userInfo.isNotEmpty ||
          _base.hasQuery ||
          _base.hasFragment) {
        throw const CommentAssistanceException(
          CommentAssistanceFailure.unavailable,
        );
      }
      return await Future.any([
        _send(operation),
        operation.aborted.then<CommentAssistanceResult>(
          (_) => throw const CommentAssistanceException(
            CommentAssistanceFailure.cancelled,
          ),
        ),
      ]).timeout(
        timeout,
        onTimeout: () {
          operation.cancel();
          throw const CommentAssistanceException(
            CommentAssistanceFailure.timeout,
          );
        },
      );
    } on CommentAssistanceException {
      rethrow;
    } catch (error) {
      operation.check();
      throw CommentAssistanceException(
        error is FormatException || error is TypeError
            ? CommentAssistanceFailure.invalidResponse
            : CommentAssistanceFailure.unavailable,
      );
    }
  }

  Future<CommentAssistanceResult> _send(
    CommentAssistanceOperation operation,
  ) async {
    final uri = _base.replace(
      path:
          '${_base.path.replaceFirst(RegExp(r'/+$'), '')}/v1/llm/comment-assistance',
    );
    final response = await operation.auth.authorizedRequest((token) async {
      operation.check();
      final request =
          http.AbortableRequest('POST', uri, abortTrigger: operation.aborted)
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            })
            ..body = operation.request.encodedBody;
      final incoming = await _client.send(request);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in incoming.stream) {
        operation.check();
        if (bytes.length + chunk.length > _responseBytes) {
          throw const CommentAssistanceException(
            CommentAssistanceFailure.invalidResponse,
          );
        }
        bytes.add(chunk);
      }
      operation.check();
      return http.Response.bytes(
        bytes.takeBytes(),
        incoming.statusCode,
        headers: incoming.headers,
      );
    }, expireSessionOnAuthFailure: false);
    operation.check();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      AiPromptRateLimitStatus? limit;
      if (response.statusCode == 429) {
        try {
          limit = _quota(await compute(_decode, response.bodyBytes));
        } catch (_) {
          /* Optional. */
        }
      }
      throw CommentAssistanceException(
        switch (response.statusCode) {
          401 || 403 => CommentAssistanceFailure.authentication,
          429 => CommentAssistanceFailure.limit,
          408 || 504 => CommentAssistanceFailure.timeout,
          400 || 413 || 422 => CommentAssistanceFailure.invalidRequest,
          _ => CommentAssistanceFailure.unavailable,
        },
        status: response.statusCode,
        promptLimit: limit,
      );
    }
    late final Map<String, dynamic> body;
    try {
      body = await compute(_decode, response.bodyBytes);
    } catch (_) {
      operation.check();
      throw const CommentAssistanceException(
        CommentAssistanceFailure.invalidResponse,
      );
    }
    operation.check();
    if (body['schema_version'] is! int ||
        body['schema_version'] != 1 ||
        body['task'] != operation.request.toJson()['task'] ||
        body['request_id'] != operation.request.requestId ||
        body['text'] is! String ||
        body.keys.any(
          (k) => !{
            'schema_version',
            'task',
            'request_id',
            'text',
            'prompt_rate_limit',
          }.contains(k),
        )) {
      throw const CommentAssistanceException(
        CommentAssistanceFailure.invalidResponse,
      );
    }
    final text = body['text'] as String;
    validateCommentAssistanceText(text);
    return CommentAssistanceResult(
      requestId: operation.request.requestId,
      sourceFingerprint: operation.request.sourceFingerprint,
      text: text,
      promptLimit: _quota(body),
    );
  }

  void close() => _client.close();
}

Map<String, dynamic> _decode(Uint8List bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Invalid assistance response.');
  }
  return value;
}

AiPromptRateLimitStatus? _quota(Map<String, dynamic> body) =>
    body['prompt_rate_limit'] == null
    ? null
    : AiPromptRateLimitStatus.fromJson(
        (body['prompt_rate_limit'] as Map).cast<String, dynamic>(),
      );
