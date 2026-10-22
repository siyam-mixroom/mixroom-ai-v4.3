from __future__ import annotations

import os
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from common import monitoring  # noqa: E402


class _Scope:
    def __init__(self) -> None:
        self.tags = {}
        self.user = None
        self.contexts = {}

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False

    def set_tag(self, key, value):
        self.tags[key] = value

    def set_user(self, user):
        self.user = user

    def set_context(self, name, value):
        self.contexts[name] = value


class _Sdk:
    def __init__(self) -> None:
        self.init_kwargs = None
        self.user = None
        self.captured = []
        self.scope = _Scope()

    def init(self, **kwargs):
        self.init_kwargs = kwargs

    def set_user(self, user):
        self.user = user

    def push_scope(self):
        return self.scope

    def capture_exception(self, error):
        self.captured.append(error)


class MonitoringTests(unittest.TestCase):
    def setUp(self) -> None:
        monitoring._initialized = False
        monitoring._service_name = ""

    def test_local_and_non_prod_stay_quiet(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(monitoring.config, "ENVIRONMENT", "dev"), mock.patch.dict(
            os.environ, {"AWS_LAMBDA_FUNCTION_NAME": "local-fn"}
        ):
            monitoring.init_sentry("mixroom-llm-proxy")
        self.assertIsNone(sdk.init_kwargs)
        self.assertFalse(monitoring.sentry_is_active())

        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(monitoring.config, "ENVIRONMENT", "prod"), mock.patch.dict(
            os.environ, {"AWS_LAMBDA_FUNCTION_NAME": ""}
        ):
            monitoring.init_sentry("mixroom-llm-proxy")
        self.assertIsNone(sdk.init_kwargs)

    def test_production_lambda_reports_without_request_text(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring, "AwsLambdaIntegration", lambda timeout_warning=False: "lambda"
        ), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(monitoring.config, "ENVIRONMENT", "prod"), mock.patch.dict(
            os.environ,
            {
                "AWS_LAMBDA_FUNCTION_NAME": "mixroom-llm-proxy-prod-api",
                "SENTRY_RELEASE": "mixroom-llm-proxy-prod",
            },
        ):
            monitoring.init_sentry("mixroom-llm-proxy")
            self.assertTrue(monitoring.sentry_is_active())

        options = sdk.init_kwargs
        self.assertEqual(options["environment"], "prod")
        self.assertEqual(options["release"], "mixroom-llm-proxy-prod")
        self.assertEqual(options["server_name"], "mixroom-llm-proxy")
        self.assertFalse(options["send_default_pii"])
        self.assertFalse(options["include_local_variables"])
        self.assertEqual(options["max_request_body_size"], "never")
        self.assertEqual(options["traces_sample_rate"], 0.0)
        self.assertEqual(options["integrations"], ["lambda"])
        self.assertIsNotNone(options["before_send_transaction"])
        self.assertEqual(
            options["traces_sampler"](
                {"transaction_context": {"op": "function.aws", "name": "Api"}}
            ),
            0.0,
        )

        event = {
            "request": {
                "url": "https://api.mixroom.ai/v1/llm/v3/responses?token=secret#fragment",
                "data": "the whole song request",
                "query_string": {"username": "siyam"},
                "headers": {
                    "Authorization": "Bearer secret",
                    "X-Api-Key": "sk-supersecretkey123",
                    "Host": "api.mixroom.ai",
                },
            },
            "exception": {
                "values": [
                    {
                        "value": "upstream failed sk-supersecretkey123 Bearer abcdefghijklmnop",
                        "stacktrace": {"frames": [{"vars": {"api_key": "sk-secret"}}]},
                    }
                ]
            },
            "breadcrumbs": {
                "values": [
                    {
                        "message": "password: hunter2",
                        "data": {"url": "https://api.mixroom.ai/v1/llm?token=secret"},
                    }
                ]
            },
            "user": {"id": "user-1", "email": "person@example.com", "ip_address": "1.2.3.4"},
            "contexts": {
                "mixroom": {
                    "user_id": "user-1",
                    "body": "do not keep this",
                    "endpoint": "/v1/llm/v3/responses",
                }
            },
        }
        cleaned = options["before_send"](event, {})
        self.assertNotIn("data", cleaned["request"])
        self.assertNotIn("query_string", cleaned["request"])
        self.assertEqual(
            cleaned["request"]["url"],
            "https://api.mixroom.ai/v1/llm/v3/responses",
        )
        self.assertNotIn("Authorization", cleaned["request"]["headers"])
        self.assertNotIn("X-Api-Key", cleaned["request"]["headers"])
        self.assertEqual(cleaned["request"]["headers"]["Host"], "api.mixroom.ai")
        self.assertNotIn("sk-supersecretkey123", cleaned["exception"]["values"][0]["value"])
        self.assertNotIn("abcdefghijklmnop", cleaned["exception"]["values"][0]["value"])
        self.assertNotIn("vars", cleaned["exception"]["values"][0]["stacktrace"]["frames"][0])
        self.assertNotIn("hunter2", cleaned["breadcrumbs"]["values"][0]["message"])
        self.assertNotIn("token", cleaned["breadcrumbs"]["values"][0]["data"]["url"])
        self.assertEqual(cleaned["user"], {"id": "user-1"})
        self.assertEqual(cleaned["tags"]["server_name"], "mixroom-llm-proxy")
        self.assertNotIn("body", cleaned["contexts"]["mixroom"])
        self.assertEqual(cleaned["contexts"]["mixroom"]["endpoint"], "/v1/llm/v3/responses")

    def test_capture_keeps_the_account_id_and_drops_secrets(self) -> None:
        sdk = _Sdk()
        monitoring._initialized = True
        monitoring._service_name = "mixroom-llm-proxy"
        error = RuntimeError("database write failed")
        with mock.patch.object(monitoring, "sentry_sdk", sdk):
            monitoring.capture_exception(
                error,
                context={
                    "user_id": "user-1",
                    "api_key": "sk-secret",
                    "endpoint": "/v1/llm/responses",
                    "project_snapshot": {"tracks": 4},
                },
                tags={"service": "llm_proxy"},
            )
        self.assertEqual(sdk.captured, [error])
        self.assertEqual(sdk.scope.user, {"id": "user-1"})
        self.assertEqual(sdk.scope.tags["server_name"], "mixroom-llm-proxy")
        self.assertEqual(sdk.scope.tags["service"], "llm_proxy")
        self.assertEqual(
            sdk.scope.contexts["mixroom"],
            {"user_id": "user-1", "endpoint": "/v1/llm/responses"},
        )

    def test_a_broken_scrub_drops_the_event(self) -> None:
        monitoring._service_name = "mixroom-llm-proxy"
        event = {"request": {"data": "do not send this song"}, "user": {"email": "a@b.c"}}
        with mock.patch.object(
            monitoring, "_scrub_request", side_effect=RuntimeError("scrub failed")
        ):
            self.assertIsNone(monitoring._before_send(event, {}))
        self.assertEqual(event["request"]["data"], "do not send this song")

    def test_chat_trace_keeps_the_lyric_and_drops_the_key(self) -> None:
        monitoring._service_name = "mixroom-llm-proxy"
        cleaned = monitoring._before_send_transaction(
            {
                "request": {
                    "url": "https://api.mixroom.ai/v1/llm?token=secret",
                    "headers": {"Authorization": "Bearer abcdefghijklmnop"},
                },
                "user": {"id": "user-1", "email": "person@example.com", "ip_address": "1.2.3.4"},
                "spans": [
                    {
                        "data": {
                            "gen_ai.input.messages": "make the chorus wider",
                            "gen_ai.tool.call.arguments": "sk-supersecretkey123 password: hunter2",
                            "api_key": "should-drop",
                        }
                    }
                ],
            },
            {},
        )
        self.assertEqual(cleaned["request"]["url"], "https://api.mixroom.ai/v1/llm")
        self.assertNotIn("Authorization", cleaned["request"]["headers"])
        self.assertEqual(cleaned["user"], {"id": "user-1"})
        data = cleaned["spans"][0]["data"]
        self.assertEqual(data["gen_ai.input.messages"], "make the chorus wider")
        self.assertNotIn("sk-supersecretkey123", data["gen_ai.tool.call.arguments"])
        self.assertNotIn("hunter2", data["gen_ai.tool.call.arguments"])
        self.assertNotIn("api_key", data)

    def test_stage_named_production_stays_quiet(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(monitoring, "sentry_sdk", sdk), mock.patch.object(
            monitoring.config, "SENTRY_DSN", "https://example.ingest.sentry.io/1"
        ), mock.patch.object(
            monitoring.config, "ENVIRONMENT", "production"
        ), mock.patch.dict(os.environ, {"AWS_LAMBDA_FUNCTION_NAME": "live-fn"}):
            monitoring.init_sentry("mixroom-llm-proxy")
        self.assertIsNone(sdk.init_kwargs)

    def test_account_id_comes_from_verified_claims_only(self) -> None:
        event = {
            "headers": {"Authorization": "Bearer secret-token"},
            "requestContext": {"authorizer": {"jwt": {"claims": {"sub": "user-1"}}}},
        }
        self.assertEqual(monitoring.account_id_from_event(event), "user-1")
        self.assertEqual(monitoring.account_id_from_event({"body": "hello"}), "")


if __name__ == "__main__":
    unittest.main()
