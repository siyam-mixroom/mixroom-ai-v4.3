import base64
import copy
import hashlib
import unittest
from decimal import Decimal
from unittest import mock

import support  # noqa: F401
from botocore.exceptions import ClientError
from src.common.cloud_project_quota import CloudQuotaContention, CloudProjectQuota
from src.common.cloud_entitlements import personal_cloud_entitlement
from src.common import billing_catalog_repository, repository as billing_module
from test_cloud_project_permissions import project_record
from test_cloud_project_upload_sessions import UploadFixture, error


class CloudProjectQuotaTests(UploadFixture):
    def ledger(self):
        return self.table.items[CloudProjectQuota.key("owner")]

    def size(self, size):
        self.body = b"a" * size
        self.payload.update(size_bytes=size, content_md5=base64.b64encode(hashlib.md5(self.body).digest()).decode())

    def limits(self, size, slots=1):
        self.repository._personal_cloud_quota_entitlement = lambda _: {
            "plan_code": "free", "capabilities": {"cloud_projects": True},
            "limits": {"cloud_projects": slots, "storage_gb": Decimal(size) / (1024 ** 3)},
        }

    def test_growth_reserved_once_and_published_once(self):
        self.size(180)
        self.limits(180)
        self.upload()
        self.initialize()
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        result = self.complete()
        self.assertEqual(self.complete(), result)
        self.assertEqual(self.repository.personal_cloud_project_usage("owner"), {"used_bytes": 180, "project_count": 1})
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_distinct_sessions_reserve_independently_at_limit(self):
        self.size(180)
        self.limits(231)
        self.initialize()
        with self.assertRaisesRegex(PermissionError, "storage limit"):
            self.initialize(operation_id="second")
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.initialize(operation_id="second")
        self.assertEqual(self.ledger()["reserved_bytes"], 52)

    def test_duplicate_initialization_race_near_limit_recovers_session(self):
        self.size(180)
        self.limits(180)
        # Install the race only for initialization after group preparation.
        self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.table.before_transaction = lambda: self.initialize()
        self.initialize()
        self.assertEqual(self.ledger()["reserved_bytes"], 52)

    def test_same_size_and_shrink_allowed_when_over_quota(self):
        self.limits(1, slots=0)
        self.size(128)
        self.upload()
        self.complete()
        self.size(80)
        self.upload(operation_id="shrink", expected_revision=5)
        self.complete("shrink")
        self.assertEqual(self.ledger()["published_bytes"], 80)
        self.assertEqual(self.ledger()["project_count"], 1)

    def test_downgrade_rejects_growth_at_completion_without_releasing_it(self):
        self.size(180)
        self.upload()
        self.limits(150)
        with self.assertRaises(PermissionError):
            self.complete()
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.assertEqual(self.session()["status"], "pending")
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_mixed_legacy_and_session_growth_share_capacity(self):
        self.size(180)
        self.limits(231)
        self.initialize()
        with self.assertRaises(PermissionError):
            self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 180})
        self.limits(300)
        legacy = self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 180})
        self.assertEqual(self.ledger()["reserved_bytes"], 104)
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.complete()
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.objects.objects[("projects", legacy["pending_upload_key"])] = self.body
        self.repository.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual((self.ledger()["published_bytes"], self.ledger()["reserved_bytes"]), (180, 0))

    def test_new_legacy_slot_reserved_once_and_abort_releases(self):
        self.limits(1000, slots=2)
        first = self.repository.create_cloud_project_upload("owner", {"project_id": "new", "size_bytes": 200})
        second = self.repository.create_cloud_project_upload("owner", {"project_id": "new", "size_bytes": 220})
        self.assertEqual((self.ledger()["project_count"], self.ledger()["reserved_bytes"]), (2, 220))
        with self.assertRaisesRegex(PermissionError, "project limit"):
            self.repository.create_cloud_project_upload("owner", {"project_id": "third", "size_bytes": 1})
        self.repository.abort_personal_cloud_project_upload("owner", "new")
        self.assertEqual((self.ledger()["project_count"], self.ledger()["reserved_bytes"]), (1, 0))
        self.assertNotEqual(first["pending_upload_key"], second["pending_upload_key"])

    def test_duplicate_abort_and_expiry_release_once(self):
        self.size(180)
        self.initialize()
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.initialize(operation_id="expired")
        self.clock += 3600
        with self.assertRaisesRegex(ValueError, "expired"):
            self.complete("expired")
        self.repository.abort_cloud_project_upload_session("owner", "expired")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_legacy_abort_releases_capacity_without_entitlement_reads(self):
        self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": 180})
        self.repository._personal_cloud_quota_entitlement = mock.Mock(side_effect=error("InternalServerError"))
        self.repository.abort_personal_cloud_project_upload("owner", "cp-1")
        self.repository._personal_cloud_quota_entitlement.assert_not_called()
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_abort_racing_growing_completion_returns_winner_without_double_release(self):
        self.size(180)
        self.upload()
        self.table.before_transaction = lambda: self.complete()
        result = self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(result["status"], "completed")
        self.assertEqual((self.ledger()["published_bytes"], self.ledger()["reserved_bytes"]), (180, 0))

    def test_lost_initialization_and_abort_responses_do_not_double_charge(self):
        self.size(180)
        self.repository.ensure_cloud_project_group("owner", "cp-1")
        original = self.table.transact_write_items
        def lost(**args):
            original(**args)
            raise error("InternalServerError")
        self.table.transact_write_items = lost
        with self.assertRaises(ClientError):
            self.initialize()
        self.table.transact_write_items = original
        self.initialize()
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.table.transact_write_items = lost
        with self.assertRaises(ClientError):
            self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.table.transact_write_items = original
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_bootstrap_counts_authoritative_records_without_gsi(self):
        self.table.items.pop(CloudProjectQuota.key("owner"))
        self.table.items["cloud_project#hidden"] = project_record(entity_id="cloud_project#hidden", project_id="hidden", document_size_bytes=200)
        self.table.items["cloud_project#workspace"] = project_record(entity_id="cloud_project#workspace", project_id="workspace", workspace_id="ws", document_size_bytes=1000)
        self.repository._list_by_index = lambda *_: []
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.ledger()["published_bytes"], 328)
        self.assertEqual(self.ledger()["project_count"], 2)
        self.assertTrue(all(call.kwargs["ConsistentRead"] for call in self.table.scan.call_args_list))

    def test_bootstrap_racing_create_update_delete_recounts(self):
        for change in ("create", "update", "delete"):
            with self.subTest(change=change):
                self.table.items = {"cloud_project#cp-1": project_record()}
                fired = False
                def scan(**_):
                    nonlocal fired
                    page = {"Items": copy.deepcopy(list(self.table.items.values()))}
                    if not fired:
                        fired = True
                        if change == "delete":
                            self.repository._delete_legacy_cloud_project(self.project())
                        else:
                            current = {} if change == "create" else copy.deepcopy(self.project())
                            new = project_record(entity_id="cloud_project#new", project_id="new", document_size_bytes=200) if change == "create" else {**current, "document_size_bytes": 200, "document_revision": 5}
                            self.repository._write_legacy_cloud_project(new, current)
                    return page
                self.table.scan.side_effect = scan
                result = self.repository.reconcile_cloud_project_owner_quota("owner")
                self.assertEqual(result["published_bytes"], {"create": 328, "update": 200, "delete": 0}[change])

    def test_reconciliation_includes_expired_pending_reservation_and_repairs_drift(self):
        self.size(180)
        self.initialize()
        self.clock += 3600
        self.ledger()["published_bytes"] = 500
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual((self.ledger()["published_bytes"], self.ledger()["reserved_bytes"]), (128, 52))

    def test_reconciliation_paginates_and_read_failures_do_not_replace_usage(self):
        self.table.scan.side_effect = [{"Items": [copy.deepcopy(self.project())], "LastEvaluatedKey": {"entity_id": "middle"}}, {"Items": []}]
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.table.scan.call_args.kwargs["ExclusiveStartKey"], {"entity_id": "middle"})
        before = copy.deepcopy(self.ledger())
        self.table.scan.side_effect = error("InternalServerError")
        with self.assertRaises(ClientError):
            self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.ledger(), before)

    def test_bounded_accounting_contention_does_not_recopy_or_publish(self):
        self.size(180)
        self.upload()
        original = self.table.transact_write_items
        def contention(**args):
            self.ledger()["mutation_version"] += 1
            raise error("TransactionConflictException")
        self.table.transact_write_items = mock.Mock(side_effect=contention)
        with self.assertRaises(CloudQuotaContention):
            self.complete()
        self.assertEqual(self.table.transact_write_items.call_count, 3)
        self.assertEqual(self.objects.copy_object.call_count, 1)
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.ledger()["reserved_bytes"], 52)
        self.table.transact_write_items = original
        self.complete()

    def test_expiry_is_rechecked_after_accounting_contention(self):
        self.size(180)
        self.upload()
        original = self.table.transact_write_items
        first = True
        def contention(**args):
            nonlocal first
            if first:
                first = False
                self.clock += 3600
                self.ledger()["mutation_version"] += 1
                raise error("TransactionConflictException")
            return original(**args)
        self.table.transact_write_items = contention
        with self.assertRaisesRegex(ValueError, "expired"):
            self.complete()
        self.assertEqual(self.session()["status"], "expired")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.objects.copy_object.call_count, 1)

    def test_initialization_race_with_altered_operation_inputs_returns_conflict(self):
        self.size(180)
        self.limits(180)
        self.repository.ensure_cloud_project_group("owner", "cp-1")
        self.table.before_transaction = lambda: self.initialize(name="other inputs")
        with self.assertRaisesRegex(ValueError, "operation ID conflict"):
            self.initialize()
        self.assertEqual(self.ledger()["reserved_bytes"], 52)

    def test_concurrent_shrink_reports_revision_conflict_and_closes_losing_session(self):
        self.upload()
        self.upload(operation_id="second")
        self.objects.before_copy = lambda: self.complete("second")
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.complete()
        self.assertEqual(self.session()["status"], "conflicted")
        self.assertEqual(self.ledger()["published_bytes"], len(self.body))
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_reconciliation_racing_session_initialization_counts_new_reservation(self):
        self.size(180)
        first = True
        def scan(**_):
            nonlocal first
            page = {"Items": copy.deepcopy(list(self.table.items.values()))}
            if first:
                first = False
                self.initialize()
            return page
        self.table.scan.side_effect = scan
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.ledger()["reserved_bytes"], 52)

    def test_source_delete_releases_published_usage_then_session_reservation(self):
        self.size(180)
        self.initialize()
        self.repository._delete_legacy_cloud_project(copy.deepcopy(self.project()))
        self.assertEqual(self.ledger()["published_bytes"], 0)
        with self.assertRaises(FileNotFoundError):
            self.complete()
        self.assertEqual((self.ledger()["project_count"], self.ledger()["reserved_bytes"]), (0, 0))

    def test_predeployment_legacy_upload_completes_with_ready_accounting(self):
        self.size(180)
        self.project().update(pending_upload_key="pending-uploads/predeployment.mixroom", pending_upload=True,
                              pending_upload_size_bytes=180, target_document_key="legacy/latest.mixroom")
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.objects.objects[("projects", self.project()["pending_upload_key"])] = self.body
        self.limits(180)
        self.repository.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual((self.ledger()["published_bytes"], self.ledger()["reserved_bytes"]), (180, 0))

    def test_internal_accounting_not_ready_and_old_unreserved_sessions(self):
        self.table.items.pop(CloudProjectQuota.key("owner"))
        with self.assertRaisesRegex(ValueError, "not ready"):
            self.initialize()
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.initialize()
        self.session().pop("reserved_bytes")
        with self.assertRaisesRegex(ValueError, "older internal"):
            self.complete()
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(self.session()["status"], "aborted")

    def test_rollback_invalidates_accounting_and_reconciles_before_sessions_resume(self):
        first = self.repository.invalidate_cloud_project_owner_quota("owner")
        self.assertFalse(first["ready"])
        self.assertEqual(self.repository.invalidate_cloud_project_owner_quota("owner"), first)
        with self.assertRaisesRegex(ValueError, "not ready"):
            self.initialize()
        # Old request formats still work while accounting is unprepared.
        self.repository.create_cloud_project_upload("owner", {"project_id": "legacy", "size_bytes": 200})
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.ledger()["project_count"], 2)
        self.assertEqual(self.ledger()["reserved_bytes"], 200)
        self.initialize()

    def test_scope_and_json_changes_account_for_old_personal_content(self):
        current = copy.deepcopy(self.project())
        self.repository._write_legacy_cloud_project({**current, "storage_mode": "s3_json", "document_size_bytes": 8}, current)
        self.assertEqual(self.ledger()["published_bytes"], 0)
        self.assertEqual(self.ledger()["project_count"], 0)
        self.repository._write_legacy_cloud_project(current, self.project())
        self.table.items["workspace#ws"] = {"entity_id": "workspace#ws", "entity_type": "workspace", "workspace_id": "ws", "organization_id": "org"}
        self.repository._write_legacy_cloud_project({**current, "workspace_id": "ws", "organization_id": "org"}, self.project())
        self.assertEqual(self.ledger()["published_bytes"], 0)


class CloudEntitlementTests(unittest.TestCase):
    def test_inactive_and_team_accounts_use_personal_free_policy(self):
        billing, catalog = mock.Mock(), mock.Mock()
        catalog.get_catalog.return_value = {"plans": [{"code": "studio", "group": "team"}, {"code": "free", "group": "individual"}]}
        for raw in ({"status": "expired", "plan_code": "producer", "limit_overrides": {"storage_gb": "custom"}},
                    {"status": "active", "plan_code": "studio"}):
            billing.get_entitlement.return_value = raw
            result = personal_cloud_entitlement("owner", billing, catalog, strict=True)
            self.assertEqual(result["plan_code"], "free")
            self.assertTrue(result["capabilities"]["cloud_projects"])
            self.assertNotEqual(result["limits"]["storage_gb"], "custom")

    def test_strict_reads_preserve_overrides_and_do_not_provision_missing_account(self):
        billing, catalog = mock.Mock(), mock.Mock()
        catalog.get_catalog.return_value = {"plans": []}
        billing.get_entitlement.return_value = {"status": "active", "plan_code": "free", "limit_overrides": {"storage_gb": "custom", "cloud_projects": 7}}
        result = personal_cloud_entitlement("owner", billing, catalog, strict=True)
        self.assertEqual(result["limits"]["storage_gb"], "custom")
        self.assertEqual(result["limits"]["cloud_projects"], 7)
        billing.get_entitlement.assert_called_once_with("owner", consistent_read=True)
        catalog.get_catalog.assert_called_once_with(strict=True)
        billing.get_entitlement.return_value = None
        result = personal_cloud_entitlement("owner", billing, catalog, strict=True)
        self.assertEqual(result["plan_code"], "free")
        self.assertTrue(result["capabilities"]["cloud_projects"])
        billing.put_entitlement.assert_not_called()

    def test_strict_catalog_propagates_database_failure(self):
        catalog = billing_catalog_repository.BillingCatalogRepository.__new__(billing_catalog_repository.BillingCatalogRepository)
        catalog._table = mock.Mock()
        catalog._table.scan.side_effect = error("InternalServerError")
        with self.assertRaises(ClientError):
            catalog.get_catalog(strict=True)
        catalog._table.scan.assert_called_once_with(ConsistentRead=True)

    def test_strict_entitlement_uses_actual_consistent_get(self):
        billing = billing_module.BillingRepository.__new__(billing_module.BillingRepository)
        billing._entitlements = mock.Mock()
        billing._entitlements.get_item.return_value = {"Item": {"user_id": "owner"}}
        billing.get_entitlement("owner", consistent_read=True)
        billing._entitlements.get_item.assert_called_once_with(Key={"user_id": "owner"}, ConsistentRead=True)


if __name__ == "__main__":
    unittest.main()
