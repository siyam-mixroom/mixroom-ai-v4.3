from __future__ import annotations

import os
import sys
import unittest
from pathlib import Path
from types import ModuleType, SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

for key, value in {
    "BILLING_EVENTS_TABLE": "billing-events",
    "SUBSCRIPTIONS_TABLE": "subscriptions",
    "ENTITLEMENTS_TABLE": "entitlements",
    "CATALOG_MAPPINGS_TABLE": "catalog",
    "CUSTOMER_LINKS_TABLE": "customer-links",
    "PURCHASE_TOKENS_TABLE": "purchase-tokens",
    "RECONCILIATION_JOBS_TABLE": "reconciliation-jobs",
    "PROJECTION_QUEUE_URL": "https://example.com/queue",
    "AUTH_ACCOUNTS_TABLE": "auth-accounts",
    "AUTH_SESSIONS_TABLE": "auth-sessions",
    "APP_AUTH_SECRET_ARN": "app-auth-secret",
    "SOCIAL_AUTH_SECRET_ARN": "social-auth-secret",
}.items():
    os.environ.setdefault(key, value)

if "boto3" not in sys.modules:
    boto3_stub = ModuleType("boto3")
    boto3_stub.client = mock.Mock(return_value=mock.Mock())
    boto3_stub.resource = mock.Mock(
        return_value=SimpleNamespace(Table=mock.Mock(return_value=mock.Mock()))
    )
    sys.modules["boto3"] = boto3_stub
    dynamodb_stub = ModuleType("boto3.dynamodb")
    conditions_stub = ModuleType("boto3.dynamodb.conditions")
    conditions_stub.Attr = mock.Mock()
    conditions_stub.Key = mock.Mock()
    types_stub = ModuleType("boto3.dynamodb.types")

    class _TypeSerializer:
        def serialize(self, value):
            return value

    types_stub.TypeSerializer = _TypeSerializer
    dynamodb_stub.conditions = conditions_stub
    dynamodb_stub.types = types_stub
    sys.modules["boto3.dynamodb"] = dynamodb_stub
    sys.modules["boto3.dynamodb.conditions"] = conditions_stub
    sys.modules["boto3.dynamodb.types"] = types_stub

if "jwt" not in sys.modules:
    jwt_stub = ModuleType("jwt")
    jwt_stub.get_unverified_header = mock.Mock(return_value={})
    jwt_stub.decode = mock.Mock(return_value={})
    jwt_stub.algorithms = SimpleNamespace(
        RSAAlgorithm=SimpleNamespace(from_jwk=mock.Mock(return_value=object()))
    )
    sys.modules["jwt"] = jwt_stub

if "botocore.exceptions" not in sys.modules:
    botocore_stub = ModuleType("botocore")
    exceptions_stub = ModuleType("botocore.exceptions")

    class _BotoCoreError(Exception):
        pass

    class _ClientError(Exception):
        def __init__(self, response: dict, operation_name: str = "") -> None:
            super().__init__(operation_name)
            self.response = response

    exceptions_stub.BotoCoreError = _BotoCoreError
    exceptions_stub.ClientError = _ClientError
    botocore_stub.exceptions = exceptions_stub
    sys.modules["botocore"] = botocore_stub
    sys.modules["botocore.exceptions"] = exceptions_stub

if "google" not in sys.modules:
    google_stub = ModuleType("google")
    auth_stub = ModuleType("google.auth")
    transport_stub = ModuleType("google.auth.transport")
    requests_stub = ModuleType("google.auth.transport.requests")
    requests_stub.Request = mock.Mock(return_value=object())
    oauth2_stub = ModuleType("google.oauth2")
    id_token_stub = ModuleType("google.oauth2.id_token")
    id_token_stub.verify_oauth2_token = mock.Mock(return_value={})

    google_stub.auth = auth_stub
    google_stub.oauth2 = oauth2_stub
    auth_stub.transport = transport_stub
    transport_stub.requests = requests_stub
    oauth2_stub.id_token = id_token_stub

    sys.modules["google"] = google_stub
    sys.modules["google.auth"] = auth_stub
    sys.modules["google.auth.transport"] = transport_stub
    sys.modules["google.auth.transport.requests"] = requests_stub
    sys.modules["google.oauth2"] = oauth2_stub
    sys.modules["google.oauth2.id_token"] = id_token_stub

from src.common import native_auth, social_auth  # noqa: E402


class CompleteSocialSignInTests(unittest.TestCase):
    def test_verify_google_identity_accepts_allowed_audience(self) -> None:
        claims = {
            "aud": "ios-client-id.apps.googleusercontent.com",
            "sub": "google-subject",
            "email": "user@example.com",
            "email_verified": True,
            "name": "Google User",
        }

        with mock.patch.object(
            social_auth.google_id_token,
            "verify_oauth2_token",
            return_value=claims,
        ), mock.patch.object(
            social_auth.config,
            "GOOGLE_OAUTH_CLIENT_IDS",
            ["ios-client-id.apps.googleusercontent.com"],
        ):
            identity = social_auth._verify_google_identity(  # noqa: SLF001
                {"id_token": "token", "display_name": "Fallback Name"}
            )

        self.assertEqual(identity.provider, "google")
        self.assertEqual(identity.subject, "google-subject")
        self.assertEqual(identity.email, "user@example.com")
        self.assertEqual(identity.display_name, "Google User")

    def test_verify_google_identity_accepts_allowed_authorized_party(self) -> None:
        claims = {
            "aud": "ios-client-id.apps.googleusercontent.com",
            "azp": "web-client-id.apps.googleusercontent.com",
            "sub": "google-subject",
            "email": "user@example.com",
            "email_verified": True,
            "name": "Google User",
        }

        with mock.patch.object(
            social_auth.google_id_token,
            "verify_oauth2_token",
            return_value=claims,
        ), mock.patch.object(
            social_auth.config,
            "GOOGLE_OAUTH_CLIENT_IDS",
            ["web-client-id.apps.googleusercontent.com"],
        ):
            identity = social_auth._verify_google_identity({"id_token": "token"})  # noqa: SLF001

        self.assertEqual(identity.provider, "google")
        self.assertEqual(identity.subject, "google-subject")
        self.assertEqual(identity.email, "user@example.com")

    def test_complete_social_sign_in_returns_native_session(self) -> None:
        identity = social_auth.SocialIdentity(
            provider="google",
            subject="google-subject-123",
            email="hello@example.com",
            email_verified=True,
            display_name="Hello User",
        )

        with mock.patch.object(
            social_auth, "_verify_google_identity", return_value=identity
        ), mock.patch.object(
            social_auth,
            "upsert_social_account",
            return_value={
                "requiresSignupCompletion": True,
                "account": {
                    "user_id": "user-123",
                    "email": "hello@example.com",
                    "auth_provider": "google",
                    "email_verified": True,
                    "created_at": "2026-03-13T00:00:00+00:00",
                },
                "profile": {
                    "user_id": "user-123",
                    "email": "hello@example.com",
                    "display_name": "Hello User",
                    "created_at": "2026-03-13T00:00:00+00:00",
                },
            },
        ), mock.patch.object(
            social_auth,
            "issue_session",
            return_value={
                "tokens": {
                    "accessToken": "access-token",
                    "idToken": "id-token",
                    "refreshToken": "refresh-token",
                    "expiresAtUtc": "2026-03-13T01:00:00+00:00",
                },
                "user": {
                    "userId": "user-123",
                    "email": "hello@example.com",
                    "displayName": "Hello User",
                    "provider": "google",
                    "emailVerified": True,
                    "createdAt": "2026-03-13T00:00:00+00:00",
                },
            },
        ):
            result = social_auth.complete_social_sign_in(
                "google", {"provider": "google"}
            )

        self.assertEqual(result["user"]["email"], "hello@example.com")
        self.assertTrue(result["requiresSignupCompletion"])
        self.assertEqual(result["tokens"]["accessToken"], "access-token")

    def test_complete_social_sign_in_wraps_native_conflicts(self) -> None:
        identity = social_auth.SocialIdentity(
            provider="google",
            subject="google-subject-999",
            email="taken@example.com",
            email_verified=True,
            display_name="Taken User",
        )

        with mock.patch.object(
            social_auth, "_verify_google_identity", return_value=identity
        ), mock.patch.object(
            social_auth,
            "upsert_social_account",
            side_effect=native_auth.AppUserAuthError(
                "Mixroom already has an account for taken@example.com.",
                code="AUTH_METHOD_CONFLICT",
                status_code=409,
                details={
                    "email": "taken@example.com",
                    "existing_provider": "email",
                    "existing_provider_label": "Email",
                    "verification_required": False,
                    "password_reset_available": True,
                    "suggested_action": "use_email",
                },
            ),
        ):
            with self.assertRaises(social_auth.SocialAuthError) as raised:
                social_auth.complete_social_sign_in("google", {"provider": "google"})

        error = raised.exception
        self.assertEqual(error.code, "AUTH_METHOD_CONFLICT")
        self.assertEqual(error.status_code, 409)
        self.assertEqual(error.details.get("existing_provider"), "email")

    def test_verify_apple_identity_accepts_matching_nonce(self) -> None:
        claims = {
            "sub": "apple-subject",
            "email": "user@example.com",
            "email_verified": True,
            "nonce": "nonce-123",
        }

        with mock.patch.object(
            social_auth.config,
            "APPLE_BUNDLE_ID",
            "com.mixroom.mixroomapp",
        ), mock.patch.object(
            social_auth.jwt,
            "get_unverified_header",
            return_value={"kid": "kid-1"},
        ), mock.patch.object(
            social_auth,
            "_apple_signing_key",
            return_value=object(),
        ), mock.patch.object(
            social_auth.jwt,
            "decode",
            return_value=claims,
        ):
            identity = social_auth._verify_apple_identity(  # noqa: SLF001
                {
                    "id_token": "token",
                    "nonce": "nonce-123",
                }
            )

        self.assertEqual(identity.provider, "apple")
        self.assertEqual(identity.subject, "apple-subject")
        self.assertEqual(identity.email, "user@example.com")

    def test_verify_apple_identity_rejects_mismatched_nonce(self) -> None:
        claims = {
            "sub": "apple-subject",
            "email": "user@example.com",
            "email_verified": True,
            "nonce": "unexpected",
        }

        with mock.patch.object(
            social_auth.config,
            "APPLE_BUNDLE_ID",
            "com.mixroom.mixroomapp",
        ), mock.patch.object(
            social_auth.jwt,
            "get_unverified_header",
            return_value={"kid": "kid-1"},
        ), mock.patch.object(
            social_auth,
            "_apple_signing_key",
            return_value=object(),
        ), mock.patch.object(
            social_auth.jwt,
            "decode",
            return_value=claims,
        ):
            with self.assertRaisesRegex(ValueError, "nonce is invalid"):
                social_auth._verify_apple_identity(  # noqa: SLF001
                    {
                        "id_token": "token",
                        "nonce": "nonce-123",
                    }
                )

    def test_verify_social_reauthentication_accepts_matching_link(self) -> None:
        repo = mock.Mock()
        repo.get_auth_account.return_value = {
            "user_id": "user-123",
            "auth_provider": "google",
        }
        repo.get_customer_link.return_value = {"user_id": "user-123"}
        identity = social_auth.SocialIdentity(
            provider="google",
            subject="google-subject-123",
            email="user@example.com",
            email_verified=True,
            display_name="User",
        )

        with mock.patch.object(
            social_auth,
            "_verify_google_identity",
            return_value=identity,
        ):
            verified = social_auth.verify_social_reauthentication(
                repo,
                user_id="user-123",
                payload={"id_token": "token"},
            )

        self.assertEqual(verified.subject, "google-subject-123")
        repo.get_customer_link.assert_called_once_with("google", "auth:google-subject-123")

    def test_verify_social_reauthentication_rejects_mismatched_link(self) -> None:
        repo = mock.Mock()
        repo.get_auth_account.return_value = {
            "user_id": "user-123",
            "auth_provider": "google",
        }
        repo.get_customer_link.return_value = {"user_id": "user-999"}
        identity = social_auth.SocialIdentity(
            provider="google",
            subject="google-subject-123",
            email="user@example.com",
            email_verified=True,
            display_name="User",
        )

        with mock.patch.object(
            social_auth,
            "_verify_google_identity",
            return_value=identity,
        ):
            with self.assertRaises(social_auth.SocialAuthError) as raised:
                social_auth.verify_social_reauthentication(
                    repo,
                    user_id="user-123",
                    payload={"id_token": "token"},
                )

        self.assertEqual(raised.exception.code, "SOCIAL_REAUTH_MISMATCH")


class DesktopOAuthTests(unittest.TestCase):
    def setUp(self):
        from src.common import desktop_oauth
        self.oauth = desktop_oauth
        self.payload = {
            'desktop_authorization_code': 'one-use-code',
            'desktop_redirect_uri': 'http://127.0.0.1:43819/oauth/google',
            'desktop_code_verifier': 'v' * 43,
            'desktop_nonce': 'n' * 43,
        }

    def test_google_exchange_sends_pkce_and_keeps_secret_server_side(self):
        import json
        import urllib.parse
        response = mock.MagicMock()
        response.__enter__.return_value.read.return_value = json.dumps({'id_token': 'jwt'}).encode()
        with mock.patch.object(self.oauth, 'provider_config', return_value={
            'client_id': 'desktop-id', 'client_secret': 'server-secret',
        }), mock.patch.object(self.oauth.urllib.request, 'urlopen', return_value=response) as send:
            tokens, client = self.oauth.exchange_code('google', self.payload)
        request = send.call_args.args[0]
        form = urllib.parse.parse_qs(request.data.decode())
        self.assertEqual(request.full_url, 'https://oauth2.googleapis.com/token')
        self.assertEqual(form['code_verifier'], ['v' * 43])
        self.assertEqual(form['client_secret'], ['server-secret'])
        self.assertEqual((tokens, client), ({'id_token': 'jwt'}, 'desktop-id'))

    def test_unregistered_redirects_fail_before_network_or_secret_access(self):
        for redirect in [
            'https://evil.example/oauth/google',
            'http://localhost:43819/oauth/google',
            'http://127.0.0.1:43819/oauth/google?next=evil',
            'http://127.0.0.1:43819/oauth/google#fragment',
            'http://user@127.0.0.1:43819/oauth/google',
            'http://127.0.0.1:80/oauth/google',
            'http://127.0.0.1:bad/oauth/google',
        ]:
            with self.subTest(redirect=redirect), mock.patch.object(self.oauth, 'provider_config') as read:
                with self.assertRaises(ValueError):
                    self.oauth.exchange_code('google', dict(self.payload, desktop_redirect_uri=redirect))
                read.assert_not_called()

    def test_kakao_accepts_only_registered_callback_and_never_uses_google_endpoint(self):
        import json
        response = mock.MagicMock()
        response.__enter__.return_value.read.return_value = json.dumps({'access_token': 'kakao-token'}).encode()
        payload = dict(self.payload, desktop_redirect_uri='http://127.0.0.1:43819/oauth/kakao')
        with mock.patch.object(self.oauth, 'provider_config', return_value={'client_id': 'rest-key'}), mock.patch.object(self.oauth.urllib.request, 'urlopen', return_value=response) as send:
            self.assertEqual(self.oauth.exchange_code('kakao', payload)[0], {'access_token': 'kakao-token'})
            self.assertEqual(send.call_args.args[0].full_url, 'https://kauth.kakao.com/oauth/token')
        with self.assertRaises(ValueError):
            self.oauth.exchange_code('kakao', dict(payload, desktop_redirect_uri='http://127.0.0.1:43820/oauth/kakao'))

    def test_provider_error_does_not_expose_code_or_secret(self):
        import urllib.error
        with mock.patch.object(self.oauth, 'provider_config', return_value={'client_id': 'desktop-id'}), mock.patch.object(self.oauth.urllib.request, 'urlopen', side_effect=urllib.error.URLError('SECRET_CODE_AND_TOKEN')):
            with self.assertRaisesRegex(ValueError, '^Desktop sign-in could not be completed') as raised:
                self.oauth.exchange_code('google', self.payload)
        self.assertNotIn('SECRET_CODE_AND_TOKEN', str(raised.exception))

    def test_google_desktop_identity_rejects_wrong_audience_or_nonce(self):
        for audience, nonce in [('wrong-id', 'nonce'), ('desktop-id', 'wrong-nonce')]:
            with mock.patch.object(social_auth.google_id_token, 'verify_oauth2_token', return_value={
                'aud': audience, 'nonce': nonce,
            }):
                with self.assertRaisesRegex(ValueError, 'does not match'):
                    social_auth._verify_google_identity({'id_token': 'jwt'}, desktop_client_id='desktop-id', desktop_nonce='nonce')

    def test_google_desktop_identity_requires_signed_token_and_verified_email(self):
        with mock.patch.object(social_auth.google_id_token, 'verify_oauth2_token', return_value={
            'aud': 'desktop-id', 'nonce': 'nonce', 'sub': 'subject',
            'email': 'test@example.com', 'email_verified': True,
        }):
            result = social_auth._verify_google_identity({'id_token': 'jwt'}, desktop_client_id='desktop-id', desktop_nonce='nonce')
            self.assertEqual(result.subject, 'subject')


if __name__ == "__main__":
    unittest.main()
