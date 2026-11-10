import 'dart:async';

import 'package:facebook_app_events/facebook_app_events.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Campaign measurement follows the existing analytics preference.
class MarketingService {
  static const MethodChannel _trackingTransparencyChannel = MethodChannel(
    'mixroom/tracking_transparency',
  );

  MarketingService._()
    : _testMobile = false,
      _testFirebase = null,
      _testMeta = null;

  @visibleForTesting
  MarketingService.forTesting({
    required Future<void> Function(Map<String, Object>) sendFirebase,
    required Future<void> Function(double, String, String, String) sendMeta,
  }) : _testMobile = true,
       _testFirebase = sendFirebase,
       _testMeta = sendMeta {
    _enabled = true;
    _firebaseReady = true;
    _metaReady = true;
  }
  static final instance = MarketingService._();
  final _meta = FacebookAppEvents();
  final bool _testMobile;
  final Future<void> Function(Map<String, Object>)? _testFirebase;
  final Future<void> Function(double, String, String, String)? _testMeta;
  bool _enabled = false;
  bool _metaReady = false;
  bool _firebaseReady = false;
  bool _trackingAuthorizationRequestScheduled = false;
  final Set<String> _subscriptionInFlight = <String>{};

  bool get _mobile =>
      _testMobile ||
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS));

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    if (!_mobile) return;
    try {
      if (!_firebaseReady) {
        final android = defaultTargetPlatform == TargetPlatform.android;
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: android
                ? 'AIzaSyAdK9DNSW4A-uHXL5Jms1qwFgrMhIAA68M'
                : 'AIzaSyAUzB6OsSkMrHE3jOJP2oHE6aldjRFN-8Q',
            appId: android
                ? '1:973080641709:android:ce73918882f0d9cd670624'
                : '1:973080641709:ios:bd60427102a168b6670624',
            messagingSenderId: '973080641709',
            projectId: 'mixroom-marketing',
            iosBundleId: android ? null : 'com.mixroom.mixroomapp',
          ),
        );
        _firebaseReady = true;
      }
      if (_firebaseReady) {
        await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(enabled);
      }
    } catch (error) {
      debugPrint('Campaign Firebase initialization failed: $error');
    }
    try {
      if (enabled && !_metaReady) {
        await _meta.initializeSdk();
        _metaReady = true;
      }
      if (_metaReady) {
        // Keep automatic purchase events off until paid conversions can be
        // distinguished from trials, restores, and deferred changes.
        await _meta.setAutoLogAppEventsEnabled(false);
        await _updateAdvertiserIdCollection(enabled);
        if (enabled) await _meta.activateApp();
      }
    } catch (error) {
      debugPrint('Campaign Meta initialization failed: $error');
    }
  }

  Future<void> _updateAdvertiserIdCollection(bool enabled) async {
    if (!enabled) {
      await _meta.setAdvertiserIdCollectionEnabled(false);
      return;
    }

    if (defaultTargetPlatform != TargetPlatform.iOS) {
      await _meta.setAdvertiserIdCollectionEnabled(true);
      return;
    }

    // ATT must be requested only after the first frame. At this point the app
    // has a visible UI and iOS can present its system consent prompt.
    if (_trackingAuthorizationRequestScheduled) return;
    _trackingAuthorizationRequestScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _trackingAuthorizationRequestScheduled = false;
      unawaited(_requestAndApplyIosTrackingAuthorization());
    });
  }

  Future<void> _requestAndApplyIosTrackingAuthorization() async {
    if (!_enabled ||
        !_metaReady ||
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      final status = await _trackingTransparencyChannel.invokeMethod<String>(
        'requestAuthorization',
      );
      await _meta.setAdvertiserIdCollectionEnabled(status == 'authorized');
    } catch (error) {
      // Measurement still works without IDFA. Keep advertiser-ID collection
      // disabled if the native authorization request cannot complete.
      await _meta.setAdvertiserIdCollectionEnabled(false);
      debugPrint('Campaign ATT authorization failed: $error');
    }
  }

  Future<void> completedSignup(String method, String userId) async {
    if (!_enabled || !_mobile) return;
    final prefs = await SharedPreferences.getInstance();
    final firebaseKey = 'mixroom.marketing.firebase_signup.v1.$userId';
    final metaKey = 'mixroom.marketing.meta_signup.v1.$userId';
    try {
      if (_firebaseReady && prefs.getBool(firebaseKey) != true) {
        await FirebaseAnalytics.instance.logSignUp(signUpMethod: method);
        await prefs.setBool(firebaseKey, true);
      }
    } catch (error) {
      debugPrint('Campaign Firebase signup event failed: $error');
    }
    try {
      if (_metaReady && prefs.getBool(metaKey) != true) {
        await _meta.logCompletedRegistration(registrationMethod: method);
        await prefs.setBool(metaKey, true);
      }
    } catch (error) {
      debugPrint('Campaign Meta signup event failed: $error');
    }
  }

  /// Sends a store-verified initial charge; called off the purchase UI path.
  Future<void> paidSubscription(Map<String, dynamic> evidence) async {
    if (!_enabled || !_mobile) return;
    final id = (evidence['transaction_id'] ?? evidence['order_id'] ?? '')
        .toString()
        .trim();
    final product = (evidence['product_id'] ?? '').toString().trim();
    final currency = (evidence['currency'] ?? '').toString().trim();
    final amount = double.tryParse((evidence['amount'] ?? '').toString());
    if (id.isEmpty ||
        product.isEmpty ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        amount == null ||
        !amount.isFinite ||
        amount <= 0 ||
        !_subscriptionInFlight.add(id)) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_enabled &&
          _firebaseReady &&
          prefs.getBool('mixroom.marketing.paid.firebase.$id') != true) {
        try {
          final parameters = <String, Object>{
            'transaction_id': id,
            'product_id': product,
            'value': amount,
            'currency': currency,
          };
          if (_testFirebase != null) {
            await _testFirebase(parameters);
          } else {
            await FirebaseAnalytics.instance.logEvent(
              name: 'paid_subscription',
              parameters: parameters,
            );
          }
          await prefs.setBool('mixroom.marketing.paid.firebase.$id', true);
        } catch (error) {
          debugPrint('Campaign Firebase subscription event failed: $error');
        }
      }
      if (_enabled &&
          _metaReady &&
          prefs.getBool('mixroom.marketing.paid.meta.$id') != true) {
        try {
          if (_testMeta != null) {
            await _testMeta(amount, currency, id, product);
          } else {
            await _meta.logSubscribe(
              price: amount,
              currency: currency,
              orderId: id,
              parameters: <String, dynamic>{'product_id': product},
            );
          }
          await prefs.setBool('mixroom.marketing.paid.meta.$id', true);
        } catch (error) {
          debugPrint('Campaign Meta subscription event failed: $error');
        }
      }
    } finally {
      _subscriptionInFlight.remove(id);
    }
  }
}
