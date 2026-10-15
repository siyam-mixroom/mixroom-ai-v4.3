"""Family publication exercises the existing reservation/publication boundary."""
import copy
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_upload_sessions import UploadFixture
from src.common.cloud_project_family import frozen_cloud_project_id, require_prepared
from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
from src.common.cloud_project_downloads import CloudProjectDownloads, DownloadError
from src.common.cloud_project_maintenance import CloudProjectMaintenance


class FamilyFixture(UploadFixture):
    def setUp(self):
        super().setUp()
        self.table.items.pop("cloud_project#cp-1")
        self.repository.reconcile_cloud_project_owner_quota("owner")
        from src.common.cloud_project_upload_sessions import personal_cloud_project_id
        self.id = personal_cloud_project_id("owner", "original-local")
        self.frozen_id = frozen_cloud_project_id("owner", self.id, "owner", "frozen-local")
        self.payload.update(project_id=self.id, source_mode="create_original", local_project_id="original-local",
            expected_revision=0, required_frozen=[{"local_project_id": "frozen-local", "project_id": self.frozen_id}])
        self.upload()
        self.complete()
        self.original = self.repository.get_cloud_project(self.id)

    def group(self):
        return self.repository.get_cloud_project_group(self.id)

    def quota(self):
        return self.repository._cloud_quota().read("owner")

    def member_payload(self, *, local_id="frozen-local", caller="owner", operation="member"):
        return {**{key: value for key, value in self.payload.items() if key not in {"required_frozen"}},
            "source_mode": "create_member", "member_kind": "frozen", "local_project_id": local_id,
            "group_id": self.id, "source_project_id": self.id,
            "project_id": frozen_cloud_project_id("owner", self.id, caller, local_id),
            "expected_revision": 0, "operation_id": operation, "name": "Frozen mix"}

    def member_upload(self, *, caller="owner", **kwargs):
        session = CloudProjectUploadSessions(self.repository, allow_editor=True)
        payload = self.member_payload(caller=caller, **kwargs)
        response = session.initialize(caller, payload)
        self.objects.upload(response["upload_url"], self.body)
        return session, payload

    def publish_member(self, **kwargs):
        session, payload = self.member_upload(**kwargs)
        return session.complete(kwargs.get("caller", "owner"), payload["operation_id"])


class FamilyPublicationTests(FamilyFixture):
    def test_inventory_is_durable_before_member_and_blocks_sharing(self):
        self.assertEqual(self.group()["remaining_frozen"], [self.frozen_id])
        with self.assertRaisesRegex(ValueError, "Finish publishing"):
            require_prepared(self.group())
        self.publish_member()
        require_prepared(self.group())

    def test_member_reserves_bytes_without_another_slot_or_visible_record(self):
        self.member_upload()
        self.assertFalse(self.repository.get_cloud_project(self.frozen_id))
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["reserved_bytes"], len(self.body))
        self.assertEqual(self.group()["published_member_count"], 1)

    def test_member_publication_keeps_original_and_counts_combined_bytes(self):
        result = self.publish_member()
        self.assertEqual(result["member_kind"], "frozen")
        self.assertEqual(result["document_revision"], 1)
        self.assertEqual(self.repository.get_cloud_project(self.id), self.original)
        self.assertEqual(self.group()["name"], self.original["name"])
        self.assertEqual(self.group()["published_member_count"], 2)
        self.assertEqual(self.group()["published_bytes"], 2 * len(self.body))
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.quota()["published_bytes"], 2 * len(self.body))
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        receipt = self.repository._get_cloud_project_record(result["document_upload_session_id"])
        CloudProjectDownloads._validate_receipt(receipt, receipt["entity_id"], self.group(), result, current=True)

    def test_preparing_owner_cannot_add_an_undeclared_member(self):
        with self.assertRaises(PermissionError):
            self.member_upload(local_id="not-declared")
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_tombstone_and_wrong_stable_id_never_create(self):
        payload = self.member_payload()
        session = CloudProjectUploadSessions(self.repository)
        with self.assertRaises(ValueError):
            session.initialize("owner", {**payload, "project_id": "wrong"})
        self.table.items["cloud_project#" + self.frozen_id] = {"entity_id": "cloud_project#" + self.frozen_id, "status": "deleted"}
        with self.assertRaises(ValueError):
            session.initialize("owner", payload)
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_abort_and_expiry_release_member_bytes_once_and_retain_inventory(self):
        session, payload = self.member_upload()
        session.abort("owner", payload["operation_id"])
        session.abort("owner", payload["operation_id"])
        session, payload = self.member_upload(operation="expired")
        self.clock += 3601
        CloudProjectMaintenance(self.repository).process(session._read("owner", "expired"))
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        self.assertEqual(self.quota()["project_count"], 1)
        self.assertEqual(self.group()["remaining_frozen"], [self.frozen_id])

    def test_reconciliation_counts_group_once_and_all_pending_bytes(self):
        self.publish_member()
        self.table.items["cloud_project_group#" + self.id]["status"] = "active"
        self.member_upload(local_id="pending", operation="pending")
        ledger = self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual((ledger["project_count"], ledger["published_bytes"], ledger["reserved_bytes"]),
            (1, 2 * len(self.body), len(self.body)))

    def test_inconsistent_family_does_not_become_ready_on_reconciliation(self):
        self.repository.invalidate_cloud_project_owner_quota("owner")
        self.table.items["cloud_project_group#" + self.id]["published_member_count"] = 2
        with self.assertLogs("src.common.cloud_project_quota", level="ERROR"), self.assertRaises(ValueError):
            self.repository.reconcile_cloud_project_owner_quota("owner")
        self.assertFalse(self.quota()["ready"])

    def test_default_display_label_follows_group_without_republishing_member(self):
        from src.common.cloud_project_family import member_display_name
        api = CloudProjectUploadSessions(self.repository)
        payload = self.member_payload()
        payload["name"] = self.original["name"] + " Frozen mix 2"
        opened = api.initialize("owner", payload)
        self.objects.upload(opened["upload_url"], self.body)
        frozen = api.complete("owner", payload["operation_id"])
        self.assertEqual(frozen["frozen_default_label"], {"index": 2, "style": "plain"})
        before = copy.deepcopy(self.repository.get_cloud_project(self.frozen_id))
        replacement = {key: value for key, value in self.payload.items()
                       if key not in {"source_mode", "local_project_id", "required_frozen"}}
        opened = api.initialize("owner", {**replacement, "operation_id": "rename-original", "expected_revision": 1, "name": "Renamed Song"})
        self.objects.upload(opened["upload_url"], self.body)
        api.complete("owner", "rename-original")
        self.assertEqual(self.repository.get_cloud_project(self.frozen_id), before)
        self.assertEqual(member_display_name(frozen, self.group()), "Renamed Song Frozen mix 2")
        custom = {**frozen, "name": "Custom title"}; custom.pop("frozen_default_label")
        self.assertEqual(member_display_name(custom, self.group()), "Custom title")
        self.assertEqual(self.quota()["project_count"], 1)

    def test_numbered_frozen_labels_include_ten_through_nineteen(self):
        from src.common.cloud_project_family import frozen_default_label, member_display_name
        for index in (2, 9, 10, 11, 19, 20, 100, 128):
            for style, base in (("plain", "Song Frozen mix"), ("parenthesized", "Song (Frozen mix)")):
                with self.subTest(index=index, style=style):
                    label = frozen_default_label(f"{base} {index}", "Song")
                    self.assertEqual(label, {"index": index, "style": style})
                    source = {"name": f"{base} {index}", "member_kind": "frozen", "frozen_default_label": label}
                    expected = f"Renamed Frozen mix {index}" if style == "plain" else f"Renamed (Frozen mix) {index}"
                    self.assertEqual(member_display_name(source, {"name": "Renamed"}), expected)
        for custom in ("Song Frozen mix 0", "Song Frozen mix 1", "Song Frozen mix 01"):
            self.assertIsNone(frozen_default_label(custom, "Song"))

    def test_frozen_replacement_renames_only_frozen_and_retains_slot(self):
        frozen = self.publish_member()
        payload = {key: value for key, value in self.member_payload().items()
            if key not in {"source_mode", "member_kind", "local_project_id", "group_id", "source_project_id"}}
        session = CloudProjectUploadSessions(self.repository)
        response = session.initialize("owner", {**payload, "operation_id": "replace", "expected_revision": 1, "name": "New Frozen name"})
        self.objects.upload(response["upload_url"], self.body)
        result = session.complete("owner", "replace")
        self.assertEqual(result["name"], "New Frozen name")
        self.assertEqual(result["document_revision"], 2)
        self.assertEqual(self.group()["name"], self.original["name"])
        self.assertEqual(self.repository.get_cloud_project(self.id), self.original)
        self.assertEqual(self.quota()["project_count"], 1)

    def test_editor_creation_records_uploader_but_charges_owner(self):
        self.publish_member()
        self.table.items["cloud_project_group#" + self.id]["status"] = "active"
        self.repository.set_cloud_project_group_grant("owner", self.id, "editor", "editor")
        result = self.publish_member(caller="editor", local_id="editor-local", operation="editor-member")
        self.assertEqual(result["user_id"], "owner")
        self.assertEqual(result["updated_by_user_id"], "editor")
        receipt = self.repository._get_cloud_project_record(result["document_upload_session_id"])
        CloudProjectDownloads._validate_receipt(receipt, receipt["entity_id"], self.group(), result, current=True)
        self.assertFalse(self.repository._cloud_quota().read("editor"))
        self.assertEqual(self.quota()["published_bytes"], 3 * len(self.body))

    def test_sibling_publications_and_same_member_competition(self):
        self.publish_member()
        self.table.items["cloud_project_group#" + self.id]["status"] = "active"
        for local, operation in (("a", "a"), ("b", "b")):
            self.member_upload(local_id=local, operation=operation)
        session = CloudProjectUploadSessions(self.repository)
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda operation: session.complete("owner", operation), ("a", "b")))
        self.assertEqual(len(results), 2)
        self.assertEqual(self.group()["published_member_count"], 4)
        self.assertEqual(self.quota()["published_bytes"], 4 * len(self.body))
        self.member_upload(local_id="same", operation="one")
        self.member_upload(local_id="same", operation="two")
        session.complete("owner", "one")
        with self.assertRaises(ValueError):
            session.complete("owner", "two")
        self.assertEqual(self.quota()["reserved_bytes"], 0)

    def test_grant_loss_blocks_creation_but_committed_receipts_survive(self):
        self.publish_member()
        self.table.items["cloud_project_group#" + self.id]["status"] = "active"
        self.repository.set_cloud_project_group_grant("owner", self.id, "editor", "editor")
        session, payload = self.member_upload(caller="editor", local_id="editor-local", operation="editor-member")
        self.repository.set_cloud_project_group_grant("owner", self.id, "editor", None)
        with self.assertRaises(PermissionError):
            session.complete("editor", "editor-member")
        self.assertEqual(self.quota()["reserved_bytes"], 0)
        self.assertFalse(self.repository.get_cloud_project(payload["project_id"]))
