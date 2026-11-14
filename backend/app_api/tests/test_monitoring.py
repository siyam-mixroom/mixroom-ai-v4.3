from __future__ import annotations

import os
import unittest
from unittest import mock

import support  # noqa: F401
from common import monitoring


class _Sdk:
    def __init__(self) -> None:
        self.init_kwargs = None

    def init(self, **kwargs):
        self.init_kwargs = kwargs


class AppApiMonitoringTests(unittest.TestCase):
    def setUp(self) -> None:
        monitoring._initialized = False
        monitoring._service_name = ""

    def test_only_a_production_lambda_starts_sentry(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring, "AwsLambdaIntegration", lambda timeout_warning=False: "lambda"
        ), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(monitoring.config, "ENVIRONMENT", "prod"), mock.patch.dict(
            os.environ,
            {
                "AWS_LAMBDA_FUNCTION_NAME": "mixroom-app-api-prod-auth",
                "SENTRY_RELEASE": "mixroom-app-api-prod",
            },
        ):
            monitoring.init_sentry("mixroom-app-api-auth")

        self.assertEqual(sdk.init_kwargs["release"], "mixroom-app-api-prod")
        self.assertEqual(sdk.init_kwargs["server_name"], "mixroom-app-api-auth")
        self.assertFalse(sdk.init_kwargs["include_local_variables"])
        self.assertFalse(sdk.init_kwargs["send_default_pii"])
        self.assertEqual(sdk.init_kwargs["traces_sample_rate"], 0.0)
        self.assertEqual(sdk.init_kwargs["max_request_body_size"], "never")
        self.assertNotIn("traces_sampler", sdk.init_kwargs)
        self.assertNotIn("before_send_transaction", sdk.init_kwargs)

        cleaned = sdk.init_kwargs["before_send"](
            {
                "request": {
                    "url": "https://api.mixroom.ai/v1/auth/sign-in?token=secret",
                    "data": '{"password":"hunter2"}',
                    "headers": {
                        "Authorization": "Bearer abcdefghijklmnop",
                        "Host": "api.mixroom.ai",
                    },
                },
                "exception": {
                    "values": [
                        {
                            "value": "sign-in failed sk-supersecretkey123",
                            "stacktrace": {"frames": [{"vars": {"password": "hunter2"}}]},
                        }
                    ]
                },
                "user": {"id": "user-1", "email": "person@example.com"},
                "contexts": {"mixroom": {"email": "person@example.com", "endpoint": "/v1/auth"}},
            },
            {},
        )
        self.assertNotIn("data", cleaned["request"])
        self.assertEqual(cleaned["request"]["url"], "https://api.mixroom.ai/v1/auth/sign-in")
        self.assertNotIn("Authorization", cleaned["request"]["headers"])
        self.assertNotIn("sk-", cleaned["exception"]["values"][0]["value"])
        self.assertNotIn("vars", cleaned["exception"]["values"][0]["stacktrace"]["frames"][0])
        self.assertEqual(cleaned["user"], {"id": "user-1"})
        self.assertNotIn("email", cleaned["contexts"]["mixroom"])

    def test_a_laptop_and_a_broken_scrub_stay_quiet(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(monitoring.config, "ENVIRONMENT", "prod"), mock.patch.dict(
            os.environ, {"AWS_LAMBDA_FUNCTION_NAME": ""}
        ):
            monitoring.init_sentry("mixroom-app-api-auth")
        self.assertIsNone(sdk.init_kwargs)

        monitoring._service_name = "mixroom-app-api-auth"
        with mock.patch.object(
            monitoring, "_scrub_request", side_effect=RuntimeError("scrub failed")
        ):
            self.assertIsNone(
                monitoring._before_send({"request": {"data": "password"}}, {})
            )

    def test_request_context_alias_does_not_keep_secrets(self) -> None:
        scope_box = {}

        class _Scope:
            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def set_tag(self, key, value):
                scope_box.setdefault("tags", {})[key] = value

            def set_user(self, user):
                scope_box["user"] = user

            def set_context(self, name, value):
                scope_box.setdefault("contexts", {})[name] = value

        sdk = mock.Mock()
        sdk.push_scope.return_value = _Scope()
        monitoring._initialized = True
        monitoring._service_name = "mixroom-app-api-billing"
        with mock.patch.object(monitoring, "sentry_sdk", sdk):
            monitoring.capture_exception(
                RuntimeError("billing failed"),
                request_context={
                    "user_id": "user-9",
                    "token": "secret",
                    "endpoint": "/v1/billing/web/checkout-session",
                },
            )
        self.assertEqual(scope_box["user"], {"id": "user-9"})
        self.assertEqual(
            scope_box["contexts"]["mixroom"],
            {"user_id": "user-9", "endpoint": "/v1/billing/web/checkout-session"},
        )

    def test_release_defaults_to_the_stack_name(self) -> None:
        with mock.patch.object(monitoring.config, "ENVIRONMENT", "prod"), mock.patch.dict(os.environ, clear=False):
            os.environ.pop("SENTRY_RELEASE", None)
            self.assertEqual(monitoring._release_name("mixroom-app-api-auth"), "mixroom-app-api-prod")
            os.environ["SENTRY_RELEASE"] = "custom"
            self.assertEqual(monitoring._release_name("mixroom-app-api-auth"), "custom")
        with mock.patch.object(monitoring.config, "ENVIRONMENT", ""), mock.patch.dict(os.environ, clear=False):
            os.environ.pop("SENTRY_RELEASE", None)
            self.assertEqual(monitoring._release_name("mixroom-app-api-auth"), "mixroom-app-api-auth")


if __name__ == "__main__":
    unittest.main()
