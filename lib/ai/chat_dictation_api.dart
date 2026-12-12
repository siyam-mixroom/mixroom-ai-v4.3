import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

class DictationError implements Exception {
  const DictationError(this.message);
  final String message;
}

Uri? dictationOrigin(String value, {required bool debug}) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  final local = _loopback(uri);
  return uri.scheme == 'https' || (debug && local && uri.scheme == 'http')
      ? uri
      : null;
}

bool _loopback(Uri uri) =>
    const {'localhost', '127.0.0.1', '::1'}.contains(uri.host);

bool get chatDictationEnabled =>
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS => const bool.fromEnvironment('AI_DICTATION_MACOS'),
      TargetPlatform.windows => const bool.fromEnvironment(
        'AI_DICTATION_WINDOWS',
      ),
      TargetPlatform.iOS => const bool.fromEnvironment('AI_DICTATION_IOS'),
      TargetPlatform.android => const bool.fromEnvironment(
        'AI_DICTATION_ANDROID',
      ),
      _ => false,
    } &&
    !kIsWeb &&
    chatDictationOrigin != null;

Uri? get chatDictationOrigin => dictationOrigin(
  const String.fromEnvironment('AI_DICTATION_BASE_URL'),
  debug: kDebugMode,
);

class ChatDictationApi {
  ChatDictationApi({
    required this.origin,
    required this.token,
    required this.refresh,
    this.inScope,
    http.Client? client,
  }) : _http = client ?? http.Client();

  final Uri origin;
  final Future<String?> Function() token;
  final Future<String?> Function() refresh;
  final bool Function()? inScope;
  final http.Client _http;
  bool _closed = false;

  void close() {
    _closed = true;
    _http.close();
  }

  Future<http.Response> _post(
    String path, {
    Uint8List? body,
    String? bearer,
    String? id,
  }) async {
    if (_closed || inScope?.call() == false) {
      throw const DictationError('Dictation cancelled.');
    }
    final request = http.Request('POST', origin.resolve(path))
      ..followRedirects = false;
    if (body != null) {
      request.headers.addAll({
        'Authorization': 'Bearer $bearer',
        'Content-Type': 'audio/wav',
        'Idempotency-Key': id!,
      });
      request.bodyBytes = body;
    }
    return http.Response.fromStream(await _http.send(request));
  }

  Future<String?> _credential(bool retry) async {
    if (kDebugMode && _loopback(origin)) {
      final minted = await _post('/v1/ai/dev/token');
      if (minted.statusCode == 200) {
        final value = jsonDecode(minted.body);
        if (value is Map && value['access_token'] is String) {
          return value['access_token'];
        }
      }
      // Real account credentials must never travel over plaintext.
      if (origin.scheme != 'https') return null;
    }
    return retry ? refresh() : token();
  }

  Future<String> transcribe(Uint8List wav) async {
    if (dictationOrigin(origin.toString(), debug: kDebugMode) == null) {
      throw const DictationError('Dictation service is unavailable.');
    }
    final id = const Uuid().v4();
    for (final retry in [false, true]) {
      final bearer = await _credential(retry);
      if (bearer == null || bearer.trim().isEmpty) {
        throw const DictationError('Sign in to use dictation.');
      }
      final response = await _post(
        '/v1/ai/dictation/transcriptions',
        body: wav,
        bearer: bearer,
        id: id,
      );
      if (response.statusCode == 401 && !retry) continue;
      if (response.statusCode != 200) {
        throw DictationError(switch (response.statusCode) {
          401 || 403 => 'Sign in to use dictation.',
          422 => 'No clear speech was detected. Try recording again.',
          429 => 'Dictation limit reached. Try again later.',
          409 =>
            'This recording has already been processed. Record a new take.',
          _ => 'Dictation service is unavailable. Your draft is safe.',
        });
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map && data['text'] is String) {
        final text = (data['text'] as String).trim();
        if (text.isNotEmpty) return text;
      }
      throw const DictationError(
        'No clear speech was detected. Try recording again.',
      );
    }
    throw const DictationError('Sign in to use dictation.');
  }
}
