import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// One project destination for an iOS restart caused by changing mic access.
class MicrophoneSettingsReturn {
  MicrophoneSettingsReturn({required this.processToken});

  static final instance = MicrophoneSettingsReturn(
    processToken: const Uuid().v4(),
  );
  static const preferenceKey = 'microphone_settings_return_v1';
  final String processToken;

  Future<String> remember({
    required String accountId,
    required String projectPath,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final token = jsonEncode({
      'id': const Uuid().v4(),
      'process': processToken,
      'account': accountId,
      'path': projectPath,
    });
    if (!await prefs.setString(preferenceKey, token)) {
      throw StateError('Could not retain the project destination.');
    }
    return token;
  }

  Future<void> cancel(String? token) async {
    if (token == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.get(preferenceKey) == token) await prefs.remove(preferenceKey);
  }

  Future<String?> consumeAfterRestart(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.get(preferenceKey);
    if (raw == null) return null;
    Map? data;
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is Map) data = decoded;
    } on FormatException {
      // Discard a malformed handoff just like a missing project.
    }
    // A live editor already owns this project; don't open another copy.
    if (data?['process'] == processToken) return null;
    // Consume before navigation so a failed project open cannot loop.
    if (!await prefs.remove(preferenceKey)) return null;
    if (data?['account'] != accountId) return null;
    final path = data?['path'];
    return path is String && path.isNotEmpty ? path : null;
  }
}
