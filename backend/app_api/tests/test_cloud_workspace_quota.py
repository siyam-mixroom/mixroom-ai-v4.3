import copy
import unittest
from decimal import Decimal
from unittest import mock

import support  # noqa: F401
from src.common.collaboration_repository import CollaborationRepository
from src.common.cloud_project_workspace_quota import WorkspaceProjectQuota, workspace_legacy_changes, scoped_quota
from src.common.cloud_upload_errors import UploadDenied
from test_cloud_project_permissions import ConditionalTable, project_record, group_record


class WorkspaceQuotaTests(unittest.TestCase):
    def setUp(self):
        self.project = project_record(workspace_id="ws", organization_id="org")
        self.table = ConditionalTable(self.project)
        self.repo = CollaborationRepository.__new__(CollaborationRepository)
        self.repo._table = self.table
        self.table.items["workspace#ws"] = {"entity_id": "workspace#ws", "entity_type": "workspace",
            "workspace_id": "ws", "organization_id": "org"}
        self.quota = WorkspaceProjectQuota(self.repo, self.project)
        self.scans = []
        self.table.scan = self.scan
        self.quota.entitlement = lambda *_: {"capabilities": {"cloud_projects": True},
            "limits": {"cloud_projects": 2, "storage_gb": Decimal(256) / 1024 ** 3}}

    def transact(self, *args, **kwargs):
        return self.quota.transact(*args, require_ready=True, **kwargs)

    def scan(self, **kwargs):
        self.scans.append(kwargs)
        return {"Items": copy.deepcopy(list(self.table.items.values()))}

    def ledger(self):
        return self.quota.read()

    def test_existing_scope_bootstrap_excludes_personal_and_other_workspaces(self):
        self.table.items["cloud_project#personal"] = project_record(project_id="personal", entity_id="cloud_project#personal")
        self.table.items["cloud_project#other"] = project_record(project_id="other", entity_id="cloud_project#other", workspace_id="other")
        self.transact([], {"owner": (0, 0, 0)})
        self.assertEqual(self.quota.usage(), {"project_count": 1, "used_bytes": 128})
        self.assertTrue(all(scan["ConsistentRead"] for scan in self.scans))
        self.assertNotIn("cloud_project_quota#owner", self.table.items)

    def test_reserve_complete_and_abort_account_once(self):
        self.transact([], {"editor": (0, 0, 52)}, admit=("editor",), growth=("editor",))
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.transact([], {"editor": (0, 52, -52)})
        self.assertEqual(self.quota.usage()["used_bytes"], 180)
        self.transact([], {"another": (0, 0, 40)}, admit=("another",), growth=("another",))
        self.transact([], {"another": (0, 0, -40)})
        self.assertEqual(self.ledger()["reserved_bytes"], 0)
        self.assertEqual(self.ledger()["published_bytes"], 180)

    def test_all_uploaders_share_one_capacity(self):
        self.transact([], {"one": (0, 0, 100)}, admit=("one",), growth=("one",))
        with self.assertRaises(UploadDenied):
            self.transact([], {"two": (0, 0, 29)}, admit=("two",), growth=("two",))
        self.assertEqual(self.ledger()["reserved_bytes"], 100)

    def test_contention_rechecks_capacity_and_keeps_concurrent_reservation(self):
        self.quota.ensure_ready()
        self.table.before_transaction = lambda: self.transact([], {"other": (0, 0, 100)},
            admit=("other",), growth=("other",))
        with self.assertRaises(UploadDenied):
            self.transact([], {"owner": (0, 0, 40)}, admit=("owner",), growth=("owner",))
        self.assertEqual(self.ledger()["reserved_bytes"], 100)

    def test_slot_limit_and_shrink_when_over_limit(self):
        self.transact([], {"one": (1, 0, 0)}, admit=("one",))
        with self.assertRaises(UploadDenied):
            self.transact([], {"two": (1, 0, 0)}, admit=("two",))
        self.quota.entitlement = lambda *_: {"capabilities": {"cloud_projects": True},
            "limits": {"cloud_projects": 0, "storage_gb": 0}}
        self.transact([], {"one": (0, -20, 0)}, admit=("one",))
        self.assertEqual(self.ledger()["published_bytes"], 108)

    def test_bootstrap_counts_family_slot_bytes_and_pending_sessions(self):
        self.table.items[self.project["entity_id"]]["group_id"] = "cp-1"
        self.table.items["cloud_project#frozen"] = project_record(entity_id="cloud_project#frozen", project_id="frozen",
            workspace_id="ws", organization_id="org", group_id="cp-1", member_kind="frozen", document_size_bytes=32)
        self.table.items["cloud_project_group#cp-1"] = group_record(workspace_id="ws", organization_id="org", family_version=1,
            published_member_count=2, published_bytes=160, content_version=1, default_project_id="cp-1",
            required_frozen=[], remaining_frozen=[])
        self.table.items["pending"] = {"entity_type": "cloud_project_upload", "workspace_id": "ws", "organization_id": "org",
            "status": "pending", "reserved_project_count": 1, "reserved_bytes": 40}
        self.quota.ensure_ready()
        self.assertEqual(self.quota.usage(), {"project_count": 2, "used_bytes": 200})

    def test_legacy_pending_upload_delta_reconciles_replacement(self):
        pending = {**self.project, "pending_upload_key": "pending", "pending_upload_size_bytes": 180}
        delta = workspace_legacy_changes(self.project, pending)
        self.assertEqual(delta, (0, 0, 52))
        self.transact([], {"ws": delta}, admit=("ws",), growth=("ws",))
        self.assertEqual(workspace_legacy_changes(pending, self.project), (0, 0, -52))
        self.transact([], {"ws": workspace_legacy_changes(pending, self.project)})
        self.assertEqual(self.quota.usage()["used_bytes"], 128)

    def test_scoped_facade_preserves_personal_quota(self):
        self.repo._cloud_quota = mock.Mock(return_value="personal")
        self.assertEqual(scoped_quota(self.repo, {}), "personal")
        self.assertIsInstance(scoped_quota(self.repo, self.project), WorkspaceProjectQuota)

    def test_legacy_writer_fences_without_bootstrap_then_ready_writer_updates_usage(self):
        replacement = {**self.project, "pending_upload_key": "pending", "pending_upload_size_bytes": 180}
        operation = {"Put": {"TableName": self.table.name, "Item": replacement}}
        self.quota.transact([operation], {"owner": workspace_legacy_changes(self.project, replacement)})
        self.assertFalse(self.ledger()["ready"])
        self.assertEqual(self.scans, [])
        self.quota.ensure_ready()
        self.assertEqual(self.quota.usage()["used_bytes"], 180)
        self.quota.transact([], {"owner": (0, 0, -52)})
        self.assertEqual(self.quota.usage()["used_bytes"], 128)

    def test_bootstrap_retries_when_legacy_writer_changes_scope_during_scan(self):
        old_scan = self.table.scan
        def scan(**kwargs):
            result = old_scan(**kwargs)
            self.table.scan = old_scan
            replacement = {**self.project, "document_size_bytes": 180}
            self.quota.transact([{"Put": {"TableName": self.table.name, "Item": replacement}}],
                {"owner": workspace_legacy_changes(self.project, replacement)})
            return result
        self.table.scan = scan
        self.quota.ensure_ready()
        self.assertEqual(self.quota.usage()["used_bytes"], 180)
        self.assertEqual(len(self.scans), 2)

    def test_organization_plan_uses_shared_storage_limit(self):
        quota = WorkspaceProjectQuota(self.repo, self.project)
        self.table.items["organization#org"] = {"entity_id": "organization#org", "entity_type": "organization",
            "organization_id": "org", "plan_code": "studio"}
        catalog = {"plans": [{"code": "studio", "capabilities": {"cloud_projects": True},
            "limits": {"shared_storage_gb": 40, "storage_gb": 2}}]}
        with mock.patch("src.common.billing_catalog_repository.BillingCatalogRepository") as repository:
            repository.return_value.get_catalog.return_value = catalog
            self.assertEqual(quota.entitlement()["limits"]["storage_gb"], 40)


if __name__ == "__main__":
    unittest.main()
