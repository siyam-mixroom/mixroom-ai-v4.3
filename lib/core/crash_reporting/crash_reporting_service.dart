import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';

class CrashReportingService {
  CrashReportingService._();

  static final CrashReportingService instance = CrashReportingService._();

  bool _initialized = false;
  bool _enabled = true;

  Future<void> initialize() async {
    if (_initialized) return;

    _enabled = await PrivacyPreferences.isAnalyticsAndCrashDiagnosticsEnabled();

    if (!AnalyticsConfig.hasSentry) {
      _initialized = true;
      return;
    }

    await SentryFlutter.init(
      (options) {
        options.dsn = AnalyticsConfig.sentryDsn;
        options.environment = AnalyticsConfig.environment;
        options.debug = false;
        options.enableAutoSessionTracking = kReleaseMode;
        options.tracesSampleRate = 0.0;
        options.enableUserInteractionBreadcrumbs = false;
        options.enableUserInteractionTracing = false;
        options.beforeSend = (event, hint) {
          if (!_enabled) return null;
          return event;
        };
      },
    );
    _initialized = true;
  }

  Future<void> setCollectionEnabled(bool enabled) async {
    _enabled = enabled;
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(enabled);
  }

  Future<void> captureException(
    Object error, {
    StackTrace? stackTrace,
  }) async {
    if (!_initialized || !_enabled) return;
    try {
      await Sentry.captureException(error, stackTrace: stackTrace);
    } catch (_) {}
  }

  /// Sent only when the phone refuses a plan the server already accepted.
  /// The account id is already on the session. Email and the project stay off.
  Future<void> captureAiPlanRefusal({
    required String userText,
    required String reply,
    required String code,
  }) async {
    if (!_initialized || !_enabled) return;
    final refusalCode = code.trim();
    if (refusalCode.isEmpty) return;
    try {
      await Sentry.captureMessage(
        'The app refused an AI plan.',
        level: SentryLevel.warning,
        withScope: (scope) {
          scope.setTag('ai_report_reason', 'app_rejected_plan');
          scope.setTag('ai_refusal_code', refusalCode);
          scope.setContexts('ai_chat', <String, String>{
            'user_text': _clipAiText(userText),
            'reply': _clipAiText(reply),
          });
        },
      );
    } catch (_) {}
  }

  Future<void> captureFlutterError(FlutterErrorDetails details) async {
    if (!_initialized || !_enabled) return;
    try {
      await Sentry.captureException(
        details.exception,
        stackTrace: details.stack,
      );
    } catch (_) {}
  }

  Future<void> setUser({
    required String id,
    String? email,
    String? username,
  }) async {
    if (!_initialized) return;
    // Email and display name stay off the crash report.
    await Sentry.configureScope((scope) {
      scope.setUser(SentryUser(id: id));
    });
  }

  Future<void> clearUser() async {
    if (!_initialized) return;
    await Sentry.configureScope((scope) {
      scope.setUser(null);
    });
  }
}

String _clipAiText(String value) {
  final text = value.trim();
  const limit = 8000;
  if (text.length <= limit) return text;
  return '${text.substring(0, limit - 1)}…';
}
