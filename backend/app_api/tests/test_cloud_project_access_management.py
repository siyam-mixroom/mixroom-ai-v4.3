"""Owner access behavior; transaction expressions also execute on DynamoDB Local."""
import copy
import json
import importlib
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_sharing import SharingFixture
from src.common import cloud_project_sharing as module
from test_cloud_project_upload_sessions import error


class AccessFixture(SharingFixture):
    def setUp(self):
        super().setUp()
        self.client.transact_get_items = self.table.transact_get_items
        self.invitation = self.invite()
        self.table.query.side_effect = lambda **_: {"Items": [
            {"entity_id": r["entity_id"], "group_id": r["group_id"]}
            for r in self.records("cloud_project_grant")]}

    def version(self):
        return self.sharing.grant_version(self.repository.get_cloud_project_group_grant("cp-1", "recipient"))

    def remove(self, operation="remove-one", expected=None):
        return self.sharing.remove("owner", "owner-session", "cp-1", "recipient",
            {"operation_id": operation, "expected_grant_version": expected or self.version()})


class EditorRemovalTests(AccessFixture):
    def prepare_editor(self):
        self.remove(operation="remove-viewer")
        return self.invite(operation="invite-editor", role="editor")

    def test_editor_removal_preserves_content_quota_and_historical_retries(self):
        invitation = self.prepare_editor()
        source, quota = copy.deepcopy(self.project()), copy.deepcopy(self.table.items["cloud_project_quota#owner"])
        expected = self.version()
        removed = self.remove(operation="remove-editor", expected=expected)
        self.assertEqual(removed["outcome"], "removed")
        self.assertEqual(self.remove(operation="remove-editor", expected=expected), removed)
        self.assertEqual(self.project(), source)
        self.assertEqual(self.table.items["cloud_project_quota#owner"], quota)
        new = self.invite(operation="reinvite-viewer", role="viewer")
        self.assertNotEqual(new["invitation_id"], invitation["invitation_id"])
        self.assertEqual(self.remove(operation="remove-editor", expected=expected), removed)
        self.assertEqual(self.invite(operation="invite-editor", role="editor"), invitation)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["role"], "viewer")
        self.failure("ACCESS_CHANGED", lambda: self.remove(operation="delayed-editor-removal", expected=expected))

    def test_editor_removal_does_not_require_publication_or_editor_uploads(self):
        self.prepare_editor()
        with mock.patch.object(self.sharing.downloads, "_context", side_effect=AssertionError("No publication check")):
            self.assertEqual(self.remove(operation="remove-editor")["outcome"], "removed")
        self.assertEqual(self.sharing.shared("recipient", include_editor=True)["cloud_projects"], [])

    def test_lost_editor_removal_response_recovers_one_receipt(self):
        self.prepare_editor()
        expected = self.version()
        self.client.after = lambda: (_ for _ in ()).throw(module.BotoCoreError())
        result = self.remove(operation="remove-editor", expected=expected)
        self.assertEqual(self.remove(operation="remove-editor", expected=expected), result)
        self.assertEqual(len([r for r in self.records("cloud_project_removal") if r["operation_id"] == "remove-editor"]), 1)


class AccessTests(AccessFixture):
    def test_people_snapshot_is_owner_only_safe_and_independent_of_storage(self):
        with mock.patch.object(self.sharing.downloads, "_context", side_effect=AssertionError("No storage readiness check")):
            page = self.sharing.access("owner", "cp-1")
            self.assertEqual(page["owner_profile"]["user_id"], "owner")
            self.assertEqual(page["grants"][0]["grant_version"], self.version())
            self.assertEqual(page["grants"][0]["role"], "viewer")
            self.assertEqual(self.table.query.call_args.kwargs["IndexName"], "group_entity_idx")
            self.assertEqual(self.table.query.call_args.kwargs["Limit"], 25)
        for user in ("recipient", "other"):
            self.failure("OWNER_REQUIRED", lambda: self.sharing.access(user, "cp-1"))
        for forbidden in ("destination_email", "document_key", "transfer_token", "document_bucket"):
            self.assertNotIn(forbidden, json.dumps(page))

    def test_missing_or_inactive_profile_does_not_hide_access_and_editor_is_visible(self):
        self.accounts._users.items.pop("recipient")
        row = self.sharing.access("owner", "cp-1")["grants"][0]
        self.assertEqual(row["recipient"], {"user_id": "recipient", "username": "", "display_name": "", "available": False})
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        self.assertEqual(self.sharing.access("owner", "cp-1")["grants"][0]["role"], "editor")
        self.assertEqual(self.remove()["outcome"], "removed")

    def test_stale_candidates_use_current_grant_and_deleted_records_are_omitted(self):
        key = self.repository._cloud_project_grant_entity_id("cp-1", "recipient")
        self.table.query.side_effect = None
        self.table.query.return_value = {"Items": [{"entity_id": key, "group_id": "cp-1"}]}
        self.remove()
        self.assertEqual(self.sharing.access("owner", "cp-1")["grants"], [])
        self.table.items.pop(key)
        self.assertEqual(self.sharing.access("owner", "cp-1")["grants"], [])

    def test_filtered_empty_cursor_is_bound_to_group_and_owner(self):
        self.table.query.side_effect = None
        key = {"entity_id": self.repository._cloud_project_grant_entity_id("cp-1", "recipient"), "group_id": "cp-1"}
        self.table.query.return_value = {"Items": [], "LastEvaluatedKey": key}
        cursor = self.sharing.access("owner", "cp-1")["next_cursor"]
        self.sharing.access("owner", "cp-1", cursor=cursor)
        self.assertEqual(self.table.query.call_args.kwargs["ExclusiveStartKey"], key)
        group = copy.deepcopy(self.table.items["cloud_project_group#cp-1"])
        self.table.items["cloud_project_group#other"] = {**group, "entity_id": "cloud_project_group#other", "group_id": "other"}
        self.failure("INVALID_CURSOR", lambda: self.sharing.access("owner", "other", cursor=cursor))
        self.failure("INVALID_CURSOR", lambda: self.sharing.access("owner", "cp-1", cursor=cursor + "x"))
        with mock.patch.object(module, "verify_token", side_effect=module.AppAuthTokenError("expired")):
            self.failure("INVALID_CURSOR", lambda: self.sharing.access("owner", "cp-1", cursor=cursor))
        for limit in (True, 0, 101, "x"):
            self.failure("INVALID_REQUEST", lambda: self.sharing.access("owner", "cp-1", limit=limit))

    def test_listing_database_failures_never_return_a_partial_success(self):
        for target in (self.table.query, self.client.transact_get_items, self.accounts._users.get_item):
            with mock.patch.object(target, "side_effect", error("InternalServerError")):
                with self.assertRaises(module.ClientError):
                    self.sharing.access("owner", "cp-1")

    def test_listing_snapshot_contention_is_bounded(self):
        with mock.patch.object(self.client, "transact_get_items", side_effect=error("TransactionConflictException")) as read:
            self.failure("ACCESS_CONTENTION", lambda: self.sharing.access("owner", "cp-1"))
            self.assertEqual(read.call_count, 3)

    def test_remove_is_atomic_preserves_content_and_records_one_email_intent(self):
        before = copy.deepcopy(self.project())
        quota = copy.deepcopy(self.table.items["cloud_project_quota#owner"])
        version = self.version()
        result = self.remove(expected=version)
        self.assertEqual(result["outcome"], "removed")
        self.assertEqual(self.remove(expected=version), result)
        self.assertEqual(self.project(), before)
        self.assertEqual(self.table.items["cloud_project_quota#owner"], quota)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "active")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], 2)
        event = [r for r in self.records("cloud_project_email_event") if r["event_type"] == "project_access_removed"]
        self.assertEqual(len(event), 1)
        self.assertEqual(event[0]["destination_email"], "recipient@example.com")
        self.assertEqual(event[0]["invitation_id"], self.invitation["invitation_id"])
        self.assertEqual(event[0]["removal_id"], result["removal_id"])

    def test_removed_grant_denies_every_subsequent_download_and_listing(self):
        manifest = self.manifest("recipient")
        self.remove()
        signed = self.objects.generate_presigned_url.call_count
        self.failure("ACCESS_DENIED", lambda: self.manifest("recipient"))
        for method in ("GET", "HEAD"):
            self.failure("ACCESS_DENIED", lambda: self.read(manifest, user="recipient", method=method))
        self.assertEqual(self.objects.generate_presigned_url.call_count, signed)
        self.assertEqual(self.sharing.shared("recipient")["cloud_projects"], [])

    def test_altered_removal_inputs_conflict_and_old_receipts_cannot_revoke_reinvitation(self):
        expected = self.version()
        result = self.remove(expected=expected)
        self.invite("new-invitation")
        current = copy.deepcopy(self.repository.get_cloud_project_group_grant("cp-1", "recipient"))
        self.assertEqual(self.remove(expected=expected), result)
        self.failure("OPERATION_ID_CONFLICT", self.remove)
        self.failure("ACCESS_CHANGED", lambda: self.remove("delayed", expected))
        self.assertEqual(self.invite(), self.invitation)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient"), current)

    def test_concurrent_duplicate_removals_emit_one_transition(self):
        expected = self.version()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.remove(expected=expected), range(2)))
        self.assertEqual(results[0], results[1])
        self.assertEqual(len(self.records("cloud_project_removal")), 1)
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda op: self.remove(op, expected), ("second", "third")))
        self.assertTrue(all(r["outcome"] == "already_removed" for r in results))
        self.assertEqual(len([r for r in self.records("cloud_project_email_event") if r["event_type"] == "project_access_removed"]), 1)

    def test_absent_grant_noop_does_not_create_a_record_or_increment_access(self):
        key = self.repository._cloud_project_grant_entity_id("cp-1", "recipient")
        self.table.items.pop(key)
        before = copy.deepcopy(self.table.items["cloud_project_group#cp-1"])
        result = self.remove(expected="a" * 64)
        self.assertEqual(result["outcome"], "already_removed")
        self.assertNotIn(key, self.table.items)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"], before)

    def test_removal_can_complete_without_publication_or_recipient_account(self):
        self.project().pop("document_upload_session_id")
        self.accounts._auth_accounts.items.pop("recipient")
        result = self.remove()
        self.assertEqual(result["email_event"], {"status": "skipped", "reason": "no_verified_email"})

    def test_email_destination_changes_are_rechecked_at_commit(self):
        self.client.before = lambda: self.accounts._auth_accounts.items["recipient"].update(email_verified=False)
        result = self.remove()
        self.assertEqual(result["email_event"]["status"], "skipped")

    def test_lost_successful_removal_response_and_unknown_outcome(self):
        expected = self.version()
        self.client.before = lambda: (_ for _ in ()).throw(module.BotoCoreError())
        self.failure("REMOVAL_UNAVAILABLE", lambda: self.remove(expected=expected))
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "active")
        self.client.after = lambda: (_ for _ in ()).throw(module.BotoCoreError())
        result = self.remove(expected=expected)
        self.assertEqual(self.remove(expected=expected), result)

    def test_owner_session_group_deletion_and_role_races_fail_closed(self):
        expected = self.version()
        original = copy.deepcopy(self.table.items)
        hooks = [lambda: self.accounts._auth_sessions.items.pop("owner-session"),
            lambda: self.table.items.pop("cloud_project_group#cp-1"),
            lambda: self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")]
        for hook, code in zip(hooks, ("AUTHENTICATION_REQUIRED", "GROUP_NOT_FOUND", "ACCESS_CHANGED")):
            self.table.items = copy.deepcopy(original)
            self.accounts._auth_sessions.items["owner-session"] = {"user_id": "owner"}
            self.client.before = hook
            self.failure(code, lambda: self.remove(expected=expected))
            self.assertFalse(self.records("cloud_project_removal"))

    def test_unrelated_publication_or_invitation_contention_does_not_retarget(self):
        expected = self.version()
        self.client.before = lambda: self.invite("other-user", "other")
        self.assertEqual(self.remove(expected=expected)["outcome"], "removed")
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "other")["status"], "active")

    def test_removal_failures_and_bad_inputs_leave_access_unchanged(self):
        expected = self.version()
        with mock.patch.object(self.client, "transact_write_items", side_effect=error("TransactionConflictException")) as write:
            self.failure("ACCESS_CONTENTION", lambda: self.remove(expected=expected))
            self.assertEqual(write.call_count, 3)
        self.failure("INVALID_REQUEST", lambda: self.remove("x" * 129, expected))
        self.failure("INVALID_REQUEST", lambda: self.remove(expected="invalid"))
        self.failure("OWNER_GRANT_FIXED", lambda: self.sharing.remove("owner", "owner-session", "cp-1", "owner",
            {"operation_id": "self", "expected_grant_version": expected}))
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "active")


    def test_malformed_groups_and_grants_fail_closed(self):
        group = self.table.items["cloud_project_group#cp-1"]
        old = copy.deepcopy(group)
        for change in ({"user_id": "other"}, {"original_project_id": ""},
                {"workspace_id": "workspace"}, {"status": "deleted"}):
            group.update(change)
            self.failure("GROUP_NOT_FOUND", lambda: self.sharing.access("owner", "cp-1"))
            self.failure("GROUP_NOT_FOUND", self.remove)
            group.clear(); group.update(old)
        grant = self.repository.get_cloud_project_group_grant("cp-1", "recipient")
        self.table.items[grant["entity_id"]]["user_id"] = "other"
        self.failure("GRANT_STATE_INVALID", lambda: self.sharing.access("owner", "cp-1"))
        self.failure("GRANT_STATE_INVALID", lambda: self.remove(expected="a" * 64))

    def test_corrupt_removal_receipt_never_repeats_transition(self):
        expected = self.version()
        receipt = self.remove(expected=expected)
        self.table.items[receipt["removal_id"]]["result"]["email_event"] = {"status": "sent"}
        self.failure("REMOVAL_STATE_INVALID", lambda: self.remove(expected=expected))
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "revoked")

    def test_removal_preserves_unrelated_grant_and_group_metadata_changed_at_commit(self):
        key = self.repository._cloud_project_grant_entity_id("cp-1", "recipient")
        def update_metadata():
            self.table.items[key]["future_field"] = {"value": "new"}
            self.table.items["cloud_project_group#cp-1"]["future_field"] = "new"
        self.client.before = update_metadata
        self.assertEqual(self.remove()["outcome"], "removed")
        self.assertEqual(self.table.items[key]["future_field"], {"value": "new"})
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["future_field"], "new")

    def test_removal_dependency_failure_does_not_revoke(self):
        expected = self.version()
        with mock.patch.object(self.accounts, "get_auth_account", side_effect=module.BotoCoreError()):
            with self.assertRaises(module.BotoCoreError):
                self.remove(expected=expected)
        self.assertEqual(self.repository.get_cloud_project_group_grant("cp-1", "recipient")["status"], "active")


class AccessHandlerTests(SharingFixture):
    def setUp(self):
        super().setUp()
        self.handler = importlib.import_module("src.handlers.api_cloud_project_sharing")
        for patch in (mock.patch.object(self.handler, "repo", self.repository),
                mock.patch.object(self.handler, "accounts", self.accounts),
                mock.patch.object(self.handler, "rate_limiter", self.limiter),
                mock.patch.object(self.handler, "SharingError", module.SharingError),
                mock.patch.object(self.handler, "DownloadError", module.DownloadError),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARING_ENABLED", True),
                mock.patch.object(self.handler, "verify_app_bearer", return_value={"sub": "owner", "sid": "owner-session"}),
                mock.patch.object(self.handler, "CloudProjectSharing", return_value=self.sharing)):
            patch.start()
            self.addCleanup(patch.stop)

    def request(self, **changes):
        return self.handler.handler({"headers": {"Authorization": "Bearer app-token"}, **changes}, None)

    def test_owner_access_and_remove_routes_and_disabled_are_structured(self):
        self.client.transact_get_items = self.table.transact_get_items
        self.invite()
        self.table.query.side_effect = lambda **_: {"Items": self.records("cloud_project_grant")}
        path = "/v1/cloud-projects/groups/cp-1/access"
        result = self.request(httpMethod="GET", path=path)
        self.assertEqual(result["statusCode"], 200)
        version = json.loads(result["body"])["grants"][0]["grant_version"]
        removal = dict(httpMethod="DELETE", path="/v1/cloud-projects/groups/cp-1/grants/recipient",
            body=json.dumps({"operation_id": "remove", "expected_grant_version": version}))
        stale = self.request(**{**removal, "body": json.dumps({"operation_id": "stale", "expected_grant_version": "a" * 64})})
        self.assertEqual(stale["statusCode"], 409)
        self.assertEqual(json.loads(stale["body"])["code"], "ACCESS_CHANGED")
        with mock.patch.object(self.handler, "verify_app_bearer", return_value={"sub": "recipient", "sid": "recipient-session"}):
            denied = self.request(httpMethod="GET", path=path)
            self.assertEqual(denied["statusCode"], 403)
            self.assertEqual(json.loads(denied["body"])["code"], "OWNER_REQUIRED")
        self.assertEqual(self.request(**removal)["statusCode"], 200)
        with mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARING_ENABLED", False):
            self.assertEqual(json.loads(self.request(**removal)["body"])["code"], "SHARING_DISABLED")
        self.assertEqual(self.request(httpMethod="GET", path=path + "/extra/access")["statusCode"], 404)
