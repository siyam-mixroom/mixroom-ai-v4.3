import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Explicit device consent, independently scoped to each account. Server consent
/// alone never enrolls another device; either side may stop optional collection.
class CommentTrainingConsent {
  const CommentTrainingConsent._();
  static String key(String? accountId) =>
      'mixroom.comment_training.v1.${accountId == null ? 'local' : sha256.convert(utf8.encode(accountId))}';
  static Future<bool> isEnabled({String? accountId}) async {
    try {
      return (await SharedPreferences.getInstance()).getBool(key(accountId)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setEnabled(bool enabled, {String? accountId}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(key(accountId), enabled)) {
      throw StateError('Comment capture consent could not be saved.');
    }
  }
}
