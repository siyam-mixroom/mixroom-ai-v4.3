import importlib
import os
import sys
import unittest
from pathlib import Path
from types import ModuleType, SimpleNamespace
from unittest import mock

_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(_ROOT))
sys.path.insert(0, str(_ROOT / "src"))

_REQUIRED_ENV = {
    "BILLING_EVENTS_TABLE": "billing-events",
    "SUBSCRIPTIONS_TABLE": "subscriptions",
    "ENTITLEMENTS_TABLE": "entitlements",
    "CATALOG_MAPPINGS_TABLE": "catalog-mappings",
    "CUSTOMER_LINKS_TABLE": "customer-links",
    "PURCHASE_TOKENS_TABLE": "purchase-tokens",
    "RECONCILIATION_JOBS_TABLE": "reconcile-jobs",
    "PROJECTION_QUEUE_URL": "https://example.com/queue",
    "COGNITO_USER_POOL_ID": "pool-id",
    "FEEDBACK_SUBMISSIONS_TABLE": "feedback-submissions",
}
for key, value in _REQUIRED_ENV.items():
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
    conditions_stub.Key = mock.Mock()
    sys.modules["boto3.dynamodb"] = dynamodb_stub
    sys.modules["boto3.dynamodb.conditions"] = conditions_stub

if "botocore.exceptions" not in sys.modules:
    botocore_stub = ModuleType("botocore")
    exceptions_stub = ModuleType("botocore.exceptions")

    class _ClientError(Exception):
        def __init__(self, response: dict, operation_name: str = "") -> None:
            super().__init__(operation_name)
            self.response = response

    class _BotoCoreError(Exception):
        pass

    exceptions_stub.ClientError = _ClientError
    exceptions_stub.BotoCoreError = _BotoCoreError
    botocore_stub.exceptions = exceptions_stub
    sys.modules["botocore"] = botocore_stub
    sys.modules["botocore.exceptions"] = exceptions_stub
else:
    exceptions_stub = sys.modules["botocore.exceptions"]
    if not hasattr(exceptions_stub, "BotoCoreError"):
        class _BotoCoreError(Exception):
            pass

        exceptions_stub.BotoCoreError = _BotoCoreError

admin_module = importlib.import_module("src.handlers.api_admin_feedback")
feedback_repo_module = importlib.import_module("src.common.feedback_repository")


class _FakeRepo:
    def list_submissions(self, *, limit=50):
        return {
            "submissions": [
                {
                    "submission_id": "feedback_1",
                    "message_preview": "It broke",
                }
            ],
            "limit": limit,
            "has_more": True,
        }

    def get_submission(self, submission_id):
        if submission_id != "feedback_1":
            raise feedback_repo_module.FeedbackNotFoundError("Feedback submission not found.")
        return {
            "submission_id": submission_id,
            "message": "It broke",
            "source": "daw_chat",
            "allow_email_contact": True,
        }


class _FakeAccessRepo:
    def __init__(self, allowed_emails):
        self.allowed_emails = {email.strip().lower() for email in allowed_emails}

    def is_email_allowed(self, email):
        return email.strip().lower() in self.allowed_emails


class FeedbackPaginationTests(unittest.TestCase):
    def setUp(self):
        self.repo = feedback_repo_module.FeedbackRepository.__new__(
            feedback_repo_module.FeedbackRepository
        )
        self.repo._table = mock.Mock()

    def _items(self, start, stop):
        return [
            {
                "submission_id": f"feedback_{i}",
                "bucket": "feedback",
                "created_at": f"2026-10-14T00:{i:04d}",
            }
            for i in range(start, stop)
        ]

    def test_reads_past_thirteen_row_storage_page(self):
        next_key = {"submission_id": "feedback_12"}
        self.repo._table.query.side_effect = [
            {"Items": self._items(0, 13), "LastEvaluatedKey": next_key},
            {"Items": self._items(13, 51)},
        ]

        payload = self.repo.list_submissions(limit=50)

        self.assertEqual(len(payload["submissions"]), 50)
        self.assertTrue(payload["has_more"])
        self.assertEqual(payload["submissions"][13]["submission_id"], "feedback_13")
        calls = self.repo._table.query.call_args_list
        self.assertEqual(calls[0].kwargs["Limit"], 51)
        self.assertEqual(calls[1].kwargs["Limit"], 38)
        self.assertEqual(calls[1].kwargs["ExclusiveStartKey"], next_key)
        self.repo._table.scan.assert_not_called()

    def test_two_hundred_rows_and_end_of_results(self):
        self.repo._table.query.side_effect = [
            {"Items": self._items(0, 100), "LastEvaluatedKey": {"submission_id": "feedback_99"}},
            {"Items": self._items(100, 200)},
        ]

        payload = self.repo.list_submissions(limit="200")

        self.assertEqual(payload["limit"], 200)
        self.assertEqual(len(payload["submissions"]), 200)
        self.assertFalse(payload["has_more"])

    def test_empty_storage_page_with_cursor_continues_query(self):
        self.repo._table.query.side_effect = [
            {"Items": [], "LastEvaluatedKey": {"submission_id": "feedback_0"}},
            {"Items": self._items(1, 2)},
        ]

        payload = self.repo.list_submissions(limit=50)

        self.assertEqual(len(payload["submissions"]), 1)
        self.assertFalse(payload["has_more"])
        self.repo._table.scan.assert_not_called()

    def test_empty_index_does_not_fall_back_to_scan(self):
        self.repo._table.query.return_value = {"Items": []}

        payload = self.repo.list_submissions()

        self.assertEqual(payload["submissions"], [])
        self.assertFalse(payload["has_more"])
        self.repo._table.scan.assert_not_called()

    def test_scan_fallback_reads_all_pages_before_sorting(self):
        self.repo._table.query.side_effect = feedback_repo_module.BotoCoreError()
        next_key = {"submission_id": "feedback_1"}
        self.repo._table.scan.side_effect = [
            {"Items": self._items(0, 2), "LastEvaluatedKey": next_key},
            {"Items": self._items(2, 4) + [{"bucket": "other"}]},
        ]

        payload = self.repo.list_submissions(limit=2)

        self.assertEqual(
            [row["submission_id"] for row in payload["submissions"]],
            ["feedback_3", "feedback_2"],
        )
        self.assertTrue(payload["has_more"])
        self.assertEqual(payload["warnings"], ["feedback_created_at_idx_unavailable"])
        self.assertEqual(self.repo._table.scan.call_args.kwargs["ExclusiveStartKey"], next_key)

    def test_large_limit_is_bounded(self):
        self.repo._table.query.return_value = {"Items": []}

        payload = self.repo.list_submissions(limit=2000)

        self.assertEqual(payload["limit"], 1000)
        self.assertEqual(self.repo._table.query.call_args.kwargs["Limit"], 1001)


class AdminFeedbackHandlerTests(unittest.TestCase):
    def setUp(self):
        self._original_repo = admin_module.repo
        self._original_access_repo = admin_module.access_repo
        self._original_admin_client_id = admin_module.config.ADMIN_COGNITO_APP_CLIENT_ID
        self._original_admin_pool_id = admin_module.config.ADMIN_COGNITO_USER_POOL_ID
        self._original_cognito_client_id = admin_module.config.COGNITO_APP_CLIENT_ID
        self._original_cognito_pool_id = admin_module.config.COGNITO_USER_POOL_ID
        self._original_extract_claims = admin_module.extract_claims_from_event

    def tearDown(self):
        admin_module.repo = self._original_repo
        admin_module.access_repo = self._original_access_repo
        admin_module.config.ADMIN_COGNITO_APP_CLIENT_ID = self._original_admin_client_id
        admin_module.config.ADMIN_COGNITO_USER_POOL_ID = self._original_admin_pool_id
        admin_module.config.COGNITO_APP_CLIENT_ID = self._original_cognito_client_id
        admin_module.config.COGNITO_USER_POOL_ID = self._original_cognito_pool_id
        admin_module.extract_claims_from_event = self._original_extract_claims

    def _authenticate(self, email="admin@example.com", user_id="admin-user"):
        admin_module.config.ADMIN_COGNITO_APP_CLIENT_ID = "admin-client"
        admin_module.config.ADMIN_COGNITO_USER_POOL_ID = "admin-pool"
        admin_module.extract_claims_from_event = lambda event, audiences=None, user_pool_ids=None, **kwargs: {
            "sub": user_id,
            "email": email,
        }
        admin_module.access_repo = _FakeAccessRepo({email})

    def test_requires_allowlisted_admin(self):
        admin_module.config.ADMIN_COGNITO_APP_CLIENT_ID = "admin-client"
        admin_module.config.ADMIN_COGNITO_USER_POOL_ID = "admin-pool"
        admin_module.extract_claims_from_event = lambda event, audiences=None, user_pool_ids=None, **kwargs: {
            "sub": "admin-user",
            "email": "blocked@example.com",
        }
        admin_module.access_repo = _FakeAccessRepo({"admin@example.com"})

        result = admin_module.handler({}, object())

        self.assertEqual(result["statusCode"], 403)
        self.assertIn("allowlisted", result["body"])

    def test_lists_feedback_submissions(self):
        self._authenticate()
        admin_module.repo = _FakeRepo()

        result = admin_module.handler(
            {
                "rawPath": "/v1/internal/admin/feedback",
                "requestContext": {"http": {"method": "GET"}},
                "queryStringParameters": {"limit": "10"},
            },
            object(),
        )

        self.assertEqual(result["statusCode"], 200)
        self.assertIn('"submission_id": "feedback_1"', result["body"])
        self.assertIn('"requested_email": "admin@example.com"', result["body"])
        self.assertIn('"has_more": true', result["body"])

    def test_returns_feedback_detail(self):
        self._authenticate()
        admin_module.repo = _FakeRepo()

        result = admin_module.handler(
            {
                "rawPath": "/v1/internal/admin/feedback",
                "requestContext": {"http": {"method": "GET"}},
                "queryStringParameters": {"submission_id": "feedback_1"},
            },
            object(),
        )

        self.assertEqual(result["statusCode"], 200)
        self.assertIn('"source": "daw_chat"', result["body"])
        self.assertIn('"submission_id": "feedback_1"', result["body"])
        self.assertIn('"allow_email_contact": true', result["body"])


if __name__ == "__main__":
    unittest.main()
