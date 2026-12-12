from copy import deepcopy
import importlib
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from support import decode_json_response

feature_flags = importlib.import_module("src.common.feature_flags")
handler_module = importlib.import_module("src.handlers.api_feature_flags")


class _ConditionalFailure(Exception):
    pass


class _ConditionAttribute:
    def __init__(self, name):
        self.name = name

    def eq(self, value):
        return lambda item: self.name in item and item[self.name] == value

    def not_exists(self):
        return lambda item: self.name not in item


class _FakeTable:
    meta = SimpleNamespace(
        client=SimpleNamespace(
            exceptions=SimpleNamespace(
                ConditionalCheckFailedException=_ConditionalFailure,
            )
        )
    )

    def __init__(self):
        self.item = None
        self.before_write = None
        self.writes = 0

    def get_item(self, Key, ConsistentRead=False):
        assert ConsistentRead
        return {"Item": deepcopy(self.item)} if self.item else {}

    def update_item(self, Key, ConditionExpression, UpdateExpression,
                    ExpressionAttributeNames, ExpressionAttributeValues, ReturnValues):
        assert ReturnValues == "ALL_NEW"
        self.writes += 1
        if self.before_write:
            self.before_write()
        if not ConditionExpression(self.item or {}):
            raise _ConditionalFailure
        self.item = {
            "flag_set_key": Key["flag_set_key"],
            "kind": ExpressionAttributeValues[":kind"],
            "payload": ExpressionAttributeValues[":payload"],
            "updated_at": ExpressionAttributeValues[":updated_at"],
            "updated_by_user_id": ExpressionAttributeValues[":updated_by_user_id"],
            "updated_by_email": ExpressionAttributeValues[":updated_by_email"],
        }
        return {"Attributes": self.item}


class FeatureFlagsRepositoryTests(unittest.TestCase):
    def setUp(self):
        attr = patch.object(feature_flags, "Attr", _ConditionAttribute)
        sleep = patch.object(feature_flags, "sleep")
        attr.start()
        sleep.start()
        self.addCleanup(attr.stop)
        self.addCleanup(sleep.stop)

    def test_defaults_to_no_remote_overrides(self):
        repo = feature_flags.FeatureFlagsRepository()
        repo._table = _FakeTable()

        payload = repo.get_flags()

        self.assertEqual(payload["flags"], {})
        self.assertEqual(payload["source"], "default")
        self.assertTrue(payload["configurable"])

    def test_updates_supported_flags(self):
        repo = feature_flags.FeatureFlagsRepository()
        repo._table = _FakeTable()

        payload = repo.update_flags(
            flags={
                "account_plan_billing_enabled": True,
                "subscription_enforcement_enabled": False,
                "iap_purchases_enabled": True,
                "cloud_projects_enabled": True,
            },
            updated_by_user_id="admin-1",
            updated_by_email="Admin@Example.com",
        )

        self.assertTrue(payload["flags"]["account_plan_billing_enabled"])
        self.assertFalse(payload["flags"]["subscription_enforcement_enabled"])
        self.assertTrue(payload["flags"]["iap_purchases_enabled"])
        self.assertTrue(payload["flags"]["cloud_projects_enabled"])
        self.assertEqual(payload["updated_by_email"], "admin@example.com")

    def test_rejects_unknown_flags(self):
        repo = feature_flags.FeatureFlagsRepository()
        repo._table = _FakeTable()

        with self.assertRaises(ValueError):
            repo.update_flags(
                flags={"unknown_flag": True},
                updated_by_user_id="admin-1",
                updated_by_email="admin@example.com",
            )

    def test_conflict_retries_with_latest_payload_and_keeps_unknown_keys(self):
        repo = feature_flags.FeatureFlagsRepository()
        table = _FakeTable()
        repo._table = table
        table.item = {
            "payload": {"flags": {"cloud_projects_enabled": True, "future_key": 7},
                        "future_metadata": {"active": True}}
        }

        def concurrent_writer():
            table.item["payload"]["flags"]["iap_purchases_enabled"] = True
            table.before_write = None

        table.before_write = concurrent_writer
        payload = repo.update_flags(
            flags={"general_midi_creation_enabled": False},
            updated_by_user_id="admin-1",
            updated_by_email="admin@example.com",
        )
        self.assertEqual(table.writes, 2)
        self.assertEqual(payload["flags"], {
            "cloud_projects_enabled": True,
            "iap_purchases_enabled": True,
            "general_midi_creation_enabled": False,
        })
        self.assertEqual(table.item["payload"]["flags"]["future_key"], 7)
        self.assertEqual(table.item["payload"]["future_metadata"], {"active": True})

    def test_missing_payload_can_be_created_with_only_the_requested_flag(self):
        repo = feature_flags.FeatureFlagsRepository()
        repo._table = _FakeTable()
        result = repo.update_flags(
            flags={"general_midi_creation_enabled": True},
            updated_by_user_id="admin-1",
            updated_by_email="admin@example.com",
        )
        self.assertEqual(result["flags"], {"general_midi_creation_enabled": True})

    def test_conflicts_terminate_and_an_empty_patch_does_not_write(self):
        repo = feature_flags.FeatureFlagsRepository()
        table = _FakeTable()
        repo._table = table
        counter = iter(range(5))
        table.before_write = lambda: setattr(
            table, "item", {"payload": {"version": next(counter)}}
        )
        actor = {"updated_by_user_id": "admin-1", "updated_by_email": "admin@example.com"}
        with self.assertRaises(ValueError):
            repo.update_flags(flags={}, **actor)
        self.assertEqual(table.writes, 0)
        with self.assertRaises(_ConditionalFailure):
            repo.update_flags(flags={"general_midi_creation_enabled": False}, **actor)
        self.assertEqual(table.writes, 5)
        self.assertEqual(table.item["payload"], {"version": 4})


class FeatureFlagsHandlerTests(unittest.TestCase):
    def setUp(self):
        self.original_repo = handler_module.repo
        self.original_extract_user_id = handler_module.extract_user_id_from_event

    def tearDown(self):
        handler_module.repo = self.original_repo
        handler_module.extract_user_id_from_event = self.original_extract_user_id

    def test_returns_feature_flags_for_authenticated_user(self):
        handler_module.repo = type(
            "Repo",
            (),
            {
                "get_flags": lambda self: {
                    "flags": {"account_plan_billing_enabled": True},
                    "source": "remote",
                }
            },
        )()
        handler_module.extract_user_id_from_event = lambda event: "user-1"

        response = handler_module.handler(
            {
                "rawPath": "/v1/feature-flags",
                "requestContext": {"http": {"method": "GET"}},
            },
            object(),
        )

        self.assertEqual(response["statusCode"], 200)
        payload = decode_json_response(response)
        self.assertTrue(payload["flags"]["account_plan_billing_enabled"])
        self.assertEqual(payload["requested_by_user_id"], "user-1")

    def test_requires_authentication(self):
        handler_module.extract_user_id_from_event = lambda event: ""

        response = handler_module.handler({}, object())

        self.assertEqual(response["statusCode"], 401)


if __name__ == "__main__":
    unittest.main()
