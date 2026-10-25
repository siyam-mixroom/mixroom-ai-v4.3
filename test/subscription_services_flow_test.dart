import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'subscription_test_support.dart';

class DelayedYearlyApi extends FakeSubscriptionApi {
  DelayedYearlyApi(this.provider, this.plan, {this.delayReads = 4});
  final BillingProvider provider;
  final String plan;
  final int delayReads;
  bool verified = false;
  int readsAfterVerification = 0;

  String get productId =>
      'mixroom_${plan}_yearly${provider == BillingProvider.apple ? '_apple' : ''}';
  Map<String, dynamic> get projected => {
    ...buildPaidEntitlement(
      sourceProvider: provider,
      managementChannel: provider.value,
      planCode: plan,
      productCode: '${plan}_yearly',
    ).toJson(),
    'expires_at': '2031-01-01T00:00:00Z',
  };

  @override
  Future<http.Response> handle(http.BaseRequest request) async {
    final isVerify =
        request.method == 'POST' &&
        request.url.path.endsWith('/${provider.value}/verify');
    if (isVerify) {
      final prior = currentEntitlement;
      await super.handle(request);
      currentEntitlement = prior;
      verified = true;
      return http.Response(
        jsonEncode({
          'accepted': true,
          'normalized': {
            'provider': provider.value,
            'plan_code': plan,
            'product_code': '${plan}_yearly',
            'subscription_id': '${provider.value}-sub-1',
            'status': 'active',
          },
        }),
        200,
      );
    }
    if (verified && request.url.path.endsWith('/v1/entitlements/me')) {
      readsAfterVerification++;
      if (readsAfterVerification > delayReads) currentEntitlement = projected;
    }
    return super.handle(request);
  }
}

void main() {
  initTestBindings();

  late InAppPurchasePlatform? originalPlatform;
  late FakeIapPlatform platform;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    InAppPurchase.instance;
    try {
      originalPlatform = InAppPurchasePlatform.instance;
    } catch (_) {
      originalPlatform = null;
    }
    platform = FakeIapPlatform();
    InAppPurchasePlatform.instance = platform;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    if (originalPlatform != null) {
      InAppPurchasePlatform.instance = originalPlatform!;
    }
  });

  for (final provider in [BillingProvider.apple, BillingProvider.google]) {
    for (final plan in ['starter', 'producer']) {
      test(
        '${provider.value} $plan yearly waits for projected access before confirming purchase',
        () async {
          debugDefaultTargetPlatformOverride = provider == BillingProvider.apple
              ? TargetPlatform.iOS
              : TargetPlatform.android;
          final api = DelayedYearlyApi(provider, plan);
          final auth = buildSignedInAuthService();
          final entitlement = EntitlementService(
            httpClient: FakeHttpClient(api.handle),
            purchaseProjectionRetryDelay: Duration.zero,
          );
          entitlement.bindAuth(auth);
          await flushAsync();
          final service = TestIapService();
          service.bindEntitlementService(entitlement);
          platform.availableProducts.add(
            buildProductDetails(
              id: api.productId,
              title: '$plan Yearly',
              description: 'Annual subscription',
            ),
          );
          await service.initialize();
          await service.buyProduct(service.products.single);
          platform.purchaseController.add([
            provider == BillingProvider.apple
                ? buildIosPurchaseDetails(
                    status: PurchaseStatus.purchased,
                    productId: api.productId,
                  )
                : buildAndroidPurchaseDetails(
                    status: PurchaseStatus.purchased,
                    productId: api.productId,
                  ),
          ]);
          for (
            var attempt = 0;
            attempt < 40 && service.lastCompletedPurchaseAtUtc == null;
            attempt++
          ) {
            await flushAsync();
          }
          expect(api.readsAfterVerification, greaterThan(4));
          expect(entitlement.entitlement!.planCode, plan);
          expect(entitlement.entitlement!.productCode, '${plan}_yearly');
          expect(entitlement.entitlement!.expiresAt, DateTime.utc(2031));
          expect(
            entitlement.entitlement!.limits['storage_gb'],
            plan == 'starter' ? 5 : 250,
          );
          expect(
            entitlement.entitlement!.hasCapability('advanced_ai_models'),
            plan == 'producer',
          );
          expect(service.lastCompletedPurchaseProductId, api.productId);
          expect(platform.lastCompletedPurchase, isNotNull);
          final verify = api.requests.firstWhere(
            (r) =>
                r.method == 'POST' &&
                r.path.endsWith('/${provider.value}/verify'),
          );
          expect(verify.body!['product_id'], api.productId);
          expect(verify.body!['billing_cycle'], 'yearly');
          service.dispose();
          entitlement.dispose();
          auth.dispose();
        },
      );
    }

    test(
      '${provider.value} yearly does not announce success when projected access never arrives',
      () async {
        debugDefaultTargetPlatformOverride = provider == BillingProvider.apple
            ? TargetPlatform.iOS
            : TargetPlatform.android;
        final api = DelayedYearlyApi(provider, 'starter', delayReads: 1000);
        final auth = buildSignedInAuthService();
        final entitlement = EntitlementService(
          httpClient: FakeHttpClient(api.handle),
          purchaseProjectionRetryDelay: Duration.zero,
        );
        entitlement.bindAuth(auth);
        await flushAsync();
        final service = TestIapService();
        service.bindEntitlementService(entitlement);
        platform.availableProducts.add(buildProductDetails(id: api.productId));
        await service.initialize();
        await service.buyProduct(service.products.single);
        platform.purchaseController.add([
          provider == BillingProvider.apple
              ? buildIosPurchaseDetails(
                  status: PurchaseStatus.purchased,
                  productId: api.productId,
                )
              : buildAndroidPurchaseDetails(
                  status: PurchaseStatus.purchased,
                  productId: api.productId,
                ),
        ]);
        for (var attempt = 0; attempt < 40; attempt++) {
          await flushAsync();
        }
        expect(service.lastCompletedPurchaseAtUtc, isNull);
        expect(service.lastError, contains('access is still syncing'));
        expect(entitlement.currentPlanCode, 'free');
        if (provider == BillingProvider.google) {
          expect(platform.lastCompletedPurchase, isNull);
        }
        final prefs = await SharedPreferences.getInstance();
        expect(
          jsonDecode(prefs.getString('mixroom.iap.pending_verifications.v1')!),
          hasLength(1),
        );
        service.dispose();
        entitlement.dispose();
        auth.dispose();
      },
    );
  }

  test(
    'stubbed purchase flow upgrades entitlement without live store or backend',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final api = FakeSubscriptionApi();
      final auth = buildSignedInAuthService();
      final entitlementService = EntitlementService(
        httpClient: FakeHttpClient(api.handle),
      );
      entitlementService.bindAuth(auth);
      await flushAsync();

      platform.availableProducts.add(
        buildProductDetails(
          title: 'Mixroom Producer Monthly',
          description: 'Monthly access to Producer features',
        ),
      );
      final iapService = TestIapService();
      iapService.bindEntitlementService(entitlementService);
      await iapService.initialize();

      platform.purchaseController.add(<PurchaseDetails>[
        buildIosPurchaseDetails(status: PurchaseStatus.purchased),
      ]);
      await flushAsync();

      expect(entitlementService.currentPlanCode, 'producer');
      expect(
        entitlementService.canUseCapability(SubscriptionCapability.allPlugins),
        isTrue,
      );
      expect(platform.lastCompletedPurchase, isNotNull);
      expect(
        api.requests.any(
          (request) =>
              request.method == 'POST' &&
              request.path.endsWith('/v1/billing/mobile/apple/verify'),
        ),
        isTrue,
      );
    },
  );
}
