import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/core/analytics/analytics_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/models/app_feature_flags.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class EducationInviteResult {
  const EducationInviteResult({
    required this.membership,
    required this.emailSent,
    required this.emailError,
  });

  final OrganizationMembershipItem? membership;
  final bool emailSent;
  final String emailError;
}

class EntitlementService extends ChangeNotifier {
  EntitlementService({
    http.Client? httpClient,
    this.purchaseProjectionRetryDelay = const Duration(milliseconds: 500),
  }) : _httpClient = httpClient ?? http.Client();

  static const String _prefsKeyPrefix = 'mixroom.subscription.entitlement.v1';
  static const String _catalogPrefsKeyPrefix =
      'mixroom.subscription.billing_catalog.v1';
  static const String _featureFlagsPrefsKeyPrefix = 'mixroom.feature_flags.v1';
  static const String _locationsPrefsKeyPrefix = 'mixroom.cloud_locations.v1';

  final http.Client _httpClient;
  final Duration purchaseProjectionRetryDelay;

  AuthService? _auth;
  VoidCallback? _authListener;

  EntitlementSnapshot? _entitlement;
  BillingAccountSnapshot? _billingAccount;
  BillingCatalogSnapshot? _billingCatalog;
  AppFeatureFlags _appFeatureFlags = AppFeatureFlags.defaults();
  OrganizationAccessSnapshot? _organizationsAccess;
  WorkspaceAccessSnapshot? _workspacesAccess;
  CloudProjectAccessSnapshot? _cloudProjectsAccess;

  bool _isLoading = false;
  bool _isInitialized = false;
  bool _isAccountSurfaceLoading = false;
  bool _isAccountSurfaceInitialized = false;
  bool _cloudLocationsInitialized = false;
  int _accountGeneration = 0;

  String? _lastError;
  String? _accountSurfaceError;

  DateTime? _lastSyncedAtUtc;
  DateTime? _accountSurfaceLastSyncedAtUtc;
  DateTime? _featureFlagsLastSyncedAtUtc;
  Stopwatch? _liveFeatureFlagsAge;
  int _featureFlagsRequestId = 0;

  String? _boundUserId;
  Future<void>? _refreshInFlight;
  Future<void>? _accountSurfaceRefreshInFlight;
  Future<List<_AccountEndpointResult<dynamic>>>? _locationsRefreshInFlight;

  Map<String, String> _accountSurfaceWarnings = <String, String>{};

  EntitlementSnapshot? get entitlement => _entitlement;
  BillingAccountSnapshot? get billingAccount => _billingAccount;
  BillingCatalogSnapshot? get billingCatalog =>
      _billingCatalog ??
      BillingCatalogSnapshot.localDefaults(
        requestedByUserId: _boundUserId ?? _auth?.signedInUser?.userId ?? '',
      );
  AppFeatureFlags get appFeatureFlags => _appFeatureFlags;
  OrganizationAccessSnapshot? get organizationsAccess => _organizationsAccess;
  WorkspaceAccessSnapshot? get workspacesAccess => _workspacesAccess;
  CloudProjectAccessSnapshot? get cloudProjectsAccess => _cloudProjectsAccess;

  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  bool get isAccountSurfaceLoading => _isAccountSurfaceLoading;
  bool get isAccountSurfaceInitialized => _isAccountSurfaceInitialized;
  bool get isLoadingCloudLocations =>
      _boundUserId != null && !_cloudLocationsInitialized;
  bool get hasCloudLocationError =>
      _accountSurfaceWarnings.containsKey('organizations') ||
      _accountSurfaceWarnings.containsKey('workspaces');

  String? get lastError => _lastError;
  String? get accountSurfaceError => _accountSurfaceError;

  DateTime? get lastSyncedAtUtc => _lastSyncedAtUtc;
  DateTime? get accountSurfaceLastSyncedAtUtc => _accountSurfaceLastSyncedAtUtc;

  Map<String, String> get accountSurfaceWarnings =>
      Map<String, String>.unmodifiable(_accountSurfaceWarnings);

  bool get isEnforcementEnabled =>
      _appFeatureFlags.subscriptionEnforcementEnabled;
  bool get isAccountPlanBillingEnabled =>
      _appFeatureFlags.accountPlanBillingEnabled;
  bool get areIapPurchasesEnabled => _appFeatureFlags.iapPurchasesEnabled;
  bool get areCloudProjectsEnabled => _appFeatureFlags.cloudProjectsEnabled;
  bool get canCreateGeneralMidi =>
      _boundUserId != null &&
      _auth?.signedInUser?.userId == _boundUserId &&
      _appFeatureFlags.allowsGeneralMidiCreation(_liveFeatureFlagsAge?.elapsed);

  String? get storeAccountToken {
    final raw = _auth?.signedInUser?.userId.trim() ?? '';
    return raw.isEmpty ? null : raw;
  }

  String get currentPlanCode => _entitlement?.planCode ?? 'free';

  BillingSupportInfo get effectiveBillingSupport =>
      _billingCatalog?.support ??
      _entitlement?.billingSupport ??
      BillingSupportInfo.defaults();

  CollaborationAccessSummary get effectiveAccessSummary {
    final entitlementSummary = _entitlement?.workspaceAccessSummary;
    return CollaborationAccessSummary(
      organizationCount: _maxInt(
        entitlementSummary?.organizationCount ?? 0,
        _organizationsAccess?.summary.organizationCount ?? 0,
        _organizationsAccess?.organizations.length ?? 0,
      ),
      workspaceCount: _maxInt(
        entitlementSummary?.workspaceCount ?? 0,
        _workspacesAccess?.summary.workspaceCount ?? 0,
        _workspacesAccess?.workspaces.length ?? 0,
      ),
      cloudProjectCount: _maxInt(
        entitlementSummary?.cloudProjectCount ?? 0,
        _cloudProjectsAccess?.summary.cloudProjectCount ?? 0,
        _cloudProjectsAccess?.cloudProjects.length ?? 0,
      ),
    );
  }

  List<OrganizationAccessItem> get effectiveOrganizations {
    if (_organizationsAccess != null) {
      return _organizationsAccess!.organizations;
    }
    return _entitlement?.organizations ?? const <OrganizationAccessItem>[];
  }

  List<WorkspaceAccessItem> get effectiveWorkspaces =>
      _workspacesAccess?.workspaces ?? const <WorkspaceAccessItem>[];

  List<CloudProjectAccessItem> get effectiveCloudProjects =>
      _cloudProjectsAccess?.cloudProjects ?? const <CloudProjectAccessItem>[];

  List<AccountAccessSource> get effectiveAccessSources =>
      _entitlement?.accessSources ?? const <AccountAccessSource>[];

  bool canUseCapability(String capability) {
    if (!isEnforcementEnabled) return true;
    final current = _entitlement;
    if (current == null || !current.isAccessActive) return false;
    return current.hasCapability(capability);
  }

  void bindAuth(AuthService auth) {
    if (identical(_auth, auth)) return;
    _detachAuthListener();
    _liveFeatureFlagsAge = null;
    _auth = auth;
    _authListener = _handleAuthStateChanged;
    auth.addListener(_authListener!);
    _handleAuthStateChanged();
  }

  Future<void> refresh({
    bool force = false,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) return;
    final generation = _accountGeneration;
    bool current() =>
        generation == _accountGeneration && _boundUserId == user.userId;
    if (_isLoading) {
      await (_refreshInFlight ?? Future<void>.value());
      return;
    }
    if (!force && !_isEntitlementStale) return;

    final refreshCompleter = Completer<void>();
    _refreshInFlight = refreshCompleter.future;
    _isLoading = true;
    notifyListeners();

    try {
      if (!AppApiConfig.hasApiBaseUrl) {
        _setFallbackFreeEntitlement(user.userId);
        _lastError = 'App API base URL is not configured.';
        return;
      }

      final response = await _sendAuthedNoExpire(
        (token) => _httpClient.get(
          _buildUri('/v1/entitlements/me'),
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        ).timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (!current()) return;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          'Entitlement request failed (${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const FormatException('Entitlement response shape is invalid.');
      }
      final json = decoded.map((key, value) => MapEntry(key.toString(), value));

      _entitlement = EntitlementSnapshot.fromJson(
        json,
        fallbackUserId: user.userId,
      );
      AnalyticsService.instance.setSubscriptionTier(_entitlement?.planCode);
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedEntitlement(user.userId, _entitlement!);
    } catch (e) {
      if (!current()) return;
      _lastError = _cleanErrorMessage(e);
      _isInitialized = true;
      if (_entitlement == null) {
        _setFallbackFreeEntitlement(user.userId);
      }
    } finally {
      if (current()) {
        _isLoading = false;
        _refreshInFlight = null;
      }
      if (!refreshCompleter.isCompleted) {
        refreshCompleter.complete();
      }
      if (current()) notifyListeners();
    }
  }

  Future<void> refreshAccountSurface({
    bool force = false,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) return;
    final generation = _accountGeneration;
    bool current() =>
        generation == _accountGeneration && _boundUserId == user.userId;

    if (_isAccountSurfaceLoading) {
      await (_accountSurfaceRefreshInFlight ?? Future<void>.value());
      return;
    }
    if (!force && _isAccountSurfaceInitialized && !_isAccountSurfaceStale) {
      return;
    }

    final refreshCompleter = Completer<void>();
    _accountSurfaceRefreshInFlight = refreshCompleter.future;
    _isAccountSurfaceLoading = true;
    notifyListeners();

    try {
      if (!AppApiConfig.hasApiBaseUrl) {
        _accountSurfaceError = 'App API base URL is not configured.';
        _cloudLocationsInitialized = true;
        _accountSurfaceWarnings = {'workspaces': _accountSurfaceError!};
        _isAccountSurfaceInitialized = true;
        return;
      }

      final catalogFuture = _fetchAccountEndpoint(
        endpointKey: 'catalog',
        path: '/v1/billing/catalog',
        parser: (json) => BillingCatalogSnapshot.fromJson(json),
      );
      final billingFuture = _fetchAccountEndpoint(
        endpointKey: 'billing',
        path: '/v1/billing/me',
        parser: (json) => BillingAccountSnapshot.fromJson(json),
      );
      final locationsReady = _refreshCloudLocationEndpoints();
      final cloudProjectsFuture = _fetchAccountEndpoint(
        endpointKey: 'cloud_projects',
        path: '/v1/cloud-projects/me?include_workspace=true',
        parser: (json) => CloudProjectAccessSnapshot.fromJson(json),
      );

      final catalogResult = await catalogFuture;
      if (!current()) return;
      final catalogWarnings = <String, String>{};
      if (catalogResult.error != null && catalogResult.error!.isNotEmpty) {
        catalogWarnings[catalogResult.endpointKey] = catalogResult.error!;
      }
      final catalog = catalogResult.data;
      if (catalog is BillingCatalogSnapshot) {
        _billingCatalog = catalog;
        await _writeCachedBillingCatalog(user.userId, catalog);
      }
      if (!current()) return;
      _accountSurfaceWarnings.addAll(catalogWarnings);
      _accountSurfaceError = catalogWarnings.isEmpty
          ? null
          : 'Some account details are temporarily unavailable.';
      notifyListeners();

      final locationResults = await locationsReady;
      final remainingResults =
          await Future.wait<_AccountEndpointResult<dynamic>>([
            cloudProjectsFuture,
            billingFuture,
          ]);
      if (!current()) return;
      final results = <_AccountEndpointResult<dynamic>>[
        catalogResult,
        ...locationResults,
        ...remainingResults,
      ];

      final warnings = <String, String>{};
      for (final result in results) {
        if (result.error != null && result.error!.isNotEmpty) {
          warnings[result.endpointKey] = result.error!;
        }
      }

      for (final endpoint in ['organizations', 'workspaces']) {
        warnings.remove(endpoint);
        if (_accountSurfaceWarnings[endpoint] case final warning?) {
          warnings[endpoint] = warning;
        }
      }
      final cloudProjectsResult = results[3].data;
      final billingResult = results[4].data;

      if (cloudProjectsResult is CloudProjectAccessSnapshot) {
        _cloudProjectsAccess = cloudProjectsResult;
      }
      if (billingResult is BillingAccountSnapshot) {
        _billingAccount = billingResult;
      }

      _accountSurfaceWarnings = warnings;
      _accountSurfaceError = warnings.isEmpty
          ? null
          : results.every((result) => result.data == null)
              ? 'Account details are temporarily unavailable.'
              : 'Some account details are temporarily unavailable.';
      _accountSurfaceLastSyncedAtUtc = DateTime.now().toUtc();
      _isAccountSurfaceInitialized = true;
    } catch (e) {
      if (!current()) return;
      _accountSurfaceError = _cleanErrorMessage(e);
      _isAccountSurfaceInitialized = true;
    } finally {
      if (current()) {
        _isAccountSurfaceLoading = false;
        _accountSurfaceRefreshInFlight = null;
      }
      if (!refreshCompleter.isCompleted) {
        refreshCompleter.complete();
      }
      if (current()) notifyListeners();
    }
  }

  Future<void> refreshCloudLocations() async {
    if (_boundUserId == null) return;
    if (_locationsRefreshInFlight == null) {
      _cloudLocationsInitialized = false;
      _accountSurfaceWarnings.remove('organizations');
      _accountSurfaceWarnings.remove('workspaces');
      notifyListeners();
    }
    await _refreshCloudLocationEndpoints();
  }

  Future<List<_AccountEndpointResult<dynamic>>> _refreshCloudLocationEndpoints() {
    final active = _locationsRefreshInFlight;
    if (active != null) return active;
    final userId = _boundUserId!;
    final generation = _accountGeneration;
    bool current() => generation == _accountGeneration && _boundUserId == userId;
    final task = () async {
      final results = await Future.wait<_AccountEndpointResult<dynamic>>([
        _fetchAccountEndpoint(
          endpointKey: 'organizations',
          path: '/v1/organizations/me',
          parser: OrganizationAccessSnapshot.fromJson,
        ),
        _fetchAccountEndpoint(
          endpointKey: 'workspaces',
          path: '/v1/workspaces/me',
          parser: WorkspaceAccessSnapshot.fromJson,
        ),
      ]);
      if (!current()) return results;
      if (results[0].data case final OrganizationAccessSnapshot organizations) {
        _organizationsAccess = organizations;
      }
      if (results[1].data case final WorkspaceAccessSnapshot workspaces) {
        _workspacesAccess = workspaces;
      }
      for (final result in results) {
        _accountSurfaceWarnings.remove(result.endpointKey);
        if (result.error != null) {
          _accountSurfaceWarnings[result.endpointKey] = result.error!;
        }
      }
      _cloudLocationsInitialized = true;
      notifyListeners();
      if (results.every((result) => result.json != null)) {
        try {
          final prefs = await SharedPreferences.getInstance();
          if (current()) {
            await prefs.setString(
              '$_locationsPrefsKeyPrefix.$userId',
              jsonEncode({
                'organizations': {
                  'organizations': results[0].json!['organizations'] ?? [],
                },
                'workspaces': {
                  'workspaces': results[1].json!['workspaces'] ?? [],
                },
              }),
            );
          }
        } catch (_) {
          // Live discovery does not depend on caching.
        }
      }
      return results;
    }();
    _locationsRefreshInFlight = task;
    return task.whenComplete(() {
      if (identical(_locationsRefreshInFlight, task)) {
        _locationsRefreshInFlight = null;
      }
    });
  }

  Future<void> refreshFeatureFlags({
    bool force = false,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) return;
    if (!force && !_areFeatureFlagsStale) return;

    final generation = _accountGeneration;
    final requestId = ++_featureFlagsRequestId;
    bool current() =>
        generation == _accountGeneration &&
        requestId == _featureFlagsRequestId &&
        identical(_auth, auth) &&
        _boundUserId == user.userId;
    _liveFeatureFlagsAge = null;
    try {
      if (!AppApiConfig.hasApiBaseUrl) return;
      final json = await _getAuthed('/v1/feature-flags');
      if (!current()) return;
      _appFeatureFlags = AppFeatureFlags.fromJson(
        json,
        fallback: AppFeatureFlags.defaults(),
      );
      _featureFlagsLastSyncedAtUtc = DateTime.now().toUtc();
      _liveFeatureFlagsAge = Stopwatch()..start();
      await _writeCachedFeatureFlags(user.userId, _appFeatureFlags);
      if (current()) notifyListeners();
    } catch (_) {
      // Billing keeps cached/local defaults. Advanced MIDI needs a live result.
      if (current()) notifyListeners();
    }
  }

  Future<Map<String, dynamic>> createWebCheckoutSession({
    required String regionCode,
    String? productCode,
    String? successUrl,
    String? cancelUrl,
  }) async {
    final body = <String, dynamic>{
      'region_code': regionCode,
      if ((productCode ?? '').trim().isNotEmpty) 'product_code': productCode,
      if ((successUrl ?? '').trim().isNotEmpty) 'success_url': successUrl,
      if ((cancelUrl ?? '').trim().isNotEmpty) 'cancel_url': cancelUrl,
    };
    return _postAuthed('/v1/billing/web/checkout-session', body: body);
  }

  Future<Map<String, dynamic>> verifyApplePurchase({
    required String transactionJws,
    String? productId,
    String? appAccountToken,
    double? price,
    String? currencyCode,
    String? billingCycle,
  }) async {
    final result = await _postAuthed(
      '/v1/billing/mobile/apple/verify',
      body: <String, dynamic>{
        'transaction_jws': transactionJws,
        if ((productId ?? '').trim().isNotEmpty) 'product_id': productId,
        if ((appAccountToken ?? '').trim().isNotEmpty)
          'app_account_token': appAccountToken,
        if (price != null) 'price': price,
        if ((currencyCode ?? '').trim().isNotEmpty)
          'currency_code': currencyCode,
        if ((billingCycle ?? '').trim().isNotEmpty)
          'billing_cycle': billingCycle,
      },
    );
    await _refreshVerifiedPurchase(result, provider: BillingProvider.apple);
    await refreshAccountSurface(force: true);
    return result;
  }

  /// Independent marketing lookup; it is never awaited by the purchase flow.
  Future<Map<String, dynamic>?> paidSubscriptionEvidence({
    required String provider,
    required String verificationData,
    required String productId,
    String? packageName,
    String? accountId,
  }) async {
    if (!AnalyticsService.instance.isCollectionEnabled) return null;
    if (provider != 'apple' && provider != 'google') return null;
    final payload = await _postAuthed(
      '/v1/billing/mobile/$provider/verify',
      body: <String, dynamic>{
        if (provider == 'apple') 'transaction_jws': verificationData,
        if (provider == 'google') 'purchase_token': verificationData,
        'product_id': productId,
        if (provider == 'apple' && accountId != null) 'app_account_token': accountId,
        if (provider == 'google' && accountId != null) 'obfuscated_account_id': accountId,
        if (provider == 'google' && packageName != null) 'package_name': packageName,
        'marketing_conversion_candidate': true,
      },
    );
    final result = payload['paid_subscription_evidence'];
    return result is Map ? result.cast<String, dynamic>() : null;
  }

  Future<Map<String, dynamic>> verifyGooglePurchase({
    required String purchaseToken,
    required String productId,
    String? packageName,
    String? obfuscatedAccountId,
    double? price,
    String? currencyCode,
    String? billingCycle,
  }) async {
    final result = await _postAuthed(
      '/v1/billing/mobile/google/verify',
      body: <String, dynamic>{
        'purchase_token': purchaseToken,
        'product_id': productId,
        if ((packageName ?? '').trim().isNotEmpty) 'package_name': packageName,
        if ((obfuscatedAccountId ?? '').trim().isNotEmpty)
          'obfuscated_account_id': obfuscatedAccountId,
        if (price != null) 'price': price,
        if ((currencyCode ?? '').trim().isNotEmpty)
          'currency_code': currencyCode,
        if ((billingCycle ?? '').trim().isNotEmpty)
          'billing_cycle': billingCycle,
      },
    );
    await _refreshVerifiedPurchase(result, provider: BillingProvider.google);
    await refreshAccountSurface(force: true);
    return result;
  }

  Future<void> _refreshVerifiedPurchase(
    Map<String, dynamic> result, {
    required BillingProvider provider,
  }) async {
    final userId = _boundUserId;
    final normalized = result['normalized'];
    await refresh(force: true);
    if (normalized is! Map) return;
    final status = '${normalized['status'] ?? ''}';
    final plan = '${normalized['plan_code'] ?? ''}';
    final product = '${normalized['product_code'] ?? ''}';
    final subscription = '${normalized['subscription_id'] ?? ''}';
    if (plan.isEmpty ||
        !const {'active', 'trialing', 'grace_period'}.contains(status)) {
      return;
    }

    bool matches(
      String planCode,
      String productCode,
      String subscriptionId,
      BillingProvider sourceProvider,
    ) =>
        planCode == plan &&
        sourceProvider == provider &&
        (product.isEmpty || productCode == product) &&
        (subscription.isEmpty || subscriptionId == subscription);

    // Verification persists an event; the queue worker applies access later.
    // Wait for the verified personal source, even when team access ranks higher.
    for (var attempt = 0; attempt < 20; attempt++) {
      if (userId != _boundUserId) {
        throw StateError('Account changed while syncing the purchase.');
      }
      final snapshot = _entitlement;
      if (snapshot != null &&
          ((snapshot.isAccessActive &&
                  matches(
                    snapshot.planCode,
                    snapshot.productCode,
                    snapshot.sourceSubscriptionId,
                    snapshot.sourceProvider,
                  )) ||
              snapshot.accessSources.any(
                (source) =>
                    source.sourceType == 'personal' &&
                    const {
                      'active',
                      'trialing',
                      'grace_period',
                    }.contains(source.status) &&
                    matches(
                      source.planCode,
                      source.productCode,
                      source.sourceSubscriptionId,
                      source.sourceProvider,
                    ),
              ))) {
        return;
      }
      if (attempt < 19) {
        await Future<void>.delayed(purchaseProjectionRetryDelay);
        await refresh(force: true);
      }
    }
    throw StateError(
      'Your purchase was verified, but access is still syncing. Refresh or restore purchases shortly.',
    );
  }

  Future<void> restorePurchases({
    required BillingProvider provider,
  }) async {
    await _postAuthed(
      '/v1/billing/restore',
      body: <String, dynamic>{
        'provider': provider.value,
      },
    );
    await refresh(force: true);
    await refreshAccountSurface(force: true);
  }

  Future<String?> fetchPortalUrl() async {
    try {
      final billingJson = await _getAuthed('/v1/billing/me');
      final managed = (billingJson['manage_url'] ?? '').toString().trim();
      if (managed.isNotEmpty) return managed;
    } catch (_) {
      // Older deployed APIs may only expose the legacy portal endpoint.
    }
    final portalJson = await _getAuthed('/v1/billing/portal-url');
    final raw = (portalJson['url'] ?? '').toString().trim();
    return raw.isEmpty ? null : raw;
  }

  Future<EducationAdminSnapshot> fetchEducationAdmin() async {
    final json = await _getAuthed('/v1/education/me');
    return EducationAdminSnapshot.fromJson(json);
  }

  Future<EducationInviteResult> inviteEducationStudent({
    required String organizationId,
    required String email,
  }) async {
    final payload = await _postAuthed(
      '/v1/education/me/invites',
      body: <String, dynamic>{
        'organization_id': organizationId,
        'email': email,
      },
    );
    await refreshAccountSurface(force: true);
    final membership = payload['membership'];
    final emailSent = payload['email_sent'] == true;
    final emailError = (payload['email_error'] ?? '').toString();
    if (membership is Map<String, dynamic>) {
      return EducationInviteResult(
        membership: OrganizationMembershipItem.fromJson(membership),
        emailSent: emailSent,
        emailError: emailError,
      );
    }
    if (membership is Map) {
      return EducationInviteResult(
        membership: OrganizationMembershipItem.fromJson(
          membership.map((key, value) => MapEntry(key.toString(), value)),
        ),
        emailSent: emailSent,
        emailError: emailError,
      );
    }
    return EducationInviteResult(
      membership: null,
      emailSent: emailSent,
      emailError: emailError,
    );
  }

  Future<OrganizationMembershipItem?> updateEducationMembership({
    required String organizationId,
    required String userId,
    required String status,
    String role = 'student',
    String? email,
  }) async {
    final payload = await _postAuthed(
      '/v1/education/me/memberships',
      body: <String, dynamic>{
        'organization_id': organizationId,
        'user_id': userId,
        'status': status,
        'role': role,
        if ((email ?? '').trim().isNotEmpty) 'email': email,
      },
    );
    await refreshAccountSurface(force: true);
    final membership = payload['membership'];
    if (membership is Map<String, dynamic>) {
      return OrganizationMembershipItem.fromJson(membership);
    }
    if (membership is Map) {
      return OrganizationMembershipItem.fromJson(
        membership.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return null;
  }

  Future<Map<String, dynamic>> educationClassLink({
    required String organizationId,
    String action = 'get',
  }) async {
    final payload = await _postAuthed('/v1/education/me/invites', body: {
      'organization_id': organizationId,
      'action': 'class_link_$action',
    });
    final link = payload['class_invite'];
    return link is Map ? Map<String, dynamic>.from(link) : <String, dynamic>{};
  }

  Future<OrganizationMembershipItem?> acceptEducationInvite({
    required String inviteToken,
  }) async {
    final safeToken = Uri.encodeComponent(inviteToken.trim());
    final payload =
        await _postAuthed('/v1/education/invites/$safeToken/accept');
    await refresh(force: true);
    await refreshAccountSurface(force: true);
    final membership = payload['membership'];
    if (membership is Map<String, dynamic>) {
      return OrganizationMembershipItem.fromJson(membership);
    }
    if (membership is Map) {
      return OrganizationMembershipItem.fromJson(
        membership.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return null;
  }

  @override
  void dispose() {
    _detachAuthListener();
    _accountGeneration++;
    _boundUserId = null;
    _httpClient.close();
    super.dispose();
  }

  bool get _isEntitlementStale {
    final synced = _lastSyncedAtUtc;
    if (synced == null) return true;
    final ttl = Duration(minutes: AppApiConfig.entitlementCacheTtlMinutes);
    return DateTime.now().toUtc().difference(synced) > ttl;
  }

  bool get _isAccountSurfaceStale {
    final synced = _accountSurfaceLastSyncedAtUtc;
    if (synced == null) return true;
    final ttl = Duration(minutes: AppApiConfig.entitlementCacheTtlMinutes);
    return DateTime.now().toUtc().difference(synced) > ttl;
  }

  bool get _areFeatureFlagsStale {
    final synced = _featureFlagsLastSyncedAtUtc;
    if (synced == null) return true;
    final ttl = Duration(minutes: AppApiConfig.entitlementCacheTtlMinutes);
    return DateTime.now().toUtc().difference(synced) > ttl;
  }

  Future<_AccountEndpointResult<T>> _fetchAccountEndpoint<T>({
    required String endpointKey,
    required String path,
    required T Function(Map<String, dynamic> json) parser,
  }) async {
    try {
      final json = await _getAuthed(path);
      return _AccountEndpointResult<T>(
        endpointKey: endpointKey,
        data: parser(json),
        json: endpointKey == 'organizations' || endpointKey == 'workspaces'
            ? json
            : null,
      );
    } catch (e) {
      return _AccountEndpointResult<T>(
        endpointKey: endpointKey,
        error: _friendlyEndpointError(endpointKey, e),
      );
    }
  }

  Future<Map<String, dynamic>> _getAuthed(String path) async {
    final response = await _sendAuthedNoExpire(
      (token) => _httpClient.get(
        _buildUri(path),
        headers: <String, String>{
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      ).timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
    );
    return _decodeResponse(path: path, response: response);
  }

  Future<Map<String, dynamic>> _postAuthed(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await _sendAuthedNoExpire(
      (token) => _httpClient
          .post(
            _buildUri(path),
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{
              ...(body ?? const <String, dynamic>{}),
              ...AnalyticsService.instance.buildRequestContext(),
            }),
          )
          .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
    );
    return _decodeResponse(path: path, response: response);
  }

  Future<http.Response> _sendAuthedNoExpire(
    Future<http.Response> Function(String token) send,
  ) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No authenticated user.');
    }
    if (!AppApiConfig.hasApiBaseUrl) {
      throw StateError('Subscription API base URL is not configured.');
    }

    return auth.authorizedRequest(send);
  }

  Map<String, dynamic> _decodeResponse({
    required String path,
    required http.Response response,
  }) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Request $path failed (${response.statusCode}): ${response.body}',
      );
    }
    if (response.body.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    throw StateError('Request $path returned invalid response payload.');
  }

  Uri _buildUri(String path) {
    final base = AppApiConfig.apiBaseUrl.trim().replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$base$path');
  }

  void _handleAuthStateChanged() {
    final auth = _auth;
    final userId = auth?.signedInUser?.userId;
    if (userId == null || userId.trim().isEmpty) {
      if (_boundUserId != null) {
        final previousUserId = _boundUserId!;
        _boundUserId = null;
        _resetStateForSignedOutUser();
        notifyListeners();
        unawaited(_clearCachedEntitlement(previousUserId));
      }
      return;
    }

    if (_boundUserId == userId) {
      if (_areFeatureFlagsStale) {
        unawaited(refreshFeatureFlags());
      }
      if ((_entitlement == null || _isEntitlementStale) && !_isLoading) {
        unawaited(refresh());
      }
      if (_isAccountSurfaceStale && !_isAccountSurfaceLoading) {
        unawaited(refreshAccountSurface());
      }
      return;
    }

    _boundUserId = userId;
    _resetAccountRequests();
    final generation = _accountGeneration;
    _billingAccount = null;
    _entitlement = EntitlementSnapshot.free(userId: userId);
    _billingCatalog = null;
    _appFeatureFlags = AppFeatureFlags.defaults();
    _organizationsAccess = null;
    _workspacesAccess = null;
    _cloudProjectsAccess = null;
    AnalyticsService.instance.setSubscriptionTier(_entitlement?.planCode);
    _lastSyncedAtUtc = null;
    _accountSurfaceLastSyncedAtUtc = null;
    _featureFlagsLastSyncedAtUtc = null;
    _lastError = null;
    _accountSurfaceError = null;
    _accountSurfaceWarnings = <String, String>{};
    _isInitialized = true;
    _isAccountSurfaceInitialized = false;
    notifyListeners();

    unawaited(
      Future.wait([
        _loadCachedEntitlement(userId),
        _loadCachedFeatureFlags(userId),
        _loadCachedBillingCatalog(userId),
        _loadCachedCloudLocations(userId),
      ]).then((_) async {
        if (generation != _accountGeneration) return;
        await Future.wait([
          refreshFeatureFlags(force: true),
          refresh(force: true),
          refreshAccountSurface(force: true),
        ]);
      }),
    );
  }

  Future<void> _loadCachedCloudLocations(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_boundUserId != userId || _cloudLocationsInitialized) return;
      final raw = prefs.getString('$_locationsPrefsKeyPrefix.$userId');
      if (raw == null) return;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final organizations = OrganizationAccessSnapshot.fromJson(
        json['organizations'] as Map<String, dynamic>,
      );
      final workspaces = WorkspaceAccessSnapshot.fromJson(
        json['workspaces'] as Map<String, dynamic>,
      );
      _organizationsAccess = organizations;
      _workspacesAccess = workspaces;
      _cloudLocationsInitialized = true;
      notifyListeners();
    } catch (_) {
      // Fall back to live discovery for missing or invalid cache data.
    }
  }

  Future<void> _loadCachedEntitlement(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_boundUserId != userId || _lastSyncedAtUtc != null) return;
      final raw = prefs.getString(_cacheKey(userId));
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final data = decoded.map((key, value) => MapEntry(key.toString(), value));
      _entitlement = EntitlementSnapshot.fromJson(
        data,
        fallbackUserId: userId,
      );
      AnalyticsService.instance.setSubscriptionTier(_entitlement?.planCode);
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _isInitialized = true;
      notifyListeners();
    } catch (_) {
      // Ignore cache parse failures and fallback to server/default values.
    }
  }

  Future<void> _writeCachedEntitlement(
    String userId,
    EntitlementSnapshot entitlement,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _cacheKey(userId),
      jsonEncode(entitlement.toJson()),
    );
  }

  Future<void> _loadCachedBillingCatalog(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_boundUserId != userId || _billingCatalog != null) return;
      final raw = prefs.getString(_catalogCacheKey(userId));
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final data = decoded.map((key, value) => MapEntry(key.toString(), value));
      _billingCatalog = BillingCatalogSnapshot.fromJson(data);
      notifyListeners();
    } catch (_) {
      // Ignore cache parse failures and fallback to local/default catalog.
    }
  }

  Future<void> _loadCachedFeatureFlags(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_boundUserId != userId || _featureFlagsLastSyncedAtUtc != null) {
        return;
      }
      final raw = prefs.getString(_featureFlagsCacheKey(userId));
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final data = decoded.map((key, value) => MapEntry(key.toString(), value));
      _appFeatureFlags = AppFeatureFlags.fromJson(
        data,
        fallback: AppFeatureFlags.defaults(),
      );
      _featureFlagsLastSyncedAtUtc = DateTime.now().toUtc();
      notifyListeners();
    } catch (_) {
      // Ignore cache parse failures and fallback to local/default flags.
    }
  }

  Future<void> _writeCachedBillingCatalog(
    String userId,
    BillingCatalogSnapshot catalog,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _catalogCacheKey(userId),
      jsonEncode(catalog.toJson()),
    );
  }

  Future<void> _writeCachedFeatureFlags(
    String userId,
    AppFeatureFlags flags,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _featureFlagsCacheKey(userId),
      jsonEncode(flags.toJson()),
    );
  }

  Future<void> _clearCachedEntitlement(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey(userId));
  }

  String _cacheKey(String userId) => '$_prefsKeyPrefix.$userId';

  String _catalogCacheKey(String userId) => '$_catalogPrefsKeyPrefix.$userId';

  String _featureFlagsCacheKey(String userId) =>
      '$_featureFlagsPrefsKeyPrefix.$userId';

  void _setFallbackFreeEntitlement(String userId) {
    _entitlement = EntitlementSnapshot.free(userId: userId);
    AnalyticsService.instance.setSubscriptionTier(_entitlement?.planCode);
    _lastSyncedAtUtc = DateTime.now().toUtc();
    _isInitialized = true;
  }

  void _resetAccountRequests() {
    _accountGeneration++;
    _liveFeatureFlagsAge = null;
    _isLoading = false;
    _isAccountSurfaceLoading = false;
    _refreshInFlight = null;
    _accountSurfaceRefreshInFlight = null;
    _locationsRefreshInFlight = null;
    _cloudLocationsInitialized = false;
  }

  void _resetStateForSignedOutUser() {
    _resetAccountRequests();
    _billingAccount = null;
    _entitlement = null;
    _billingCatalog = null;
    _appFeatureFlags = AppFeatureFlags.defaults();
    _organizationsAccess = null;
    _workspacesAccess = null;
    _cloudProjectsAccess = null;
    AnalyticsService.instance.setSubscriptionTier(null);
    _lastSyncedAtUtc = null;
    _accountSurfaceLastSyncedAtUtc = null;
    _featureFlagsLastSyncedAtUtc = null;
    _lastError = null;
    _accountSurfaceError = null;
    _accountSurfaceWarnings = <String, String>{};
    _isInitialized = false;
    _isAccountSurfaceInitialized = false;
  }

  void _detachAuthListener() {
    final auth = _auth;
    final listener = _authListener;
    if (auth != null && listener != null) {
      auth.removeListener(listener);
    }
    _authListener = null;
  }

  String _friendlyEndpointError(String endpointKey, Object error) {
    final message = _cleanErrorMessage(error);
    if (message.contains('(404)')) {
      return '${_endpointLabel(endpointKey)} endpoint is not available.';
    }
    if (message.contains('(401)')) {
      return 'Sign in again to load ${_endpointLabel(endpointKey).toLowerCase()}.';
    }
    if (message.contains('(403)')) {
      return '${_endpointLabel(endpointKey)} is not available for this account.';
    }
    if (message.isEmpty) {
      return '${_endpointLabel(endpointKey)} is temporarily unavailable.';
    }
    return message;
  }

  String _endpointLabel(String endpointKey) {
    switch (endpointKey) {
      case 'catalog':
        return 'Billing catalog';
      case 'organizations':
        return 'Organizations';
      case 'workspaces':
        return 'Workspaces';
      case 'cloud_projects':
        return 'Cloud projects';
      default:
        return 'Account data';
    }
  }

  String _cleanErrorMessage(Object error) {
    return error.toString().replaceFirst('Bad state: ', '').trim();
  }

  int _maxInt(int a, int b, int c) {
    final maxAB = a > b ? a : b;
    return maxAB > c ? maxAB : c;
  }
}

class _AccountEndpointResult<T> {
  const _AccountEndpointResult({
    required this.endpointKey,
    this.data,
    this.error,
    this.json,
  });

  final String endpointKey;
  final T? data;
  final String? error;
  final Map<String, dynamic>? json;
}
