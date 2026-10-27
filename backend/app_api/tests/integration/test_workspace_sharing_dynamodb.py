"""Workspace invitations, immutable preparation and edits on DynamoDB Local."""
import copy
from io import BytesIO
import unittest
from unittest import mock

import test_cloud_sharing_dynamodb as sharing_fixture


@unittest.skipUnless(sharing_fixture.ENDPOINT, "Requires loopback DynamoDB Local")
class WorkspaceSharingDynamoDBTests(unittest.TestCase):
    def setUp(self):
        fixture = sharing_fixture.CloudSharingDynamoDBTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.fixture, self.repo, self.table, self.sharing = fixture, fixture.repo, fixture.table, fixture.sharing
        self.scope = {"workspace_id": "studio", "organization_id": "org"}
        for key in ("cloud_project#cp-1", "cloud_project_group#cp-1", fixture.result["document_upload_session_id"]):
            record = fixture.read(key)
            record.update(self.scope)
            if record.get("entity_type") == "cloud_project_upload":
                record["result"].update(self.scope)
                for field in ("source_snapshot", "group_snapshot"):
                    record[field].update(self.scope)
            if record.get("entity_type") == "cloud_project":
                record["visibility"] = "workspace"
            self.table.put_item(Item=record)
        for record in (
            {"entity_id": "workspace#studio", "entity_type": "workspace", **self.scope,
                "status": "active", "visibility": "organization", "default_project_privacy": "workspace"},
            {"entity_id": "organization#org", "entity_type": "organization", "organization_id": "org",
                "status": "active", "plan_code": "education", "shared_workspace_enabled": True},
            *({"entity_id": f"membership#org:{user}", "entity_type": "membership", "organization_id": "org",
                "user_id": user, "role": role, "status": "active"}
                for user, role in (("owner", "member"), ("other", "teacher"), ("recipient", "member"))),
        ):
            self.table.put_item(Item=record)
        from src.common.cloud_project_workspace_quota import WorkspaceProjectQuota
        patch = mock.patch.object(WorkspaceProjectQuota, "entitlement", return_value={
            "capabilities": {"cloud_projects": True}, "limits": {"cloud_projects": "custom", "storage_gb": "custom"}})
        patch.start()
        self.addCleanup(patch.stop)

    def test_teacher_invite_downgrade_revocation_and_actual_owner_receipts(self):
        from src.common.cloud_project_downloads import DownloadError
        result = self.sharing.invite("other", "other", "cp-1", {"operation_id": "teacher-invite", "recipient": "recipient", "role": "editor"})
        self.assertEqual(result["owner_user_id"], "owner")
        manifest = self.fixture.downloads.initialize("recipient", "cp-1", "cp-1")
        self.assertEqual(manifest["role"], "editor")
        grant = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
        role = self.sharing.direct_access().change_role("other", "other", "cp-1", "recipient", {
            "operation_id": "teacher-view", "expected_grant_version": self.sharing.grant_version(grant), "role": "viewer"})
        self.assertEqual(role["owner_user_id"], "owner")
        self.assertEqual(self.fixture.downloads.initialize("recipient", "cp-1", "cp-1")["role"], "viewer")
        grant = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
        self.sharing.remove("other", "other", "cp-1", "recipient", {
            "operation_id": "teacher-remove", "expected_grant_version": self.sharing.grant_version(grant)})
        with self.assertRaises(DownloadError):
            self.fixture.downloads.authorize("recipient", {"transfer_token": manifest["transfer_token"], "method": "GET"})

    def test_teacher_canonical_preparation_fences_source_and_keeps_music_read_only(self):
        from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
        from src.common.cloud_upload_errors import UploadDenied
        source = self.fixture.read("cloud_project#cp-1")
        self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
        for key in ("group_id", "member_kind", "organization_id"):
            source.pop(key, None)
        self.table.put_item(Item=source)
        objects = self.fixture.fixture.objects
        objects.head_object = mock.Mock(side_effect=lambda **kwargs: objects._head(Bucket=kwargs["Bucket"], Key=kwargs["Key"]))
        objects.get_object = mock.Mock(side_effect=lambda **kwargs: {"Body": BytesIO(objects.objects[(kwargs["Bucket"], kwargs["Key"])])})
        before = copy.deepcopy(self.fixture.read("cloud_project_quota#owner"))
        result = self.sharing.prepare_workspace("other", "other", "cp-1", {"operation_id": "teacher-copy"})
        self.assertTrue(result["cloud_project"]["can_manage_access"])
        self.assertFalse(result["cloud_project"]["workspace_can_write"])
        self.assertEqual(result["cloud_project"]["owner_user_id"], "owner")
        self.assertEqual(self.fixture.read("cloud_project_quota#owner"), before)
        current = self.fixture.read("cloud_project#cp-1")
        self.assertEqual(objects.objects[("projects", current["document_key"])], objects.objects[("projects", source["document_key"])])
        sessions = CloudProjectUploadSessions(self.repo, allow_editor=True)
        with self.assertRaises(UploadDenied):
            sessions.initialize("other", {**self.fixture.fixture.payload, "operation_id": "teacher-write", "expected_revision": 6})

    def test_membership_revoked_during_invitation_has_no_partial_grant(self):
        from src.common.cloud_project_sharing import SharingError
        def revoke():
            self.table.update_item(Key={"entity_id": "membership#org:recipient"}, UpdateExpression="SET #s=:s",
                ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "revoked"})
        with self.fixture.race(revoke):
            with self.assertRaises(SharingError):
                self.sharing.invite("other", "other", "cp-1", {"operation_id": "race", "recipient": "recipient", "role": "viewer"})
        self.assertFalse(self.repo.get_cloud_project_group_grant("cp-1", "recipient"))

    def test_teacher_membership_revoked_after_copy_cannot_publish_or_reuse_internal_marker(self):
        from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
        from src.common.cloud_project_sharing import SharingError
        from src.common.cloud_upload_errors import UploadError
        source = self.fixture.read("cloud_project#cp-1")
        self.table.delete_item(Key={"entity_id": "cloud_project_group#cp-1"})
        for key in ("group_id", "member_kind"):
            source.pop(key, None)
        self.table.put_item(Item=source)
        objects = self.fixture.fixture.objects
        objects.head_object = mock.Mock(side_effect=lambda **kwargs: objects._head(Bucket=kwargs["Bucket"], Key=kwargs["Key"]))
        objects.get_object = mock.Mock(side_effect=lambda **kwargs: {"Body": BytesIO(objects.objects[(kwargs["Bucket"], kwargs["Key"])])})
        objects.before_copy = lambda: self.table.update_item(Key={"entity_id": "membership#org:other"},
            UpdateExpression="SET #s=:s", ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "revoked"})
        with self.assertRaises(SharingError):
            self.sharing.prepare_workspace("other", "other", "cp-1", {"operation_id": "revoked-copy"})
        self.assertEqual(self.fixture.read("cloud_project#cp-1"), source)
        sessions = CloudProjectUploadSessions(self.repo, allow_editor=True)
        self.assertEqual(sessions._read("other", "revoked-copy")["status"], "conflicted")
        self.assertEqual(self.fixture.read("cloud_workspace_quota#studio")["reserved_bytes"], 0)
        self.table.update_item(Key={"entity_id": "membership#org:other"}, UpdateExpression="SET #s=:s",
            ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "active"})
        with self.assertRaises(UploadError) as denied:
            sessions.initialize("other", {**self.fixture.fixture.payload, "operation_id": "revoked-copy", "expected_revision": 5})
        self.assertEqual(denied.exception.code, "OPERATION_ID_CONFLICT")
