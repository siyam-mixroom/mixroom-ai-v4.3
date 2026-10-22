import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crypto/crypto.dart';

import 'dart:convert';

class CommentTranslationEntry {
  String? text, notice;
  bool busy = false, showOriginal = false;
}

/// One opening's private translations. Only visible rows request lookups; an
/// explicit preference enables serial, metered generation for those rows.
class ProjectCommentTranslations extends ChangeNotifier {
  ProjectCommentTranslations({
    required this.auth,
    required this.document,
    required this.isCurrent,
    required this.isVisible,
    required this.cache,
    required this.service,
  }) : _account = auth.signedInUser?.userId,
       _session = auth.sessionGeneration {
    auth.addListener(_authChanged);
  }
  final AuthService auth;
  final ProjectCommentsDocument Function() document;
  final bool Function() isCurrent;
  final bool Function() isVisible;
  final Future<ProjectCommentAssistanceCache?> Function() cache;
  final ProjectCommentAssistanceService service;
  final String? _account;
  final int _session;
  bool _disposed = false, automatic = false;
  String? languageOverride;
  int _generation = 0;
  final Map<String, CommentTranslationEntry> _entries = {};
  final Set<CommentAssistanceOperation> _operations = {};
  final Set<String> _lookedUp = {};
  Future<void> _tail = Future.value();
  bool get _current =>
      !_disposed &&
      isCurrent() &&
      auth.signedInUser?.userId == _account &&
      auth.sessionGeneration == _session;
  String get _preference =>
      'project_comment_translation_v1_${sha256.convert(utf8.encode(_account ?? 'signed-out'))}';

  Future<void> initialize() async {
    final generation = _generation;
    final prefs = await SharedPreferences.getInstance();
    if (!_current || generation != _generation) return;
    automatic = prefs.getBool('$_preference.auto') ?? false;
    final language = prefs.getString('$_preference.language');
    languageOverride = const {'en', 'ko', 'ja'}.contains(language)
        ? language
        : null;
    _lookedUp.clear();
    notifyListeners();
  }

  Future<void> configure({String? language, required bool auto}) async {
    if (!_current) return;
    if (language != null && !const {'en', 'ko', 'ja'}.contains(language)) {
      return;
    }
    _generation++;
    _lookedUp.clear();
    for (final op in _operations.toList()) {
      op.cancel();
    }
    automatic = auto;
    languageOverride = language;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (!_current) return;
    await prefs.setBool('$_preference.auto', auto);
    if (language == null) {
      await prefs.remove('$_preference.language');
    } else {
      await prefs.setString('$_preference.language', language);
    }
  }

  CommentAssistanceRequest request(
    String threadId,
    String messageId,
    String locale,
  ) => CommentAssistanceRequest.translation(
    document: document(),
    threadId: threadId,
    messageId: messageId,
    outputLanguage:
        languageOverride ??
        (const {'en', 'ko', 'ja'}.contains(locale) ? locale : 'en'),
  );

  /// Use exactly the original/translation currently displayed by the comment row.
  ({String text, String? language}) visibleSource(
    String threadId, String messageId, String locale,
  ) {
    final r = request(threadId, messageId, locale);
    final item = entry(r);
    if (item.text != null && !item.showOriginal) {
      return (text: item.text!, language: r.toJson()['output_language'] as String);
    }
    return (text: r.toJson()['source']['text'] as String, language: null);
  }

  CommentTranslationEntry entry(CommentAssistanceRequest request) => _entries
      .putIfAbsent(request.persistenceFingerprint, CommentTranslationEntry.new);

  Future<void> load(
    CommentAssistanceRequest request, {
    bool generate = false,
    bool Function()? isSourceVisible,
  }) {
    final item = entry(request);
    if (!_current ||
        item.busy ||
        item.text != null ||
        (!generate &&
            (item.notice != null ||
                _lookedUp.contains(request.persistenceFingerprint)))) {
      return Future.value();
    }
    _lookedUp.add(request.persistenceFingerprint);
    item.busy = true;
    final generation = _generation;
    // Serialize provider work so optional automatic translation cannot create a
    // burst of concurrent prompts. Every queued item rechecks its source.
    final future = _tail.then(
      (_) => _load(request, item, generation, generate, isSourceVisible),
    );
    _tail = future.catchError((Object _) {});
    return future;
  }

  bool _matches(CommentAssistanceRequest captured, int generation) {
    if (!_current || !isVisible() || generation != _generation) return false;
    final body = captured.toJson(), source = body['source'] as Map;
    try {
      return request(
            source['thread_id'],
            source['message_id'],
            body['output_language'],
          ).sourceFingerprint ==
          captured.sourceFingerprint;
    } catch (_) {
      return false;
    }
  }

  Future<void> _load(
    CommentAssistanceRequest request,
    CommentTranslationEntry item,
    int generation,
    bool generate,
    bool Function()? isSourceVisible,
  ) async {
    CommentAssistanceOperation? operation;
    try {
      bool current() =>
          _matches(request, generation) && (isSourceVisible?.call() ?? true);
      if (!current()) return;
      if (_account == null) {
        if (generate || automatic) {
          item.notice = 'Sign in to translate comments.';
        }
        return;
      }
      operation = CommentAssistanceOperation(
        auth: auth,
        request: request,
        isCurrent: current,
      );
      _operations.add(operation);
      final storage = await cache();
      operation.check();
      final saved = await storage?.lookup(request, operation);
      operation.check();
      if (saved?.status == CommentAssistanceCacheStatus.hit) {
        item.text = saved!.result!.text;
        item.notice = null;
        return;
      }
      if (saved?.status == CommentAssistanceCacheStatus.unavailable &&
          !generate) {
        item.notice = 'Saved translations could not be read. Translate again to continue.';
        return;
      }
      final source = request.toJson()['source'] as Map;
      final language = request.toJson()['output_language'];
      // Creation language is a hint (often the author's UI locale). Do not let
      // it suppress translation of plainly different or mixed writing scripts.
      final foreignScript = RegExp(switch (language) {
        'en' => r'[\u1100-\u11ff\u3130-\u318f\uac00-\ud7af\u3040-\u30ff\u4e00-\u9fff]',
        'ko' => r'[A-Za-z\u3040-\u30ff\u4e00-\u9fff]',
        _ => r'[A-Za-z\u1100-\u11ff\u3130-\u318f\uac00-\ud7af]',
      }).hasMatch(source['text'] as String);
      final sameLanguage =
          source['original_language']?.toString().split(RegExp('[-_]')).first ==
              language &&
          !foreignScript;
      if (!generate && (!automatic || sameLanguage)) return;
      final result = await service.translate(operation);
      operation.check();
      item.text = result.text;
      item.notice = null;
      final savedOk = await storage?.save(request, result, auth) ?? false;
      operation.check();
      if (!savedOk) {
        item.notice = 'Translation could not be saved on this device.';
      }
    } on CommentAssistanceException catch (error) {
      if (error.failure != CommentAssistanceFailure.cancelled &&
          _matches(request, generation)) {
        item.notice = error.failure == CommentAssistanceFailure.limit
            ? 'AI prompt allowance reached. Try again later.'
            : 'Translation is unavailable. Check your connection and try again.';
      }
    } catch (_) {
      if (_matches(request, generation)) {
        item.notice =
            'Translation is unavailable. Check your connection and try again.';
      }
    } finally {
      if (operation != null) {
        _operations.remove(operation);
        operation.dispose();
      }
      item.busy = false;
      if (_current) notifyListeners();
    }
  }

  void toggleOriginal(CommentAssistanceRequest request) {
    final item = entry(request);
    item.showOriginal = !item.showOriginal;
    if (_current) notifyListeners();
  }

  void _authChanged() {
    if (_current) return;
    for (final op in _operations.toList()) {
      op.cancel();
    }
    _entries.clear();
    if (!_disposed) notifyListeners();
  }

  void suspend() {
    _generation++;
    _lookedUp.clear();
    for (final op in _operations.toList()) {
      op.cancel();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    auth.removeListener(_authChanged);
    for (final op in _operations.toList()) {
      op.cancel();
    }
    _entries.clear();
    super.dispose();
  }
}
