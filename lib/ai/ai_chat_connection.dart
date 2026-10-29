import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// A network interface is not proof of internet access. Only `none` confirms
/// offline; HTTP responses remain the authority for service availability.
class AiChatConnection extends ChangeNotifier {
  AiChatConnection({Connectivity? connectivity})
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _noticeTimer;
  Timer? _offlineTimer;
  bool _disposed = false;
  bool _offline = false;
  bool _restored = false;
  int _revision = 0;

  bool get offline => _offline;
  bool get restored => _restored;

  void start() {
    _subscription ??= _connectivity.onConnectivityChanged.listen(
      _update,
      onError: (Object _) {},
    );
    unawaited(refresh());
  }

  Future<void> refresh() async {
    final revision = _revision;
    try {
      final result = await _connectivity.checkConnectivity();
      // A delayed check must not overwrite a newer platform event.
      if (!_disposed && revision == _revision) _update(result);
    } catch (_) {
      // Unknown connectivity must never be reported as offline.
    }
  }

  void _update(List<ConnectivityResult> routes) {
    if (_disposed) return;
    ++_revision;
    _offlineTimer?.cancel();
    if (routes.isNotEmpty &&
        routes.every((r) => r == ConnectivityResult.none)) {
      // NWPathMonitor can briefly emit none followed by Wi-Fi on reconnect.
      _offlineTimer = Timer(const Duration(milliseconds: 350), () {
        if (_disposed || _offline) return;
        _noticeTimer?.cancel();
        _offline = true;
        _restored = false;
        notifyListeners();
      });
    } else if (routes.isNotEmpty && _offline) {
      _offline = false;
      _restored = true;
      notifyListeners();
      _noticeTimer = Timer(const Duration(seconds: 4), () {
        if (_disposed) return;
        _restored = false;
        notifyListeners();
      });
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _noticeTimer?.cancel();
    _offlineTimer?.cancel();
    super.dispose();
  }
}

enum AiChatRequestFailure {
  offline,
  timeout,
  connection,
  service,
  uncertain;

  String get title => switch (this) {
    offline => 'No internet connection',
    timeout || uncertain => 'We couldn’t complete your request',
    connection => 'We couldn’t connect to the AI service',
    service => 'The AI service is temporarily unavailable',
  };

  String get message => switch (this) {
    offline || connection => 'Check your connection and try again. No changes were made to your project.',
    timeout => 'Your connection may be unstable, or the AI service may be taking too long. Check your connection and try again. No changes were made to your project.',
    service => 'Your internet connection is working. Please try again in a moment. No changes were made to your project.',
    uncertain => 'We couldn’t confirm whether the request finished. Check your project before trying again.',
  };
}

AiChatRequestFailure? aiChatRequestFailure(String? code, {int? httpStatus}) {
  if (code == 'v3_planner_timeout' ||
      code == 'request_timeout' ||
      httpStatus == 408 ||
      httpStatus == 504) {
    return AiChatRequestFailure.timeout;
  }
  // The service answered, but rejected the AI's plan for this project.
  if (code == 'v3_planner_plan_invalid') return null;
  if (httpStatus != null && httpStatus >= 500) {
    return AiChatRequestFailure.service;
  }
  if (httpStatus == null &&
      (code == 'v3_planner_transport_error' || code == 'request_failed')) {
    return AiChatRequestFailure.connection;
  }
  return null;
}
