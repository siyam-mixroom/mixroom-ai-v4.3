class AppApiConfig {
  const AppApiConfig._();

  static const String _defaultAppApiBaseUrl =
      'https://guepfr96ah.execute-api.ap-northeast-2.amazonaws.com/prod';

  // Legacy env var kept for backward compatibility with older local scripts.
  static const String legacyApiBaseUrl = String.fromEnvironment(
    'SUBSCRIPTION_API_BASE_URL',
    defaultValue: '',
  );

  static const String appApiBaseUrl = String.fromEnvironment(
    'APP_API_BASE_URL',
    defaultValue: '',
  );

  // Public handoff pages only; API requests still use apiBaseUrl.
  static const String cloudProjectPublicLinkBaseUrl = String.fromEnvironment(
    'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL',
    defaultValue: 'https://www.mixroom.ai',
  );

  static const bool enforceSubscriptions = bool.fromEnvironment(
    'SUBSCRIPTION_ENFORCE',
    defaultValue: true,
  );
  static const bool hasEnforceSubscriptionsOverride = bool.hasEnvironment(
    'SUBSCRIPTION_ENFORCE',
  );

  static const bool accountPlanBillingEnabled = bool.fromEnvironment(
    'ACCOUNT_PLAN_BILLING_ENABLED',
    defaultValue: true,
  );
  static const bool hasAccountPlanBillingOverride = bool.hasEnvironment(
    'ACCOUNT_PLAN_BILLING_ENABLED',
  );

  static const bool cloudProjectsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECTS_ENABLED',
    defaultValue: true,
  );
  // Ordinary builds include cloud discussion. The compatible backend is deployed;
  // retain an explicit false override for isolated tests or rollout rollback.
  static const bool cloudProjectCommentsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_COMMENTS_ENABLED',
    defaultValue: true,
  );
  static const bool hasCloudProjectsOverride = bool.hasEnvironment(
    'CLOUD_PROJECTS_ENABLED',
  );

  // Normal builds include sharing on every supported platform. These optional
  // overrides exist for isolated verification/rollback, not release opt-in.
  // Server authorization and delivery controls remain authoritative.
  static const bool authenticatedCloudDownloadsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectEditorOpeningEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_EDITOR_OPENING_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectEditorUploadsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectEditorAutoUploadsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectAccessRefreshEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_ACCESS_REFRESH_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectUploadSessionsEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED',
    defaultValue: true,
  );
  // Comma-separated HTTPS staging origins; overrides must remain explicit HTTPS origins.
  static const String cloudProjectUploadStorageOrigins = String.fromEnvironment(
    'CLOUD_PROJECT_UPLOAD_STORAGE_ORIGINS',
    defaultValue:
        'https://4b907b155366fa8b00120bffa3a6f8b2.r2.cloudflarestorage.com',
  );
  static const bool cloudProjectSharingEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_SHARING_ENABLED',
    defaultValue: true,
  );
  static const bool cloudProjectLibraryNavigationEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED',
    defaultValue: true,
  );
  static const String cloudProjectDownloadGatewayUrl = String.fromEnvironment(
    'CLOUD_PROJECT_DOWNLOAD_GATEWAY_URL',
    defaultValue:
        'https://cloud-project-downloads.mxr-downloads-prod.workers.dev',
  );
  static const bool cloudProjectInvitationLinksEnabled = bool.fromEnvironment(
    'CLOUD_PROJECT_INVITATION_LINKS_ENABLED',
    defaultValue: true,
  );

  static const int requestTimeoutSeconds = int.fromEnvironment(
    'SUBSCRIPTION_REQUEST_TIMEOUT_SECONDS',
    defaultValue: 20,
  );

  static const int entitlementCacheTtlMinutes = int.fromEnvironment(
    'SUBSCRIPTION_CACHE_TTL_MINUTES',
    defaultValue: 15,
  );

  static const bool enableProjectSnapshotTelemetry = bool.fromEnvironment(
    'APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY',
    defaultValue: true,
  );

  static String get apiBaseUrl {
    final preferred = appApiBaseUrl.trim();
    if (preferred.isNotEmpty) return preferred;
    final legacy = legacyApiBaseUrl.trim();
    if (legacy.isNotEmpty) return legacy;
    return _defaultAppApiBaseUrl;
  }

  static bool get hasApiBaseUrl => apiBaseUrl.isNotEmpty;
}
