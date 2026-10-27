"""Workspace policy intersects direct project access and retained publication."""
import copy
from unittest import mock

import support  # noqa: F401
from src.common.cloud_project_permissions import workspace_project_access
from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
from src.common.cloud_project_workspace_quota import WorkspaceProjectQuota
from src.common.cloud_upload_errors import UploadDenied
from test_cloud_project_sharing import SharingFixture


class WorkspaceSharingTests(SharingFixture):
    def setUp(self):
        super().setUp()
        self.scope = {"workspace_id": "studio", "organization_id": "org"}
        for key in ("cloud_project#cp-1", "cloud_project_group#cp-1", self.result["document_upload_session_id"]):
            self.table.items[key].update(self.scope)
        receipt = self.table.items[self.result["document_upload_session_id"]]
        receipt["result"].update(self.scope)
        for field in ("source_snapshot", "group_snapshot"):
            receipt[field].update(self.scope)
        self.project()["visibility"] = "workspace"
        self.table.items.update({
            "workspace#studio": {"entity_id": "workspace#studio", "entity_type": "workspace", **self.scope,
                "status": "active", "visibility": "organization", "default_project_privacy": "workspace"},
            "organization#org": {"entity_id": "organization#org", "entity_type": "organization", "organization_id": "org",
                "status": "active", "plan_code": "studio", "shared_workspace_enabled": True},
        })
        for user, role in (("owner", "member"), ("recipient", "member"), ("other", "admin")):
            key = f"membership#org:{user}"
            self.table.items[key] = {"entity_id": key, "entity_type": "membership", "organization_id": "org",
                "user_id": user, "role": role, "status": "active"}
        self.accounts._auth_sessions.items["admin-session"] = {"session_id": "admin-session", "user_id": "other"}
        entitlement = mock.patch.object(WorkspaceProjectQuota, "entitlement", return_value={
            "capabilities": {"cloud_projects": True}, "limits": {"storage_gb": "custom", "cloud_projects": "custom"}})
        entitlement.start()
        self.addCleanup(entitlement.stop)

    def access(self, user):
        return workspace_project_access(self.repository, user, self.project(),
            self.repository.get_cloud_project_group("cp-1"), self.repository.get_cloud_project_group_grant("cp-1", user))

    def test_admin_grants_without_changing_owner_and_member_cannot_manage(self):
        result = self.sharing.invite("other", "admin-session", "cp-1",
            {"operation_id": "admin-invite", "recipient": "recipient", "role": "viewer"})
        self.assertEqual(result["owner_user_id"], "owner")
        self.assertTrue(self.access("other")["can_manage_access"])
        self.assertFalse(self.access("recipient")["can_manage_access"])
        self.failure("OWNER_REQUIRED", lambda: self.sharing.access("recipient", "cp-1"))
        self.assertEqual(self.project()["user_id"], "owner")
        self.assertEqual(self.project()["workspace_id"], "studio")

    def test_explicit_view_and_revocation_cap_broad_workspace_member(self):
        self.assertTrue(self.access("recipient")["can_write"])
        self.invite()
        self.assertFalse(self.access("recipient")["can_write"])
        manifest = self.manifest("recipient")
        self.assertEqual(manifest["workspace_id"], "studio")
        self.assertFalse(manifest["can_manage_access"])
        grant = self.repository.get_cloud_project_group_grant("cp-1", "recipient")
        self.sharing.remove("owner", "owner-session", "cp-1", "recipient",
            {"operation_id": "revoke", "expected_grant_version": self.sharing.grant_version(grant)})
        self.assertFalse(self.access("recipient")["can_read"])
        self.failure("ACCESS_DENIED", lambda: self.read(manifest, user="recipient"))

    def test_membership_revocation_and_read_only_lifecycle(self):
        self.invite(role="editor")
        manifest = self.manifest("recipient")
        self.table.items["membership#org:recipient"]["status"] = "revoked"
        self.failure("ACCESS_DENIED", lambda: self.read(manifest, user="recipient"))
        self.table.items["membership#org:recipient"]["status"] = "active"
        self.table.items["organization#org"]["status"] = "suspended"
        self.assertTrue(self.access("recipient")["can_read"])
        self.assertFalse(self.access("recipient")["can_write"])
        self.assertFalse(self.access("other")["can_manage_access"])

    def test_outsider_invite_and_membership_change_during_invite_fail_closed(self):
        self.table.items.pop("membership#org:recipient")
        self.failure("ACCESS_DENIED", lambda: self.invite())
        self.assertFalse(self.repository.get_cloud_project_group_grant("cp-1", "recipient"))

    def test_workspace_sharing_requires_discovery_opt_in_and_blocks_links(self):
        self.invite()
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        projects = self.sharing.shared("recipient", include_workspace=True)["cloud_projects"]
        self.assertEqual(projects[0]["workspace_id"], "studio")
        self.failure("UNSUPPORTED_PROJECT", lambda: self.sharing.links().settings("owner", "cp-1"))
        self.failure("ACCESS_DENIED", lambda: self.downloads._context("recipient", "cp-1", "cp-1", share_token="invalid"))

    def test_admin_prepares_legacy_workspace_and_publishes_without_owner_takeover(self):
        self.table.items.pop("cloud_project_group#cp-1")
        self.project().pop("group_id")
        self.project().pop("member_kind")
        sessions = CloudProjectUploadSessions(self.repository, allow_editor=True)
        result = sessions.initialize("other", {**self.payload, "operation_id": "admin-save", "expected_revision": 5, **self.scope})
        self.objects.upload(result["upload_url"], self.body)
        published = sessions.complete("other", "admin-save")
        self.assertEqual(published["user_id"], "owner")
        self.assertEqual(published["updated_by_user_id"], "other")
        self.assertEqual(published["workspace_id"], "studio")
        self.assertEqual(self.downloads._context("other", "cp-1", "cp-1")[2]["role"], "editor")
        self.assertEqual(sessions.complete("other", "admin-save"), published)

    def test_editor_grant_downgrade_or_membership_revocation_releases_reservation(self):
        self.invite(role="editor")
        sessions = CloudProjectUploadSessions(self.repository, allow_editor=True)
        result = sessions.initialize("recipient", {**self.payload, "operation_id": "edit-save", "expected_revision": 5, **self.scope})
        self.objects.upload(result["upload_url"], self.body)
        self.table.items["membership#org:recipient"]["status"] = "revoked"
        with self.assertRaises(UploadDenied):
            sessions.complete("recipient", "edit-save")
        self.assertEqual(self.table.items["cloud_workspace_quota#studio"]["reserved_bytes"], 0)

    def test_teacher_prepares_existing_bytes_without_music_write_or_owner_takeover(self):
        from io import BytesIO
        self.table.items["organization#org"]["plan_code"] = "education"
        self.table.items["membership#org:other"]["role"] = "teacher"
        self.table.items.pop("cloud_project_group#cp-1")
        self.project().pop("group_id")
        self.project().pop("member_kind")
        self.project().pop("organization_id")  # Existing legacy workspace row.
        original = copy.deepcopy(self.project())
        self.table.meta.client = self.client
        self.client.transact_get_items = self.snapshot
        self.objects.head_object = mock.Mock(side_effect=lambda **kwargs: self.objects._head(Bucket=kwargs["Bucket"], Key=kwargs["Key"]))
        self.objects.get_object = mock.Mock(side_effect=lambda **kwargs: {
            "Body": BytesIO(self.objects.objects[(kwargs["Bucket"], kwargs["Key"])])})
        response = self.sharing.prepare_workspace("other", "admin-session", "cp-1", {"operation_id": "teacher-prepare"})
        self.assertTrue(response["cloud_project"]["can_manage_access"])
        self.assertFalse(response["cloud_project"]["workspace_can_write"])
        self.assertEqual(response["cloud_project"]["owner_user_id"], "owner")
        self.assertEqual(self.project()["organization_id"], "org")
        self.assertEqual(self.objects.objects[("projects", self.project()["document_key"])],
                         self.objects.objects[("projects", original["document_key"])])
        sessions = CloudProjectUploadSessions(self.repository, allow_editor=True)
        with self.assertRaises(UploadDenied):
            sessions.initialize("other", {**self.payload, "operation_id": "teacher-music", "expected_revision": 6})
        again = self.sharing.prepare_workspace("other", "admin-session", "cp-1", {"operation_id": "another-prepare"})
        self.assertEqual(again["cloud_project"]["document_revision"], 6)

    def test_admin_role_changes_keep_actual_owner_and_replay_receipt(self):
        self.invite()
        grant = self.repository.get_cloud_project_group_grant("cp-1", "recipient")
        payload = {"operation_id": "admin-role", "expected_grant_version": self.sharing.grant_version(grant), "role": "editor"}
        result = self.sharing.direct_access().change_role("other", "admin-session", "cp-1", "recipient", payload)
        self.assertEqual(result["owner_user_id"], "owner")
        self.assertEqual(self.sharing.direct_access().change_role("other", "admin-session", "cp-1", "recipient", payload), result)

    def test_teacher_preparation_membership_revocation_cannot_publish_or_reuse_marker(self):
        from io import BytesIO
        from src.common.cloud_upload_errors import UploadError
        self.table.items["organization#org"]["plan_code"] = "education"
        self.table.items["membership#org:other"]["role"] = "teacher"
        self.table.items.pop("cloud_project_group#cp-1")
        self.project().pop("group_id")
        self.project().pop("member_kind")
        original = copy.deepcopy(self.project())
        self.table.meta.client = self.client
        self.client.transact_get_items = self.snapshot
        self.objects.head_object = mock.Mock(side_effect=lambda **kwargs: self.objects._head(Bucket=kwargs["Bucket"], Key=kwargs["Key"]))
        self.objects.get_object = mock.Mock(side_effect=lambda **kwargs: {"Body": BytesIO(self.objects.objects[(kwargs["Bucket"], kwargs["Key"])])})
        self.objects.before_copy = lambda: self.table.items["membership#org:other"].update(status="revoked")
        self.failure("ACCESS_DENIED", lambda: self.sharing.prepare_workspace("other", "admin-session", "cp-1", {"operation_id": "teacher-revoked"}))
        self.assertEqual(self.project(), original)
        sessions = CloudProjectUploadSessions(self.repository, allow_editor=True)
        record = sessions._read("other", "teacher-revoked")
        self.assertEqual(record["status"], "conflicted")
        self.assertEqual(self.table.items["cloud_workspace_quota#studio"]["reserved_bytes"], 0)
        self.table.items["membership#org:other"]["status"] = "active"
        with self.assertRaises(UploadError) as denied:
            sessions.initialize("other", {**self.payload, "operation_id": "teacher-revoked", "expected_revision": 5})
        self.assertEqual(denied.exception.code, "OPERATION_ID_CONFLICT")

    def test_admin_email_events_retain_actor_and_require_active_recipient(self):
        from src.common import cloud_project_email as email_module
        self.sharing.invite("other", "admin-session", "cp-1", {
            "operation_id": "admin-mail", "recipient": "recipient", "role": "viewer"})
        provider = mock.Mock()
        delivery = email_module.CloudProjectEmailDelivery(self.repository, self.accounts, provider)
        event = self.records("cloud_project_email_event")[0]
        self.assertEqual(event["user_id"], "other")
        with mock.patch.object(email_module.config, "CLOUD_PROJECT_PUBLIC_API_BASE_URL", "https://api.test"):
            checks, reason, payload = delivery._context(event)
            self.assertIsNone(reason)
            self.assertIn("recipient@example.com", payload["To"])
            self.assertTrue(any(check["ConditionCheck"]["Key"] == {"entity_id": "membership#org:recipient"} for check in checks))
            grant = self.repository.get_cloud_project_group_grant("cp-1", "recipient")
            self.sharing.remove("other", "admin-session", "cp-1", "recipient", {
                "operation_id": "admin-mail-remove", "expected_grant_version": self.sharing.grant_version(grant)})
            removed = next(event for event in self.records("cloud_project_email_event") if event["event_type"] == "project_access_removed")
            self.assertIsNone(delivery._context(removed)[1])
            self.table.items["membership#org:recipient"]["status"] = "revoked"
            self.assertEqual(delivery._context(removed)[1], "SUPERSEDED")
        provider.assert_not_called()

    def test_legacy_source_cannot_mask_a_mismatched_group_organization(self):
        self.project().pop("organization_id")
        self.table.items["cloud_project_group#cp-1"]["organization_id"] = "other-org"
        with self.assertRaises(UploadDenied):
            self.access("other")

    def test_owned_workspace_opt_in_binds_cursor(self):
        group = self.repository.get_cloud_project_group("cp-1")
        self.table.query = mock.Mock(return_value={"Items": [group], "LastEvaluatedKey": {
            "entity_id": group["entity_id"], "user_id": "owner", "updated_at": group["updated_at"]}})
        families = self.sharing.families()
        self.assertEqual(families.owned("owner")["cloud_groups"], [])
        page = families.owned("owner", include_workspace=True)
        self.assertEqual(page["cloud_groups"][0]["workspace_id"], "studio")
        self.failure("INVALID_CURSOR", lambda: families.owned("owner", cursor=page["next_cursor"]))

    def test_modern_snapshot_normalizes_legacy_scope_and_respects_view_grant(self):
        self.repository.list_memberships = lambda **kwargs: [copy.deepcopy(record) for record in self.table.items.values()
            if record.get("entity_type") == "membership" and (not kwargs.get("user_id") or record.get("user_id") == kwargs["user_id"])]
        self.repository.list_workspaces = lambda **kwargs: [copy.deepcopy(self.table.items["workspace#studio"])]
        self.repository.list_cloud_projects = lambda **kwargs: [copy.deepcopy(self.project())]
        self.project().pop("organization_id")
        snapshot = self.repository.build_user_access_snapshot("owner", include_workspace=True)
        self.assertEqual(snapshot["cloud_projects"][0]["organization_id"], "org")
        self.assertTrue(snapshot["cloud_projects"][0]["can_manage_access"])
        self.invite()
        self.assertEqual(self.repository.build_user_access_snapshot("recipient")["cloud_projects"], [])
        snapshot = self.repository.build_user_access_snapshot("recipient", include_workspace=True)
        self.assertFalse(snapshot["cloud_projects"][0]["can_write"])
        self.assertEqual(snapshot["cloud_projects"][0]["role"], "viewer")

    def test_changed_scope_snapshots_cannot_replace_actor_authority_fences(self):
        original = self.repository._get_cloud_project_record
        calls = 0
        def read(key):
            nonlocal calls
            record = original(key)
            if key == "organization#org":
                calls += 1
                if calls == 1:
                    self.table.items[key]["status"] = "suspended"
            return record
        self.repository._get_cloud_project_record = read
        self.failure("ACCESS_CHANGED", lambda: self.sharing._workspace_checks("other",
            self.repository.get_cloud_project_group("cp-1"), "recipient"))

    def test_revoked_workspace_group_does_not_fail_owned_discovery(self):
        group = self.repository.get_cloud_project_group("cp-1")
        self.table.query = mock.Mock(return_value={"Items": [group]})
        self.table.items["membership#org:owner"]["status"] = "revoked"
        self.assertEqual(self.sharing.families().owned("owner", include_workspace=True)["cloud_groups"], [])

    def test_admin_can_grant_and_remove_self_without_duplicate_account_checks(self):
        self.sharing.invite("other", "admin-session", "cp-1", {"operation_id": "self", "recipient": "other", "role": "editor"})
        grant = self.repository.get_cloud_project_group_grant("cp-1", "other")
        self.sharing.remove("other", "admin-session", "cp-1", "other", {
            "operation_id": "self-remove", "expected_grant_version": self.sharing.grant_version(grant)})
        self.assertTrue(self.access("other")["can_manage_access"])

    def test_workspace_access_requests_remain_outside_member_invitation_version(self):
        self.invite()
        self.accounts._auth_sessions.items["recipient-session"] = {"session_id": "recipient-session", "user_id": "recipient"}
        self.failure("UNSUPPORTED_PROJECT", lambda: self.sharing.direct_access().create_request(
            "recipient", "recipient-session", "cp-1", {"operation_id": "request", "kind": "edit"}))
        self.assertFalse(self.records("cloud_project_edit_request"))
