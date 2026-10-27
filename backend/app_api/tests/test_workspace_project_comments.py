"""Workspace sharing preserves discussions and current membership authority."""
import copy
import unittest
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from common import config
from common.collaboration_repository import CollaborationRepository
from common.project_comment_access import ProjectCommentAccess
from common.cloud_project_comments import CloudProjectComments
from common.project_comments_contract import CommentError
from test_cloud_project_permissions import project_record, group_record


class WorkspaceProjectCommentsTests(unittest.TestCase):
    def setUp(self):
        self.project = project_record(workspace_id="ws-1", organization_id="org-1")
        self.workspace = {"entity_id": "workspace#ws-1", "entity_type": "workspace",
            "workspace_id": "ws-1", "organization_id": "org-1", "user_id": "owner",
            "status": "active", "visibility": "organization", "default_project_privacy": "workspace"}
        self.organization = {"entity_id": "organization#org-1", "entity_type": "organization",
            "organization_id": "org-1", "status": "active", "plan_code": "education",
            "shared_workspace_enabled": True}
        self.membership = {"entity_id": "membership#org-1:recipient", "entity_type": "membership",
            "organization_id": "org-1", "user_id": "recipient", "role": "student", "status": "active"}
        self.group = {}
        self.grant = {}
        self.client = SimpleNamespace(transact_get_items=self.snapshot)
        self.table = SimpleNamespace(name="collaboration", meta=SimpleNamespace(client=self.client))
        self.repo = CollaborationRepository.__new__(CollaborationRepository)
        self.repo._table = self.table
        self.repo.get_cloud_project = lambda _: copy.deepcopy(self.project)
        self.repo._get_cloud_project_record = lambda _: copy.deepcopy(self.workspace)
        self.accounts = SimpleNamespace(_auth_accounts=SimpleNamespace(name="accounts"),
            _auth_sessions=SimpleNamespace(name="sessions"))
        self.access = ProjectCommentAccess(self.repo, self.accounts)
        patch = mock.patch.object(config, "CLOUD_PROJECT_SHARING_ENABLED", True)
        patch.start()
        self.addCleanup(patch.stop)

    def snapshot(self, TransactItems):
        records = {self.project["entity_id"]: self.project, "workspace#ws-1": self.workspace,
            "organization#org-1": self.organization, "membership#org-1:recipient": self.membership,
            "cloud_project_group#cp-1": self.group,
            self.repo._cloud_project_grant_entity_id("cp-1", "recipient"): self.grant}
        rows = []
        for item in TransactItems:
            get = item["Get"]
            record = ({"user_id": "recipient", "status": "active"} if get["TableName"] == "accounts"
                else {"session_id": "session", "user_id": "recipient"} if get["TableName"] == "sessions"
                else records.get(get["Key"]["entity_id"], {}))
            rows.append({"Item": copy.deepcopy(record)})
        return {"Responses": rows}

    def share(self):
        self.project["group_id"] = "cp-1"
        self.group = group_record(workspace_id="ws-1", organization_id="org-1", family_version=1)
        self.grant = {"entity_id": self.repo._cloud_project_grant_entity_id("cp-1", "recipient"),
            "entity_type": "cloud_project_grant", "group_id": "cp-1", "user_id": "recipient",
            "role": "viewer", "status": "active", "created_at": "2026-10-26T00:00:00Z",
            "updated_at": "2026-10-26T00:00:00Z"}

    def resolve(self):
        return self.access.resolve("recipient", "session", self.project["project_id"])

    def test_first_share_retains_existing_discussion_head_and_workspace_binding(self):
        before = self.resolve()
        comments = CloudProjectComments.__new__(CloudProjectComments)
        comments._read = lambda *_: {}
        head, exists = comments._head(before)
        self.assertFalse(exists)
        self.share()
        after = self.resolve()
        self.assertEqual(before.canonical_project_id, after.canonical_project_id)
        self.assertEqual(before.binding, after.binding)
        self.assertEqual(after.scope, "workspace")
        comments._read = lambda *_: head
        self.assertEqual(comments._head(after), (head, True))
        keys = {entry["ConditionCheck"]["Key"].get("entity_id") for entry in after.checks}
        self.assertTrue({"workspace#ws-1", "organization#org-1", "membership#org-1:recipient"} <= keys)

    def test_membership_and_grant_revocation_deny_existing_shared_discussion(self):
        self.share()
        self.assertFalse(self.resolve().can_moderate)
        for record, field, value in ((self.membership, "status", "suspended"),
                (self.membership, "access_expires_at", "2020-01-01T00:00:00Z"),
                (self.grant, "status", "revoked")):
            with self.subTest(field=field, value=value):
                old = copy.deepcopy(record)
                record[field] = value
                with self.assertRaises(CommentError) as error:
                    self.resolve()
                self.assertEqual(error.exception.status, 403)
                record.clear()
                record.update(old)

    def test_retained_read_only_lifecycle_keeps_viewer_comments(self):
        self.share()
        for status in ("locked", "suspended"):
            self.organization["status"] = status
            self.assertEqual(self.resolve().binding, {"workspace_id": "ws-1", "organization_id": "org-1"})

    def test_group_scope_mismatch_never_rebinds_discussion(self):
        self.share()
        self.group["workspace_id"] = "other"
        with self.assertRaises(CommentError) as error:
            self.resolve()
        self.assertEqual(error.exception.status, 404)

    def test_frozen_member_uses_original_workspace_discussion(self):
        self.share()
        original = self.resolve()
        self.project.update(entity_id="cloud_project#frozen", project_id="frozen", member_kind="frozen")
        frozen = self.resolve()
        self.assertEqual(frozen.project_id, "frozen")
        self.assertEqual(frozen.canonical_project_id, original.canonical_project_id)
        self.assertEqual(frozen.binding, original.binding)

    def test_private_project_grant_allows_comments_without_new_moderation_rights(self):
        self.project["visibility"] = "private"
        with self.assertRaises(CommentError):
            self.resolve()
        self.share()
        self.assertFalse(self.resolve().can_moderate)
        self.membership["role"] = "teacher"
        self.assertFalse(self.resolve().can_moderate)

    def test_malformed_grant_never_authorizes_workspace_comments(self):
        self.share()
        self.grant["user_id"] = "other"
        with self.assertRaises(CommentError) as error:
            self.resolve()
        self.assertEqual(error.exception.status, 403)


if __name__ == "__main__":
    unittest.main()
