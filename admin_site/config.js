// This file is safe for local smoke tests.
// Hosted deployments should generate config.js via admin_site/scripts/deploy_site.sh.
window.MIXROOM_ADMIN_CONFIG = {
  apiBaseUrl: "",
  // Empty keeps limits, grants, and runtime on App API. Set this to the agent
  // origin (for example http://127.0.0.1:8000) to use the V4 admin routes.
  aiAgentBaseUrl: "",
  cognitoDomainUrl: "",
  cognitoClientId: "",
  redirectUri: window.location.origin + window.location.pathname,
  logoutUri: window.location.origin + window.location.pathname,
  scopes: ["openid", "email"],
  posthogDashboardUrl: "",
  posthogEmbedUrl: "",
};
