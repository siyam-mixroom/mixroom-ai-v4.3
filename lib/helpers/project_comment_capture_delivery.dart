import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Drains the existing atomic device envelope, independently of music and comment
/// delivery. Idempotent server keys cover lost acknowledgements and concurrent opens.
class ProjectCommentCaptureDelivery {
  ProjectCommentCaptureDelivery({
    required this.auth,
    required this.directory,
    required this.isCurrent,
    String? baseUrl,
    http.Client? client,
    this.allowLoopbackForTesting = false,
    this.retryDelay = const Duration(seconds: 30),
  }) : _base = Uri.parse(baseUrl ?? AppApiConfig.apiBaseUrl),
       _client = client ?? http.Client();
  final AuthService auth;
  final Directory? Function() directory;
  final bool Function() isCurrent;
  final bool allowLoopbackForTesting;
  final Duration retryDelay;
  final Uri _base;
  final http.Client _client;
  bool _closed = false;
  Future<void>? _draining;
  Timer? _timer;
  CloudDownloadOperation? _operation;

  Future<void> drain() => _draining ??= _drain().whenComplete(() {
    _draining = null;
  });
  Future<void> _drain() async {
    _timer?.cancel();
    _timer = null;
    final folder = directory();
    if (_closed ||
        !isCurrent() ||
        folder == null ||
        !auth.isSignedIn ||
        (_base.scheme != 'https' &&
            !(allowLoopbackForTesting &&
                _base.scheme == 'http' &&
                const {
                  '127.0.0.1',
                  'localhost',
                  '::1',
                }.contains(_base.host))) ||
        _base.host.isEmpty ||
        _base.userInfo.isNotEmpty ||
        _base.hasQuery ||
        _base.hasFragment) {
      return;
    }
    final operation = _operation = CloudDownloadOperation(auth);
    final store = ProjectCommentsStore(
      requireWrite: () {
        operation.check();
        if (!isCurrent() || _closed || directory()?.path != folder.path) {
          throw StateError('Capture opening changed.');
        }
      },
    );
    bool retry = false;
    try {
      final allowed = await commentCaptureAllowed(
        accountId: operation.accountId,
      );
      operation.check();
      final loaded = await store.load(folder);
      if (loaded.needsRecovery || loaded.state == null) return;
      final raw = loaded.state!.device[commentCaptureQueueKey];
      if (raw is! List) return;
      final preferences = await SharedPreferences.getInstance();
      final localAuthor = preferences.getString(
        'project_comments_local_author_v1',
      );
      for (final value in raw) {
        operation.check();
        if (_closed || !isCurrent()) return;
        if (value is! Map || value['event'] is! Map) {
          continue;
        }
        if (value['account'] != null &&
            value['account'] != operation.accountId) {
          continue;
        }
        if (value['account'] == null &&
            (value['owner'] != localAuthor || localAuthor == null)) {
          continue;
        }
        final event = Map<String, Object?>.from(value['event'] as Map);
        final id = event['event_id'];
        if (id is! String) continue;
        if (!allowed ||
            !await commentCaptureAllowed(accountId: operation.accountId)) {
          await _update(store, folder, id, (_) => null);
          continue;
        }
        if (value['paused'] == true) continue;
        if (!commentCaptureIsSafe(event)) {
          await _update(store, folder, id, (row) => {...row, 'paused': true});
          continue;
        }
        final next = DateTime.tryParse(
          value['next_attempt_at']?.toString() ?? '',
        );
        if (next != null && next.isAfter(DateTime.now().toUtc())) {
          retry = true;
          continue;
        }
        final attempt =
            (value['attempts'] is int ? value['attempts'] as int : 0) + 1;
        // Claim anonymous work once for this account and persist the deadline
        // before sending, so logout or a lost response cannot retarget it.
        await _update(
          store,
          folder,
          id,
          (row) => {
            ...row,
            'account': operation.accountId,
            'attempts': attempt,
            'next_attempt_at': DateTime.now()
                .toUtc()
                .add(
                  Duration(
                    seconds: (retryDelay.inSeconds * attempt.clamp(1, 120))
                        .clamp(1, 3600),
                  ),
                )
                .toIso8601String(),
          },
        );
        try {
          final response = await auth
              .authorizedRequest((token) async {
                operation.check();
                if (_closed ||
                    !isCurrent() ||
                    !await commentCaptureAllowed(
                      accountId: operation.accountId,
                    )) {
                  throw StateError('Capture disabled.');
                }
                operation.check();
                final request =
                    http.AbortableRequest(
                        'POST',
                        _base.replace(
                          path:
                              '${_base.path.replaceFirst(RegExp(r'/+$'), '')}/v1/telemetry/comment-events',
                        ),
                        abortTrigger: operation.aborted,
                      )
                      ..followRedirects = false
                      ..headers.addAll({
                        'Authorization': 'Bearer $token',
                        'Content-Type': 'application/json',
                        'Accept': 'application/json',
                      })
                      ..body = jsonEncode({
                        'schema_version': 1,
                        'capture_consent': true,
                        'event': event,
                      });
                final incoming = await _client.send(request);
                final bytes = BytesBuilder(copy: false);
                await for (final chunk in incoming.stream) {
                  operation.check();
                  if (bytes.length + chunk.length > 16384) {
                    throw const FormatException('Capture response too large.');
                  }
                  bytes.add(chunk);
                }
                operation.check();
                return http.Response.bytes(
                  bytes.takeBytes(),
                  incoming.statusCode,
                );
              }, expireSessionOnAuthFailure: false)
              .timeout(
                const Duration(seconds: 20),
                onTimeout: () {
                  operation.cancel();
                  throw TimeoutException('Capture delivery deferred.');
                },
              );
          operation.check();
          if (response.statusCode == 202) {
            final ack = jsonDecode(response.body);
            if (ack is! Map ||
                ack['event_id'] != id ||
                (ack['accepted'] != true && ack['discarded'] != true)) {
              throw const FormatException('Invalid capture acknowledgement.');
            }
            await _update(store, folder, id, (_) => null);
          } else if (const {400, 409, 413, 422}.contains(response.statusCode)) {
            await _update(store, folder, id, (row) => {...row, 'paused': true});
          } else {
            retry = true;
          }
        } catch (_) {
          retry = true;
        }
      }
    } catch (_) {
      retry = true;
    } finally {
      operation.dispose();
      if (identical(_operation, operation)) _operation = null;
      if (!_closed && retry && isCurrent()) {
        _timer = Timer(retryDelay, () {
          unawaited(drain());
        });
      }
    }
  }

  Future<void> _update(
    ProjectCommentsStore store,
    Directory folder,
    String id,
    Map<String, Object?>? Function(Map<String, Object?>) change,
  ) async {
    await store.update(folder, (state) {
      if (state == null || state.device[commentCaptureQueueKey] is! List) {
        throw StateError('Capture source unavailable.');
      }
      final rows = <Object?>[];
      for (final row in state.device[commentCaptureQueueKey] as List) {
        if (row is Map && (row['event'] as Map?)?['event_id'] == id) {
          final next = change(Map<String, Object?>.from(row));
          if (next != null) rows.add(next);
        } else {
          rows.add(row);
        }
      }
      return ProjectCommentsState(
        document: state.document,
        device: {...state.device, commentCaptureQueueKey: rows},
      );
    });
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _operation?.cancel();
    _client.close();
  }
}
