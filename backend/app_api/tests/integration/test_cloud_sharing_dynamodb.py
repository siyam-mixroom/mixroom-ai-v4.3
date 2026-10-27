"""Real cross-table invitation conditions and discovery, only on DynamoDB Local."""
import copy
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock
from uuid import uuid4

import test_cloud_download_dynamodb as download_integration
import test_cloud_upload_dynamodb as upload_integration

ENDPOINT = upload_integration.ENDPOINT
if ENDPOINT:
    import boto3
    from botocore.exceptions import BotoCoreError
    from src.common.cloud_project_sharing import CloudProjectSharing, SharingError
    from src.common.cloud_project_downloads import DownloadError
    from src.common.repository import BillingRepository


def create_identity_tables(resource, cleanup):
    accounts = BillingRepository.__new__(BillingRepository)
    for attribute, key, email_index in (("_users", "user_id", False), ("_auth_accounts", "user_id", True),
            ("_auth_sessions", "session_id", False), ("_username_claims", "username_lc", False)):
        args = {"TableName": "cloud-sharing-test-" + uuid4().hex,
            "KeySchema": [{"AttributeName": key, "KeyType": "HASH"}],
            "AttributeDefinitions": [{"AttributeName": key, "AttributeType": "S"}],
            "BillingMode": "PAY_PER_REQUEST"}
        if email_index:
            args["AttributeDefinitions"].append({"AttributeName": "email_lc", "AttributeType": "S"})
            args["GlobalSecondaryIndexes"] = [{"IndexName": "email_idx", "KeySchema": [
                {"AttributeName": "email_lc", "KeyType": "HASH"}], "Projection": {"ProjectionType": "ALL"}}]
        table = resource.create_table(**args)
        cleanup(table.delete)
        setattr(accounts, attribute, table)
    for user in ("owner", "recipient", "other"):
        accounts._users.put_item(Item={"user_id": user, "username": user, "username_lc": user,
            "display_name": "Samuel" if user == "owner" else user.title(), "profile_status": "active"})
        accounts._auth_accounts.put_item(Item={"user_id": user, "email": f"{user}@example.com",
            "email_lc": f"{user}@example.com", "email_verified": True})
        accounts._auth_sessions.put_item(Item={"session_id": user, "user_id": user})
        accounts._username_claims.put_item(Item={"username_lc": user, "user_id": user})
    return accounts


@unittest.skipUnless(ENDPOINT, "Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for Local invitation checks")
class CloudSharingDynamoDBTests(unittest.TestCase):
    def setUp(self):
        download_integration.CloudDownloadDynamoDBTests.setUp(self)
        self.read = lambda key: self.table.get_item(Key={"entity_id": key}, ConsistentRead=True).get("Item", {})
        resource = boto3.resource("dynamodb", endpoint_url=ENDPOINT, region_name="us-east-1",
            aws_access_key_id="localtest", aws_secret_access_key="localtest")
        self.accounts = create_identity_tables(resource, self.addCleanup)
        self.sharing = CloudProjectSharing(self.repo, self.accounts)

    def invite(self, operation="invite-one", recipient="recipient"):
        return self.sharing.invite("owner", "owner", "cp-1", {"operation_id": operation, "recipient": recipient, "role": "viewer"})

    def events(self):
        return [row for row in self.table.scan(ConsistentRead=True)["Items"] if row.get("entity_type") == "cloud_project_email_event"]

    def race(self, callback):
        original = self.sharing.client.transact_write_items
        fired = False
        def before(**args):
            nonlocal fired
            if not fired:
                fired = True
                callback()
            return original(**args)
        return mock.patch.object(self.sharing.client, "transact_write_items", side_effect=before)

    def test_actual_activation_grant_receipt_event_and_discovery(self):
        source, quota = self.read("cloud_project#cp-1"), self.read("cloud_project_quota#owner")
        result = self.invite()
        self.assertEqual(self.read("cloud_project_group#cp-1")["status"], "active")
        self.assertEqual(self.read("cloud_project#cp-1"), source)
        self.assertEqual(self.read("cloud_project_quota#owner"), quota)
        self.assertEqual(self.events()[0]["invitation_id"], result["invitation_id"])
        projects = self.sharing.shared("recipient")["cloud_projects"]
        self.assertEqual(len(projects), 1)
        self.assertEqual(projects[0]["document_revision"], source["document_revision"])
        self.assertNotIn("document_key", projects[0])

    def test_visibility_changes_do_not_change_access(self):
        self.invite()
        grant = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
        self.sharing.set_shared_visibility("recipient", "cp-1", hidden=True)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        self.assertEqual(self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"]["role"], "viewer")
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient"), grant)
        self.sharing.set_shared_visibility("recipient", "cp-1", hidden=False)
        self.sharing.set_shared_visibility("recipient", "cp-1", hidden=False)
        self.assertEqual(len(self.sharing.shared("recipient")["cloud_projects"]), 1)

    def test_editor_resolution_opt_in_keeps_discovery_viewer_only(self):
        self.invite()
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'editor')
        before = self.read('cloud_project#cp-1')
        with self.assertRaises(SharingError) as denied:
            self.sharing.resolve('recipient', 'cp-1', 'cp-1')
        self.assertEqual(denied.exception.code, 'UNSUPPORTED_ROLE')
        descriptor = self.sharing.resolve('recipient', 'cp-1', 'cp-1', include_editor=True)
        self.assertEqual(descriptor['cloud_project']['role'], 'editor')
        self.assertEqual(self.sharing.shared('recipient')['cloud_projects'], [])
        self.assertEqual(before, self.read('cloud_project#cp-1'))
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'viewer')
        self.assertEqual(self.sharing.resolve('recipient', 'cp-1', 'cp-1', include_editor=True)['cloud_project']['role'], 'viewer')
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', None)
        with self.assertRaises(DownloadError):
            self.sharing.resolve('recipient', 'cp-1', 'cp-1', include_editor=True)

    def test_concurrent_identical_and_distinct_operations_for_same_recipient(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.invite, ("same", "same")))
        self.assertEqual(results[0], results[1])
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.invite, ("next-one", "next-two")))
        self.assertEqual(len(self.events()), 1)
        self.assertTrue(all(result["outcome"] == "already_has_access" for result in results))

    def test_concurrent_first_invites_to_distinct_recipients(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda user: self.invite(user, user), ("recipient", "other")))
        self.assertEqual(len(results), 2)
        self.assertEqual(self.read("cloud_project_group#cp-1")["access_version"], 2)
        self.assertEqual(len(self.events()), 2)

    def test_source_and_group_delete_at_commit_do_not_resurrect(self):
        for entity_id in ("cloud_project#cp-1", "cloud_project_group#cp-1"):
            record = self.read(entity_id)
            with self.race(lambda: self.table.delete_item(Key={"entity_id": entity_id})):
                with self.assertRaises(DownloadError):
                    self.invite()
            self.assertEqual(self.read(entity_id), {})
            self.assertEqual(self.events(), [])
            self.table.put_item(Item=record)

    def test_session_or_recipient_deletion_at_commit_closes_authorization(self):
        for table, key in ((self.accounts._auth_sessions, {"session_id": "owner"}),
                (self.accounts._auth_accounts, {"user_id": "recipient"})):
            row = table.get_item(Key=key, ConsistentRead=True)["Item"]
            with self.race(lambda: table.delete_item(Key=key)):
                with self.assertRaises(DownloadError):
                    self.invite()
            self.assertEqual(self.events(), [])
            self.assertEqual(self.read("cloud_project_group#cp-1")["status"], "preparing")
            table.put_item(Item=row)

    def test_claim_reassignment_at_commit_cannot_redirect_invitation(self):
        with self.race(lambda: self.accounts._username_claims.put_item(Item={"username_lc": "recipient", "user_id": "other"})):
            with self.assertRaises(SharingError) as raised:
                self.invite()
        self.assertEqual(raised.exception.code, "RECIPIENT_CHANGED")
        self.assertEqual(self.events(), [])

    def test_email_verification_change_at_commit_prevents_email_based_grant(self):
        with self.race(lambda: self.accounts._auth_accounts.put_item(Item={"user_id": "recipient",
                "email_lc": "recipient@example.com", "email": "recipient@example.com", "email_verified": False})):
            with self.assertRaises(SharingError):
                self.invite(recipient="recipient@example.com")
        self.assertEqual(self.events(), [])

    def test_account_lifecycle_rejects_lookup_and_racing_invitation_commit(self):
        original = self.accounts.get_auth_account("recipient", consistent_read=True)
        for lifecycle in ({"status": "inactive"}, {"status": "deleted"}, {"deleted_at": "2026-10-11T00:00:00Z"}):
            with self.subTest(lifecycle=lifecycle):
                self.accounts._auth_accounts.put_item(Item={**original, **lifecycle})
                for recipient in ("@recipient", "recipient@example.com"):
                    with self.assertRaises(SharingError) as raised:
                        self.invite(recipient=recipient)
                    self.assertEqual(raised.exception.code, "RECIPIENT_NOT_FOUND")
                self.accounts._auth_accounts.put_item(Item=original)
                with self.race(lambda: self.accounts._auth_accounts.put_item(Item={**original, **lifecycle})):
                    with self.assertRaises(SharingError) as raised:
                        self.invite()
                self.assertEqual(raised.exception.code, "RECIPIENT_CHANGED")
                self.assertEqual(self.events(), [])
                self.assertEqual(self.read("cloud_project_group#cp-1")["status"], "preparing")
                self.assertFalse(self.repo.get_cloud_project_group_grant("cp-1", "recipient"))
                self.accounts._auth_accounts.put_item(Item=original)

    def test_publish_at_invitation_commit_rechecks_latest_receipt(self):
        def publish():
            self.fixture.upload(operation_id="new-publish", expected_revision=5)
            self.fixture.complete("new-publish")
        with self.race(publish):
            self.invite()
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"][0]["document_revision"], 6)

    def test_activation_invalidates_pending_upload_without_losing_reservation(self):
        self.fixture.body = b'a' * 180
        self.fixture.upload(operation_id="pending", expected_revision=5, size_bytes=180,
            content_md5=base64.b64encode(hashlib.md5(self.fixture.body).digest()).decode())
        self.assertGreater(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)
        self.invite()
        with self.assertRaises(ValueError):
            self.fixture.complete("pending")
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 5)
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient")["status"], "active")

    def test_prior_preparing_grants_are_not_activated(self):
        self.repo.set_cloud_project_group_grant("owner", "cp-1", "other", "viewer")
        with self.assertRaises(SharingError) as raised:
            self.invite()
        self.assertEqual(raised.exception.code, "GROUP_NOT_READY")
        self.assertEqual(self.read("cloud_project_group#cp-1")["status"], "preparing")

    def test_revocation_and_existing_editor_with_durable_retry(self):
        result = self.invite()
        self.repo.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.assertEqual(self.invite(), result)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        self.repo.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        with self.assertRaises(SharingError) as raised:
            self.invite("editor-no-downgrade")
        self.assertEqual(raised.exception.code, "EXISTING_ACCESS_DIFFERS")

    def test_lost_committed_response_recovers_actual_receipt(self):
        original = self.sharing.client.transact_write_items
        def lost(**args):
            original(**args)
            raise BotoCoreError()
        with mock.patch.object(self.sharing.client, "transact_write_items", side_effect=lost):
            result = self.invite()
        self.assertEqual(self.invite(), result)
        self.assertEqual(len(self.events()), 1)

    def test_username_only_account_has_atomic_skipped_event(self):
        self.accounts._auth_accounts.put_item(Item={"user_id": "recipient", "email_verified": True})
        self.assertEqual(self.invite()["email_event"]["status"], "skipped")
        self.assertNotIn("destination_email", self.events()[0])

    def test_real_index_pagination_preserves_empty_pages_and_rejects_wrong_account(self):
        self.invite()
        for index in range(3):
            self.table.put_item(Item={"entity_id": f"irrelevant#{index}", "entity_type": "other", "user_id": "recipient", "updated_at": "z" + str(index)})
        cursor, rows, empty = None, [], 0
        for _ in range(10):
            page = self.sharing.shared("recipient", limit=1, cursor=cursor)
            rows.extend(page["cloud_projects"])
            empty += not page["cloud_projects"]
            cursor = page["next_cursor"]
            if not cursor:
                break
            with self.assertRaises(SharingError):
                self.sharing.shared("other", limit=1, cursor=cursor)
        self.assertEqual(len(rows), 1)
        self.assertGreaterEqual(empty, 3)

    def test_previous_protected_backend_retains_invites_pending_events_and_uploads(self):
        archive = Path(os.environ.get("CLOUD_SHARING_ROLLBACK_ARCHIVE", ""))
        self.assertTrue(archive.is_file(), "Set CLOUD_SHARING_ROLLBACK_ARCHIVE to the protected backend archive")
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(),
            "3f070e0d65039ded86f00cb89f71d186b589ca5d167710a2cafd8b02ccf922c8")
        receipt = self.invite()
        self.fixture.body = b'a' * 180
        self.fixture.upload(operation_id="pending", expected_revision=5, size_bytes=180,
            content_md5=base64.b64encode(hashlib.md5(self.fixture.body).digest()).decode())
        before = {row["entity_id"]: row for row in self.table.scan(ConsistentRead=True)["Items"]}
        script = '''
import json, os, boto3
from common.collaboration_repository import CollaborationRepository
from common.cloud_project_downloads import CloudProjectDownloads
from common import app_auth_tokens
app_auth_tokens.load_app_auth_secret = lambda: 'local-download-secret'
repo = CollaborationRepository.__new__(CollaborationRepository)
repo._table = boto3.resource('dynamodb', endpoint_url=os.environ['ROLLBACK_ENDPOINT'], region_name='us-east-1',
    aws_access_key_id='localtest', aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])
repo._object_client = lambda: object()  # Any attempted storage method fails; no provider is contacted.
manifest = CloudProjectDownloads(repo).initialize('recipient', 'cp-1', 'cp-1')
assert manifest['role'] == 'viewer' and manifest['revision'] == 5
assert repo.get_cloud_project_group_access('owner', 'cp-1')['role'] == 'owner'
assert repo.complete_cloud_project_upload_session('owner', 'save-1')['document_revision'] == 5
try:
    repo.create_cloud_project_upload('owner', {'project_id': 'cp-1', 'size_bytes': 180})
except (PermissionError, ValueError):
    pass
else:
    raise AssertionError('Grouped legacy write must remain blocked')
assert repo.list_owned_cloud_projects('recipient') == []
print(json.dumps({'protected_backend_restored': True, 'viewer_role': manifest['role'], 'revision': manifest['revision']}))
'''
        with tempfile.TemporaryDirectory(prefix="cloud-sharing-rollback-") as root:
            with tarfile.open(archive) as source:
                source.extractall(root, filter="data")
            environment = {**os.environ, "PYTHONPATH": str(Path(root) / "src"), "PYTHONDONTWRITEBYTECODE": "1",
                "ROLLBACK_ENDPOINT": ENDPOINT, "ROLLBACK_TABLE": self.table.name, "CLOUD_PROJECT_DOCUMENTS_BUCKET": "projects",
                "CLOUD_PROJECT_STORAGE_PROVIDER": "s3", "AWS_DEFAULT_REGION": "us-east-1", "AWS_EC2_METADATA_DISABLED": "true"}
            result = subprocess.run([sys.executable, "-c", script], cwd=root, env=environment,
                capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(json.loads(result.stdout)["protected_backend_restored"])
        after = {row["entity_id"]: row for row in self.table.scan(ConsistentRead=True)["Items"]}
        self.assertEqual(after, before)
        self.assertEqual(self.invite(), receipt)
        self.assertEqual(len(self.events()), 1)
        self.assertEqual(self.fixture.complete("pending")["document_revision"], 6)
