"""Workspace reservation and legacy fencing against loopback DynamoDB."""
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from unittest import mock

import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class WorkspaceQuotaDynamoDBTests(unittest.TestCase):
    def setUp(self):
        fixture = integration.CloudUploadDynamoDBTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.fixture, self.repo, self.table = fixture, fixture.repo, fixture.table
        self.table.put_item(Item={**fixture.read("cloud_project#cp-1"),
            "workspace_id": "ws", "organization_id": "org", "visibility": "workspace"})
        for record in (
            {"entity_id": "workspace#ws", "entity_type": "workspace", "workspace_id": "ws", "organization_id": "org",
                "user_id": "owner", "status": "active", "visibility": "organization", "default_project_privacy": "workspace"},
            {"entity_id": "organization#org", "entity_type": "organization", "organization_id": "org", "status": "active",
                "plan_code": "studio", "shared_workspace_enabled": True},
            {"entity_id": "membership#org:owner", "entity_type": "membership", "organization_id": "org", "user_id": "owner",
                "role": "owner", "status": "active"},
        ):
            self.table.put_item(Item=record)
        from src.common.cloud_project_workspace_quota import WorkspaceProjectQuota
        self.quota = WorkspaceProjectQuota(self.repo, {"workspace_id": "ws", "organization_id": "org"})
        self.limit = 231
        patch = mock.patch.object(WorkspaceProjectQuota, "entitlement", lambda *_: self.entitlement())
        patch.start()
        self.addCleanup(patch.stop)

    def entitlement(self):
        return {"capabilities": {"cloud_projects": True},
            "limits": {"cloud_projects": 1, "storage_gb": Decimal(self.limit) / 1024 ** 3}}

    def test_existing_usage_concurrent_sessions_abort_and_completion(self):
        self.fixture.growing_upload()
        self.repo.ensure_cloud_project_group("owner", "cp-1")
        self.quota.ensure_ready()
        personal_before = self.fixture.quota()
        barrier = threading.Barrier(2)
        original = self.quota.__class__.entitlement
        local = threading.local()
        def entitlement(quota, *_):
            if not getattr(local, "arrived", False):
                local.arrived = True
                barrier.wait(timeout=10)
            return original(quota)
        def initialize(operation):
            try:
                return self.repo.initialize_cloud_project_upload_session("owner", {
                    **self.fixture.fixture.payload, "operation_id": operation})
            except PermissionError:
                return None
        with mock.patch.object(self.quota.__class__, "entitlement", entitlement):
            with ThreadPoolExecutor(max_workers=2) as pool:
                results = list(pool.map(initialize, ("one", "two")))
        self.assertEqual(sum(result is not None for result in results), 1)
        operation = "one" if results[0] is not None else "two"
        self.assertEqual(self.quota.read()["reserved_bytes"], 52)
        self.repo.abort_cloud_project_upload_session("owner", operation)
        self.assertEqual(self.quota.read()["reserved_bytes"], 0)
        result = initialize("publish")
        self.assertIsNotNone(result)
        duplicate = initialize("publish")
        for field in ("operation_id", "project_id", "group_id", "base_revision", "expires_at_epoch"):
            self.assertEqual(duplicate[field], result[field])
        self.assertEqual(self.quota.read()["reserved_bytes"], 52)
        self.fixture.fixture.objects.upload(result["upload_url"], self.fixture.fixture.body)
        completed = self.repo.complete_cloud_project_upload_session("owner", "publish")
        self.assertEqual(self.repo.complete_cloud_project_upload_session("owner", "publish"), completed)
        self.assertEqual(self.quota.usage(), {"project_count": 1, "used_bytes": 180})
        self.assertEqual(self.quota.read()["reserved_bytes"], 0)
        self.assertEqual(self.fixture.quota(), personal_before)

    def test_expiry_releases_workspace_reservation(self):
        self.fixture.growing_upload()
        self.fixture.upload()
        # Resolve the session via the production helper rather than assuming a
        # storage key format in the maintenance assertions.
        from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
        sessions = CloudProjectUploadSessions(self.repo)
        session_id = sessions._session_id("owner", "save-1")
        self.table.update_item(Key={"entity_id": session_id}, UpdateExpression="SET expires_at_epoch=:expiry",
            ExpressionAttributeValues={":expiry": int(time.time()) - 1})
        session = self.fixture.read(session_id)
        from src.common.cloud_project_maintenance import CloudProjectMaintenance
        CloudProjectMaintenance(self.repo).process(session)
        self.assertEqual(self.fixture.read(session_id)["status"], "expired")
        self.assertEqual(self.quota.read()["reserved_bytes"], 0)
        self.assertEqual(self.quota.usage()["used_bytes"], 128)

    def test_legacy_write_during_bootstrap_invalidates_old_scan(self):
        original = self.table.scan
        fired = False
        def scan(**kwargs):
            nonlocal fired
            result = original(**kwargs)
            if not fired:
                fired = True
                current = self.fixture.read("cloud_project#cp-1")
                self.repo._write_legacy_cloud_project({**current, "document_size_bytes": 180}, current)
            return result
        self.table.scan = scan
        self.quota.ensure_ready()
        self.assertEqual(self.quota.usage(), {"project_count": 1, "used_bytes": 180})


if __name__ == "__main__":
    unittest.main()
