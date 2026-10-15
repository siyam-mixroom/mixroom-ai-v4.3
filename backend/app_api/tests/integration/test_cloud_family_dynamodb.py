"""Family counters and absent-key creation against actual DynamoDB transactions."""
import copy
import importlib
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_cloud_upload_dynamodb as integration
import test_cloud_creation_dynamodb as creation


@unittest.skipUnless(integration.ENDPOINT, "Requires DynamoDB Local")
class FamilyDynamoDBTests(unittest.TestCase):
    def setUp(self):
        creation.CreationDynamoDBTests.setUp(self)
        from common.cloud_project_family import frozen_cloud_project_id
        self.member_id = frozen_cloud_project_id("owner", self.id, "owner", "frozen-local")
        self.payload["required_frozen"] = [{"project_id": self.member_id, "local_project_id": "frozen-local"}]
        result = self.api.initialize(self.id, self.payload)
        self.fixture.objects.upload(result["upload_url"], self.fixture.body)
        self.api.complete(self.id, self.payload["operation_id"])
        from common.cloud_project_sharing import CloudProjectSharing
        self.sharing = CloudProjectSharing(self.repo, self.accounts)
        self.families = self.sharing.families()

    def read(self, key):
        return self.table.get_item(Key={"entity_id": key}, ConsistentRead=True).get("Item", {})

    def upload_member(self, local_id="frozen-local", operation="member"):
        from common.cloud_project_family import frozen_cloud_project_id
        project_id = frozen_cloud_project_id("owner", self.id, "owner", local_id)
        payload = {key: value for key, value in self.payload.items() if key != "required_frozen"}
        payload.update(source_mode="create_member", member_kind="frozen", local_project_id=local_id,
            project_id=project_id, group_id=self.id, source_project_id=self.id, operation_id=operation, name="Frozen")
        result = self.api.initialize(project_id, payload)
        self.fixture.objects.upload(result["upload_url"], self.fixture.body)
        return project_id

    def test_default_frozen_label_survives_original_rename_with_unchanged_content_and_usage(self):
        payload = {key: value for key, value in self.payload.items() if key != "required_frozen"}
        group = self.read("cloud_project_group#" + self.id)
        payload.update(source_mode="create_member", member_kind="frozen", local_project_id="frozen-local",
            project_id=self.member_id, group_id=self.id, source_project_id=self.id,
            operation_id="default-label", name=group["name"] + " Frozen mix")
        opened = self.api.initialize(self.member_id, payload)
        self.fixture.objects.upload(opened["upload_url"], self.fixture.body)
        self.api.complete(self.member_id, "default-label")
        before = self.read("cloud_project#" + self.member_id)
        quota = self.read("cloud_project_quota#owner")
        payload = {key: value for key, value in self.payload.items()
                   if key not in {"source_mode", "local_project_id", "required_frozen"}}
        payload.update(operation_id="rename-default-original", expected_revision=1, name="Renamed family")
        opened = self.api.initialize(self.id, payload)
        self.fixture.objects.upload(opened["upload_url"], self.fixture.body)
        self.api.complete(self.id, "rename-default-original")
        self.assertEqual(self.read("cloud_project#" + self.member_id), before)
        members = self.families.members("owner", self.id)["cloud_projects"]
        frozen = next(row for row in members if row["project_id"] == self.member_id)
        self.assertEqual(frozen["display_name"], "Renamed family Frozen mix")
        self.assertEqual(frozen["name"], before["name"])
        after = self.read("cloud_project_quota#owner")
        for key in ("project_count", "published_bytes", "reserved_bytes"):
            self.assertEqual(after[key], quota[key])

    def test_member_creation_and_receipt_are_atomic_and_owner_charged(self):
        project_id = self.upload_member()
        self.assertFalse(self.read("cloud_project#" + project_id))
        receipt = self.api.complete(project_id, "member")
        self.assertEqual(receipt["cloud_project"]["member_kind"], "frozen")
        self.assertEqual(receipt["publication"]["revision"], 1)
        group = self.read("cloud_project_group#" + self.id)
        self.assertEqual((group["published_member_count"], group["published_bytes"], group["remaining_frozen"]),
            (2, 2 * len(self.fixture.body), []))
        ledger = self.read("cloud_project_quota#owner")
        self.assertEqual((ledger["project_count"], ledger["published_bytes"], ledger["reserved_bytes"]),
            (1, 2 * len(self.fixture.body), 0))

    def test_exact_frozen_resolution_reuses_original_link_after_default_change(self):
        self.populated()
        links_module = importlib.import_module('common.cloud_project_links')
        with mock.patch.object(links_module.config, 'CLOUD_PROJECT_SHARING_ENABLED', True), \
                mock.patch.object(links_module.config, 'CLOUD_PROJECT_INVITATION_LINKS_ENABLED', True), \
                mock.patch.object(links_module.config, 'CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME', '/fixture/share'), \
                mock.patch.object(links_module.config, 'CLOUD_PROJECT_PUBLIC_API_BASE_URL', 'https://api.test/prod'), \
                mock.patch.object(links_module, 'get_parameter_string', return_value='fixture-link-key-with-more-than-32-bytes'):
            links = self.sharing.links()
            links.change('owner', 'owner', self.id, {'operation_id': 'family-link',
                'expected_link_version': links.settings('owner', self.id)['link_version'],
                'general_access': 'anyone', 'enabled': True})
            token = links_module.token_for(self.read('cloud_project_group#' + self.id)['share_link_id'])
            for _ in range(2):
                row = self.sharing.resolve('recipient', self.id, self.member_id, share_token=token)['cloud_project']
                self.assertEqual((row['project_id'], row['member_kind'], row['role']), (self.member_id, 'frozen', 'viewer'))
            archive = Path(os.environ.get('CLOUD_FROZEN_RECOVERY_ROLLBACK_ARCHIVE', ''))
            self.assertTrue(archive.is_file(), 'Set the corrected exact-member protected backend archive')
            script = '''import os,boto3
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository
from common.cloud_project_sharing import CloudProjectSharing
from common import config,cloud_project_links
db=boto3.resource('dynamodb',endpoint_url=os.environ['ROLLBACK_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest')
repo=CollaborationRepository.__new__(CollaborationRepository);repo._table=db.Table(os.environ['ROLLBACK_TABLE']);repo._object_client=lambda:None
accounts=BillingRepository.__new__(BillingRepository);accounts._users=db.Table(os.environ['ROLLBACK_PROFILES'])
config.CLOUD_PROJECT_SHARING_ENABLED=True;config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED=True
config.CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME='/fixture/share'
cloud_project_links.get_parameter_string=lambda _: 'fixture-link-key-with-more-than-32-bytes'
group=os.environ['ROLLBACK_GROUP'];member=os.environ['ROLLBACK_MEMBER']
token=cloud_project_links.token_for(repo.get_cloud_project_group(group)['share_link_id'])
row=CloudProjectSharing(repo,accounts).resolve('recipient',group,member,share_token=token)['cloud_project']
assert (row['project_id'],row['member_kind'],row['role'])==(member,'frozen','viewer')
assert repo._cloud_quota().read('owner')['project_count']==1
'''
            with tempfile.TemporaryDirectory(prefix='frozen-link-protected-replay-') as directory:
                with tarfile.open(archive) as captured: captured.extractall(directory, filter='data')
                environment = {**os.environ, 'PYTHONPATH': str(Path(directory) / 'src'),
                    'ROLLBACK_ENDPOINT': integration.ENDPOINT, 'ROLLBACK_TABLE': self.table.name,
                    'ROLLBACK_PROFILES': self.accounts._users.name, 'ROLLBACK_GROUP': self.id,
                    'ROLLBACK_MEMBER': self.member_id, 'AWS_EC2_METADATA_DISABLED': 'true',
                    'PYTHONDONTWRITEBYTECODE': '1', 'CLOUD_PROJECT_DOCUMENTS_BUCKET': 'projects',
                    'CLOUD_PROJECT_STORAGE_PROVIDER': 's3', 'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED': 'false'}
                replay = subprocess.run([sys.executable, '-c', script], cwd=directory, env=environment,
                    capture_output=True, text=True, timeout=30)
                self.assertEqual(replay.returncode, 0, replay.stderr)
            self.delete_member(self.id)
            self.assertEqual(self.sharing.resolve('recipient', self.id, self.member_id, share_token=token)['cloud_project']['project_id'], self.member_id)
            links.change('owner', 'owner', self.id, {'operation_id': 'restrict-family-link',
                'expected_link_version': links.settings('owner', self.id)['link_version'],
                'general_access': 'restricted', 'enabled': True})
            with self.assertRaises(Exception):
                self.sharing.resolve('recipient', self.id, self.member_id, share_token=token)
            self.sharing.invite('owner', 'owner', self.id, {'operation_id': 'direct-after-restriction', 'recipient': 'recipient', 'role': 'viewer'})
            self.assertEqual(self.sharing.resolve('recipient', self.id, self.member_id, share_token=token)['cloud_project']['role'], 'viewer')

    def test_independent_siblings_both_publish_without_recopying_content(self):
        self.api.complete(self.upload_member(), "member")
        group = self.read("cloud_project_group#" + self.id)
        self.table.put_item(Item={**group, "status": "active"})
        ids = [self.upload_member(local_id=local, operation=local) for local in ("one", "two")]
        with ThreadPoolExecutor(max_workers=2) as pool:
            result = list(pool.map(lambda pair: self.api.complete(*pair), zip(ids, ("one", "two"))))
        self.assertEqual([item["status"] for item in result], ["completed", "completed"])
        self.assertEqual(self.read("cloud_project_group#" + self.id)["published_member_count"], 4)
        self.assertEqual(self.read("cloud_project_quota#owner")["published_bytes"], 4 * len(self.fixture.body))
        # One immutable copy per complete call, even when the group/ledger CAS
        # contends. Packaging and storage transfer are outside that retry loop.
        self.assertEqual(self.fixture.objects.copy_object.call_count, 4)

    def test_same_member_creation_only_one_wins_and_loser_releases_reservation(self):
        project_id = self.upload_member(operation="one")
        self.upload_member(operation="two")
        def complete(operation):
            try:
                return self.api.complete(project_id, operation)["status"]
            except ValueError:
                return "conflict"
        with ThreadPoolExecutor(max_workers=2) as pool:
            self.assertCountEqual(list(pool.map(complete, ("one", "two"))), ["completed", "conflict"])
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)

    def test_abort_disabled_status_and_reconciliation_keep_one_group_slot(self):
        project_id = self.upload_member()
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)
        self.api.abort(project_id, "member")
        self.api.abort(project_id, "member")
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)
        self.assertEqual(self.read("cloud_project_group#" + self.id)["remaining_frozen"], [project_id])

    def test_session_invalidated_during_copy_cannot_publish_member(self):
        project_id = self.upload_member()
        self.fixture.objects.before_copy = lambda: self.accounts._auth_sessions.delete_item(Key={"session_id": "owner"})
        with self.assertRaises(Exception):
            self.api.complete(project_id, "member")
        self.assertFalse(self.read("cloud_project#" + project_id))
        self.assertEqual(self.read("cloud_project_group#" + self.id)["published_member_count"], 1)
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], len(self.fixture.body))

    def populated(self):
        self.api.complete(self.upload_member(), "member")
        return self.read("cloud_project_group#" + self.id)

    def delete_member(self, project_id, operation="delete-member", expected=None):
        return self.families.delete("owner", "owner", self.id,
            {"operation_id": operation, "expected_member_version": expected or self.families.member_version(self.read("cloud_project#" + project_id))},
            project_id=project_id)

    def test_original_deletion_keeps_verified_frozen_default_and_one_slot(self):
        self.populated()
        result = self.delete_member(self.id)
        self.assertFalse(result["group_deleted"])
        group = self.read("cloud_project_group#" + self.id)
        self.assertEqual(group["default_project_id"], self.member_id)
        self.assertEqual(group["original_project_id"], self.id)
        self.assertEqual(group["published_member_count"], 1)
        self.assertEqual(self.read("cloud_project#" + self.id)["status"], "deleted")
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)
        descriptor = self.families.group("owner", self.id)["cloud_group"]
        self.assertEqual(descriptor["cloud_project"]["project_id"], self.member_id)
        self.assertEqual(descriptor["cloud_project"]["member_kind"], "frozen")

    def test_last_member_deletion_tombstones_group_and_durable_retry_does_not_charge_again(self):
        self.populated()
        self.delete_member(self.id)
        expected = self.families.member_version(self.read("cloud_project#" + self.member_id))
        result = self.delete_member(self.member_id, operation="delete-last", expected=expected)
        self.assertTrue(result["group_deleted"])
        self.assertEqual(self.delete_member(self.member_id, operation="delete-last", expected=expected), result)
        ledger = self.read("cloud_project_quota#owner")
        self.assertEqual((ledger["project_count"], ledger["published_bytes"]), (0, 0))
        self.assertEqual(self.read("cloud_project_group#" + self.id)["status"], "deleted")
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)

    def test_whole_group_delete_keeps_objects_receipts_and_pending_reservations_until_closure(self):
        group = self.populated()
        group["status"] = "active"
        self.table.put_item(Item=group)
        pending_id = self.upload_member(local_id="pending", operation="pending")
        original_objects = copy.deepcopy(self.fixture.objects.objects)
        expected = self.families.group_version(self.read("cloud_project_group#" + self.id))
        receipt = self.families.delete("owner", "owner", self.id,
            {"operation_id": "delete-group", "expected_group_version": expected})
        self.assertTrue(receipt["group_deleted"])
        ledger = self.read("cloud_project_quota#owner")
        self.assertEqual((ledger["project_count"], ledger["published_bytes"], ledger["reserved_bytes"]),
            (0, 0, len(self.fixture.body)))
        self.assertEqual(self.fixture.objects.objects, original_objects)
        self.assertEqual(self.read("cloud_project#" + self.member_id)["status"], "active")
        self.assertEqual(self.api.status(self.member_id, "member")["status"], "completed")
        from common.cloud_project_maintenance import CloudProjectMaintenance
        session = self.api.sessions._read("owner", "pending")
        CloudProjectMaintenance(self.repo).process(session)
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)
        self.assertFalse(self.read("cloud_project#" + pending_id))

    def test_stale_member_confirmation_cannot_delete_newer_publication(self):
        self.populated()
        member = self.read("cloud_project#" + self.member_id)
        expected = self.families.member_version(member)
        replacement = {key: value for key, value in self.payload.items() if key not in {"required_frozen", "source_mode", "local_project_id"}}
        replacement.update(project_id=self.member_id, expected_revision=1, operation_id="replace", name="Renamed Frozen")
        init = self.api.initialize(self.member_id, replacement)
        self.fixture.objects.upload(init["upload_url"], self.fixture.body)
        self.api.complete(self.member_id, "replace")
        from common.cloud_project_sharing import SharingError
        with self.assertRaises(SharingError) as raised:
            self.delete_member(self.member_id, expected=expected)
        self.assertEqual(raised.exception.code, "MEMBER_CHANGED")
        self.assertEqual(self.read("cloud_project#" + self.member_id)["status"], "active")

    def test_index_omission_cannot_turn_original_deletion_into_last_member_deletion(self):
        self.populated()
        from common.cloud_project_downloads import DownloadError
        with mock.patch.object(self.table, "query", return_value={"Items": []}), self.assertRaises(DownloadError) as raised:
            self.delete_member(self.id)
        self.assertEqual(raised.exception.code, "MEMBERS_UNAVAILABLE")
        self.assertEqual(self.read("cloud_project_group#" + self.id)["published_member_count"], 2)
        self.assertEqual(self.read("cloud_project#" + self.id)["status"], "active")

    def test_member_listing_cursor_and_frozen_only_owner_discovery(self):
        self.populated()
        page = self.families.members("owner", self.id, limit=1)
        self.assertEqual(len(page["cloud_projects"]), 1)
        self.assertIsNotNone(page["next_cursor"])
        second = self.families.members("owner", self.id, cursor=page["next_cursor"], limit=1)
        self.assertEqual(len(second["cloud_projects"]), 1)
        self.assertNotEqual(page["cloud_projects"][0]["project_id"], second["cloud_projects"][0]["project_id"])
        self.delete_member(self.id)
        owned = self.families.owned("owner", include_members=True, limit=100)
        self.assertEqual(len(owned["cloud_groups"]), 1)
        self.assertEqual(owned["cloud_projects"][0]["member_kind"], "frozen")

    def test_deleted_selected_member_denies_transfer_but_sibling_remains_available(self):
        self.populated()
        from common.cloud_project_downloads import CloudProjectDownloads, DownloadError
        downloads = CloudProjectDownloads(self.repo)
        original = downloads.initialize("owner", self.id, self.id)
        frozen = downloads.initialize("owner", self.id, self.member_id)
        self.delete_member(self.id)
        with self.assertRaises(DownloadError):
            downloads.authorize("owner", {"transfer_token": original["transfer_token"], "method": "GET"})
        result = downloads.authorize("owner", {"transfer_token": frozen["transfer_token"], "method": "HEAD"})
        self.assertEqual(result["status"], 200)

    def test_changed_deletion_inputs_and_revoked_session_cannot_delete(self):
        self.populated()
        expected = self.families.member_version(self.read("cloud_project#" + self.member_id))
        result = self.delete_member(self.member_id, expected=expected)
        from common.cloud_project_sharing import SharingError
        with self.assertRaises(SharingError) as raised:
            self.delete_member(self.id, expected=expected)
        self.assertEqual(raised.exception.code, "OPERATION_ID_CONFLICT")
        self.accounts._auth_sessions.delete_item(Key={"session_id": "owner"})
        with self.assertRaises(SharingError):
            self.delete_member(self.member_id, expected=expected)

    def test_first_invitation_waits_for_inventory_and_survives_original_deletion(self):
        from common.cloud_project_sharing import SharingError
        invite = {"operation_id": "invite", "recipient": "recipient", "role": "viewer"}
        with self.assertRaises(SharingError) as raised:
            self.sharing.invite("owner", "owner", self.id, invite)
        self.assertEqual(raised.exception.code, "FAMILY_PREPARATION_INCOMPLETE")
        self.assertFalse(self.repo.get_cloud_project_group_grant(self.id, "recipient"))
        self.populated()
        self.delete_member(self.id)
        result = self.sharing.invite("owner", "owner", self.id, invite)
        self.assertEqual(result["project_id"], self.member_id)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        shared = self.sharing.shared("recipient", include_members=True)
        self.assertEqual(shared["cloud_projects"][0]["project_id"], self.member_id)
        self.assertEqual(shared["cloud_groups"][0]["name"], self.payload["name"])

    def test_deletion_needs_neither_provider_nor_paid_plan_and_nonowners_fail(self):
        group = self.populated()
        from common.cloud_project_sharing import SharingError
        payload = {"operation_id": "delete", "expected_group_version": self.families.group_version(group)}
        for caller in ("recipient", "other"):
            with self.subTest(caller=caller), self.assertRaises(SharingError) as raised:
                self.families.delete(caller, caller, self.id, payload)
            self.assertEqual(raised.exception.code, "OWNER_REQUIRED")
        self.repo._object_client = mock.Mock(side_effect=AssertionError("Deletion must not contact storage"))
        self.repo._personal_cloud_quota_entitlement = mock.Mock(side_effect=AssertionError("Deletion needs no paid plan"))
        result = self.families.delete("owner", "owner", self.id, payload)
        self.assertTrue(result["group_deleted"])
        self.repo._object_client.assert_not_called()
        self.repo._personal_cloud_quota_entitlement.assert_not_called()

    def test_member_deleted_during_copy_loses_publication_and_releases_growth_once(self):
        self.populated()
        replacement = {key: value for key, value in self.payload.items()
            if key not in {"required_frozen", "source_mode", "local_project_id"}}
        replacement.update(project_id=self.member_id, expected_revision=1, operation_id="replace", name="New Frozen")
        init = self.api.initialize(self.member_id, replacement)
        self.fixture.objects.upload(init["upload_url"], self.fixture.body)
        self.fixture.objects.before_copy = lambda: self.delete_member(self.member_id)
        with self.assertRaises(ValueError):
            self.api.complete(self.member_id, "replace")
        self.assertEqual(self.read("cloud_project#" + self.member_id)["status"], "deleted")
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)
        self.assertEqual(self.read("cloud_project_quota#owner")["published_bytes"], len(self.fixture.body))

    def test_lost_successful_deletion_response_recovers_winning_receipt(self):
        self.populated()
        from botocore.exceptions import BotoCoreError
        original = self.table.meta.client.transact_write_items
        expected = self.families.member_version(self.read("cloud_project#" + self.member_id))
        def commit_then_timeout(**kwargs):
            original(**kwargs)
            raise BotoCoreError()
        with mock.patch.object(self.table.meta.client, "transact_write_items", side_effect=commit_then_timeout):
            result = self.delete_member(self.member_id, expected=expected)
        self.assertEqual(self.delete_member(self.member_id, expected=expected), result)
        self.assertEqual(self.read("cloud_project_quota#owner")["published_bytes"], len(self.fixture.body))

    def test_family_cursor_cannot_switch_account_group_or_opt_in(self):
        self.populated()
        cursor = self.families.members("owner", self.id, limit=1)["next_cursor"]
        from common.cloud_project_sharing import SharingError
        for caller, group, editor in (("other", self.id, False), ("owner", self.id, True)):
            with self.subTest(caller=caller, editor=editor), self.assertRaises(Exception):
                self.families.members(caller, group, cursor=cursor, limit=1, include_editor=editor)
        with self.assertRaises(SharingError) as raised:
            self.families.members("owner", self.id, cursor=cursor + "tampered", limit=1)
        self.assertEqual(raised.exception.code, "INVALID_CURSOR")

    def test_group_tombstone_does_not_adopt_a_new_creation_operation(self):
        group = self.populated()
        self.families.delete("owner", "owner", self.id,
            {"operation_id": "delete", "expected_group_version": self.families.group_version(group)})
        self.assertEqual(self.api.status(self.id, "save-1")["status"], "completed")
        with self.assertRaises(ValueError):
            self.api.initialize(self.id, {**self.payload, "operation_id": "new-creation"})
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)

    def test_editor_creates_frozen_member_then_revocation_preserves_committed_receipt(self):
        self.populated()
        patch = mock.patch.object(self.handler.config, "CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED", True)
        patch.start()
        self.addCleanup(patch.stop)
        self.sharing.invite("owner", "owner", self.id,
            {"operation_id": "editor-invite", "recipient": "recipient", "role": "editor"})
        tokens = importlib.import_module("common.app_auth_tokens")
        api = self.module.CloudProjectOwnerUploads(self.repo, self.accounts,
            "Bearer " + tokens.mint_token({"sub": "recipient", "sid": "recipient"}))
        from common.cloud_project_family import frozen_cloud_project_id
        project = frozen_cloud_project_id("owner", self.id, "recipient", "editor-local")
        payload = {key: value for key, value in self.payload.items() if key != "required_frozen"}
        payload.update(project_id=project, source_mode="create_member", local_project_id="editor-local",
            member_kind="frozen", group_id=self.id, source_project_id=self.member_id, operation_id="editor-member")
        initialized = api.initialize(project, payload)
        self.fixture.objects.upload(initialized["upload_url"], self.fixture.body)
        receipt = api.complete(project, "editor-member")
        self.assertEqual(receipt["cloud_project"]["user_id"], "owner")
        self.assertEqual(receipt["uploader_role"], "editor")
        self.assertFalse(self.read("cloud_project_quota#recipient"))
        self.repo.set_cloud_project_group_grant("owner", self.id, "recipient", None)
        self.assertEqual(api.status(project, "editor-member"), receipt)
        from common.cloud_project_downloads import CloudProjectDownloads
        self.assertEqual(CloudProjectDownloads(self.repo).initialize("owner", self.id, project)["member_kind"], "frozen")
        self.assertEqual(self.repo.reconcile_cloud_project_owner_quota("owner")["project_count"], 1)

    def test_inconsistent_family_totals_cannot_leave_accounting_ready(self):
        group = self.populated()
        self.table.put_item(Item={**group, "published_bytes": group["published_bytes"] + 1})
        with self.assertRaises(ValueError):
            self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertFalse(self.read("cloud_project_quota#owner")["ready"])

    def test_surviving_group_keeps_requests_and_pending_invitation_destination_valid(self):
        self.populated()
        invitation = {"operation_id": "viewer-invite", "recipient": "recipient", "role": "viewer"}
        original_receipt = self.sharing.invite("owner", "owner", self.id, invitation)
        self.delete_member(self.id)
        self.assertEqual(self.sharing.invite("owner", "owner", self.id, invitation), original_receipt)
        subsequent = self.sharing.invite("owner", "owner", self.id,
            {**invitation, "operation_id": "invite-surviving-family"})
        self.assertEqual(subsequent["outcome"], "already_has_access")
        self.assertEqual(subsequent["project_id"], self.member_id)
        email = importlib.import_module("common.cloud_project_email")
        with mock.patch.object(email.config, "CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED", True), \
                mock.patch.object(email.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", True), \
                mock.patch.object(email.config, "CLOUD_PROJECT_SHARING_ENABLED", True), \
                mock.patch.object(email.config, "CLOUD_PROJECT_PUBLIC_API_BASE_URL", "https://api.test/prod"), \
                mock.patch.object(email.config, "APP_AUTH_EMAIL_FROM_ADDRESS", "contact@mixroom.test"):
            send = mock.Mock(return_value="local-provider-message")
            delivery = email.CloudProjectEmailDelivery(self.repo, self.accounts, send)
            event = next(row for row in self.table.scan(ConsistentRead=True)["Items"]
                if row.get("event_type") == "project_invitation")
            self.assertEqual(delivery.process(event["entity_id"]), "accepted")
            self.assertIn("group_id=" + self.id, send.call_args.args[0]["TextBody"])
            self.assertNotIn("project_id=", send.call_args.args[0]["TextBody"])
            self.assertEqual(delivery.process(event["entity_id"]), "ignored")
        direct = self.sharing.direct_access()
        request = direct.create_request("recipient", "recipient", self.id,
            {"operation_id": "request", "kind": "edit"})["request"]
        result = direct.decide("owner", "owner", self.id, request["request_id"],
            {"operation_id": "approve", "expected_request_version": request["request_version"], "decision": "approve"})
        self.assertEqual(result["outcome"], "approved")
        self.assertEqual(self.sharing.resolve("recipient", self.id, self.member_id, include_editor=True)["cloud_project"]["role"], "editor")
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)

    def test_extracted_family_floor_keeps_partial_deleted_and_completed_records(self):
        archive = Path(os.environ.get("CLOUD_FAMILY_ROLLBACK_ARCHIVE", ""))
        self.assertTrue(archive.is_file(), "Set CLOUD_FAMILY_ROLLBACK_ARCHIVE to the protected family-aware backend")
        group = self.populated()
        self.table.put_item(Item={**group, "status": "active"})
        self.upload_member(local_id="pending", operation="pending")
        self.delete_member(self.id)
        script = '''import os,boto3
from common.collaboration_repository import CollaborationRepository
from common.cloud_project_upload_sessions import CloudProjectUploadSessions
from common.cloud_project_downloads import CloudProjectDownloads
from common.cloud_project_maintenance import CloudProjectMaintenance
import common.cloud_project_upload_sessions as sessions
sessions.time.time=lambda:1000000
repo=CollaborationRepository.__new__(CollaborationRepository)
repo._table=boto3.resource('dynamodb',endpoint_url=os.environ['ROLLBACK_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])
repo._object_client=lambda:None
member=os.environ['ROLLBACK_MEMBER']; group=os.environ['ROLLBACK_GROUP']
uploads=CloudProjectUploadSessions(repo)
receipt=uploads._read('owner','member')
CloudProjectDownloads._validate_receipt(receipt,receipt['entity_id'],repo.get_cloud_project_group(group),repo.get_cloud_project(member),current=True)
assert repo.complete_cloud_project_upload_session('owner','member')['document_revision']==1
pending=uploads._read('owner','pending')
CloudProjectMaintenance(repo).process(pending)
assert uploads._read('owner','pending')['status']=='conflicted'
assert repo.reconcile_cloud_project_owner_quota('owner')['project_count']==1
assert repo.abort_cloud_project_upload_session('owner','pending')['status']=='conflicted'
assert repo._cloud_quota().read('owner')['reserved_bytes']==0
assert repo.get_cloud_project(group)['status']=='deleted'
'''
        with tempfile.TemporaryDirectory(prefix="family-protected-replay-") as directory:
            with tarfile.open(archive) as captured:
                captured.extractall(directory, filter="data")
            environment = {**os.environ, "PYTHONPATH": str(Path(directory) / "src"),
                "ROLLBACK_ENDPOINT": integration.ENDPOINT, "ROLLBACK_TABLE": self.table.name,
                "ROLLBACK_MEMBER": self.member_id, "ROLLBACK_GROUP": self.id,
                "AWS_EC2_METADATA_DISABLED": "true", "PYTHONDONTWRITEBYTECODE": "1",
                "CLOUD_PROJECT_DOCUMENTS_BUCKET": "projects", "CLOUD_PROJECT_STORAGE_PROVIDER": "s3",
                "CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED": "false"}
            result = subprocess.run([sys.executable, "-c", script], cwd=directory,
                env=environment, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.api.status(self.member_id, "member")["status"], "completed")

    def test_surviving_member_requests_and_upgrades_condition_the_completed_receipt(self):
        self.populated()
        self.sharing.invite("owner", "owner", self.id,
            {"operation_id": "invite", "recipient": "@recipient", "role": "viewer"})
        self.delete_member(self.id)
        direct = self.sharing.direct_access()
        request = direct.create_request("recipient", "recipient", self.id,
            {"operation_id": "request", "kind": "edit"})["request"]
        member = self.read("cloud_project#" + self.member_id)
        receipt = self.read(member["document_upload_session_id"])
        self.table.put_item(Item={**receipt, "status": "pending"})
        from common.cloud_project_sharing import SharingError
        with self.assertRaises(SharingError) as failure:
            direct.decide("owner", "owner", self.id, request["request_id"],
                {"operation_id": "approve", "expected_request_version": request["request_version"], "decision": "approve"})
        self.assertEqual(failure.exception.code, "PUBLICATION_NOT_READY")
        self.assertEqual(self.repo.get_cloud_project_group_grant(self.id, "recipient")["role"], "viewer")
        self.assertEqual(direct.decide("owner", "owner", self.id, request["request_id"],
            {"operation_id": "decline", "expected_request_version": request["request_version"], "decision": "decline"})["outcome"], "declined")
