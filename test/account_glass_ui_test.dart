import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/control_finders.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// Uses the existing store-platform fake; no production dependency is added.
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:mixroom/ai/cloud_llm_service.dart';
import 'package:mixroom/ai/ui_guide/ai_ui_guide_preferences.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/project_version_preferences.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/account.dart';
import 'package:mixroom/screens/legal_privacy_center.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/account_subscription_surface.dart';
import 'package:mixroom/widgets/delete_account_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'subscription_test_support.dart';

class TestAuth extends AuthService {
  TestAuth({AuthProviderType provider = AuthProviderType.email})
    : super(restoreSessionOnInit: false) {
    user = AuthUserProfile(
      userId: 'test',
      email: 'admin@mixroom.ai',
      displayName: 'Dev Testo',
      provider: provider,
      emailVerified: true,
      createdAt: DateTime.utc(2026, 4, 3),
    );
  }
  late AuthUserProfile user;
  int passwordUpdates = 0;
  int signOutCalls = 0;
  @override
  Future<void> signOut() async {
    signOutCalls++;
  }

  @override
  AuthUserProfile get signedInUser => user;
  @override
  AuthUserProfile get currentUser => user;
  @override
  Future<void> updateProfile(AuthUserProfile updated) async {
    user = updated;
    notifyListeners();
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    passwordUpdates++;
  }
}

class TestAppUser extends AppUserService {
  TestAppUser(this.auth, {this.editable = true});
  final TestAuth auth;
  final bool editable;
  int saves = 0;
  String bio = 'I make music.';
  @override
  bool get supportsRemoteProfileEdits => editable;
  @override
  AppUserSnapshot get current => AppUserSnapshot.fromJson({
    'user_id': 'test',
    'email': auth.user.email,
    'display_name': auth.user.displayName,
    'username': 'mixroom_dev',
    'bio': bio,
    'birthdate': '2001-12-21',
    'music_profile': 'music_enthusiast',
    'created_at': '2026-04-03T00:00:00Z',
    'updated_at': '2026-04-03T00:00:00Z',
  }, fallbackAuthUser: auth.user);
  @override
  Future<void> updateProfile({
    required String displayName,
    required String username,
    String? birthdate,
    String? musicProfile,
    required String bio,
    String? avatarUrl,
  }) async {
    saves++;
    this.bio = bio;
    notifyListeners();
  }
}

class TestEntitlement extends EntitlementService {
  TestEntitlement({
    this.catalogReady = false,
    this.planCode = 'free',
    this.catalog,
    this.snapshot,
  });
  final bool catalogReady;
  final String planCode;
  final BillingCatalogSnapshot? catalog;
  final EntitlementSnapshot? snapshot;
  @override
  bool get isAccountPlanBillingEnabled => false;
  @override
  EntitlementSnapshot get entitlement =>
      snapshot ??
      EntitlementSnapshot.fromJson({
        'plan_code': planCode,
        'status': 'active',
      }, fallbackUserId: 'test');
  @override
  BillingCatalogSnapshot? get billingCatalog =>
      catalog ??
      (catalogReady
          ? BillingCatalogSnapshot.localDefaults(requestedByUserId: 'test')
          : null);
  @override
  Future<void> refresh({bool force = false}) async {}
  @override
  Future<void> refreshFeatureFlags({bool force = false}) async {}
}

class TestAccountIap extends IapService {
  TestAccountIap({this.storeProducts = const {}});
  final Map<String, ProductDetails> storeProducts;
  int initializeCalls = 0;
  @override
  ProductDetails? findProductById(String productId) => storeProducts[productId];
  @override
  Future<void> initialize() async {
    initializeCalls++;
  }
}

Future<void> host(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(800, 600),
  double scale = 1,
  bool reduced = true,
  bool contrast = false,
  TestAuth? auth,
  TestAppUser? appUser,
  GlobalKey? captureKey,
  TargetPlatform? platform,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final a = auth ?? TestAuth();
  final u = appUser ?? TestAppUser(a);
  final e = TestEntitlement();
  final i = TestAccountIap();
  final locale = LocaleProvider();
  addTearDown(() {
    a.dispose();
    u.dispose();
    e.dispose();
    i.dispose();
    locale.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: a),
        ChangeNotifierProvider<AppUserService>.value(value: u),
        ChangeNotifierProvider<EntitlementService>.value(value: e),
        ChangeNotifierProvider<IapService>.value(value: i),
        ChangeNotifierProvider<LocaleProvider>.value(value: locale),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(
          platform: platform,
          textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Pretendard'),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reduced,
            highContrast: contrast,
          ),
          child: captureKey == null
              ? child!
              : RepaintBoundary(key: captureKey, child: child!),
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Finder planCard(String plan) => find
    .byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_PlanListRow',
    )
    .filterByPlan(plan);

extension on Finder {
  Finder filterByPlan(String plan) => find.ancestor(
    of: find.text(plan == 'starter' ? 'Starter' : 'Producer'),
    matching: this,
  );
}

Future<void> selectBilling(
  WidgetTester tester,
  String plan,
  bool yearly,
) async {
  final toggle = find.byKey(
    ValueKey('billing_${yearly ? 'yearly' : 'monthly'}'),
  );
  // Some cards begin offscreen in the horizontal rail.
  await Scrollable.ensureVisible(tester.element(toggle), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(toggle);
  await tester.pumpAndSettle();
  // Reveal the whole card, rather than centering one half of its billing pill.
  final card = planCard(plan);
  final rect = tester.getRect(card);
  if (rect.left < 0 ||
      rect.right >
          tester.view.physicalSize.width / tester.view.devicePixelRatio) {
    final rail = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    final controller = tester.widget<SingleChildScrollView>(rail).controller!;
    final index = plan == 'starter' ? 1 : 2;
    controller.jumpTo(
      (index * (rect.width + 10)).clamp(
        0.0,
        controller.position.maxScrollExtent,
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final platform in ['ios', 'android', 'macos', 'windows']) {
    testWidgets(
      'annual plan actions select both individual products on $platform',
      (tester) async {
        final provider = platform == 'ios'
            ? BillingProvider.apple
            : platform == 'android'
            ? BillingProvider.google
            : BillingProvider.paddle;
        final defaults = BillingCatalogSnapshot.localDefaults(
          requestedByUserId: 'test',
        );
        final catalog = BillingCatalogSnapshot.fromJson({
          ...defaults.toJson(),
          'products': [
            ...defaults.products.map((product) => product.toJson()),
            {
              'code': 'studio_yearly',
              'plan_code': 'studio',
              'type': 'subscription',
              'billing_interval': 'yearly',
              'enabled': true,
              'platforms': ['web'],
              'management_channel': 'web',
            },
          ],
        });
        final entitlement = TestEntitlement(catalog: catalog);
        final iap = TestAccountIap(
          storeProducts: {
            for (final plan in ['starter', 'producer'])
              'mixroom_${plan}_yearly${platform == 'ios' ? '_apple' : ''}':
                  buildProductDetails(
                    id: 'mixroom_${plan}_yearly${platform == 'ios' ? '_apple' : ''}',
                    rawPrice: plan == 'starter' ? 54 : 214.99,
                  ),
          },
        );
        addTearDown(entitlement.dispose);
        addTearDown(iap.dispose);
        final selected = <String>[];
        await host(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: AccountSubscriptionSurface(
                entitlementService: entitlement,
                iapService: iap,
                aiUsageStatus: null,
                isAiUsageLoading: false,
                platformKey: ['macos', 'windows'].contains(platform)
                    ? 'web'
                    : platform,
                regionCode: 'KR',
                platformProvider: provider,
                isActionBusy: false,
                inlineMessage: null,
                onRefresh: () {},
                onManageSubscription: ({provider, managementChannel}) {},
                onRestorePurchases: () {},
                onContactSupport: () {},
                onSelectProduct: (product) => selected.add(product.code),
              ),
            ),
          ),
        );
        final cards = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_PlanListRow',
        );
        for (final plan in ['starter', 'producer']) {
          await selectBilling(tester, plan, true);
          final price = ['macos', 'windows'].contains(platform)
              ? (plan == 'starter' ? '₩71,000/yr' : '₩310,000/yr')
              : (plan == 'starter' ? '\$54.00' : '\$214.99');
          expect(
            find.descendant(of: planCard(plan), matching: find.text(price)),
            findsOneWidget,
          );
          final action = find.descendant(
            of: planCard(plan),
            matching: find.byType(AccountGlassAction),
          );
          tester.widget<AccountGlassAction>(action).onPressed!();
        }
        expect(selected, ['starter_yearly', 'producer_yearly']);
        if (platform == 'ios' || platform == 'android') {
          expect(iap.initializeCalls, greaterThan(0));
        }
        expect(
          find.descendant(
            of: cards,
            matching: find.textContaining('1,490,000'),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final platform in ['ios', 'android']) {
    testWidgets('storefront prices override web prices on $platform', (
      tester,
    ) async {
      final entitlement = TestEntitlement(catalogReady: true);
      final prices = <String, String>{
        'starter_monthly': '₩6,900',
        'starter_yearly': '₩72,000',
        'producer_monthly': '₩29,500',
        'producer_yearly': '₩315,000',
      };
      final iap = TestAccountIap(
        storeProducts: {
          for (final entry in prices.entries)
            'mixroom_${entry.key}${platform == 'ios' && entry.key.endsWith('yearly') ? '_apple' : ''}':
                ProductDetails(
                  id: 'mixroom_${entry.key}${platform == 'ios' && entry.key.endsWith('yearly') ? '_apple' : ''}',
                  title: entry.key,
                  description: entry.key,
                  price: entry.value,
                  rawPrice: 1,
                  currencyCode: 'KRW',
                ),
        },
      );
      addTearDown(entitlement.dispose);
      addTearDown(iap.dispose);
      await host(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: AccountSubscriptionSurface(
              entitlementService: entitlement,
              iapService: iap,
              aiUsageStatus: null,
              isAiUsageLoading: false,
              platformKey: platform,
              regionCode: 'US', // Store currency wins over the UI's region and language.
              platformProvider: platform == 'ios'
                  ? BillingProvider.apple
                  : BillingProvider.google,
              isActionBusy: false,
              inlineMessage: null,
              onRefresh: () {},
              onManageSubscription: ({provider, managementChannel}) {},
              onRestorePurchases: () {},
              onContactSupport: () {},
              onSelectProduct: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('₩6,900'), findsOneWidget);
      expect(find.text('₩29,500'), findsOneWidget);
      expect(find.text('₩72,000'), findsNothing);
      for (final plan in ['starter', 'producer']) {
        await selectBilling(tester, plan, true);
        expect(
          find.descendant(
            of: planCard(plan),
            matching: find.text(prices['${plan}_yearly']!),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: planCard(plan),
            matching: find.text(prices['${plan}_monthly']!),
          ),
          findsNothing,
        );
      }
      expect(find.textContaining('310,000'), findsNothing);
      expect(find.textContaining('71,000'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'missing store prices never display web estimates on $platform',
      (tester) async {
        final entitlement = TestEntitlement(catalogReady: true);
        final iap = TestAccountIap();
        addTearDown(entitlement.dispose);
        addTearDown(iap.dispose);
        await host(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: AccountSubscriptionSurface(
                entitlementService: entitlement,
                iapService: iap,
                aiUsageStatus: null,
                isAiUsageLoading: false,
                platformKey: platform,
                regionCode: 'KR',
                platformProvider: platform == 'ios'
                    ? BillingProvider.apple
                    : BillingProvider.google,
                isActionBusy: false,
                inlineMessage: null,
                onRefresh: () {},
                onManageSubscription: ({provider, managementChannel}) {},
                onRestorePurchases: () {},
                onContactSupport: () {},
                onSelectProduct: (_) =>
                    fail('Store purchase must wait for its price'),
              ),
            ),
          ),
        );
        expect(find.text('See pricing'), findsNWidgets(2));
        for (final estimate in ['6,600', '29,000', '71,000', '310,000']) {
          expect(find.textContaining(estimate), findsNothing);
        }
        for (final plan in ['starter', 'producer']) {
          await selectBilling(tester, plan, true);
          final action = find.descendant(
            of: planCard(plan),
            matching: find.byType(AccountGlassAction),
          );
          expect(tester.widget<AccountGlassAction>(action).onPressed, isNull);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'monthly subscriber can select annual billing within the same tier',
    (tester) async {
      final entitlement = TestEntitlement(
        catalogReady: true,
        snapshot: buildPaidEntitlement(
          planCode: 'starter',
          productCode: 'starter_monthly',
        ),
      );
      final iap = TestAccountIap(
        storeProducts: {
          'mixroom_starter_yearly_apple': buildProductDetails(
            id: 'mixroom_starter_yearly_apple',
            rawPrice: 54,
          ),
        },
      );
      addTearDown(entitlement.dispose);
      addTearDown(iap.dispose);
      String? selected;
      await host(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: AccountSubscriptionSurface(
              entitlementService: entitlement,
              iapService: iap,
              aiUsageStatus: null,
              isAiUsageLoading: false,
              platformKey: 'ios',
              regionCode: 'US',
              platformProvider: BillingProvider.apple,
              isActionBusy: false,
              inlineMessage: null,
              onRefresh: () {},
              onManageSubscription: ({provider, managementChannel}) {},
              onRestorePurchases: () {},
              onContactSupport: () {},
              onSelectProduct: (product) => selected = product.code,
            ),
          ),
        ),
      );
      await selectBilling(tester, 'starter', true);
      final action = find.descendant(
        of: planCard('starter'),
        matching: find.byType(AccountGlassAction),
      );
      tester.widget<AccountGlassAction>(action).onPressed!();
      expect(selected, 'starter_yearly');
      expect(tester.takeException(), isNull);
    },
  );

  for (final configuration in [
    (const Size(390, 844), 1.0),
    (const Size(1194, 834), 1.0),
    (const Size(390, 844), 2.0),
    (const Size(1194, 834), 2.0),
  ]) {
    final (size, scale) = configuration;
    testWidgets(
      'home billing controls preserve selection and fit $size at text scale $scale',
      (tester) async {
        final entitlement = TestEntitlement(catalogReady: true);
        final iap = TestAccountIap();
        addTearDown(entitlement.dispose);
        addTearDown(iap.dispose);
        BillingProductDefinition? selected;
        final captureKey = GlobalKey();
        await host(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: AccountPlansCarousel(
                entitlementService: entitlement,
                iapService: iap,
                platformKey: 'web',
                regionCode: 'US',
                platformProvider: BillingProvider.paddle,
                onOpenAccountPlans: () =>
                    fail('Must preserve the chosen product'),
                onSelectProduct: (product) => selected = product,
              ),
            ),
          ),
          size: size,
          scale: scale,
          reduced: false,
          captureKey: captureKey,
        );
        expect(find.byKey(const ValueKey('billing_free_yearly')), findsNothing);
        expect(
          find.byKey(const ValueKey('billing_studio_yearly')),
          findsNothing,
        );
        expect(find.text('Save 10%'), findsOneWidget);
        expect(find.byKey(const ValueKey('billing_yearly')), findsOneWidget);
        expect(find.byKey(const ValueKey('billing_monthly')), findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('billing_yearly'))),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        final togglePosition = tester.getTopLeft(
          find.byKey(const ValueKey('billing_yearly')),
        );
        await selectBilling(tester, 'starter', true);
        expect(
          find.descendant(
            of: planCard('producer'),
            matching: find.text(r'$214.99/yr'),
          ),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('billing_yearly'))),
          togglePosition,
        );
        for (final plan in ['starter', 'producer']) {
          final price = find.descendant(
            of: planCard(plan),
            matching: find.byType(AnimatedSwitcher),
          );
          final title = find.descendant(
            of: planCard(plan),
            matching: find.text(plan == 'starter' ? 'Starter' : 'Producer'),
          );
          final priceText = find.descendant(
            of: price,
            matching: find.byType(Text),
          );
          expect(
            tester.getTopLeft(priceText).dx,
            closeTo(tester.getTopLeft(title).dx, 0.1),
          );
        }
        var action = find.descendant(
          of: planCard('starter'),
          matching: find.byType(AccountGlassAction),
        );
        tester.widget<AccountGlassAction>(action).onPressed!();
        expect(selected?.code, 'starter_yearly');
        await selectBilling(tester, 'starter', false);
        tester.widget<AccountGlassAction>(action).onPressed!();
        expect(selected?.code, 'starter_monthly');
        await selectBilling(tester, 'starter', true);
        expect(tester.takeException(), isNull);
        final boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final picture = await boundary.toImage();
          final bytes = await picture.toByteData(
            format: ui.ImageByteFormat.png,
          );
          await File(
            '/private/tmp/pro97-plans-${size.width.toInt()}-${scale.toInt()}x.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          picture.dispose();
        });
      },
    );
  }

  testWidgets(
    'home annual product opens with matching interval and storefront focus',
    (tester) async {
      final entitlement = TestEntitlement(catalogReady: true);
      final iap = TestAccountIap();
      addTearDown(entitlement.dispose);
      addTearDown(iap.dispose);
      await host(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: AccountSubscriptionSurface(
              initialProductCode: 'producer_yearly',
              entitlementService: entitlement,
              iapService: iap,
              aiUsageStatus: null,
              isAiUsageLoading: false,
              platformKey: 'web',
              regionCode: 'US',
              platformProvider: BillingProvider.paddle,
              isActionBusy: false,
              inlineMessage: null,
              onRefresh: () {},
              onManageSubscription: ({provider, managementChannel}) {},
              onRestorePurchases: () {},
              onContactSupport: () {},
              onSelectProduct: (_) {},
            ),
          ),
        ),
      );
      expect(
        find.descendant(
          of: planCard('producer'),
          matching: find.text(r'$214.99/yr'),
        ),
        findsOneWidget,
      );
      final scroll = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      expect(
        tester.widget<SingleChildScrollView>(scroll).controller!.offset,
        greaterThan(0),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Account header and language menu preserve native upper-edge clicks',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      await host(
        tester,
        const AccountScreen(showTopBar: false),
        size: const Size(1180, 720),
        platform: TargetPlatform.macOS,
      );
      bool protected(Offset point) => [
        for (final item
            in calls
                    .lastWhere((call) => call.method == 'dragExclusions')
                    .arguments
                as List)
          Rect.fromLTWH(item['x'], item['y'], item['width'], item['height']),
      ].any((rect) => rect.inflate(2).contains(point));
      final menuFinder = find.byType(GlassMenu);
      final bounds = tester.getRect(menuFinder);
      expect(bounds.size, const Size(48, 48));
      expect(bounds.top, lessThan(34));
      expect(protected(Offset(bounds.center.dx, bounds.top + 1)), isTrue);
      expect(protected(Offset(bounds.center.dx, 4)), isFalse);
      await tester.tapAt(Offset(bounds.center.dx, bounds.top + 1));
      await tester.pumpAndSettle();
      expect(tester.widget<GlassMenu>(menuFinder).controller!.isOpen, isTrue);
      final item = tester.getRect(find.byType(GlassMenuItem).first);
      if (item.top < 34) {
        expect(protected(Offset(item.center.dx, item.top + 1)), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.widget<GlassMenu>(menuFinder).controller!.isOpen, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'Account language menu escapes and reopens; reduced motion $reduced',
      (tester) async {
        await host(
          tester,
          const AccountScreen(showTopBar: false),
          reduced: reduced,
        );
        final menuFinder = find.byType(GlassMenu);
        expect(menuFinder, findsOneWidget);
        final menu = tester.widget<GlassMenu>(menuFinder);
        expect(menu.menuWidth, 204);
        expect(menu.menuBorderRadius, 24);
        expect(menu.stretch, reduced ? 0 : 0.5);
        expect(menu.interactionScale, reduced ? 1 : 1.02);
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(menu.controller!.isOpen, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu.controller!.isOpen, isFalse);
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(menu.controller!.isOpen, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu.controller!.isOpen, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('reduced motion account reselect returns to top immediately', (
    tester,
  ) async {
    var signal = 0;
    late StateSetter update;
    await host(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return AccountScreen(showTopBar: false, scrollToTopSignal: signal);
        },
      ),
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(position.pixels, greaterThan(0));
    update(() => signal++);
    await tester.pump();
    expect(position.pixels, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reduced motion plan keyboard navigation jumps without exception',
    (tester) async {
      final entitlement = TestEntitlement(
        catalog: BillingCatalogSnapshot.localDefaults(
          requestedByUserId: 'test',
        ),
      );
      final iap = TestAccountIap();
      addTearDown(entitlement.dispose);
      addTearDown(iap.dispose);
      await host(
        tester,
        Scaffold(
          body: SizedBox(
            width: 350,
            child: AccountPlansCarousel(
              entitlementService: entitlement,
              iapService: iap,
              platformKey: 'macos',
              regionCode: 'US',
              platformProvider: BillingProvider.paddle,
              onOpenAccountPlans: () {},
            ),
          ),
        ),
      );
      final scroll = find.descendant(
        of: find.byType(AccountPlansCarousel),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scroll.first).position;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('music profile opens and selects using keyboard activation', (
    tester,
  ) async {
    await host(tester, const AccountScreen(showTopBar: false));
    final pencil = find
        .byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() == 'MixroomShellRoundButton',
        )
        .at(1);
    await tester.tap(pencil);
    await tester.pump();
    final value = find.text('Music enthusiast');
    await tester.ensureVisible(value);
    Focus.of(tester.element(value)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final producer = find.text('Producer');
    expect(producer, findsOneWidget);
    Focus.of(tester.element(producer)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Producer'), findsOneWidget);
    expect(find.text('Music enthusiast'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plan captions omit duplicate terms and retain distinct prices', (
    tester,
  ) async {
    final defaults = BillingCatalogSnapshot.localDefaults(
      requestedByUserId: 'test',
    );
    final iap = IapService();
    addTearDown(iap.dispose);
    for (final includeAlternativePrice in [false, true]) {
      final catalog = BillingCatalogSnapshot.fromJson({
        ...defaults.toJson(),
        'plans': defaults.plans
            .where((plan) => plan.code == 'education')
            .map((plan) => plan.toJson())
            .toList(),
        'products': [
          for (var i = 0; i < (includeAlternativePrice ? 3 : 2); i++)
            {
              'code': 'education_variant_$i',
              'plan_code': 'education',
              'billing_interval': 'monthly',
              'rank': i,
              'management_channel': 'admin',
              'price_display': i == 2 ? '\$199/mo' : 'Contact sales',
              'platforms': ['macos'],
            },
        ],
      });
      final entitlement = TestEntitlement(catalog: catalog);
      addTearDown(entitlement.dispose);
      await host(
        tester,
        Scaffold(
          body: AccountPlansCarousel(
            entitlementService: entitlement,
            iapService: iap,
            platformKey: 'macos',
            regionCode: 'US',
            platformProvider: BillingProvider.paddle,
            onOpenAccountPlans: () {},
          ),
        ),
        size: const Size(1180, 720),
      );
      expect(find.text('Monthly · Monthly Contact sales'), findsNothing);
      expect(
        find.text(
          includeAlternativePrice ? 'Monthly · Monthly \$199/mo' : 'Monthly',
        ),
        findsOneWidget,
      );
      expect(catalog.products.length, includeAlternativePrice ? 3 : 2);
      expect(tester.takeException(), isNull);
    }
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    InAppPurchase.instance;
    debugDefaultTargetPlatformOverride = null;
    InAppPurchasePlatform.instance = FakeIapPlatform();
    final fonts = FontLoader('Pretendard')
      ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
      ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
    await fonts.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets('surface uses Standard default optics and editing tint', (
    tester,
  ) async {
    await host(
      tester,
      Scaffold(
        body: AccountGlassSurface(editing: true, child: const Text('Profile')),
      ),
    );
    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(glass.quality, GlassQuality.standard);
    expect(glass.settings!.glassColor, kAccountGlassEditingTint);
    expect(glass.settings!.blur, const LiquidGlassSettings().blur);
    expect(glass.settings!.thickness, const LiquidGlassSettings().thickness);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('bright edit cards keep editable and read-only fields legible', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'Dev Testo');
    addTearDown(controller.dispose);
    Future<void> render(bool edit) => host(
      tester,
      Scaffold(
        body: AccountGlassSurface(
          editing: edit,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AccountProfileField(
                label: 'Name',
                value: 'Dev Testo',
                controller: controller,
                editing: edit,
              ),
              const AccountGlassDivider(),
              const AccountProfileField(label: 'Joined', value: '2026.04.03'),
            ],
          ),
        ),
      ),
    );
    await render(true);
    expect(
      tester.widget<Text>(find.text('Joined')).style!.color,
      const Color(0xFF102C44).withValues(alpha: 0.82),
    );
    expect(
      tester.widget<Text>(find.text('2026.04.03')).style!.color,
      const Color(0xFF102C44),
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).style.color,
      const Color(0xFF102C44),
    );
    await render(false);
    expect(
      tester.widget<Text>(find.text('2026.04.03')).style!.color,
      kAccountGlassText,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('field baseline stays aligned between read and edit; bio grows', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'Dev Testo');
    addTearDown(controller.dispose);
    Future<void> field(bool edit) => host(
      tester,
      Scaffold(
        body: SizedBox(
          width: 348,
          child: AccountProfileField(
            label: 'Name',
            value: 'Dev Testo',
            controller: controller,
            editing: edit,
          ),
        ),
      ),
    );
    await field(false);
    final read = tester.getTopLeft(find.text('Dev Testo'));
    await field(true);
    final edit = tester.getTopLeft(find.byType(EditableText));
    expect(edit.dx, read.dx);
    expect((edit.dy - read.dy).abs(), lessThan(1));
    await host(
      tester,
      Scaffold(
        body: SizedBox(
          width: 348,
          child: AccountProfileField(
            label: 'Bio',
            value: '',
            controller: controller,
            editing: true,
            maxLength: 160,
          ),
        ),
      ),
      scale: 2,
    );
    await tester.enterText(
      find.byType(TextField),
      'First line\nSecond line\nThird line',
    );
    await tester.pump();
    expect(
      tester.getSize(find.byType(AccountProfileField)).height,
      greaterThan(100),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'actions preserve disabled state, tint, focus and reduced motion',
    (tester) async {
      var calls = 0;
      await host(
        tester,
        Scaffold(
          body: Column(
            children: [
              AccountGlassAction(
                onPressed: null,
                primary: true,
                child: const Text('Save'),
              ),
              AccountGlassAction(
                onPressed: () => calls++,
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      );
      final buttons = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .toList();
      expect(buttons.first.enabled, isFalse);
      expect(buttons.last.interactionScale, 1);
      expect(buttons.last.stretch, 0);
      expect(
        tester.getSize(find.byType(AccountGlassAction).first).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text('Save'));
      expect(calls, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, 1);
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(800, 600),
    const Size(1194, 834),
    const Size(1440, 900),
  ]) {
    testWidgets('Account fits $size at 200% text', (tester) async {
      await host(
        tester,
        const AccountScreen(showTopBar: false),
        size: size,
        scale: 2,
        contrast: true,
      );
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byKey(const ValueKey('account-page-scroll')),
        const Offset(0, -600),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('profile edit saves and respects remote edit restrictions', (
    tester,
  ) async {
    final auth = TestAuth();
    final user = TestAppUser(auth);
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      auth: auth,
      appUser: user,
    );
    final pencil = find
        .byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
        )
        .at(1);
    await tester.tap(pencil);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TextField), findsNWidgets(3));
    await tester.enterText(find.byType(TextField).at(1), 'Updated name');
    await tester.scrollUntilVisible(
      find.text('Done'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(user.saves, 1);
    expect(find.byType(TextField), findsNothing);
  });
  testWidgets('password visibility keeps controller and 44px target', (
    tester,
  ) async {
    final c = TextEditingController(text: 'secret');
    addTearDown(c.dispose);
    var hidden = true;
    await host(
      tester,
      Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => AccountPasswordField(
            label: 'Password',
            hint: 'Enter password',
            controller: c,
            obscureText: hidden,
            visibilityLabel: hidden ? 'Show password' : 'Hide password',
            onToggleVisibility: () => setState(() => hidden = !hidden),
          ),
        ),
      ),
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    expect(tester.getSize(find.byType(IconButton)), const Size(44, 44));
    await tester.tap(controlWithLabel('Show password'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isFalse,
    );
    expect(c.text, 'secret');
  });
  testWidgets(
    'empty plan loading and populated plan selection retain callbacks',
    (tester) async {
      final e = TestEntitlement(catalogReady: true);
      final i = IapService();
      addTearDown(e.dispose);
      addTearDown(i.dispose);
      var selected = 0;
      await host(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: AccountSubscriptionSurface(
              entitlementService: e,
              iapService: i,
              aiUsageStatus: null,
              isAiUsageLoading: true,
              platformKey: 'macos',
              regionCode: 'US',
              platformProvider: BillingProvider.paddle,
              isActionBusy: false,
              inlineMessage: 'Could not refresh. Try again.',
              onRefresh: () {},
              onManageSubscription: ({provider, managementChannel}) {},
              onRestorePurchases: () {},
              onContactSupport: () {},
              onSelectProduct: (_) => selected++,
            ),
          ),
        ),
        size: const Size(390, 844),
        scale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Could not refresh. Try again.'), findsOneWidget);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -900),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      final planActions = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_PlanListRow',
        ),
        matching: find.byType(AccountGlassAction),
      );
      final action = tester
          .widgetList<AccountGlassAction>(planActions)
          .firstWhere((w) => w.onPressed != null);
      action.onPressed!();
      expect(selected, 1);
    },
  );
  testWidgets(
    'delete account cancellation retains false result and neutral outer glass',
    (tester) async {
      bool? result;
      await host(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDeleteAccountSheet(
                  context,
                  auth: context.read<AuthService>(),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
        size: const Size(390, 844),
        scale: 2,
      );
      await tester.tap(find.text('Open'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Cancel'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(result, isFalse);
    },
  );
  testWidgets('privacy groups fit large text and preserve native switches', (
    tester,
  ) async {
    await host(
      tester,
      const LegalPrivacyCenterScreen(),
      size: const Size(390, 844),
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
  });

  testWidgets('remote restrictions leave only name editable', (tester) async {
    final auth = TestAuth();
    final user = TestAppUser(auth, editable: false);
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      auth: auth,
      appUser: user,
    );
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
          )
          .at(1),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Dev Testo',
    );
  });

  testWidgets('settings toggle persists; large text stays readable', (
    tester,
  ) async {
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      size: const Size(390, 844),
      scale: 2,
    );
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Version History'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byType(Switch).first);
    await tester.pump(const Duration(milliseconds: 600));
    expect(await ProjectVersionPreferences.isEnabled(), isTrue);
    expect(find.text('Show me how'), findsOneWidget);
    final aiUiGuideSwitch = find.byKey(
      const ValueKey<String>('ai_ui_guide_setting'),
    );
    expect(tester.widget<Switch>(aiUiGuideSwitch).value, isTrue);
    await tester.ensureVisible(aiUiGuideSwitch);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(aiUiGuideSwitch);
    await tester.pump(const Duration(milliseconds: 600));
    expect(await AiUiGuidePreferences.isEnabled(), isFalse);
    await AiUiGuidePreferences.setEnabled(true);
  });

  testWidgets('password sheet remains usable with keyboard', (tester) async {
    final auth = TestAuth();
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      size: const Size(390, 844),
      auth: auth,
    );
    await tester.scrollUntilVisible(
      find.text('Change'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Change'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TextField), findsNWidgets(3));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(0), 'Previous!123');
    await tester.enterText(find.byType(TextField).at(1), 'Different!123');
    await tester.enterText(find.byType(TextField).at(2), 'Different!123');
    await tester.pump();
    final scroll = find
        .ancestor(
          of: find.text('Update Password'),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Update Password'),
      200,
      scrollable: scroll,
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Update Password'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(auth.passwordUpdates, 1);
  });

  testWidgets('render actual account read and edit states for visual review', (
    tester,
  ) async {
    final key = GlobalKey();
    await host(
      tester,
      RepaintBoundary(key: key, child: const AccountScreen(showTopBar: false)),
      size: const Size(402, 874),
      reduced: false,
    );
    Future<void> capture(String name) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final picture = await boundary.toImage(pixelRatio: 2);
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        await File('/private/tmp/account-$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        picture.dispose();
      });
    }

    await capture('profile-read');
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
          )
          .at(1),
    );
    await capture('profile-edit');
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage retains actual percentages and reset dates', (
    tester,
  ) async {
    final e = TestEntitlement(catalogReady: true, planCode: 'producer'),
        i = IapService();
    addTearDown(e.dispose);
    addTearDown(i.dispose);
    const daily = AiPromptRateLimitWindow(
      used: 3,
      limit: 100,
      remaining: 97,
      resetsAt: null,
    );
    const weekly = AiPromptRateLimitWindow(
      used: 51,
      limit: 100,
      remaining: 49,
      resetsAt: null,
    );
    const usage = AiPromptRateLimitStatus(
      daily: daily,
      weekly: weekly,
      extraPromptBank: AiPromptBankStatus(remaining: 0, consumedFirst: true),
      canSubmit: true,
      blockedBy: '',
    );
    final key = GlobalKey();
    await host(
      tester,
      RepaintBoundary(
        key: key,
        child: Scaffold(
          body: SingleChildScrollView(
            child: AccountSubscriptionSurface(
              entitlementService: e,
              iapService: i,
              aiUsageStatus: usage,
              isAiUsageLoading: false,
              platformKey: 'macos',
              regionCode: 'US',
              platformProvider: BillingProvider.paddle,
              isActionBusy: false,
              inlineMessage: null,
              onRefresh: () {},
              onManageSubscription: ({provider, managementChannel}) {},
              onRestorePurchases: () {},
              onContactSupport: () {},
              onSelectProduct: (_) {},
            ),
          ),
        ),
      ),
      size: const Size(402, 874),
    );
    expect(find.textContaining('97%'), findsOneWidget);
    expect(find.textContaining('49%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final picture = await boundary.toImage(pixelRatio: 2);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      await File('/private/tmp/account-subscription.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      picture.dispose();
    });
  });

  testWidgets(
    'profile music menu keeps selection, unset, and dismissal behavior',
    (tester) async {
      await host(tester, const AccountScreen(showTopBar: false));
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
            )
            .at(1),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final field = find.byWidgetPredicate(
        (w) => w is AccountProfileField && w.label == 'Using Mixroom for',
      );
      await tester.ensureVisible(field);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(ListTile), findsWidgets);
      // The 50%-white menu overlays the bright editing card: keep its
      // foreground readable without changing the verified menu material.
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
        expect((tile.title! as Text).style!.color, kAccountEditingInk);
        if (tile.trailing case final Icon check) {
          expect(check.color, kAccountEditingInk);
        }
      }
      await tester.tap(find.text('Not set').last);
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.widget<AccountProfileField>(field).value,
        isNot('Music enthusiast'),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.widget<AccountProfileField>(field).value,
        isNot('Music enthusiast'),
      );
      expect(find.byType(ListTile), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('invalid passwords do not call update service', (tester) async {
    final auth = TestAuth();
    await host(tester, const AccountScreen(showTopBar: false), auth: auth);
    await tester.scrollUntilVisible(
      find.text('Change'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Change'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final submit = find.text('Update Password');
    await tester.ensureVisible(submit);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(submit);
    await tester.pump();
    expect(auth.passwordUpdates, 0);
    expect(find.text('Please enter your current password.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Previous!123');
    await tester.enterText(find.byType(TextField).at(1), 'Different!123');
    await tester.enterText(find.byType(TextField).at(2), 'Mismatch!123');
    await tester.ensureVisible(submit);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(auth.passwordUpdates, 0);
    expect(find.text('Passwords do not match.'), findsOneWidget);
  });

  testWidgets(
    'privacy controls include explicit default-off comment training',
    (tester) async {
      await host(
        tester,
        const LegalPrivacyCenterScreen(),
        size: const Size(800, 3000),
      );
      expect(find.byType(Switch), findsNWidgets(5));
      final commentTraining = find.ancestor(
        of: find.text('Share my comments for AI training'),
        matching: find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_ToggleItem',
        ),
      );
      final commentSwitch = find.descendant(
        of: commentTraining,
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(commentSwitch).value, isFalse);
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.onChanged, isNotNull);
      }
    },
  );

  for (final size in [const Size(402, 874), const Size(800, 600)]) {
    testWidgets('visual audit Account sections and auxiliary panels $size', (
      tester,
    ) async {
      final key = GlobalKey();
      await host(
        tester,
        const AccountScreen(showTopBar: false),
        size: size,
        captureKey: key,
        reduced: false,
      );
      Future<void> capture(String state) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: state);
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final picture = await boundary.toImage();
          final bytes = await picture.toByteData(
            format: ui.ImageByteFormat.png,
          );
          await File(
            '/private/tmp/account-audit-${size.width.toInt()}-$state.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          picture.dispose();
        });
      }

      final scroll = find.byType(Scrollable).first;
      await capture('profile');
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
            )
            .first,
      );
      await capture('settings');
      Navigator.of(tester.element(find.byType(Switch).first)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.scrollUntilVisible(
        find.text('Sign-In Methods'),
        200,
        scrollable: scroll,
      );
      await capture('security');
      for (final divider in find.byType(AccountGlassDivider).evaluate()) {
        expect(
          (divider.findRenderObject()! as RenderBox).size.width,
          greaterThan(100),
        );
      }
      await tester.scrollUntilVisible(
        find.text('Change'),
        200,
        scrollable: scroll,
      );
      await tester.tap(find.text('Change'));
      await capture('password');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await capture('password-keyboard');
      tester.view.resetViewInsets();
      Navigator.of(tester.element(find.byType(TextField).first)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.scrollUntilVisible(
        find.text('Help & Privacy'),
        200,
        scrollable: scroll,
      );
      await capture('help');
      final feedback = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_FeedbackEntryCard',
        ),
        matching: find.byType(AccountGlassAction),
      );
      await tester.ensureVisible(feedback);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(feedback);
      await capture('feedback');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await capture('feedback-keyboard');
      tester.view.resetViewInsets();
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.drag(
        find.byKey(const ValueKey('account-page-scroll')),
        const Offset(0, -1000),
      );
      await capture('footer');
    });
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'desktop Account keeps logout reachable after trackpad overscroll $platform',
      (tester) async {
        final auth = TestAuth();
        await host(
          tester,
          const AccountScreen(showTopBar: false),
          platform: platform,
          auth: auth,
        );
        final list = find.byKey(const ValueKey('account-page-scroll'));
        expect(
          tester.widget<SingleChildScrollView>(list).physics,
          isA<ClampingScrollPhysics>(),
        );
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        await tester.scrollUntilVisible(
          find.text('Log Out'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump(const Duration(seconds: 2));
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        final location = tester.getCenter(list);
        final trackpad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await trackpad.panZoomStart(location);
        for (var step = 1; step <= 40; step++) {
          await trackpad.panZoomUpdate(
            location,
            pan: Offset(0, -step * 25.0),
            timeStamp: Duration(milliseconds: step * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
          expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
        }
        await trackpad.panZoomEnd(timeStamp: const Duration(milliseconds: 656));
        await tester.pump(const Duration(seconds: 2));
        expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
        // Service-driven rebuilds must not reset the page to an earlier position.
        auth.notifyListeners();
        await tester.pump();
        expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
        final logout = find.text('Log Out');
        expect(logout.hitTestable(), findsOneWidget);
        final rect = tester.getRect(logout);
        expect(rect.bottom, lessThan(600));
        await tester.fling(list, const Offset(0, -2000), 5000);
        await tester.pump(const Duration(seconds: 2));
        expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
        expect(logout.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final showTopBar in [false, true]) {
    testWidgets(
      'logout is immediate with device-only work; top bar=$showTopBar',
      (tester) async {
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('account-logout-'),
        ))!;
        ProjectManager.setRootDirectoryForTesting(root);
        final auth = TestAuth();
        ProjectManager.bindLibraryAccount(() => auth.signedInUser.userId);
        addTearDown(() async {
          ProjectManager.cloudProjectSyncInFlight.value = {};
          ProjectManager.setRootDirectoryForTesting(null);
          await root.delete(recursive: true);
        });
        final project = (await tester.runAsync(
          () => ProjectManager.createNewProjectDir(name: 'Device song'),
        ))!;
        ProjectManager.cloudProjectSyncInFlight.value = {'pending-cloud-save'};
        await host(tester, AccountScreen(showTopBar: showTopBar), auth: auth);
        if (!showTopBar) {
          await tester.scrollUntilVisible(
            find.text('Log Out'),
            250,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.tap(find.text('Log Out'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(auth.signOutCalls, 1);
        expect(find.text('Some changes are only on this device'), findsNothing);
        expect(find.text('Changes haven’t synced yet'), findsNothing);
        expect(find.text('Stay signed in'), findsNothing);
        expect(File('${project.path}/project.json').existsSync(), true);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Account scroll extent stays stable from top to bottom', (
    tester,
  ) async {
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      platform: TargetPlatform.macOS,
    );
    final scroll = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scroll).position;
    final extent = position.maxScrollExtent;
    expect(extent, greaterThan(0));
    for (var step = 0; step < 12; step++) {
      await tester.drag(scroll, const Offset(0, -180));
      await tester.pump(const Duration(milliseconds: 400));
      expect(position.maxScrollExtent, closeTo(extent, 0.01));
    }
    expect(find.text('Log Out').hitTestable(), findsOneWidget);
  });

  testWidgets('Account preserves mobile bounce and clamps desktop Settings', (
    tester,
  ) async {
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      platform: TargetPlatform.iOS,
    );
    expect(
      tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('account-page-scroll')),
          )
          .physics,
      isA<BouncingScrollPhysics>(),
    );
    await host(
      tester,
      const AccountScreen(showTopBar: false),
      platform: TargetPlatform.macOS,
    );
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'MixroomShellRoundButton',
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      tester.widget<ListView>(find.byType(ListView).last).physics,
      isA<ClampingScrollPhysics>(),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('visual audit privacy controls and deletion safeguards', (
    tester,
  ) async {
    final key = GlobalKey();
    final auth = TestAuth();
    await host(
      tester,
      const LegalPrivacyCenterScreen(),
      size: const Size(402, 874),
      auth: auth,
      captureKey: key,
    );
    Future<void> capture(String state) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final picture = await boundary.toImage();
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        await File('/private/tmp/account-audit-$state.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        picture.dispose();
      });
    }

    await capture('legal-header');
    await tester.scrollUntilVisible(
      find.text('Privacy Controls'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await capture('privacy-controls');
    await tester.scrollUntilVisible(
      find.text('Your Data Rights'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await capture('data-rights');
    await tester.drag(find.byType(ListView), const Offset(0, -1000));
    await capture('privacy-footer');
    final context = tester.element(find.byType(ListView));
    showDeleteAccountSheet(context, auth: auth);
    await capture('delete');
    final delete = find.byWidgetPredicate(
      (w) => w is AccountGlassAction && w.danger,
    );
    expect(tester.widget<AccountGlassAction>(delete).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, 'DELETE');
    await tester.pump();
    expect(tester.widget<AccountGlassAction>(delete).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Previous!123');
    await tester.pump();
    expect(tester.widget<AccountGlassAction>(delete).onPressed, isNotNull);
    await tester.ensureVisible(delete);
    await capture('delete-confirmed');
    // Never submit: the audit verifies the safeguards without deleting data.
  });
}
