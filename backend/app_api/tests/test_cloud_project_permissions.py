import copy
import importlib
import json
import re
from io import BytesIO
import unittest
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from src.common import collaboration_repository as repository_module
from src.common.cloud_project_permissions import resolve_cloud_project_group_access
from src.common.collaboration_repository import CollaborationRepository


def group_record(**changes):
    return {
        "entity_id": "cloud_project_group#cp-1",
        "entity_type": "cloud_project_group",
        "group_id": "cp-1",
        "original_project_id": "cp-1",
        "owner_user_id": "owner",
        "user_id": "owner",
        "status": "active",
        "access_version": 0,
        **changes,
    }


def project_record(**changes):
    return {
        "entity_id": "cloud_project#cp-1",
        "entity_type": "cloud_project",
        "project_id": "cp-1",
        "user_id": "owner",
        "name": "First mix",
        "status": "active",
        "storage_mode": "s3_mixroom",
        "document_bucket": "projects",
        "document_key": "users/owner/projects/cp-1/latest.mixroom",
        "document_revision": 4,
        "document_size_bytes": 128,
        **changes,
    }


class ConditionalTable:
    """Small atomic store for the equality/absence conditions used here.

    Unsupported expressions fail the test. This models races and rollback, not
    the AWS transport; a deployed DynamoDB check is still required before use.
    """

    def __init__(self, *records):
        self.items = {item["entity_id"]: copy.deepcopy(item) for item in records}
        self.name = "collaboration"
        self.meta = SimpleNamespace(client=self)
        self.reads = []
        self.transactions = []
        self.before_transaction = None
        self.put_item = mock.Mock(side_effect=AssertionError("Unexpected legacy write"))
        self.delete_item = mock.Mock(side_effect=AssertionError("Unexpected legacy delete"))

    def get_item(self, **args):
        self.reads.append(args)
        return {"Item": copy.deepcopy(self.items.get(args["Key"]["entity_id"]))}

    def _condition_matches(self, operation, current):
        names = operation.get("ExpressionAttributeNames", {})
        values = operation.get("ExpressionAttributeValues", {})
        for clause in operation.get("ConditionExpression", "").split(" AND "):
            if not clause:
                continue
            absent = re.fullmatch(r"attribute_not_exists\(([^)]+)\)", clause)
            if absent:
                if names.get(absent[1], absent[1]) in current:
                    return False
                continue
            equal = re.fullmatch(r"([#\w]+) = (:\w+)", clause)
            if not equal:
                raise AssertionError(f"Unsupported condition: {clause}")
            field = names.get(equal[1], equal[1])
            if field not in current or current[field] != values[equal[2]]:
                return False
        return True

    def transact_write_items(self, *, TransactItems):
        self.transactions.append(copy.deepcopy(TransactItems))
        if self.before_transaction:
            hook, self.before_transaction = self.before_transaction, None
            hook()
        for entry in TransactItems:
            operation = next(iter(entry.values()))
            key = operation.get("Key") or {"entity_id": operation["Item"]["entity_id"]}
            if not self._condition_matches(operation, self.items.get(key["entity_id"], {})):
                raise repository_module.ClientError({
                    "Error": {"Code": "TransactionCanceledException"},
                    "CancellationReasons": [{"Code": "ConditionalCheckFailed"}],
                }, "TransactWriteItems")
        next_items = copy.deepcopy(self.items)
        for entry in TransactItems:
            kind, operation = next(iter(entry.items()))
            if kind == "Put":
                next_items[operation["Item"]["entity_id"]] = copy.deepcopy(operation["Item"])
            elif kind == "Delete":
                next_items.pop(operation["Key"]["entity_id"], None)
            elif kind == "Update":
                current = next_items[operation["Key"]["entity_id"]]
                names = operation.get("ExpressionAttributeNames", {})
                values = operation["ExpressionAttributeValues"]
                for assignment in operation["UpdateExpression"].removeprefix("SET ").split(", "):
                    field, value = assignment.split(" = ")
                    current[names.get(field, field)] = values[value]
            elif kind != "ConditionCheck":
                raise AssertionError(f"Unsupported transaction: {kind}")
        self.items = next_items


class CloudProjectPermissionPolicyTests(unittest.TestCase):
    def test_permission_matrix(self):
        for caller, granted_role, expected in [
            ("owner", None, ("owner", True, True, True, True)),
            ("recipient", "editor", ("editor", True, True, False, False)),
            ("recipient", "viewer", ("viewer", True, False, False, False)),
            ("recipient", None, ("none", False, False, False, False)),
        ]:
            with self.subTest(role=granted_role, caller=caller):
                grant = {
                    "entity_type": "cloud_project_grant", "group_id": "cp-1",
                    "user_id": "recipient", "status": "active", "role": granted_role,
                }
                access = resolve_cloud_project_group_access(caller, group_record(), grant)
                self.assertEqual(access, dict(zip(
                    ("role", "can_read", "can_write", "can_delete", "can_manage_access"),
                    expected,
                )))

    def test_invalid_or_revoked_grants_cannot_authorize(self):
        valid = {
            "entity_type": "cloud_project_grant", "group_id": "cp-1",
            "user_id": "recipient", "status": "active", "role": "editor",
        }
        for changes in [
            {"entity_type": "membership"}, {"group_id": "other"}, {"user_id": "other"},
            {"status": "revoked"}, {"status": "pending"}, {"role": "owner"},
            {"role": []}, {"role": {}}, {"user_id": 123},
        ]:
            with self.subTest(changes=changes):
                access = resolve_cloud_project_group_access("recipient", group_record(), {**valid, **changes})
                self.assertEqual(access["role"], "none")

    def test_group_state_and_owner_are_authoritative(self):
        grant = {
            "entity_type": "cloud_project_grant", "group_id": "cp-1",
            "user_id": "recipient", "status": "active", "role": "viewer",
        }
        for status in ("deleted", "archived", "unknown", None, [], {}):
            with self.subTest(status=status):
                self.assertEqual(resolve_cloud_project_group_access("owner", group_record(status=status))["role"], "none")
        preparing = group_record(status="preparing")
        self.assertEqual(resolve_cloud_project_group_access("owner", preparing)["role"], "owner")
        self.assertEqual(resolve_cloud_project_group_access("recipient", preparing, grant)["role"], "none")
        for group in ({}, group_record(owner_user_id=""), group_record(entity_type="workspace")):
            self.assertEqual(resolve_cloud_project_group_access("owner", group)["role"], "none")
        self.assertEqual(resolve_cloud_project_group_access(None, group_record())["role"], "none")
        self.assertEqual(resolve_cloud_project_group_access("recipient", group_record(
            general_access="anyone_with_link", role="owner", user_id="recipient",
        ))["role"], "none")


class CloudProjectGroupRepositoryTests(unittest.TestCase):
    def setUp(self):
        self.repository = CollaborationRepository.__new__(CollaborationRepository)
        self.table = ConditionalTable(project_record())
        self.repository._table = self.table
        self.objects = mock.Mock()
        self.objects.generate_presigned_url.return_value = "https://objects.example/download"
        self.objects.get_object.side_effect = lambda **_: {"Body": BytesIO(b"mixroom bundle")}
        self.repository._object_client = lambda: self.objects
        self.repository._list_by_index = lambda _index, field, value: [
            copy.deepcopy(item) for item in self.table.items.values() if item.get(field) == value
        ]
        self.repository.list_memberships = lambda **_: []
        self.repository.get_workspace = lambda _: {"workspace_id": "ws-1", "status": "active"}
        patch = mock.patch.object(repository_module.config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "projects")
        patch.start()
        self.addCleanup(patch.stop)

    def add_group(self, **changes):
        group = group_record(**changes)
        self.table.items[group["entity_id"]] = group
        return group

    def link_project(self, **changes):
        project = project_record(group_id="cp-1", **changes)
        self.table.items[project["entity_id"]] = project

    def test_preparation_is_stable_owner_only_and_does_not_migrate_source(self):
        first = self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.assertEqual(first["group_id"], "cp-1")
        self.assertEqual(first["owner_user_id"], "owner")
        self.assertEqual(first["status"], "preparing")
        self.assertNotIn("group_id", self.table.items["cloud_project#cp-1"])
        self.table.items["cloud_project#cp-1"]["name"] = "Renamed mix"
        self.assertEqual(self.repository.ensure_cloud_project_group("owner", "cp-1"), first)
        self.assertEqual(len(self.table.transactions), 1)
        self.assertTrue(all(read["ConsistentRead"] for read in self.table.reads))
        # Preparation keeps the legacy owner's editable project working.
        self.assertTrue(self.repository.get_user_cloud_project("owner", "cp-1")["can_write"])
        with self.assertRaises(FileNotFoundError):
            self.repository.ensure_cloud_project_group("other", "cp-1")

    def test_invalid_sources_are_not_prepared(self):
        for changes in [
            {"workspace_id": "ws-1"}, {"organization_id": "org-1"},
            {"status": "archived"}, {"storage_mode": "s3_json"}, {"document_key": ""},
        ]:
            with self.subTest(changes=changes):
                self.table.items["cloud_project#cp-1"] = project_record(**changes)
                with self.assertRaises(ValueError):
                    self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.assertEqual(self.table.transactions, [])

    def test_preparation_cannot_replace_an_owner_or_tombstone(self):
        for changes in ({"owner_user_id": "other"}, {"status": "deleted"}, {"group_id": "other"}):
            with self.subTest(changes=changes):
                self.add_group(**changes)
                with self.assertRaises(PermissionError):
                    self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.assertEqual(self.table.transactions, [])

    def test_preparation_handles_concurrent_retry_without_duplicate_group(self):
        concurrent = group_record(status="preparing")
        self.table.before_transaction = lambda: self.table.items.update({concurrent["entity_id"]: concurrent})
        self.assertEqual(self.repository.ensure_cloud_project_group("owner", "cp-1"), concurrent)
        self.assertEqual(len(self.table.items), 2)

    def test_preparation_checks_source_again_atomically(self):
        for changes in [
            {"document_revision": 5}, {"document_key": "new.mixroom"}, {"user_id": "other"},
            {"status": "archived"}, {"workspace_id": "ws-1"}, {"group_id": "other"},
        ]:
            with self.subTest(changes=changes):
                self.table.items = {"cloud_project#cp-1": project_record()}
                self.table.before_transaction = lambda: self.table.items["cloud_project#cp-1"].update(changes)
                with self.assertRaises(ValueError):
                    self.repository.ensure_cloud_project_group("owner", "cp-1")
                self.assertNotIn("cloud_project_group#cp-1", self.table.items)

    def test_legacy_source_without_revision_or_with_empty_scope_can_be_prepared(self):
        project = project_record(workspace_id="", organization_id="")
        del project["document_revision"]
        self.table.items[project["entity_id"]] = project
        self.assertEqual(self.repository.ensure_cloud_project_group("owner", "cp-1")["status"], "preparing")

    def test_preparing_grants_cannot_open_the_group_to_collaborators(self):
        self.add_group(status="preparing")
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        with self.assertRaises(FileNotFoundError):
            self.repository.get_cloud_project_group_access("recipient", "cp-1")

    def test_grant_change_and_revoke_are_owner_only_and_idempotent(self):
        self.add_group()
        for role in ("viewer", "editor", None):
            record = self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", role)
            count = len(self.table.transactions)
            self.assertEqual(self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", role), record)
            self.assertEqual(len(self.table.transactions), count)
            if role:
                self.assertEqual(self.repository.get_cloud_project_group_access("recipient", "cp-1")["role"], role)
                with self.assertRaises(PermissionError):
                    self.repository.set_cloud_project_group_grant("recipient", "cp-1", "other", "viewer")
            else:
                with self.assertRaises(FileNotFoundError):
                    self.repository.get_cloud_project_group_access("recipient", "cp-1")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], 3)
        self.assertEqual(self.repository.set_cloud_project_group_grant("owner", "cp-1", "uninvited", None), {})
        with self.assertRaises(FileNotFoundError):
            self.repository.set_cloud_project_group_grant("stranger", "cp-1", "other", "viewer")
        for recipient, role in [("owner", "viewer"), ("", "editor"), ("recipient", "owner"), ("recipient", [])]:
            with self.subTest(recipient=recipient, role=role), self.assertRaises(ValueError):
                self.repository.set_cloud_project_group_grant("owner", "cp-1", recipient, role)

    def test_grant_write_cannot_race_group_change_or_deletion(self):
        for changes in ({"access_version": 1}, {"status": "deleted"}, {"owner_user_id": "other"}):
            with self.subTest(changes=changes):
                self.table.items = {"cloud_project#cp-1": project_record()}
                group = self.add_group()
                self.table.before_transaction = lambda: group.update(changes)
                with self.assertRaises(ValueError):
                    self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "viewer")
                self.assertFalse(any(item["entity_type"] == "cloud_project_grant" for item in self.table.items.values()))

    def test_unexpected_transaction_error_is_not_misreported_as_a_conflict(self):
        error = repository_module.ClientError({"Error": {"Code": "AccessDeniedException"}}, "TransactWriteItems")
        self.table.before_transaction = mock.Mock(side_effect=error)
        with self.assertRaises(repository_module.ClientError) as caught:
            self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.assertIs(caught.exception, error)

    def test_failed_grant_read_cannot_silently_acknowledge_revocation(self):
        self.add_group()
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        key = self.repository._cloud_project_grant_entity_id("cp-1", "recipient")
        error = repository_module.ClientError({"Error": {"Code": "InternalServerError"}}, "GetItem")
        original_read = self.table.get_item

        def fail_grant_read(**args):
            if args["Key"]["entity_id"] == key:
                raise error
            return original_read(**args)

        self.table.get_item = fail_grant_read
        with self.assertRaises(repository_module.ClientError):
            self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.assertEqual(self.table.items[key]["status"], "active")
        self.assertEqual(len(self.table.transactions), 1)

    def test_failed_cloud_read_cannot_overwrite_an_existing_record(self):
        self.add_group()
        self.link_project()
        error = repository_module.ClientError({"Error": {"Code": "InternalServerError"}}, "GetItem")
        self.table.get_item = mock.Mock(side_effect=error)
        for call in (
            lambda: self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 128}),
            lambda: self.repository.save_cloud_project({"workspace_id": "ws-1", "project_id": "cp-1", "document": {}}),
        ):
            with self.assertRaises(repository_module.ClientError):
                call()
        self.assertEqual(self.objects.mock_calls, [])
        self.table.put_item.assert_not_called()
        self.assertEqual(self.table.items["cloud_project#cp-1"]["group_id"], "cp-1")

    def test_grant_pair_keys_are_unambiguous_and_mismatched_records_are_rejected(self):
        self.assertNotEqual(
            self.repository._cloud_project_grant_entity_id("a:b", "c"),
            self.repository._cloud_project_grant_entity_id("a", "b:c"),
        )
        self.add_group()
        key = self.repository._cloud_project_grant_entity_id("cp-1", "recipient")
        self.table.items[key] = {"entity_id": key, "entity_type": "cloud_project_grant", "group_id": "other", "user_id": "recipient", "status": "active", "role": "viewer"}
        with self.assertRaises(ValueError):
            self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "viewer")
        with self.assertRaises(FileNotFoundError):
            self.repository.get_cloud_project_group_access("recipient", "cp-1")

    def test_group_records_do_not_consume_project_slots_or_duplicate_owned_list(self):
        self.add_group()
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "viewer")
        self.assertEqual(len(self.repository.list_owned_cloud_projects("owner")), 1)
        self.assertEqual(self.repository.cloud_project_storage_usage("owner"), {"project_count": 1, "used_bytes": 128})
        self.assertEqual(self.repository.cloud_project_storage_usage("recipient"), {"project_count": 0, "used_bytes": 0})

    def test_client_payload_cannot_create_group_ownership_or_a_grant(self):
        def put_item(Item, **conditions):
            self.assertTrue(self.table._condition_matches(conditions, self.table.items.get(Item["entity_id"], {})))
            self.table.items[Item["entity_id"]] = Item
        self.table.put_item.side_effect = put_item
        result = self.repository.create_cloud_project_upload("owner", {
            "project_id": "cp-1", "size_bytes": 128,
            "group_id": "fabricated", "owner_user_id": "other", "role": "editor",
        })
        self.assertEqual(result["user_id"], "owner")
        self.assertNotIn("group_id", result)
        self.assertNotIn("owner_user_id", result)
        self.assertNotIn("role", result)
        self.assertEqual({item["entity_type"] for item in self.table.items.values()},
                         {"cloud_project", "cloud_project_quota"})

    def test_grouped_reads_are_owner_only_until_client_and_download_protocol_are_ready(self):
        self.add_group()
        self.link_project()
        self.assertFalse(self.repository.get_user_cloud_project("owner", "cp-1")["can_write"])
        self.assertFalse(self.repository.get_cloud_project_download_url("owner", "cp-1")["can_write"])
        self.assertFalse(self.repository.build_user_access_snapshot("owner")["cloud_projects"][0]["can_write"])
        for role in ("viewer", "editor"):
            self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", role)
            for read in (self.repository.get_user_cloud_project, self.repository.get_cloud_project_download_url):
                with self.subTest(role=role, read=read.__name__), self.assertRaises(PermissionError):
                    read("recipient", "cp-1")
            self.assertEqual(self.repository.build_user_access_snapshot("recipient")["cloud_projects"], [])

    def test_group_marker_never_falls_back_to_legacy_owner_or_workspace_access(self):
        self.add_group()
        for changes in [
            {"group_id": "missing"}, {"group_id": ""}, {"status": "archived"},
            {"user_id": "other"}, {"workspace_id": "ws-1"}, {"organization_id": "org-1"},
        ]:
            with self.subTest(changes=changes):
                self.table.items["cloud_project#cp-1"] = project_record(group_id="cp-1")
                self.table.items["cloud_project#cp-1"].update(changes)
                with self.assertRaises(FileNotFoundError):
                    self.repository.get_user_cloud_project("owner", "cp-1")
                self.assertEqual(self.repository.build_user_access_snapshot("owner")["cloud_projects"], [])
        self.link_project()
        self.add_group(status="deleted")
        with self.assertRaises(FileNotFoundError):
            self.repository.get_cloud_project_download_url("owner", "cp-1")

    def test_all_legacy_grouped_mutations_stop_before_storage_side_effects(self):
        self.add_group()
        self.link_project(pending_upload_key="pending.mixroom", pending_upload_size_bytes=128)
        calls = [
            lambda: self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 128}),
            lambda: self.repository.complete_personal_cloud_project_upload("owner", "cp-1"),
            lambda: self.repository.abort_personal_cloud_project_upload("owner", "cp-1"),
            lambda: self.repository.update_user_cloud_project("owner", "cp-1", {"document": {}, "expected_revision": 4}),
            lambda: self.repository.delete_personal_cloud_project("owner", "cp-1"),
            lambda: self.repository.save_cloud_project({"workspace_id": "ws-1", "project_id": "cp-1", "document": {}}),
        ]
        for call in calls:
            with self.assertRaises(PermissionError):
                call()
        self.assertEqual(self.objects.mock_calls, [])
        self.table.put_item.assert_not_called()
        self.table.delete_item.assert_not_called()

    def test_existing_http_routes_do_not_expose_or_mutate_shared_groups(self):
        handler = importlib.import_module("src.handlers.api_collaboration")
        self.add_group()
        self.link_project(pending_upload_size_bytes=128)
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        routes = [
            ("GET", "/v1/cloud-projects/cp-1", {}),
            ("GET", "/v1/cloud-projects/cp-1/download", {}),
            ("POST", "/v1/cloud-projects/me", {"project_id": "cp-1", "size_bytes": 128}),
            ("POST", "/v1/cloud-projects/cp-1/complete", {}),
            ("PUT", "/v1/cloud-projects/cp-1", {"document": {}, "expected_revision": 4}),
            ("DELETE", "/v1/cloud-projects/cp-1", {}),
        ]
        with mock.patch.object(handler, "repo", self.repository), \
            mock.patch.object(handler, "extract_user_id_from_event", return_value="recipient"), \
            mock.patch.object(handler, "_enforce_cloud_project_quota", return_value={}), \
            mock.patch.object(handler, "log_request_complete"):
            for method, path, body in routes:
                with self.subTest(method=method, path=path):
                    response = handler.handler({"rawPath": path, "requestContext": {"http": {"method": method}}, "body": json.dumps(body)}, None)
                    self.assertEqual(response["statusCode"], 403)
        self.assertEqual(self.objects.mock_calls, [])
        self.table.put_item.assert_not_called()
        self.table.delete_item.assert_not_called()


if __name__ == "__main__":
    unittest.main()
