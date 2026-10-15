"""Actual Owner access queries, removal transactions, races and retained rollback."""
import copy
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

import test_cloud_sharing_dynamodb as invitation_tests

ENDPOINT = invitation_tests.ENDPOINT
if ENDPOINT:
    from src.common.cloud_project_sharing import SharingError
    from botocore.exceptions import BotoCoreError


@unittest.skipUnless(ENDPOINT, "Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for actual access-management checks")
class AccessManagementDynamoDBTests(unittest.TestCase):
    def setUp(self):
        invitation_tests.CloudSharingDynamoDBTests.setUp(self)
        self.invitation = self.invite()

    def invite(self, operation="invite-one", recipient="recipient"):
        return self.sharing.invite("owner", "owner", "cp-1",
            {"operation_id": operation, "recipient": recipient, "role": "viewer"})

    def version(self):
        return self.sharing.grant_version(self.repo.get_cloud_project_group_grant("cp-1", "recipient"))

    def remove(self, operation="remove-one", expected=None):
        return self.sharing.remove("owner", "owner", "cp-1", "recipient",
            {"operation_id": operation, "expected_grant_version": expected or self.version()})

    def race(self, callback):
        return invitation_tests.CloudSharingDynamoDBTests.race(self, callback)

    def records(self):
        return {r["entity_id"]: r for r in self.table.scan(ConsistentRead=True)["Items"]}

    def test_real_keys_only_index_queries_existing_grants_and_filters_revoked_pages(self):
        self.invite("other-invite", "other")
        page = self.sharing.access("owner", "cp-1", limit=1)
        self.assertEqual(len(page["grants"]), 1)
        self.assertIsNotNone(page["next_cursor"])
        self.repo.set_cloud_project_group_grant("owner", "cp-1", page["grants"][0]["recipient"]["user_id"], None)
        first = self.sharing.access("owner", "cp-1", limit=1)
        self.assertEqual(first["grants"], [])
        self.assertIsNotNone(first["next_cursor"])
        tail = self.sharing.access("owner", "cp-1", limit=1, cursor=first["next_cursor"])
        self.assertEqual(len(tail["grants"]), 1)
        if tail["next_cursor"]:
            end = self.sharing.access("owner", "cp-1", limit=1, cursor=tail["next_cursor"])
            self.assertEqual(end["grants"], [])
            self.assertIsNone(end["next_cursor"])
        with self.assertRaises(SharingError):
            self.sharing.access("recipient", "cp-1", cursor=first["next_cursor"])

    def test_real_atomic_removal_and_retry_preserve_source_quota_and_invitations(self):
        source, quota, expected = self.read("cloud_project#cp-1"), self.read("cloud_project_quota#owner"), self.version()
        result = self.remove(expected=expected)
        self.assertEqual(self.remove(expected=expected), result)
        self.assertEqual(self.read("cloud_project#cp-1"), source)
        self.assertEqual(self.read("cloud_project_quota#owner"), quota)
        self.assertEqual(self.repo.get_cloud_project_group("cp-1")["access_version"], 2)
        self.assertEqual(self.sharing.access("owner", "cp-1")["grants"], [])
        events = [r for r in self.records().values() if r.get("event_type") == "project_access_removed"]
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["invitation_id"], self.invitation["invitation_id"])
        self.assertEqual(self.invite(), self.invitation)
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient")["status"], "revoked")

    def test_actual_concurrent_removals_publish_one_result_and_one_event(self):
        expected = self.version()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.remove(expected=expected), range(2)))
        self.assertEqual(results[0], results[1])
        self.assertEqual(len([r for r in self.records().values() if r.get("entity_type") == "cloud_project_removal"]), 1)

    def test_new_invitation_survives_both_completed_retry_and_delayed_removal(self):
        expected = self.version()
        result = self.remove(expected=expected)
        self.invite("reinvite")
        grant = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
        self.assertEqual(self.remove(expected=expected), result)
        with self.assertRaises(SharingError) as raised:
            self.remove("late", expected)
        self.assertEqual(raised.exception.code, "ACCESS_CHANGED")
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient"), grant)

    def test_reinvitation_racing_commit_is_not_removed(self):
        expected = self.version()
        def reinvite():
            self.repo.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
            self.invite("new-racing-invitation")
        with self.race(reinvite):
            with self.assertRaises(SharingError) as raised:
                self.remove(expected=expected)
        self.assertEqual(raised.exception.code, "ACCESS_CHANGED")
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient")["status"], "active")

    def test_publication_racing_removal_preserves_latest_content(self):
        def publish():
            self.fixture.upload(operation_id="new-publication", expected_revision=5)
            self.fixture.complete("new-publication")
        with self.race(publish):
            result = self.remove()
        self.assertEqual(result["outcome"], "removed")
        self.assertEqual(self.read("cloud_project#cp-1")["document_revision"], 6)

    def test_unrelated_grant_metadata_racing_removal_is_preserved(self):
        key = {"entity_id": self.repo._cloud_project_grant_entity_id("cp-1", "recipient")}
        def metadata():
            self.table.update_item(Key=key, UpdateExpression="SET future_field = :value",
                ExpressionAttributeValues={":value": {"preserved": "new"}})
        with self.race(metadata):
            self.assertEqual(self.remove()["outcome"], "removed")
        self.assertEqual(self.table.get_item(Key=key, ConsistentRead=True)["Item"]["future_field"], {"preserved": "new"})

    def test_group_delete_and_session_revoke_races_do_not_recreate_records(self):
        for key, table in (({"session_id": "owner"}, self.accounts._auth_sessions),
                ({"entity_id": "cloud_project_group#cp-1"}, self.table)):
            old = table.get_item(Key=key, ConsistentRead=True)["Item"]
            with self.race(lambda: table.delete_item(Key=key)):
                with self.assertRaises(SharingError):
                    self.remove()
            self.assertFalse(table.get_item(Key=key, ConsistentRead=True).get("Item"))
            table.put_item(Item=old)

    def test_actual_lost_response_receipt_and_missing_recipient_account(self):
        expected = self.version()
        self.accounts._auth_accounts.delete_item(Key={"user_id": "recipient"})
        original = self.sharing.client.transact_write_items
        def commit_then_timeout(**args):
            original(**args)
            raise BotoCoreError()
        with mock.patch.object(self.sharing.client, "transact_write_items", side_effect=commit_then_timeout):
            result = self.remove(expected=expected)
        self.assertEqual(result["email_event"]["status"], "skipped")
        self.assertEqual(self.remove(expected=expected), result)

    def test_revocation_blocks_manifest_and_each_pinned_content_request(self):
        manifest = self.downloads.initialize("recipient", "cp-1", "cp-1")
        self.remove()
        for payload in (None, {"transfer_token": manifest["transfer_token"], "method": "GET"},
                {"transfer_token": manifest["transfer_token"], "method": "HEAD"},
                {"transfer_token": manifest["transfer_token"], "method": "GET", "range": "bytes=1-"}):
            with self.assertRaises(Exception) as raised:
                if payload:
                    self.downloads.authorize("recipient", payload)
                else:
                    self.downloads.initialize("recipient", "cp-1", "cp-1")
            self.assertEqual(raised.exception.code, "ACCESS_DENIED")
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])

    def test_previous_protected_backend_preserves_removed_reinvited_and_receipted_records(self):
        archive = Path(os.environ.get("CLOUD_ACCESS_ROLLBACK_ARCHIVE", ""))
        self.assertTrue(archive.is_file(), "Set CLOUD_ACCESS_ROLLBACK_ARCHIVE to the protected invitation backend")
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(),
            "702a497f8bd49f794b3d00925594881bd8c233b280613a69e78d3d74995bf0d7")
        expected = self.version()
        write = self.sharing.client.transact_write_items
        def committed_without_response(**args):
            write(**args)
            raise BotoCoreError()
        with mock.patch.object(self.sharing.client, "transact_write_items", side_effect=committed_without_response):
            removal = self.remove(expected=expected)
        before = self.records()
        from src.handlers import api_cloud_project_sharing as handler
        with mock.patch.object(handler.config, "CLOUD_PROJECT_SHARING_ENABLED", False):
            for method, path in (("GET", "/v1/cloud-projects/groups/cp-1/access"),
                    ("DELETE", "/v1/cloud-projects/groups/cp-1/grants/recipient")):
                self.assertEqual(json.loads(handler.handler({"httpMethod": method, "path": path}, None)["body"])["code"], "SHARING_DISABLED")
        self.assertEqual(self.records(), before)
        script = '''
import json, os, boto3
from common.collaboration_repository import CollaborationRepository
from common.cloud_project_downloads import CloudProjectDownloads, DownloadError
from common import app_auth_tokens
app_auth_tokens.load_app_auth_secret = lambda: 'local-download-secret'
repo = CollaborationRepository.__new__(CollaborationRepository)
repo._table = boto3.resource('dynamodb', endpoint_url=os.environ['ROLLBACK_ENDPOINT'], region_name='us-east-1',
    aws_access_key_id='localtest', aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])
repo._object_client = lambda: object()
assert repo.get_cloud_project_group_grant('cp-1', 'recipient')['status'] == 'revoked'
try:
    CloudProjectDownloads(repo).initialize('recipient', 'cp-1', 'cp-1')
except DownloadError as exc:
    assert exc.code == 'ACCESS_DENIED'
else:
    raise AssertionError('Revoked grant became readable during rollback')
assert repo.complete_cloud_project_upload_session('owner', 'save-1')['document_revision'] == 5
assert repo.get_cloud_project_group_access('owner', 'cp-1')['role'] == 'owner'
assert repo.list_owned_cloud_projects('recipient') == []
print(json.dumps({'revoked_access_preserved': True}))
'''
        with tempfile.TemporaryDirectory(prefix="cloud-access-rollback-") as root:
            with tarfile.open(archive) as source:
                source.extractall(root, filter="data")
            env = {**os.environ, "PYTHONPATH": str(Path(root) / "src"), "PYTHONDONTWRITEBYTECODE": "1",
                "ROLLBACK_ENDPOINT": ENDPOINT, "ROLLBACK_TABLE": self.table.name, "CLOUD_PROJECT_DOCUMENTS_BUCKET": "projects",
                "CLOUD_PROJECT_STORAGE_PROVIDER": "s3", "AWS_DEFAULT_REGION": "us-east-1", "AWS_EC2_METADATA_DISABLED": "true"}
            result = subprocess.run([sys.executable, "-c", script], cwd=root, env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.records(), before)
            self.invite("re-enabled-invitation")
            current = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
            restored = self.records()
            active_script = script[:script.index("assert repo.get_cloud_project_group_grant")] + """
assert repo.get_cloud_project_group_grant('cp-1', 'recipient')['status'] == 'active'
assert CloudProjectDownloads(repo).initialize('recipient', 'cp-1', 'cp-1')['role'] == 'viewer'
assert repo.complete_cloud_project_upload_session('owner', 'save-1')['document_revision'] == 5
"""
            result = subprocess.run([sys.executable, "-c", active_script], cwd=root, env=env,
                capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.records(), restored)
        self.assertEqual(self.remove(expected=expected), removal)
        self.assertEqual(self.invite(), self.invitation)
        self.assertEqual(self.repo.get_cloud_project_group_grant("cp-1", "recipient"), current)
