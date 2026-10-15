"""First publication owns a reservation, never a provisional visible project."""
import copy
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_upload_sessions import UploadFixture, error
from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions, personal_cloud_project_id
from src.common.cloud_project_maintenance import CloudProjectMaintenance
from src.common.cloud_project_downloads import CloudProjectDownloads, DownloadError


class CloudProjectCreationTests(UploadFixture):
    def setUp(self):
        super().setUp()
        self.table.items.pop("cloud_project#cp-1")
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.id = personal_cloud_project_id("owner", "local-1")
        self.payload.update(project_id=self.id, source_mode="create_original",
                            local_project_id="local-1", expected_revision=0)

    def quota(self):
        return self.repository._cloud_quota().read("owner")

    def project(self):
        return self.repository.get_cloud_project(self.id)

    def group(self):
        return self.repository.get_cloud_project_group(self.id)

    def test_initialization_reserves_without_visible_source_or_group(self):
        self.initialize()
        self.initialize()
        self.assertFalse(self.project())
        self.assertFalse(self.group())
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["published_bytes"], 0)
        self.assertEqual(self.quota()["reserved_bytes"], len(self.body))
        self.assertEqual(self.session()["reserved_project_count"], 1)

    def test_publication_creates_both_records_and_retains_reserved_slot(self):
        self.upload()
        result = self.complete()
        self.assertEqual(result["document_revision"], 1)
        self.assertEqual(result["local_project_id"], "local-1")
        self.assertEqual(result["user_id"], "owner")
        self.assertEqual(self.group()["status"], "preparing")
        self.assertEqual(self.group()["access_version"], 0)
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["published_bytes"], len(self.body))
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        self.assertEqual(self.complete(), result)
        CloudProjectDownloads._validate_receipt(self.session(), self.session()["entity_id"],
            self.group(), self.project(), current=True)

    def test_missing_replacement_never_creates(self):
        payload = {k: v for k, v in self.payload.items() if k not in {"source_mode", "local_project_id"}}
        with self.assertRaises(FileNotFoundError):
            self.repository.initialize_cloud_project_upload_session("owner", payload)
        self.assertFalse(self.project())
        self.assertEqual(self.quota()["project_count"], 0)

    def test_identity_base_and_source_mode_validation(self):
        for changes in ({"project_id": "cp-1"}, {"expected_revision": 1},
                        {"local_project_id": ""}, {"source_mode": "create"},
                        {"source_mode": None}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.initialize(**changes)
        self.assertEqual(self.quota()["project_count"], 0)

    def test_tombstones_and_group_collisions_are_not_adopted(self):
        for kind in ("cloud_project", "cloud_project_group"):
            key = kind + "#" + self.id
            self.table.items[key] = {"entity_id": key, "status": "deleted"}
            with self.subTest(kind=kind), self.assertRaisesRegex(ValueError, "already in use"):
                self.initialize()
            self.table.items.pop(key)
        self.assertEqual(self.quota()["project_count"], 0)

    def test_unready_owner_does_not_reserve_or_prepare(self):
        self.repository.invalidate_cloud_project_owner_quota("owner")
        with self.assertRaisesRegex(ValueError, "not ready"):
            self.initialize()
        self.assertFalse(self.project())
        self.assertFalse(self.group())
        self.assertFalse(self.repository._get_cloud_project_record(
            CloudProjectUploadSessions._session_id("owner", "save-1")))

    def test_abort_and_expiry_release_both_reservations_once(self):
        self.initialize()
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.initialize(operation_id="expired")
        self.clock += 3601
        CloudProjectMaintenance(self.repository).process(self.session("expired"))
        self.assertEqual(self.quota()["project_count"], 0)
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_maintenance_accepts_pending_absence_and_reconciliation_counts_slots(self):
        self.initialize()
        CloudProjectMaintenance(self.repository).process(self.session())
        self.assertEqual(self.session()["status"], "pending")
        self.clock += 3601
        ledger = self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(ledger["project_count"], 1)
        self.assertEqual(ledger["reserved_bytes"], len(self.body))

    def test_collision_during_copy_closes_the_loser_without_overwriting(self):
        self.upload()
        key = "cloud_project#" + self.id
        collision = {"entity_id": key, "status": "deleted"}
        self.objects.before_copy = lambda: self.table.items.update({key: collision})
        with self.assertRaises(ValueError):
            self.complete()
        self.assertEqual(self.project(), collision)
        self.assertFalse(self.group())
        self.assertEqual(self.session()["status"], "conflicted")
        self.assertEqual(self.quota()["project_count"], 0)

    def test_two_creation_sessions_only_one_publishes(self):
        self.upload()
        self.upload(operation_id="other")
        def complete(operation):
            try:
                return self.complete(operation)["document_revision"]
            except ValueError:
                return "conflict"
        with ThreadPoolExecutor(max_workers=2) as pool:
            outcomes = list(pool.map(complete, ("save-1", "other")))
        self.assertCountEqual(outcomes, [1, "conflict"])
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        winner = self.project()["document_key"]
        self.assertIn(("projects", winner), self.objects.objects)

    def test_completion_rechecks_slot_entitlement_even_with_zero_slot_delta(self):
        self.upload()
        self.repository._personal_cloud_quota_entitlement = lambda _: {
            "capabilities": {"cloud_projects": True}, "limits": {"cloud_projects": 0, "storage_gb": "custom"}}
        with self.assertRaises(PermissionError):
            self.complete()
        self.assertFalse(self.project())
        self.assertEqual(self.session()["status"], "pending")
        self.assertEqual(self.quota()["project_count"], 1)

    def test_lost_success_and_deletion_preserve_winning_receipt(self):
        self.upload()
        original = self.table.meta.client.transact_write_items
        def commit_then_timeout(**args):
            original(**args)
            raise error("InternalServerError")
        with mock.patch.object(self.table.meta.client, "transact_write_items", side_effect=commit_then_timeout):
            result = self.complete()
        self.table.items.pop("cloud_project#" + self.id)
        self.assertEqual(self.complete(), result)
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_uncertain_write_retains_candidate_and_reservations(self):
        self.upload()
        with mock.patch.object(self.table.meta.client, "transact_write_items", side_effect=error("InternalServerError")):
            with self.assertRaises(Exception):
                self.complete()
        self.assertEqual(self.session()["status"], "pending")
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["reserved_bytes"], len(self.body))
        self.assertTrue(any(key.startswith("cloud-project-groups/") for _, key in self.objects.objects))

    def test_altered_creation_inputs_conflict_and_receipt_mode_cannot_be_forged(self):
        self.upload()
        for changes in ({"local_project_id": "local-2", "project_id": personal_cloud_project_id("owner", "local-2")},
                        {"name": "changed"}):
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, "operation ID conflict"):
                self.initialize(**changes)
        self.complete()
        invalid = copy.deepcopy(self.session())
        invalid["reserved_project_count"] = 0
        with self.assertRaises(DownloadError):
            CloudProjectDownloads._validate_receipt(invalid, invalid["entity_id"], self.group(), self.project(), current=True)
