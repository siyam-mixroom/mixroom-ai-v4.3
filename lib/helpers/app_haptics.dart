import 'dart:io';

import 'package:flutter/services.dart';

enum AppHapticImpact { light, medium, heavy }

class AppHaptics {
  AppHaptics._();

  static const MethodChannel _channel = MethodChannel('mixroom/haptics');
  static const Duration _responseLandedGap = Duration(milliseconds: 400);
  static DateTime? _lastResponseLandedAt;

  /// Soft fading pulse when a chat reply appears. Silent on desktop.
  static Future<void> responseLanded() async {
    if (!Platform.isIOS && !Platform.isAndroid) return;
    final now = DateTime.now();
    final last = _lastResponseLandedAt;
    if (last != null && now.difference(last) < _responseLandedGap) return;
    _lastResponseLandedAt = now;
    try {
      await _channel.invokeMethod<void>('responseLanded');
    } catch (_) {
      await HapticFeedback.lightImpact();
    }
  }

  static Future<void> impact(AppHapticImpact impact) async {
    if (Platform.isIOS) {
      try {
        await _channel.invokeMethod<void>('impact', {'style': impact.name});
        return;
      } catch (_) {
        // Fallback to Flutter's platform haptics if native channel isn't ready.
      }
    }

    switch (impact) {
      case AppHapticImpact.light:
        await HapticFeedback.lightImpact();
      case AppHapticImpact.medium:
        await HapticFeedback.mediumImpact();
      case AppHapticImpact.heavy:
        await HapticFeedback.heavyImpact();
    }
  }
}
