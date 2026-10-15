"""First publication: actual absent-key, authentication and quota transactions."""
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

import test_cloud_upload_dynamodb as integration
import test_cloud_owner_upload_dynamodb as owner_integration


@unittest.skipUnless(integration.ENDPOINT, "Requires DynamoDB Local")
class CreationDynamoDBTests(unittest.TestCase):
    def setUp(self):
        owner_integration.OwnerUploadDynamoDBTests.setUp(self)
        self.table.delete_item(Key={"entity_id": "cloud_project#cp-1"})
        self.repo.reconcile_cloud_project_owner_quota("owner")
        from common.cloud_project_upload_sessions import personal_cloud_project_id
        self.id = personal_cloud_project_id("owner", "local-1")
        self.payload = {**self.fixture.payload, "project_id": self.id, "source_mode": "create_original",
                        "local_project_id": "local-1", "expected_revision": 0}

    def read(self, key):
        return self.table.get_item(Key={"entity_id": key}, ConsistentRead=True).get("Item", {})

    def request(self, method, suffix="", payload=None, enabled=True):
        with mock.patch.object(self.handler, "repo", self.repo), mock.patch.object(self.handler, "accounts", self.accounts), \
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED", enabled):
            response = self.handler.handler({"path": f"/v1/cloud-projects/{self.id}/upload-sessions" + suffix,
                "httpMethod": method, "headers": {"Authorization": self.bearer},
                "body": json.dumps(payload) if payload is not None else None}, None)
        return response["statusCode"], json.loads(response["body"])

    def upload(self, operation="save-1"):
        result = self.api.initialize(self.id, {**self.payload, "operation_id": operation})
        self.fixture.objects.upload(result["upload_url"], self.fixture.body)
        return result

    def test_creation_http_and_atomic_publication(self):
        code, result = self.request("POST", payload=self.payload)
        self.assertEqual(code, 200)
        self.assertEqual(result["source_mode"], "create_original")
        self.assertEqual(result["local_project_id"], "local-1")
        self.assertFalse(self.read("cloud_project#" + self.id))
        self.assertFalse(self.read("cloud_project_group#" + self.id))
        self.fixture.objects.upload(result["upload_url"], self.fixture.body)
        code, receipt = self.request("POST", "/save-1/complete")
        self.assertEqual(code, 200)
        self.assertEqual(receipt["publication"]["revision"], 1)
        self.assertEqual(receipt["cloud_project"]["local_project_id"], "local-1")
        self.assertNotIn("document_key", receipt["cloud_project"])
        self.assertEqual(self.read("cloud_project_group#" + self.id)["status"], "preparing")
        ledger = self.read("cloud_project_quota#owner")
        self.assertEqual((ledger["project_count"], ledger["published_bytes"], ledger["reserved_bytes"]),
                         (1, len(self.fixture.body), 0))
        self.assertEqual(self.request("GET", "/save-1", enabled=False), (200, receipt))
        self.assertEqual(self.request("POST", "/save-1/abort", enabled=False), (200, receipt))

    def test_pending_status_abort_when_disabled_release_slot_once(self):
        self.upload()
        self.assertEqual(self.request("POST", "/save-1/complete", enabled=False)[1]["code"], "PUBLICATION_DISABLED")
        self.assertEqual(self.request("POST", "/save-1/abort", enabled=False)[1]["status"], "aborted")
        self.assertEqual(self.request("POST", "/save-1/abort", enabled=False)[1]["status"], "aborted")
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)

    def test_concurrent_creation_only_one_source_and_no_slot_leak(self):
        for operation in ("one", "two"):
            self.upload(operation)
        def complete(operation):
            try:
                return self.api.complete(self.id, operation)["status"]
            except ValueError:
                return "conflict"
        with ThreadPoolExecutor(max_workers=2) as pool:
            self.assertCountEqual(list(pool.map(complete, ("one", "two"))), ["completed", "conflict"])
        self.assertEqual(self.read("cloud_project#" + self.id)["document_revision"], 1)
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)

    def test_duplicate_initialization_and_changed_inputs(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.api.initialize(self.id, self.payload), range(2)))
        self.assertEqual([r["status"] for r in results], ["pending", "pending"])
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)
        self.assertEqual(self.request("POST", payload={**self.payload, "name": "changed"})[1]["code"], "OPERATION_ID_CONFLICT")

    def test_tombstone_created_during_copy_cannot_be_recreated(self):
        self.upload()
        tombstone = {"entity_id": "cloud_project#" + self.id, "status": "deleted"}
        self.fixture.objects.before_copy = lambda: self.table.put_item(Item=tombstone)
        self.assertNotEqual(self.request("POST", "/save-1/complete")[0], 200)
        self.assertEqual(self.read(tombstone["entity_id"]), tombstone)
        self.assertFalse(self.read("cloud_project_group#" + self.id))
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)

    def test_revoked_session_cannot_create_either_record(self):
        self.upload()
        self.fixture.objects.before_copy = lambda: self.accounts._auth_sessions.delete_item(Key={"session_id": "owner"})
        self.assertEqual(self.request("POST", "/save-1/complete")[0], 401)
        self.assertFalse(self.read("cloud_project#" + self.id))
        self.assertFalse(self.read("cloud_project_group#" + self.id))
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)

    def test_reconcile_and_maintenance_keep_then_release_creation_reservation(self):
        from common.cloud_project_maintenance import CloudProjectMaintenance
        self.upload()
        session = self.api.sessions._read("owner", "save-1")
        CloudProjectMaintenance(self.repo).process(session)
        self.assertEqual(self.api.status(self.id, "save-1")["status"], "pending")
        self.fixture.clock += 3601
        ledger = self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(ledger["project_count"], 1)
        CloudProjectMaintenance(self.repo).process(session)
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)
        self.assertEqual(self.read("cloud_project_quota#owner")["reserved_bytes"], 0)

    def test_slot_downgrade_blocks_completion_and_retains_recoverable_intent(self):
        self.upload()
        self.repo._personal_cloud_quota_entitlement = lambda _: {
            "capabilities": {"cloud_projects": True}, "limits": {"cloud_projects": 0, "storage_gb": "custom"}}
        self.assertEqual(self.request("POST", "/save-1/complete")[1]["code"], "PROJECT_QUOTA_EXCEEDED")
        self.assertEqual(self.api.status(self.id, "save-1")["status"], "pending")
        self.assertFalse(self.read("cloud_project#" + self.id))

    def test_concurrent_first_reservations_at_one_slot_limit(self):
        from common.cloud_project_upload_sessions import personal_cloud_project_id
        self.repo._personal_cloud_quota_entitlement = lambda _: {
            "capabilities": {"cloud_projects": True}, "limits": {"cloud_projects": 1, "storage_gb": "custom"}}
        def initialize(local):
            project = personal_cloud_project_id("owner", local)
            try:
                return self.api.initialize(project, {**self.payload, "project_id": project,
                    "local_project_id": local, "operation_id": local})["status"]
            except PermissionError:
                return "quota"
        with ThreadPoolExecutor(max_workers=2) as pool:
            self.assertCountEqual(list(pool.map(initialize, ("local-one", "local-two"))), ["pending", "quota"])
        ledger = self.read("cloud_project_quota#owner")
        self.assertEqual(ledger["project_count"], 1)
        self.assertEqual(ledger["reserved_bytes"], len(self.fixture.body))

    def test_pending_creation_and_legacy_creation_share_the_same_capacity(self):
        self.repo._personal_cloud_quota_entitlement = lambda _: {
            "capabilities": {"cloud_projects": True}, "limits": {"cloud_projects": 1, "storage_gb": "custom"}}
        self.upload()
        with self.assertRaises(PermissionError):
            self.repo.create_cloud_project_upload("owner", {"local_project_id": "legacy-other", "name": "Legacy", "size_bytes": 20})
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 1)
        self.assertFalse(self.read("cloud_project#" + self.id))

    def test_reconciliation_retries_when_creation_advances_the_owner_fence(self):
        original = self.table.scan
        called = False
        def scan(**args):
            nonlocal called
            result = original(**args)
            if not called:
                called = True
                self.api.initialize(self.id, self.payload)
            return result
        with mock.patch.object(self.table, "scan", side_effect=scan):
            ledger = self.repo.reconcile_cloud_project_owner_quota("owner")
        self.assertEqual(ledger["project_count"], 1)
        self.assertEqual(ledger["reserved_bytes"], len(self.fixture.body))
        self.assertEqual(ledger["published_bytes"], 0)

    def test_abort_during_copy_and_expiry_release_slots_without_publication(self):
        self.upload()
        self.fixture.objects.before_copy = lambda: self.api.abort(self.id, "save-1")
        self.assertNotEqual(self.request("POST", "/save-1/complete")[0], 200)
        self.assertFalse(self.read("cloud_project#" + self.id))
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)
        self.upload("expiry")
        session = self.api.sessions._read("owner", "expiry")
        session["expires_at_epoch"] = self.fixture.clock + 1
        self.table.put_item(Item=session)
        self.fixture.objects.before_copy = lambda: setattr(self.fixture, "clock", self.fixture.clock + 2)
        self.assertEqual(self.request("POST", "/expiry/complete")[1]["code"], "SESSION_EXPIRED")
        self.assertFalse(self.read("cloud_project_group#" + self.id))
        self.assertEqual(self.read("cloud_project_quota#owner")["project_count"], 0)

    def test_creation_aware_protected_artifact_preserves_receipts_and_reserved_slots(self):
        from common.cloud_project_upload_sessions import personal_cloud_project_id
        archive=Path(os.environ.get("CLOUD_CREATION_ROLLBACK_ARCHIVE", ""))
        self.assertTrue(archive.is_file(), "Set CLOUD_CREATION_ROLLBACK_ARCHIVE to the creation-aware protected backend")
        self.upload()
        completed=self.api.complete(self.id,"save-1")
        other=personal_cloud_project_id("owner","other-local")
        self.api.initialize(other,{**self.payload,"project_id":other,"local_project_id":"other-local","operation_id":"pending"})
        source=self.read("cloud_project#"+self.id)
        script="""import os,boto3
from common.collaboration_repository import CollaborationRepository
from common.cloud_project_upload_sessions import CloudProjectUploadSessions
from common.cloud_project_downloads import CloudProjectDownloads
from common.cloud_project_maintenance import CloudProjectMaintenance
import common.cloud_project_upload_sessions as sessions
sessions.time.time=lambda:1000000
repo=CollaborationRepository.__new__(CollaborationRepository)
repo._table=boto3.resource('dynamodb',endpoint_url=os.environ['ROLLBACK_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])
repo._object_client=lambda:None
project=os.environ['ROLLBACK_PROJECT']
receipt=CloudProjectUploadSessions(repo)._read('owner','save-1')
CloudProjectDownloads._validate_receipt(receipt,receipt['entity_id'],repo.get_cloud_project_group(project),repo.get_cloud_project(project),current=True)
assert repo.complete_cloud_project_upload_session('owner','save-1')['document_revision']==1
pending=CloudProjectUploadSessions(repo)._read('owner','pending')
CloudProjectMaintenance(repo).process(pending)
assert CloudProjectUploadSessions(repo)._read('owner','pending')['status']=='pending'
assert repo.reconcile_cloud_project_owner_quota('owner')['project_count']==2
assert repo.abort_cloud_project_upload_session('owner','pending')['status']=='aborted'
assert repo.reconcile_cloud_project_owner_quota('owner')['project_count']==1
assert repo._cloud_quota().read('owner')['reserved_bytes']==0
"""
        with tempfile.TemporaryDirectory(prefix="creation-protected-replay-") as directory:
            with tarfile.open(archive) as captured: captured.extractall(directory,filter="data")
            env={**os.environ,"PYTHONPATH":str(Path(directory)/"src"),"ROLLBACK_ENDPOINT":integration.ENDPOINT,
                "ROLLBACK_TABLE":self.table.name,"ROLLBACK_PROJECT":self.id,"AWS_DEFAULT_REGION":"us-east-1",
                "AWS_EC2_METADATA_DISABLED":"true","PYTHONDONTWRITEBYTECODE":"1",
                "CLOUD_PROJECT_DOCUMENTS_BUCKET":"projects","CLOUD_PROJECT_STORAGE_PROVIDER":"s3",
                "CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED":"false"}
            result=subprocess.run([sys.executable,"-c",script],cwd=directory,env=env,capture_output=True,text=True,timeout=30)
            self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(self.read("cloud_project#"+self.id),source)
        self.assertEqual(self.api.status(self.id,"save-1"),completed)
