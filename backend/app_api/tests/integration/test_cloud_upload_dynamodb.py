"""Opt-in real SDK + DynamoDB Local tests; no cloud credentials or AWS writes.

Run in a fresh interpreter with CLOUD_UPLOAD_DYNAMODB_ENDPOINT pointing to a
loopback DynamoDB Local server. The unit suite intentionally stubs boto3.
"""
import os
from pathlib import Path
import sys
import threading
import base64
import hashlib
from decimal import Decimal
import unittest
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

ENDPOINT = os.environ.get("CLOUD_UPLOAD_DYNAMODB_ENDPOINT", "")
if ENDPOINT:
    from urllib.parse import urlsplit
    parsed = urlsplit(ENDPOINT)
    if parsed.scheme != "http" or parsed.hostname not in ("127.0.0.1", "localhost", "::1"):
        raise RuntimeError("Upload integration tests require a loopback DynamoDB Local endpoint.")
    # Import real SDK modules before the unit support module installs stubs.
    import boto3
    import boto3.dynamodb.conditions
    import boto3.dynamodb.types
    import botocore.exceptions
    from botocore.config import Config
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    import test_cloud_project_upload_sessions as fixture_module
    from test_cloud_project_permissions import project_record


@unittest.skipUnless(ENDPOINT, "Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT to run DynamoDB Local checks")
class CloudUploadDynamoDBTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixture_module.CloudProjectUploadSessionTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        resource = boto3.resource("dynamodb", endpoint_url=ENDPOINT,
            region_name="us-east-1", aws_access_key_id="localtest", aws_secret_access_key="localtest",
            config=Config(connect_timeout=2, read_timeout=10, retries={"max_attempts": 0}))
        self.table = resource.create_table(TableName="cloud-upload-test-" + uuid4().hex,
            KeySchema=[{"AttributeName": "entity_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "entity_id", "AttributeType": "S"},
                {"AttributeName": "entity_type", "AttributeType": "S"}, {"AttributeName": "updated_at", "AttributeType": "S"},
                {"AttributeName": "user_id", "AttributeType": "S"}, {"AttributeName": "group_id", "AttributeType": "S"}],
            GlobalSecondaryIndexes=[{"IndexName": "type_updated_idx", "KeySchema": [
                {"AttributeName": "entity_type", "KeyType": "HASH"}, {"AttributeName": "updated_at", "KeyType": "RANGE"}],
                "Projection": {"ProjectionType": "ALL"}},
                {"IndexName": "user_updated_idx", "KeySchema": [
                    {"AttributeName": "user_id", "KeyType": "HASH"}, {"AttributeName": "updated_at", "KeyType": "RANGE"}],
                    "Projection": {"ProjectionType": "ALL"}},
                {"IndexName": "group_entity_idx", "KeySchema": [
                    {"AttributeName": "group_id", "KeyType": "HASH"}, {"AttributeName": "entity_id", "KeyType": "RANGE"}],
                    "Projection": {"ProjectionType": "KEYS_ONLY"}}],
            BillingMode="PAY_PER_REQUEST")
        self.addCleanup(self.table.delete)
        self.table.put_item(Item=project_record())
        self.fixture.repository._table = self.table
        self.repo = self.fixture.repository
        self.repo.reconcile_cloud_project_owner_quota("owner")

    def read(self, entity_id):
        return self.table.get_item(Key={"entity_id": entity_id}, ConsistentRead=True).get("Item", {})

    def upload(self, operation="save-1", revision=4):
        result = self.repo.initialize_cloud_project_upload_session("owner", {
            **self.fixture.payload, "operation_id": operation, "expected_revision": revision,
        })
        self.fixture.objects.upload(result["upload_url"], self.fixture.body)
        return result

    def growing_upload(self, size=180):
        self.fixture.body = b"a" * size
        self.fixture.payload.update(size_bytes=size, content_md5=base64.b64encode(hashlib.md5(self.fixture.body).digest()).decode())

    def quota(self):
        return self.read("cloud_project_quota#owner")

    def test_concurrent_quota_admission_and_duplicate_initialization_at_limit(self):
        self.growing_upload()
        self.repo.ensure_cloud_project_group("owner", "cp-1")
        for operations in (("one", "two"), ("same", "same")):
            with self.subTest(operations=operations):
                barrier, local = threading.Barrier(2), threading.local()
                def entitlement(_):
                    if not getattr(local, "arrived", False):
                        local.arrived = True
                        barrier.wait(timeout=10)
                    return {"capabilities": {"cloud_projects": True},
                            "limits": {"cloud_projects": 1, "storage_gb": Decimal(180) / (1024 ** 3)}}
                self.repo._personal_cloud_quota_entitlement = entitlement
                def initialize(op):
                    try:
                        return self.repo.initialize_cloud_project_upload_session("owner", {**self.fixture.payload, "operation_id": op})
                    except PermissionError:
                        return None
                with ThreadPoolExecutor(max_workers=2) as pool:
                    results = list(pool.map(initialize, operations))
                self.assertEqual(sum(r is not None for r in results), 1 if operations[0] != operations[1] else 2)
                self.assertEqual(self.quota()["reserved_bytes"], 52)
                for op in set(operations):
                    try:
                        self.repo.abort_cloud_project_upload_session("owner", op)
                    except FileNotFoundError:
                        pass
                self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_growing_duplicate_completion_reconciles_once(self):
        self.growing_upload()
        self.upload()
        barrier = threading.Barrier(2)
        original = self.fixture.objects._copy
        def copy(**args):
            result = original(**args)
            barrier.wait(timeout=10)
            return result
        self.fixture.objects.copy_object.side_effect = copy
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.repo.complete_cloud_project_upload_session("owner", "save-1"), range(2)))
        self.assertEqual(results[0], results[1])
        self.assertEqual((self.quota()["published_bytes"], self.quota()["reserved_bytes"], self.quota()["project_count"]), (180, 0, 1))
        self.assertEqual(len(self.fixture.objects.objects), 1)

    def test_bootstrap_racing_real_legacy_transaction_does_not_accept_old_scan(self):
        original = self.table.scan
        fired = False
        def scan(**args):
            nonlocal fired
            page = original(**args)
            if not fired:
                fired = True
                current = self.read("cloud_project#cp-1")
                self.repo._write_legacy_cloud_project({**current, "document_size_bytes": 180, "document_revision": 5}, current)
            return page
        self.table.scan = scan
        result = self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(result["published_bytes"], 180)
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 5)

    def test_mixed_legacy_session_quota_and_predeployment_pending_upload(self):
        self.growing_upload()
        self.repo._personal_cloud_quota_entitlement = lambda _: {"capabilities": {"cloud_projects": True},
            "limits": {"cloud_projects": 1, "storage_gb": Decimal(231) / (1024 ** 3)}}
        self.upload()
        with self.assertRaises(PermissionError):
            self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 180})
        self.repo.abort_cloud_project_upload_session("owner", "save-1")
        old = self.read("cloud_project#cp-1")
        old.update(pending_upload=True, pending_upload_key="pending-uploads/before-deployment.mixroom",
                   pending_upload_size_bytes=180, target_document_key="legacy/latest.mixroom")
        self.table.put_item(Item=old)
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.fixture.objects.objects[("projects", old["pending_upload_key"])] = self.fixture.body
        result = self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual(result["document_revision"], 5)
        self.assertEqual((self.quota()["published_bytes"], self.quota()["reserved_bytes"]), (180, 0))

    def test_late_legacy_bundle_copy_preserves_real_transaction_winner_bytes(self):
        pending = self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.fixture.body)})
        objects, old_body, new_body = self.fixture.objects, self.fixture.body, b"newest legacy bundle"
        objects.objects[("projects", pending["pending_upload_key"])] = old_body
        def delayed_copy(**args):
            captured = objects.objects[(args["CopySource"]["Bucket"], args["CopySource"]["Key"])]
            if captured == old_body:
                next_upload = self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(new_body)})
                objects.objects[("projects", next_upload["pending_upload_key"])] = new_body
                self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
            objects.objects[(args["Bucket"], args["Key"])] = captured
            return {}
        objects.copy_object.side_effect = delayed_copy
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
        source = self.read("cloud_project#cp-1")
        self.assertEqual(source["document_revision"], 5)
        self.assertEqual(objects.objects[("projects", source["document_key"])], new_body)
        self.assertEqual((self.quota()["published_bytes"], self.quota()["reserved_bytes"]), (len(new_body), 0))

    def test_late_legacy_json_and_admin_writes_preserve_real_transaction_winner(self):
        from io import BytesIO
        from unittest import mock
        for admin in (False, True):
            with self.subTest(admin=admin):
                source = project_record(storage_mode="s3_json")
                self.table.put_item(Item=source)
                self.repo.reconcile_cloud_project_owner_quota("owner")
                self.repo.get_workspace = lambda _: {"organization_id": "org"}
                objects = self.fixture.objects
                def delayed_put(**args):
                    if args["Body"] == b'{"tempo":120}':
                        self.repo.update_user_cloud_project("owner", "cp-1", {"expected_revision": 4, "document": {"tempo": 126}})
                    objects.objects[(args["Bucket"], args["Key"])] = args["Body"]
                    return {}
                objects.put_object.side_effect = delayed_put
                objects.get_object = mock.Mock(side_effect=lambda **args: {"Body": BytesIO(objects.objects[(args["Bucket"], args["Key"])])})
                with self.assertRaisesRegex(ValueError, "revision conflict"):
                    if admin:
                        self.repo.save_cloud_project({"workspace_id": "ws", "project_id": "cp-1", "document": {"tempo": 120}})
                    else:
                        self.repo.update_user_cloud_project("owner", "cp-1", {"expected_revision": 4, "document": {"tempo": 120}})
                self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 5)
                self.assertEqual(self.repo.get_user_cloud_project("owner", "cp-1")["document"], {"tempo": 126})

    def test_duplicate_legacy_completion_and_reused_put_cannot_change_winner(self):
        objects, old_body = self.fixture.objects, self.fixture.body
        new_body = b"b" * len(old_body)
        pending = self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(old_body)})
        staging = ("projects", pending["pending_upload_key"])
        objects.objects[staging] = old_body
        def delayed_copy(**args):
            captured = objects.objects[(args["CopySource"]["Bucket"], args["CopySource"]["Key"])]
            if captured == old_body:
                objects.objects[staging] = new_body
                self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
            objects.objects[(args["Bucket"], args["Key"])] = captured
            return {}
        objects.copy_object.side_effect = delayed_copy
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
        source = self.read("cloud_project#cp-1")
        objects.objects[staging] = b"c" * len(old_body)  # Reuse the still-valid PUT after publication.
        self.assertEqual(objects.objects[("projects", source["document_key"])], new_body)
        self.assertEqual(source["document_revision"], 5)

    def test_uncertain_legacy_completion_retains_its_committed_object(self):
        from unittest import mock
        from botocore.exceptions import ClientError
        pending = self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.fixture.body)})
        self.fixture.objects.objects[("projects", pending["pending_upload_key"])] = self.fixture.body
        original = self.table.meta.client.transact_write_items
        def lose_response(**args):
            original(**args)
            raise ClientError({"Error": {"Code": "InternalServerError"}}, "TransactWriteItems")
        with mock.patch.object(self.table.meta.client, "transact_write_items", side_effect=lose_response):
            with self.assertRaises(ClientError):
                self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
        source = self.read("cloud_project#cp-1")
        self.assertEqual(source["document_revision"], 5)
        self.assertEqual(self.fixture.objects.objects[("projects", source["document_key"])], self.fixture.body)
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_real_maintenance_expiry_and_cursor_transaction(self):
        from src.common.cloud_project_maintenance import CloudProjectMaintenance
        self.growing_upload()
        self.upload()
        self.fixture.clock += 3600
        result = CloudProjectMaintenance(self.repo).run()
        self.assertEqual(result, {"processed": 1, "failures": 0})
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        self.assertEqual(self.read("cloud_upload_maintenance#cursor")["last_key"], {})

    def test_concurrent_legacy_new_project_slots_use_real_quota_condition(self):
        barrier, local = threading.Barrier(2), threading.local()
        def entitlement(_):
            if not getattr(local, "arrived", False):
                local.arrived = True
                barrier.wait(timeout=10)
            return {"capabilities": {"cloud_projects": True},
                    "limits": {"cloud_projects": 2, "storage_gb": "custom"}}
        self.repo._personal_cloud_quota_entitlement = entitlement
        def initialize(project):
            try:
                return self.repo.create_cloud_project_upload("owner", {"project_id": project, "size_bytes": 40})
            except PermissionError:
                return None
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(initialize, ("new-one", "new-two")))
        self.assertEqual(sum(result is not None for result in results), 1)
        self.assertEqual((self.quota()["project_count"], self.quota()["reserved_bytes"]), (2, 40))

    def test_growing_abort_and_group_change_release_real_reservation(self):
        self.growing_upload()
        for change in ("abort", "group-delete", "access-change"):
            with self.subTest(change=change):
                self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
                self.upload(change)
                def mutate():
                    if change == "abort":
                        self.repo.abort_cloud_project_upload_session("owner", change)
                    elif change == "group-delete":
                        self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
                    else:
                        self.table.update_item(Key={"entity_id": "cloud_project_group#cp-1"},
                            UpdateExpression="SET access_version = :next", ExpressionAttributeValues={":next": 1})
                original = self.fixture.objects._copy
                def copy_then_mutate(**args):
                    result = original(**args)
                    mutate()
                    return result
                self.fixture.objects.copy_object.side_effect = copy_then_mutate
                with self.assertRaises(ValueError):
                    self.repo.complete_cloud_project_upload_session("owner", change)
                self.assertEqual((self.quota()["published_bytes"], self.quota()["reserved_bytes"]), (128, 0))
                self.fixture.objects.copy_object.side_effect = self.fixture.objects._copy

    def test_lost_growing_publication_response_recovers_atomic_usage(self):
        self.growing_upload()
        self.upload()
        original = self.table.meta.client.transact_write_items
        def lost(**args):
            original(**args)
            raise botocore.exceptions.ClientError({"Error": {"Code": "InternalServerError"}}, "TransactWriteItems")
        self.table.meta.client.transact_write_items = lost
        result = self.repo.complete_cloud_project_upload_session("owner", "save-1")
        self.table.meta.client.transact_write_items = original
        self.assertEqual(self.repo.complete_cloud_project_upload_session("owner", "save-1"), result)
        self.assertEqual((self.quota()["published_bytes"], self.quota()["reserved_bytes"]), (180, 0))
        self.assertIn(("projects", result["document_key"]), self.fixture.objects.objects)

    def test_real_rollback_readiness_fence_and_reconciliation(self):
        self.repo.invalidate_cloud_project_owner_quota("owner")
        self.assertFalse(self.quota()["ready"])
        with self.assertRaisesRegex(ValueError, "not ready"):
            self.upload()
        self.repo.create_cloud_project_upload("owner", {"project_id": "legacy", "size_bytes": 200})
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual((self.quota()["project_count"], self.quota()["reserved_bytes"]), (2, 200))
        self.upload()

    def test_real_transaction_attaches_and_records_idempotent_result(self):
        first = self.upload()
        again = self.repo.initialize_cloud_project_upload_session("owner", self.fixture.payload)
        self.assertEqual(first["group_id"], again["group_id"])
        self.assertNotIn("group_id", self.read("cloud_project#cp-1"))
        result = self.repo.complete_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(self.read("cloud_project#cp-1")["document_key"], result["document_key"])
        self.assertEqual(self.read("cloud_project_group#cp-1")["status"], "preparing")
        self.assertEqual(self.repo.complete_cloud_project_upload_session("owner", "save-1"), result)
        self.upload("save-2", 5)
        self.repo.complete_cloud_project_upload_session("owner", "save-2")
        self.assertEqual(self.repo.complete_cloud_project_upload_session("owner", "save-1"), result)

    def test_concurrent_different_sessions_publish_exactly_once(self):
        self.upload()
        self.upload("save-2")
        barrier = threading.Barrier(2)
        original = self.fixture.objects._copy
        def simultaneous_copy(**args):
            result = original(**args)
            barrier.wait(timeout=10)
            return result
        self.fixture.objects.copy_object.side_effect = simultaneous_copy
        def complete(operation):
            try:
                return self.repo.complete_cloud_project_upload_session("owner", operation)
            except ValueError as exc:
                self.assertIn("revision", str(exc))
                return None
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(complete, ("save-1", "save-2")))
        self.assertEqual(sum(r is not None for r in results), 1)
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 5)
        winner = next(r for r in results if r)
        self.assertIn(("projects", winner["document_key"]), self.fixture.objects.objects)

    def test_concurrent_same_session_returns_same_publication(self):
        self.upload()
        barrier = threading.Barrier(2)
        original = self.fixture.objects._copy
        def simultaneous_copy(**args):
            result = original(**args)
            barrier.wait(timeout=10)
            return result
        self.fixture.objects.copy_object.side_effect = simultaneous_copy
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.repo.complete_cloud_project_upload_session("owner", "save-1"), range(2)))
        self.assertEqual(results[0], results[1])
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 5)
        self.assertEqual(list(self.fixture.objects.objects), [("projects", results[0]["document_key"])])

    def test_source_deletion_group_change_and_expiry_cancel_real_transaction(self):
        for change in ("source-delete", "group-delete", "access-change", "expiry"):
            with self.subTest(change=change):
                self.table.put_item(Item=project_record())
                self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
                self.upload(change)
                def mutate():
                    if change == "source-delete":
                        self.table.delete_item(Key={"entity_id": "cloud_project#cp-1"})
                    elif change == "group-delete":
                        self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
                    elif change == "access-change":
                        self.table.update_item(Key={"entity_id": "cloud_project_group#cp-1"},
                            UpdateExpression="SET access_version = :next", ExpressionAttributeValues={":next": 1})
                    else:
                        self.fixture.clock += 3600
                self.fixture.objects.before_copy = mutate
                with self.assertRaises(ValueError):
                    self.repo.complete_cloud_project_upload_session("owner", change)
                source = self.read("cloud_project#cp-1")
                self.assertNotIn("group_id", source)
                self.assertLessEqual(source.get("document_revision", 4), 4)

    def test_old_snapshot_cannot_put_or_delete_after_attachment(self):
        old = self.read("cloud_project#cp-1")
        self.upload()
        winner = self.repo.complete_cloud_project_upload_session("owner", "save-1")
        with self.assertRaisesRegex(PermissionError, "Update Mixroom"):
            self.repo._write_legacy_cloud_project({**old, "name": "late legacy save"}, old)
        with self.assertRaisesRegex(PermissionError, "Update Mixroom"):
            self.repo._delete_legacy_cloud_project(old)
        self.assertEqual(self.read("cloud_project#cp-1")["document_key"], winner["document_key"])

    def test_abort_racing_publication_cancels_real_transaction(self):
        self.upload()
        # Abort after the copy has read its staging object, before publication.
        original = self.fixture.objects._copy
        def copy_then_abort(**args):
            result = original(**args)
            self.repo.abort_cloud_project_upload_session("owner", "save-1")
            return result
        self.fixture.objects.copy_object.side_effect = copy_then_abort
        with self.assertRaisesRegex(ValueError, "aborted"):
            self.repo.complete_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 4)
        self.assertNotIn("group_id", self.read("cloud_project#cp-1"))
        self.assertEqual(self.fixture.objects.objects, {})

    def test_legacy_bodyless_completion_and_abort_use_real_conditions(self):
        for scope in ("personal", "workspace"):
            with self.subTest(scope=scope):
                record = project_record(pending_upload=True, pending_upload_key="pending-uploads/old.mixroom",
                    pending_upload_size_bytes=len(self.fixture.body), pending_upload_name="Old app save",
                    target_document_key="legacy/latest.mixroom")
                if scope == "workspace":
                    record.update(workspace_id="ws-1", organization_id="org-1")
                    self.table.put_item(Item={"entity_id": "workspace#ws-1", "entity_type": "workspace",
                        "workspace_id": "ws-1", "organization_id": "org-1", "status": "active"})
                self.table.put_item(Item=record)
                # Access was checked by the existing workspace policy, unchanged
                # in this increment. This test targets transport and CAS writes.
                self.repo._cloud_project_access_context = lambda *_: {
                    "project": self.read("cloud_project#cp-1"), "can_write": True}
                self.fixture.objects.objects[("projects", record["pending_upload_key"])] = self.fixture.body
                result = self.repo.complete_personal_cloud_project_upload("owner", "cp-1")
                self.assertEqual(result["document_revision"], 5)
                self.repo.abort_personal_cloud_project_upload("owner", "cp-1")
                self.assertFalse(self.read("cloud_project#cp-1")["pending_upload"])


if __name__ == "__main__":
    unittest.main()
