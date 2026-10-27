"""Invitation behavior; actual DynamoDB expressions run in the Local suite."""
import copy
import importlib
import json
from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from src.common import cloud_project_sharing as sharing_module
from src.common.cloud_project_sharing import CloudProjectSharing, SharingError
from src.common.repository import BillingRepository
from test_cloud_project_downloads import DownloadFixture
from test_cloud_project_permissions import ConditionalTable
from test_cloud_project_upload_sessions import error


class IdentityTable:
    def __init__(self, name, key, *records):
        self.name, self.key = name, key
        self.items = {item[key]: copy.deepcopy(item) for item in records}
        self.get_item = mock.Mock(side_effect=self.read)
        self.query = mock.Mock(side_effect=lambda **_: {"Items": copy.deepcopy(list(self.items.values()))})

    def read(self, **args):
        return {"Item": copy.deepcopy(self.items.get(args["Key"][self.key]))}


class CrossClient:
    def __init__(self, collaboration, identities):
        self.collaboration = collaboration
        self.tables = {table.name: table for table in [collaboration, *identities]}
        self.before, self.after = None, None
        self.calls = 0

    def transact_write_items(self, *, TransactItems):
        with self.collaboration.lock:
            self.calls += 1
            if self.before:
                before, self.before = self.before, None
                before()
            for entry in TransactItems:
                operation = next(iter(entry.values()))
                table = self.tables[operation["TableName"]]
                key = operation.get("Key") or {"entity_id": operation["Item"]["entity_id"]}
                record = table.items.get(next(iter(key.values())), {})
                if not self.collaboration._condition_matches(operation, record):
                    raise sharing_module.ClientError({"Error": {"Code": "TransactionCanceledException"},
                        "CancellationReasons": [{"Code": "ConditionalCheckFailed"}]}, "TransactWriteItems")
            for entry in TransactItems:
                kind, operation = next(iter(entry.items()))
                table = self.tables[operation["TableName"]]
                if kind == "Put":
                    table.items[operation["Item"]["entity_id"]] = copy.deepcopy(operation["Item"])
                elif kind == "Update":
                    item = table.items[next(iter(operation["Key"].values()))]
                    for assignment in operation["UpdateExpression"].removeprefix("SET ").split(", "):
                        name, value = assignment.split(" = ")
                        item[operation["ExpressionAttributeNames"].get(name, name)] = operation["ExpressionAttributeValues"][value]
            if self.after:
                after, self.after = self.after, None
                after()


class SharingFixture(DownloadFixture):
    def setUp(self):
        super().setUp()
        profiles = [{"user_id": user, "username": user, "username_lc": user,
            "display_name": user.title(), "profile_status": "active"} for user in ("owner", "recipient", "other")]
        accounts = [{"user_id": user, "email": f"{user}@example.com", "email_lc": f"{user}@example.com",
            "email_verified": True} for user in ("owner", "recipient", "other")]
        self.accounts = BillingRepository.__new__(BillingRepository)
        self.accounts._users = IdentityTable("users", "user_id", *profiles)
        self.accounts._auth_accounts = IdentityTable("accounts", "user_id", *accounts)
        self.accounts._auth_sessions = IdentityTable("sessions", "session_id", {"session_id": "owner-session", "user_id": "owner"})
        self.accounts._username_claims = IdentityTable("claims", "username_lc",
            *[{"username_lc": user, "user_id": user} for user in ("owner", "recipient", "other")])
        self.client = CrossClient(self.table, [self.accounts._users, self.accounts._auth_accounts,
            self.accounts._auth_sessions, self.accounts._username_claims])
        self.limiter = mock.Mock()
        self.limiter.enforce.return_value = SimpleNamespace(allowed=True)
        self.sharing = CloudProjectSharing(self.repository, self.accounts, self.limiter)
        self.sharing.client = self.client
        self.table.query = mock.Mock(side_effect=self.list_candidates)
        self.repository._personal_cloud_quota_entitlement = mock.Mock(side_effect=AssertionError("Sharing cannot check quota"))

    def list_candidates(self, **args):
        return {"Items": [copy.deepcopy(row) for row in self.table.items.values()
            if row.get("entity_type") == "cloud_project_grant" and row.get("user_id") == "recipient"]}

    def invite(self, operation="invite-1", recipient="recipient", **changes):
        return self.sharing.invite("owner", "owner-session", "cp-1",
            {"operation_id": operation, "recipient": recipient, "role": "viewer", **changes})

    def records(self, kind):
        return [row for row in self.table.items.values() if row.get("entity_type") == kind]

    def failure(self, code, operation):
        with self.assertRaises(sharing_module.DownloadError) as raised:
            operation()
        self.assertEqual(raised.exception.code, code)


class EditorSharingTests(SharingFixture):
    def test_editor_first_activation_receipt_event_and_opt_in_discovery(self):
        before = copy.deepcopy(self.project())
        quota = copy.deepcopy(self.table.items["cloud_project_quota#owner"])
        result = self.invite(role="editor")
        self.assertEqual(result["role"], "editor")
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["role"], "editor")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "active")
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        row = self.sharing.shared("recipient", include_editor=True)["cloud_projects"][0]
        self.assertEqual(row["role"], "editor")
        self.assertFalse(row["can_write"])
        self.assertEqual(self.project(), before)
        self.assertEqual(self.table.items["cloud_project_quota#owner"], quota)

    def test_identical_editor_retry_is_historical_and_altered_role_conflicts(self):
        result = self.invite(role="editor")
        self.assertEqual(self.invite(role="editor"), result)
        self.failure("OPERATION_ID_CONFLICT", lambda: self.invite(role="viewer"))
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.assertEqual(self.invite(role="editor"), result)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "revoked")
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_same_role_noop_and_other_role_conflict_in_both_directions(self):
        for role, other in (("editor", "viewer"), ("viewer", "editor")):
            with self.subTest(role=role):
                recipient = "recipient" if role == "editor" else "other"
                self.invite(operation=role, recipient=recipient, role=role)
                version = self.table.items["cloud_project_group#cp-1"]["access_version"]
                count = len(self.records("cloud_project_email_event"))
                result = self.invite(operation=role + "-again", recipient=recipient, role=role)
                self.assertEqual(result["outcome"], "already_has_access")
                self.assertEqual(result["email_event"], {"status": "not_queued"})
                self.failure("EXISTING_ACCESS_DIFFERS", lambda: self.invite(operation=role + "-other", recipient=recipient, role=other))
                self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], version)
                self.assertEqual(len(self.records("cloud_project_email_event")), count)

    def test_editor_receipt_cannot_claim_a_different_role(self):
        self.invite(role="editor")
        self.records("cloud_project_invitation")[0]["result"]["role"] = "viewer"
        self.failure("INVITATION_STATE_INVALID", lambda: self.invite(role="editor"))

    def test_editor_lost_response_recovers_winning_result(self):
        self.client.after = lambda: (_ for _ in ()).throw(sharing_module.BotoCoreError())
        self.assertEqual(self.invite(role="editor")["role"], "editor")
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_concurrent_opposite_roles_do_not_change_the_winning_grant(self):
        def attempt(role):
            try:
                return self.invite(operation=role, role=role)
            except SharingError as error:
                return error.code
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(attempt, ("viewer", "editor")))
        self.assertIn("EXISTING_ACCESS_DIFFERS", results)
        winning = next(result for result in results if isinstance(result, dict))
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["role"], winning["role"])
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_cursors_bind_editor_mode_and_keep_legacy_viewer_cursors(self):
        self.table.query.side_effect = None
        key = {"entity_id": "cloud_project_grant#tail", "user_id": "recipient", "updated_at": "later"}
        self.table.query.return_value = {"Items": [], "LastEvaluatedKey": key}
        for mode in (False, True):
            cursor = self.sharing.shared("recipient", include_editor=mode)["next_cursor"]
            self.sharing.shared("recipient", cursor=cursor, include_editor=mode)
            self.failure("INVALID_CURSOR", lambda: self.sharing.shared("recipient", cursor=cursor, include_editor=not mode))
        legacy = sharing_module.mint_token({"sub": "recipient", "aud": sharing_module.CURSOR_AUDIENCE, "view": "shared", "key": key},
            token_use=sharing_module.CURSOR_PURPOSE, ttl_seconds=900)
        self.sharing.shared("recipient", cursor=legacy)
        self.failure("INVALID_CURSOR", lambda: self.sharing.shared("recipient", cursor=legacy, include_editor=True))
        self.failure("INVALID_REQUEST", lambda: self.sharing.shared("recipient", include_editor="true"))


class SharingTests(SharingFixture):
    def test_uploaded_avatar_uses_existing_read_url_without_exposing_storage_metadata(self):
        from src.common import config
        from src.common.avatar_storage import AvatarStorage
        profile = self.accounts._users.items["recipient"]
        profile.update(avatar_url="", avatar_object_bucket="projects",
            avatar_object_key="profile-avatars/users/recipient/avatar-photo.jpg")
        before = copy.deepcopy(profile)
        signed = "https://photos.example/avatar.jpg?signature=" + "a" * 600
        signer = mock.Mock()
        signer.generate_presigned_url.return_value = signed
        with mock.patch.object(config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "projects"), \
                mock.patch.object(AvatarStorage, "_object_client", return_value=signer):
            result = self.sharing._public_profile("recipient")
        self.assertEqual(result.get("avatar_url"), signed)
        signer.generate_presigned_url.assert_called_once_with("get_object",
            Params={"Bucket": "projects", "Key": profile["avatar_object_key"]}, ExpiresIn=3600)
        self.assertEqual(set(result), {"user_id", "username", "display_name", "available", "avatar_url"})
        self.assertEqual(profile, before)

    def test_uploaded_avatar_cannot_sign_other_users_objects_or_unconfigured_buckets(self):
        from src.common import config
        from src.common.avatar_storage import AvatarStorage
        for bucket, key in (("other-bucket", "profile-avatars/users/recipient/avatar.jpg"),
                ("projects", "profile-avatars/users/other/avatar.jpg"),
                ("projects", "cloud-project-groups/private/project.zip"),
                ("", "profile-avatars/users/recipient/avatar.jpg")):
            with self.subTest(bucket=bucket, key=key):
                self.accounts._users.items["recipient"].update(avatar_url="",
                    avatar_object_bucket=bucket, avatar_object_key=key)
                with mock.patch.object(config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "projects"), \
                        mock.patch.object(AvatarStorage, "avatar_url") as sign:
                    self.assertNotIn("avatar_url", self.sharing._public_profile("recipient"))
                    sign.assert_not_called()

    def test_optional_avatar_signing_failure_preserves_profile_and_legacy_fallback(self):
        from src.common import config
        from src.common.avatar_storage import AvatarStorage
        profile = self.accounts._users.items["recipient"]
        profile.update(avatar_url="https://photos.example/legacy.jpg", avatar_object_bucket="projects",
            avatar_object_key="profile-avatars/users/recipient/avatar.jpg")
        with mock.patch.object(config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "projects"), \
                mock.patch.object(AvatarStorage, "avatar_url", side_effect=RuntimeError("unavailable")):
            result = self.sharing._public_profile("recipient")
        self.assertEqual(result["avatar_url"], "https://photos.example/legacy.jpg")
        self.assertTrue(result["available"])
        profile["profile_status"] = "inactive"
        with mock.patch.object(AvatarStorage, "avatar_url") as sign:
            self.assertNotIn("avatar_url", self.sharing._public_profile("recipient"))
            sign.assert_not_called()

    def test_public_profile_exposes_optional_avatar_without_private_account_fields(self):
        profile = self.accounts._users.items["owner"]
        profile.update(avatar_url=" https://images.example.com/owner.png ", bio="private-field")
        result = self.sharing._public_profile("owner")
        self.assertEqual(result["avatar_url"], "https://images.example.com/owner.png")
        self.assertEqual(set(result), {"user_id", "username", "display_name", "available", "avatar_url"})
        self.assertEqual(profile["avatar_url"], " https://images.example.com/owner.png ")

    def test_absent_invalid_and_inactive_avatars_keep_legacy_profile_fallback(self):
        for value in (None, "", "file:///private/photo.png", "data:image/png;base64,abc", "https://", "https://user:secret@images.example/a.png", "https://images.example/a b.png", "https://images.example/" + "x" * 500):
            with self.subTest(value=value):
                self.accounts._users.items["recipient"]["avatar_url"] = value
                self.assertNotIn("avatar_url", self.sharing._public_profile("recipient"))
        profile = self.accounts._users.items["recipient"]
        profile.update(avatar_url="https://images.example/recipient.png", profile_status="inactive")
        self.assertNotIn("avatar_url", self.sharing._public_profile("recipient"))
        profile.update(profile_status="active", user_id="another-user")
        self.assertNotIn("avatar_url", self.sharing._public_profile("recipient"))

    def test_people_response_includes_current_owner_and_collaborator_photos(self):
        self.invite()
        self.client.transact_get_items = self.table.transact_get_items
        self.accounts._users.items["owner"]["avatar_url"] = "https://images.example/owner.png"
        self.accounts._users.items["recipient"]["avatar_url"] = "https://images.example/recipient.png"
        before = copy.deepcopy(self.table.items)
        self.table.query = mock.Mock(return_value={"Items": self.records("cloud_project_grant")})
        result = self.sharing.access("owner", "cp-1")
        self.assertEqual(result["owner_profile"]["avatar_url"], "https://images.example/owner.png")
        self.assertEqual(result["grants"][0]["recipient"]["avatar_url"], "https://images.example/recipient.png")
        self.assertEqual(self.table.items, before)

    def test_first_invite_activates_atomically_without_source_or_quota_changes(self):
        source, quota = copy.deepcopy(self.project()), copy.deepcopy(self.table.items["cloud_project_quota#owner"])
        result = self.invite()
        self.assertEqual(result["outcome"], "granted")
        self.assertEqual(result["email_event"], {"status": "pending"})
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "active")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], 1)
        self.assertEqual(self.project(), source)
        self.assertEqual(self.table.items["cloud_project_quota#owner"], quota)
        event = self.records("cloud_project_email_event")[0]
        self.assertEqual(event["destination_email"], "recipient@example.com")
        self.assertEqual(event["invitation_id"], result["invitation_id"])
        for forbidden in ("token", "transfer_token", "url", "ttl", "html_body", "text_body"):
            self.assertNotIn(forbidden, event)

    def test_normalized_retry_returns_same_result_without_lookup_or_rate_limit(self):
        result = self.invite(recipient="@Recipient")
        self.accounts._username_claims.get_item.reset_mock()
        self.assertEqual(self.invite(recipient=" recipient "), result)
        self.accounts._username_claims.get_item.assert_not_called()
        self.assertEqual(self.limiter.enforce.call_count, 1)
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_operation_id_changed_inputs_conflict(self):
        self.invite()
        self.failure("OPERATION_ID_CONFLICT", lambda: self.invite(recipient="other"))

    def test_retry_after_revoke_or_username_reassignment_never_regrants(self):
        result = self.invite()
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.accounts._username_claims.items["recipient"]["user_id"] = "other"
        self.assertEqual(self.invite(), result)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "revoked")
        self.assertFalse(self.repository.get_cloud_project_group_grant("cp-1", "other"))

    def test_new_invitation_after_revoke_is_a_new_logical_event(self):
        self.invite()
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.invite("again")
        self.assertEqual(len(self.records("cloud_project_email_event")), 2)

    def test_already_viewer_is_receipted_noop_without_email_or_access_version_change(self):
        self.invite()
        version = self.table.items["cloud_project_group#cp-1"]["access_version"]
        result = self.invite("noop", recipient="recipient@example.com")
        self.assertEqual(result["outcome"], "already_has_access")
        self.assertEqual(result["email_event"]["status"], "not_queued")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], version)
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_existing_editor_cannot_be_downgraded(self):
        self.active_grant("editor")
        self.failure("EXISTING_ACCESS_DIFFERS", self.invite)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["role"], "editor")
        self.assertFalse(self.records("cloud_project_email_event"))

    def test_preparing_group_with_prior_access_changes_is_not_activated(self):
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "other", "viewer")
        self.failure("GROUP_NOT_READY", self.invite)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")

    def test_username_only_or_unverified_email_grants_access_and_records_skip(self):
        for email, verified in (("", True), ("recipient@example.com", False)):
            with self.subTest(email=email):
                self.accounts._auth_accounts.items["recipient"].update(email=email, email_lc=email, email_verified=verified)
                result = self.invite(operation="no-email-" + str(verified))
                self.assertEqual(result["email_event"], {"status": "skipped", "reason": "no_verified_email"})
                self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.assertTrue(all("destination_email" not in event for event in self.records("cloud_project_email_event")))

    def test_email_discovery_rereads_current_records_and_rejects_unverified(self):
        self.invite(recipient="RECIPIENT@EXAMPLE.COM")
        self.assertTrue(all(call.kwargs["ConsistentRead"] for call in self.accounts._auth_accounts.get_item.call_args_list))
        self.accounts._auth_accounts.items["other"].update(email="other@example.com", email_lc="other@example.com", email_verified=False)
        self.failure("RECIPIENT_NOT_FOUND", lambda: self.invite("unverified", "other@example.com"))

    def test_stale_email_index_cannot_grant_an_account_with_changed_email(self):
        stale = copy.deepcopy(self.accounts._auth_accounts.items["recipient"])
        self.accounts._auth_accounts.query.return_value = {"Items": [stale]}
        self.accounts._auth_accounts.query.side_effect = None
        self.accounts._auth_accounts.items["recipient"].update(email="changed@example.com", email_lc="changed@example.com")
        self.failure("RECIPIENT_NOT_FOUND", lambda: self.invite(recipient="recipient@example.com"))

    def test_ambiguous_email_does_not_select_first_match(self):
        self.accounts._auth_accounts.items["other"].update(email="recipient@example.com", email_lc="recipient@example.com")
        self.failure("RECIPIENT_AMBIGUOUS", lambda: self.invite(recipient="recipient@example.com"))
        self.assertFalse(self.records("cloud_project_invitation"))

    def test_bounded_email_pagination_does_not_hide_ambiguous_tail(self):
        self.accounts._auth_accounts.query.side_effect = lambda **_: {"Items": [], "ScannedCount": 100, "LastEvaluatedKey": {"user_id": "later"}}
        self.failure("RECIPIENT_AMBIGUOUS", lambda: self.invite(recipient="recipient@example.com"))
        self.assertEqual(self.accounts._auth_accounts.query.call_count, 1)

    def test_unknown_inactive_deleted_and_malformed_recipient_fail_without_activation(self):
        self.failure("RECIPIENT_NOT_FOUND", lambda: self.invite(recipient="missing"))
        for field, value in (("profile_status", "inactive"), ("user_id", "wrong"), ("username_lc", "wrong")):
            original = copy.deepcopy(self.accounts._users.items["recipient"])
            self.accounts._users.items["recipient"][field] = value
            self.failure("RECIPIENT_NOT_FOUND", self.invite)
            self.accounts._users.items["recipient"] = original
        self.accounts._auth_accounts.items.pop("recipient")
        self.failure("RECIPIENT_NOT_FOUND", self.invite)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")

    def test_explicit_account_lifecycle_blocks_username_and_email_invitations(self):
        original = copy.deepcopy(self.accounts._auth_accounts.items["recipient"])
        for lifecycle in ({"status": "inactive"}, {"status": "deleted"}, {"deleted_at": "2026-10-11T00:00:00Z"}):
            for recipient in ("@recipient", "recipient@example.com"):
                with self.subTest(lifecycle=lifecycle, recipient=recipient):
                    self.accounts._auth_accounts.items["recipient"] = {**original, **lifecycle}
                    self.failure("RECIPIENT_NOT_FOUND", lambda: self.invite(recipient=recipient))
                    self.assertFalse(self.records("cloud_project_grant"))
                    self.assertFalse(self.records("cloud_project_email_event"))
                    self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")

    def test_recipient_deactivation_at_commit_cannot_grant_or_activate(self):
        original = copy.deepcopy(self.accounts._auth_accounts.items["recipient"])
        for lifecycle in ({"status": "inactive"}, {"status": "deleted"}, {"deleted_at": "2026-10-11T00:00:00Z"}):
            with self.subTest(lifecycle=lifecycle):
                self.accounts._auth_accounts.items["recipient"] = copy.deepcopy(original)
                self.client.before = lambda: self.accounts._auth_accounts.items["recipient"].update(lifecycle)
                self.failure("RECIPIENT_CHANGED", self.invite)
                self.assertFalse(self.records("cloud_project_grant"))
                self.assertFalse(self.records("cloud_project_email_event"))
                self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")

    def test_authorization_before_lookup_owner_fixed_and_unsupported_role_rejected(self):
        self.failure("OWNER_REQUIRED", lambda: self.sharing.invite("recipient", "sid", "cp-1", {"operation_id": "x", "recipient": "other", "role": "viewer"}))
        self.accounts._username_claims.get_item.assert_not_called()
        self.failure("OWNER_GRANT_FIXED", lambda: self.invite(recipient="owner"))
        for role in ("owner", "admin", None, [], {}):
            self.failure("UNSUPPORTED_ROLE", lambda: self.invite(role=role))
        self.failure("INVALID_REQUEST", lambda: self.invite(operation="x" * 129))

    def test_invalid_publication_and_scope_are_not_activated(self):
        for field, value in (("member_kind", "frozen"), ("workspace_id", "workspace"),
                ("document_upload_session_id", None), ("pending_upload", True), ("document_revision", 99)):
            original = copy.deepcopy(self.project())
            self.project()[field] = value
            with self.assertRaises(sharing_module.DownloadError):
                self.invite()
            self.table.items["cloud_project#cp-1"] = original
        self.assertFalse(self.records("cloud_project_invitation"))

    def test_concurrent_same_or_different_operations_for_one_recipient_emit_once(self):
        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(self.invite, ("same", "same")))
        self.assertEqual(results[0], results[1])
        with ThreadPoolExecutor(max_workers=2) as executor:
            list(executor.map(self.invite, ("different-one", "different-two")))
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)
        self.assertEqual(len(self.records("cloud_project_invitation")), 3)

    def test_concurrent_different_recipients_preserve_both_grants(self):
        with ThreadPoolExecutor(max_workers=2) as executor:
            list(executor.map(lambda target: self.invite(target, target), ("recipient", "other")))
        self.assertEqual(len(self.records("cloud_project_grant")), 2)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], 2)

    def test_lost_successful_response_recovers_receipt(self):
        self.client.after = lambda: (_ for _ in ()).throw(sharing_module.BotoCoreError())
        result = self.invite()
        self.assertEqual(result, self.invite())
        self.assertEqual(len(self.records("cloud_project_email_event")), 1)

    def test_unknown_outcome_without_receipt_keeps_state_and_retry_identity(self):
        self.client.before = lambda: (_ for _ in ()).throw(sharing_module.BotoCoreError())
        self.failure("INVITATION_UNAVAILABLE", self.invite)
        self.assertFalse(self.records("cloud_project_grant"))
        self.assertEqual(self.invite()["outcome"], "granted")

    def test_changed_identifier_during_commit_is_not_rebound(self):
        self.client.before = lambda: self.accounts._username_claims.items["recipient"].update(user_id="other")
        self.failure("RECIPIENT_CHANGED", self.invite)
        self.assertFalse(self.records("cloud_project_email_event"))

    def test_revoked_owner_session_during_commit_prevents_grant(self):
        self.client.before = lambda: self.accounts._auth_sessions.items.pop("owner-session")
        self.failure("AUTHENTICATION_REQUIRED", self.invite)
        self.assertFalse(self.records("cloud_project_grant"))

    def test_source_or_group_deletion_during_commit_does_not_recreate(self):
        for key in ("cloud_project#cp-1", "cloud_project_group#cp-1"):
            initial = copy.deepcopy(self.table.items)
            self.client.before = lambda: self.table.items.pop(key)
            with self.assertRaises(sharing_module.DownloadError):
                self.invite()
            self.assertNotIn(key, self.table.items)
            self.assertFalse(self.records("cloud_project_grant"))
            self.table.items = initial

    def test_contention_is_bounded_to_three_attempts(self):
        self.client.transact_write_items = mock.Mock(side_effect=error("TransactionConflictException"))
        self.failure("INVITATION_CONTENTION", self.invite)
        self.assertEqual(self.client.transact_write_items.call_count, 3)

    def test_rate_limit_is_checked_before_recipient_lookup(self):
        self.limiter.enforce.return_value = SimpleNamespace(allowed=False, retry_after_seconds=60)
        self.failure("RATE_LIMITED", self.invite)
        self.accounts._username_claims.get_item.assert_not_called()

    def test_shared_descriptors_include_the_last_editors_public_profile(self):
        self.invite()
        source = self.table.items["cloud_project#cp-1"]
        source["updated_by_user_id"] = "other"
        self.accounts._users.items["other"]["email"] = "private@example.com"
        responses = [self.sharing.shared("recipient")["cloud_projects"][0],
                     self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"],
                     self.sharing.families().group("recipient", "cp-1")["cloud_group"]["cloud_project"]]
        self.table.query.side_effect = lambda **_: {"Items": [copy.deepcopy(source)]}
        responses += self.sharing.families().members("recipient", "cp-1")["cloud_projects"]
        self.assertEqual(len(responses), 4)
        for project in responses:
            self.assertEqual(project["updated_by_user_id"], "other")
            self.assertEqual(project["updated_by_profile"]["username"], "other")
            self.assertNotIn("email", project["updated_by_profile"])
        self.accounts._users.items["other"]["profile_status"] = "inactive"
        profile = self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"]["updated_by_profile"]
        self.assertEqual(profile["username"], "")
        self.assertEqual(profile["display_name"], "")
        source.pop("updated_by_user_id")
        self.assertEqual(self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"]["updated_by_profile"]["username"], "owner")

    def test_listing_is_current_and_contains_only_safe_descriptor(self):
        self.invite()
        result = self.sharing.shared("recipient")
        self.assertEqual(len(result["cloud_projects"]), 1)
        project = result["cloud_projects"][0]
        self.assertEqual(project["document_revision"], 5)
        self.assertEqual(project["role"], "viewer")
        for field in ("document_key", "document_bucket", "download_url", "transfer_token", "email"):
            self.assertNotIn(field, project)
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])

    def test_hide_and_restore_preserve_access_and_are_account_scoped(self):
        self.invite()
        grant = copy.deepcopy(self.repository.get_cloud_project_group_grant("cp-1", "recipient"))
        def update(**args):
            key = args["Key"]["entity_id"]
            values = args["ExpressionAttributeValues"]
            groups = self.table.items.setdefault(key, {"entity_id": key}).setdefault("groups", set())
            if args["UpdateExpression"].startswith("ADD"):
                groups.update(values[":groups"])
            else:
                groups.difference_update(values[":groups"])
        self.table.update_item = mock.Mock(side_effect=update)
        self.sharing.set_shared_visibility("recipient", "cp-1", hidden=True)
        result = self.sharing.shared("recipient")
        self.assertEqual(result["cloud_projects"], [])
        self.assertEqual(result["hidden_group_ids"], ["cp-1"])
        self.assertEqual(self.sharing.hidden_shared_groups("other"), set())
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient"), grant)
        self.assertEqual(self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"]["role"], "viewer")
        self.sharing.set_shared_visibility("recipient", "cp-1", hidden=False)
        self.assertEqual(len(self.sharing.shared("recipient")["cloud_projects"]), 1)
        self.failure("INVALID_REQUEST", lambda: self.sharing.set_shared_visibility("owner", "cp-1", hidden=True))

    def test_stale_listing_candidate_does_not_keep_revoked_permissions(self):
        self.invite()
        candidates = self.list_candidates()["Items"]
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.table.query.side_effect = None
        self.table.query.return_value = {"Items": candidates}
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])

    def test_listing_omits_editor_owner_missing_and_unsupported_members(self):
        self.active_grant("editor")
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "viewer")
        self.project()["member_kind"] = "frozen"
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])

    def test_empty_filtered_page_preserves_account_bound_cursor(self):
        self.table.query.side_effect = None
        key = {"entity_id": "cloud_project_grant#tail", "user_id": "recipient", "updated_at": "later"}
        self.table.query.return_value = {"Items": [], "LastEvaluatedKey": key}
        cursor = self.sharing.shared("recipient")["next_cursor"]
        self.sharing.shared("recipient", cursor=cursor)
        self.assertEqual(self.table.query.call_args.kwargs["ExclusiveStartKey"], key)
        self.failure("INVALID_CURSOR", lambda: self.sharing.shared("other", cursor=cursor))
        self.failure("INVALID_CURSOR", lambda: self.sharing.shared("recipient", cursor=cursor + "x"))
        self.clock += 901
        self.failure("INVALID_CURSOR", lambda: self.sharing.shared("recipient", cursor=cursor))
        self.failure("INVALID_REQUEST", lambda: self.sharing.shared("recipient", limit=101))

    def test_database_failures_propagate_instead_of_empty_success_or_not_found(self):
        self.accounts._auth_accounts.query.side_effect = error("ValidationException")
        with self.assertRaises(sharing_module.ClientError):
            self.invite(recipient="recipient@example.com")
        self.table.query.side_effect = error("ProvisionedThroughputExceededException")
        with self.assertRaises(sharing_module.ClientError):
            self.sharing.shared("recipient")


class SharingHandlerTests(SharingFixture):
    def setUp(self):
        super().setUp()
        self.handler = importlib.import_module("src.handlers.api_cloud_project_sharing")
        for patch in (mock.patch.object(self.handler, "repo", self.repository),
                mock.patch.object(self.handler, "accounts", self.accounts),
                mock.patch.object(self.handler, "rate_limiter", self.limiter),
                mock.patch.object(self.handler, "SharingError", SharingError),
                mock.patch.object(self.handler, "DownloadError", sharing_module.DownloadError),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARING_ENABLED", True),
                mock.patch.object(self.handler, "verify_app_bearer", return_value={"sub": "owner", "sid": "owner-session"}),
                mock.patch.object(self.handler, "CloudProjectSharing", return_value=self.sharing)):
            patch.start()
            self.addCleanup(patch.stop)

    def request(self, **changes):
        return self.handler.handler({"httpMethod": "POST", "path": "/v1/cloud-projects/groups/cp-1/grants",
            "headers": {"Authorization": "Bearer app-token"},
            "body": json.dumps({"operation_id": "api-one", "recipient": "recipient", "role": "viewer"}), **changes}, None)

    def test_upload_readiness_error_retains_its_structured_response(self):
        with mock.patch.object(self.sharing, "families") as families:
            families.return_value.group.side_effect = self.handler.UploadError("ACCOUNTING_NOT_READY", "Usage needs reconciliation.", 503)
            response = self.request(httpMethod="GET", path="/v1/cloud-projects/groups/cp-1")
        self.assertEqual(response["statusCode"], 503)
        self.assertEqual(json.loads(response["body"])["code"], "ACCOUNTING_NOT_READY")

    def test_disabled_and_authentication_errors_have_no_side_effects(self):
        with mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARING_ENABLED", False):
            self.assertEqual(json.loads(self.request()["body"])["code"], "SHARING_DISABLED")
        with mock.patch.object(self.handler, "verify_app_bearer", side_effect=self.handler.AppAuthTokenError("expired")):
            self.assertEqual(self.request()["statusCode"], 401)
        self.assertFalse(self.records("cloud_project_grant"))

    def test_editor_invitation_and_shared_opt_in_route_validation(self):
        result = self.request(body=json.dumps({"operation_id": "api-editor", "recipient": "recipient", "role": "editor"}))
        self.assertEqual(json.loads(result["body"])["role"], "editor")
        with mock.patch.object(self.handler, "verify_app_bearer", return_value={"sub": "recipient", "sid": "recipient-session"}):
            for opt_in, expected in ((None, 0), ("false", 0), ("true", 1)):
                query = {"view": "shared", **({"include_editor": opt_in} if opt_in is not None else {})}
                result = self.request(httpMethod="GET", path="/v1/cloud-projects/groups/me", queryStringParameters=query)
                self.assertEqual(len(json.loads(result["body"])["cloud_projects"]), expected)
            for value in ("TRUE", "", "1", True, [], {}):
                result = self.request(httpMethod="GET", path="/v1/cloud-projects/groups/me",
                    queryStringParameters={"view": "shared", "include_editor": value})
                self.assertEqual(result["statusCode"], 400)
            for additions in ({"rawQueryString": "view=shared&include_editor=true&include_editor=false"},
                    {"multiValueQueryStringParameters": {"include_editor": ["true", "false"]}},
                    {"rawQueryString": "view=shared&include_editor=false"}):
                result = self.request(httpMethod="GET", path="/v1/cloud-projects/groups/me",
                    queryStringParameters={"view": "shared", "include_editor": "true"}, **additions)
                self.assertEqual(result["statusCode"], 400)

    def test_routes_manifest_and_safe_structured_errors(self):
        result = self.request()
        self.assertEqual(result["statusCode"], 200)
        self.assertEqual(result["headers"]["Cache-Control"], "private, no-store")
        with mock.patch.object(self.handler, "verify_app_bearer", return_value={"sub": "recipient", "sid": "recipient-session"}):
            result = self.request(httpMethod="GET", path="/v1/cloud-projects/groups/me", queryStringParameters={"view": "shared"})
        self.assertEqual(len(json.loads(result["body"])["cloud_projects"]), 1)
        self.assertEqual(self.request(httpMethod="GET", path="/v1/cloud-projects/groups/me")["statusCode"], 400)
        self.assertEqual(self.request(path="/v1/cloud-projects/groups/cp-1/extra/grants")["statusCode"], 404)
        self.accounts._username_claims.get_item.side_effect = error("InternalServerError")
        self.assertEqual(self.request(body=json.dumps({"operation_id": "new", "recipient": "other", "role": "viewer"}))["statusCode"], 503)
