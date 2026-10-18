"""Bounded historical imports using real HTTP auth and DynamoDB transactions."""
import importlib
import json
import os
from pathlib import Path
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock
from uuid import uuid4

import test_project_comment_changes_dynamodb as changes

threads, foundation, integration = changes.threads, changes.foundation, changes.integration
if integration.ENDPOINT:
    from test_project_comments import (create_payload, reply_payload, resolution_payload,
        message_change_payload, thread_delete_payload, import_payload)
    from common.project_comments_contract import DOCUMENT_BYTES, document_identity


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class ProjectCommentImportsDynamoDBTests(unittest.TestCase):
    setUp = threads.ProjectCommentThreadsDynamoDBTests.setUp
    request = threads.ProjectCommentThreadsDynamoDBTests.request
    post = threads.ProjectCommentThreadsDynamoDBTests.post
    head = threads.ProjectCommentThreadsDynamoDBTests.head
    rows = threads.ProjectCommentThreadsDynamoDBTests.rows
    source_rows = threads.ProjectCommentThreadsDynamoDBTests.source_rows
    workspace = threads.ProjectCommentThreadsDynamoDBTests.workspace
    race = threads.ProjectCommentThreadsDynamoDBTests.race
    root = threads.ProjectCommentThreadsDynamoDBTests.root
    parent = threads.ProjectCommentThreadsDynamoDBTests.parent
    snapshot = threads.ProjectCommentThreadsDynamoDBTests.snapshot
    message = changes.ProjectCommentChangesDynamoDBTests.message

    def seed(self, payload=None, **kwargs):
        payload = payload or import_payload()
        result = self.post(payload, **kwargs)
        self.assertEqual(result[0], 200, result)
        return payload, result[1]

    def reply(self, root, **changes):
        return import_payload(reply=True, **{"thread_id": root["thread_id"], "source_document_id": root["source_document_id"], **changes})

    def export(self, name):
        output = os.environ.get("PRO11_COMMENT_IMPORT_CONTRACT_OUTPUT")
        if output:
            Path(output, name).write_text(json.dumps(self.snapshot()))

    def test_owner_import_preserves_history_context_and_records_real_importer_without_profile_lookup(self):
        payload = import_payload()
        payload["historical_message"]["editedAtUtc"] = "2026-10-15T10:00:00.000Z"
        payload["creation_context"]["facts"].update(tiny=1e-200, huge=1e200, future={"observed": True})
        before = self.source_rows()
        with mock.patch.object(self.api, "_author", side_effect=AssertionError("Historical IDs are not profile keys")):
            root, result = self.seed(payload)
            page = self.snapshot()
        thread, message = result["entries"][0]["thread"], result["entries"][1]["message"]
        self.assertEqual(thread["creator"], root["historical_message"]["authorRef"])
        self.assertEqual((thread["version"], message["version"], message["provenance"]), (1, 1, "imported"))
        for key, value in root["historical_message"].items():
            self.assertEqual(message[key], value)
        for entity in (thread, message):
            self.assertEqual(entity["importedBy"], "owner")
            self.assertEqual(entity["importedAtUtc"], result["acknowledgement"]["server_created_at_utc"])
        self.assertEqual(thread["creationContext"], root["creation_context"])
        self.assertEqual(thread["anchor"], root["anchor"])
        self.assertEqual(self.parent(root["thread_id"])["import_source_document_id"], root["source_document_id"])
        self.assertNotEqual(page["document_id"], root["source_document_id"])
        self.assertTrue(page["capabilities"]["canImportComments"])
        self.assertEqual(self.source_rows(), before)
        self.export("import-open.json")

    def test_personal_and_workspace_project_owners_import_without_source_or_quota_writes(self):
        self.workspace()
        self.repo._table.put_item(Item=foundation.project_record(entity_id="cloud_project#personal-import", project_id="personal-import"))
        for project in ("personal-import", "team-project"):
            before = self.source_rows()
            root, _ = self.seed(project=project)
            self.assertEqual(self.post(self.reply(root), project=project)[0], 200)
            self.assertEqual(self.source_rows(), before)
        before = self.request(project="personal-import")[1]
        self.repo.ensure_cloud_project_group("owner", "personal-import")
        after = self.request(project="personal-import")[1]
        self.assertEqual((before["document_id"], before["revision"]), (after["document_id"], after["revision"]))

    def test_unavailable_history_preserves_context_and_survives_reply_resolution_and_replay(self):
        self.sharing_fixture.invite(role="viewer")
        payload = import_payload(historical_thread={"status": "open", "locationUnavailable": True})
        before = self.source_rows()
        root, result = self.seed(payload)
        self.assertTrue(result["entries"][0]["thread"]["locationUnavailable"])
        self.assertEqual(self.post(self.reply(root))[0], 200)
        self.seed()  # Unavailable copied history must not prevent other history.
        viewer = self.snapshot(actor="recipient")
        historical = next(e["thread"] for e in viewer["entries"]
                          if e["kind"] == "thread" and e["thread"]["id"] == root["thread_id"])
        self.assertTrue(historical["locationUnavailable"])
        self.assertEqual(historical["anchor"], root["anchor"])
        self.assertEqual(historical["creationContext"], root["creation_context"])
        self.assertFalse(viewer["capabilities"]["canImportComments"])
        self.assertEqual(self.post(resolution_payload(root["thread_id"]))[0], 200)
        replay = self.post(root)
        self.assertEqual(replay[0], 200, replay)
        self.assertTrue(replay[1]["entries"][0]["thread"]["locationUnavailable"])
        self.assertEqual(replay[1]["entries"][0]["thread"]["status"], "resolved")
        self.assertEqual(self.source_rows(), before)

    def test_unavailable_deleted_history_keeps_tombstone_and_never_resurrects(self):
        payload = import_payload(historical_thread={"status": "open", "locationUnavailable": True,
            "deletedAtUtc": "2025-03-01T00:00:00Z"})
        root, result = self.seed(payload)
        self.assertTrue(result["entries"][0]["thread"]["locationUnavailable"])
        self.assertEqual(result["entries"][1]["message"]["originalText"], "")
        self.assertEqual(self.post(self.reply(root))[1]["code"], "COMMENT_THREAD_DELETED")
        self.assertEqual(self.post(root)[1]["entries"], result["entries"])

    def test_viewers_editors_and_workspace_moderators_are_not_historical_importers(self):
        self.sharing_fixture.invite(role="viewer")
        self.sharing_fixture.invite(operation="import-editor", role="editor", recipient="other")
        root, _ = self.seed()
        before = self.head()
        for actor in ("recipient", "other"):
            for payload in (import_payload(), self.reply(root)):
                self.assertEqual(self.post(payload, actor=actor)[0], 403)
            self.assertFalse(self.snapshot(actor=actor)["capabilities"]["canImportComments"])
        self.assertEqual(self.head(), before)
        self.workspace()
        team, _ = self.seed(project="team-project")
        for role in ("member", "owner", "admin", "manager"):
            self.repo._table.update_item(Key={"entity_id": "membership#org-1:recipient"}, UpdateExpression="SET #r=:r",
                ExpressionAttributeNames={"#r": "role"}, ExpressionAttributeValues={":r": role})
            for payload in (import_payload(), self.reply(team)):
                self.assertEqual(self.post(payload, project="team-project", actor="recipient")[0], 403)
        self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"}, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "recipient"})
        page = self.snapshot(project="team-project", actor="recipient")
        self.assertTrue(page["capabilities"]["canModerateComments"])
        self.assertFalse(page["capabilities"]["canImportComments"])
        self.assertEqual(self.post(self.reply(team), project="team-project", actor="recipient")[0], 403)

    def test_workspace_project_owner_can_import_without_a_workspace_admin_role(self):
        self.workspace()
        self.repo._table.update_item(Key={"entity_id": "cloud_project#team-project"}, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "recipient"})
        before = self.source_rows()
        self.seed(project="team-project", actor="recipient")
        self.assertTrue(self.snapshot(project="team-project", actor="recipient")["capabilities"]["canImportComments"])
        self.assertEqual(self.source_rows(), before)

    def test_resolved_history_accepts_imported_replies_in_commit_order_without_restoring_status(self):
        root = import_payload(message_id="ffffffff-ffff-ffff-ffff-ffffffffffff",
            historical_thread={"status": "resolved", "resolvedBy": "old-resolver", "resolvedAtUtc": "2025-01-01T00:00:00Z"})
        self.seed(root)
        for index in (0, 1):
            reply = self.reply(root, message_id=f"00000000-0000-0000-0000-{index:012d}")
            reply["historical_message"].update(createdAtUtc=f"200{1-index}-01-01T00:00:00Z")
            self.assertEqual(self.post(reply)[0], 200)
        page = self.snapshot()
        thread = page["entries"][0]["thread"]
        self.assertEqual((thread["status"], thread["version"], thread["resolvedBy"]), ("resolved", 1, "old-resolver"))
        self.assertEqual(thread["resolutionProvenance"], "imported")
        self.assertEqual([entry["message"]["id"] for entry in page["entries"][1:]],
            [root["message_id"], "00000000-0000-0000-0000-000000000000", "00000000-0000-0000-0000-000000000001"])
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 409)
        self.export("import-resolved.json")
        self.assertEqual(self.post(resolution_payload(root["thread_id"], resolved=False))[0], 200)
        self.assertEqual(self.post(self.reply(root))[0], 200)
        replay = self.post(root)
        self.assertEqual((replay[1]["entries"][0]["thread"]["status"], replay[1]["entries"][0]["thread"]["version"]), ("open", 2))
        self.assertNotIn("resolvedBy", replay[1]["entries"][0]["thread"])
        self.assertNotIn("resolutionProvenance", replay[1]["entries"][0]["thread"])
        verified = self.post(resolution_payload(root["thread_id"], 2))
        self.assertEqual(verified[0], 200, verified)
        self.assertEqual(verified[1]["entries"][0]["thread"]["resolutionProvenance"], "serverVerified")
        self.assertEqual(verified[1]["entries"][0]["thread"]["resolvedBy"], "owner")

    def test_historical_deleted_root_keeps_placeholder_for_later_live_replies(self):
        root = import_payload()
        root["historical_message"].update(originalText="old deleted body must not persist", deletedAtUtc="2025-01-01T00:00:00Z")
        self.seed(root)
        self.assertEqual(json.loads(self.message(root)["data_json"])["originalText"], "")
        self.assertNotIn("deletedAtUtc", json.loads(self.parent(root["thread_id"])["data_json"]))
        deleted = self.reply(root)
        deleted["historical_message"].update(originalText="", deletedAtUtc="2025-02-01T00:00:00Z")
        self.assertEqual(self.post(deleted)[0], 200)
        live = self.reply(root)
        self.assertEqual(self.post(live)[0], 200)
        self.export("import-placeholder.json")
        page = self.snapshot()
        self.assertEqual([entry["message"]["originalText"] for entry in page["entries"][1:]], ["", "", live["historical_message"]["originalText"]])

    def test_historical_deleted_parent_redacts_root_and_blocks_all_later_imported_replies(self):
        root = import_payload(historical_thread={"status": "open", "deletedAtUtc": "2025-03-01T00:00:00Z"})
        _, result = self.seed(root)
        self.assertEqual(result["entries"][1]["message"]["originalText"], "")
        self.assertEqual(json.loads(self.message(root)["data_json"])["originalText"], "")
        self.assertEqual(self.post(self.reply(root))[1]["code"], "COMMENT_THREAD_DELETED")
        self.assertEqual(self.post(root)[1]["entries"][1]["message"]["originalText"], "")
        self.export("import-deleted.json")

    def test_imported_references_cannot_grant_verified_author_edit_or_delete_rights(self):
        self.sharing_fixture.invite(role="viewer")
        for historical_author in ("owner", "recipient"):
            root = import_payload()
            root["historical_message"].update(authorRef=historical_author, authorDisplaySnapshot={"displayName": "Historical name"})
            self.seed(root)
            self.assertEqual(self.post(message_change_payload(root["thread_id"], root["message_id"]), actor=historical_author)[0], 403)
            if historical_author == "recipient":
                self.assertEqual(self.post(message_change_payload(root["thread_id"], root["message_id"], delete=True), actor="recipient")[0], 403)
            message = next(entry["message"] for entry in self.snapshot()["entries"]
                if entry["kind"] == "message" and entry["message"]["id"] == root["message_id"])
            self.assertEqual(message["authorDisplaySnapshot"], {"displayName": "Historical name"})
            self.assertEqual(self.post(message_change_payload(root["thread_id"], root["message_id"], delete=True))[0], 200)
            self.assertEqual(self.post(self.reply(root))[1]["code"], "COMMENT_THREAD_DELETED")

    def test_import_replies_require_existing_matching_historical_parent(self):
        root, _ = self.seed()
        normal = self.root()
        before = self.head()
        for payload in (self.reply(root, source_document_id=str(uuid4())),
                import_payload(reply=True, thread_id=normal["thread_id"])):
            self.assertEqual(self.post(payload)[1]["code"], "COMMENT_IMPORT_SOURCE_CONFLICT")
        self.assertEqual(self.post(import_payload(reply=True))[0], 404)
        self.assertEqual(self.head(), before)

    def test_imports_never_overwrite_existing_root_message_or_server_tombstones(self):
        root, _ = self.seed()
        normal = self.root()
        for payload in (import_payload(thread_id=root["thread_id"]), import_payload(thread_id=normal["thread_id"]),
                self.reply(root, message_id=normal["message_id"]), import_payload(message_id=root["message_id"])):
            self.assertEqual(self.post(payload)[1]["code"], "COMMENT_ID_CONFLICT")
        self.assertEqual(self.post(thread_delete_payload(root["thread_id"]))[0], 200)
        before = self.head()
        self.assertEqual(self.post(self.reply(root))[1]["code"], "COMMENT_THREAD_DELETED")
        self.assertEqual(self.post(import_payload(thread_id=root["thread_id"]))[0], 409)
        self.assertEqual(self.post(root)[1]["entries"][1]["message"]["originalText"], "")
        self.assertEqual(self.head(), before)

    def test_root_and_reply_lost_responses_recover_receipts_and_changed_payload_conflicts(self):
        root = import_payload()
        for payload in (root, self.reply(root)):
            write, first = self.api.client.transact_write_items, True
            def lose(**kwargs):
                nonlocal first
                result = write(**kwargs)
                if first:
                    first = False
                    raise integration.botocore.exceptions.BotoCoreError()
                return result
            before = self.head().get("revision", 0)
            with mock.patch.object(self.api.client, "transact_write_items", side_effect=lose):
                result = self.post(payload)
            self.assertEqual(result[0], 200, result)
            self.assertEqual(self.post(payload), result)
            self.assertEqual(self.head()["revision"], before + 1)
            altered = {**payload, "historical_message": {**payload["historical_message"], "originalText": "Different history"}}
            self.assertEqual(self.post(altered)[1]["code"], "OPERATION_ID_CONFLICT")

    def test_concurrent_duplicate_root_imports_commit_once_and_independent_replies_merge(self):
        root, original, barrier, local = import_payload(), self.api._head, threading.Barrier(3), threading.local()
        def simultaneous(context):
            result = original(context)
            if not getattr(local, "arrived", False):
                local.arrived = True
                barrier.wait(timeout=10)
            return result
        with mock.patch.object(self.api, "_head", side_effect=simultaneous), ThreadPoolExecutor(max_workers=3) as pool:
            results = list(pool.map(self.post, [root] * 3))
        self.assertTrue(all(code == 200 for code, _ in results), results)
        self.assertTrue(all(result == results[0] for result in results))
        self.assertEqual(self.head()["revision"], 1)
        with ThreadPoolExecutor(max_workers=3) as pool:
            replies = list(pool.map(self.post, [self.reply(root) for _ in range(3)]))
        self.assertTrue(all(code == 200 for code, _ in replies), replies)
        self.assertEqual((self.head()["message_count"], self.head()["revision"]), (4, 4))
        self.assertEqual(json.loads(self.parent(root["thread_id"])["data_json"])["version"], 1)

    def test_duplicate_reply_committing_before_parent_deletion_recovers_redacted_receipt(self):
        root, _ = self.seed()
        payload, read, winner = self.reply(root), self.api._read, []
        def interleave(partition, key):
            if key == "THREAD#" + root["thread_id"] + "#0" and not winner:
                winner.append(None)
                winner[0] = self.post(payload)
                self.assertEqual(self.post(thread_delete_payload(root["thread_id"]))[0], 200)
            return read(partition, key)
        with mock.patch.object(self.api, "_read", side_effect=interleave):
            response = self.post(payload)
        self.assertEqual(response[0], 200, response)
        self.assertEqual(response[1]["acknowledgement"], winner[0][1]["acknowledgement"])
        self.assertEqual(response[1]["entries"][1]["message"]["originalText"], "")

    def test_server_deletion_winning_at_import_reply_commit_cannot_be_revived(self):
        for whole_thread in (False, True):
            root, _ = self.seed()
            payload = self.reply(root)
            delete = thread_delete_payload(root["thread_id"]) if whole_thread else message_change_payload(
                root["thread_id"], root["message_id"], delete=True)
            before, deleted = self.head(), []
            with self.race(lambda: deleted.append(self.post(delete))):
                response = self.post(payload)
            self.assertEqual(deleted[0][0], 200, deleted)
            self.assertEqual((response[0], response[1].get("code")), (409, "COMMENT_THREAD_DELETED"))
            self.assertEqual(self.head()["revision"], before["revision"] + 1)
            self.assertEqual(self.head()["message_count"], before["message_count"])
            self.assertNotIn("Item", self.table.get_item(Key={"document_key": document_identity("cp-1")[0],
                "entity_key": "MESSAGE#" + payload["message_id"]}, ConsistentRead=True))
            visible = [entry["message"] for entry in self.snapshot()["entries"]
                if entry["kind"] == "message" and entry["thread_id"] == root["thread_id"]]
            self.assertEqual(len(visible), 1)
            self.assertEqual(visible[0]["originalText"], "")
            self.assertIn("deletedAtUtc", visible[0])

    def test_lost_import_response_recovers_after_owner_change_using_current_read_access(self):
        self.workspace()
        key = {"entity_id": "cloud_project#team-project"}
        for reply in (False, True):
            self.repo._table.update_item(Key=key, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "owner"})
            payload = self.reply(self.seed(project="team-project")[0]) if reply else import_payload()
            before = self.head("team-project").get("revision", 0)
            write, fired = self.api.client.transact_write_items, False
            def lose(**kwargs):
                nonlocal fired
                result = write(**kwargs)
                if not fired:
                    fired = True
                    self.repo._table.update_item(Key=key, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "recipient"})
                    raise integration.botocore.exceptions.BotoCoreError()
                return result
            with mock.patch.object(self.api.client, "transact_write_items", side_effect=lose):
                response = self.post(payload, project="team-project")
            self.assertEqual(response[0], 200, response)
            self.assertEqual(response[1]["entries"][1]["message"]["importedBy"], "owner")
            self.assertEqual(self.post(payload, project="team-project"), response)
            self.assertEqual(self.head("team-project")["revision"], before + 1)
            self.assertFalse(self.snapshot(project="team-project")["capabilities"]["canImportComments"])
            self.assertEqual(self.post(import_payload(), project="team-project")[0], 403)

    def test_current_membership_and_project_existence_are_checked_at_import_commit(self):
        self.workspace(education=True)
        membership = self.repo._table.get_item(Key={"entity_id": "membership#org-1:recipient"}, ConsistentRead=True)["Item"]
        self.repo._table.put_item(Item={**membership, "entity_id": "membership#org-1:owner", "user_id": "owner", "role": "owner"})
        for reply in (False, True):
            root, _ = self.seed(project="team-project")
            payload = self.reply(root) if reply else import_payload()
            before = self.head("team-project")
            with self.race(lambda: self.repo._table.update_item(Key={"entity_id": "membership#org-1:owner"},
                    UpdateExpression="SET access_expires_at=:x", ExpressionAttributeValues={":x": "2000-01-01T00:00:00Z"})):
                self.assertEqual(self.post(payload, project="team-project")[0], 403)
            self.assertEqual(self.head("team-project"), before)
            self.repo._table.put_item(Item={**membership, "entity_id": "membership#org-1:owner", "user_id": "owner", "role": "owner"})
        root, _ = self.seed()
        before = self.head()
        with self.race(lambda: self.repo._table.delete_item(Key={"entity_id": "cloud_project#cp-1"})):
            self.assertEqual(self.post(self.reply(root))[0], 404)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.post(root)[0], 404)

    def test_owner_change_at_commit_removes_import_right_even_when_workspace_read_remains(self):
        self.workspace()
        for reply in (False, True):
            root, _ = self.seed(project="team-project")
            payload = self.reply(root) if reply else import_payload()
            before = self.head("team-project")
            key = {"entity_id": "cloud_project#team-project"}
            with self.race(lambda: self.repo._table.update_item(Key=key, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "recipient"})):
                result = self.post(payload, project="team-project")
            self.assertEqual((result[0], result[1].get("code")), (403, "COMMENT_IMPORT_DENIED"))
            page = self.snapshot(project="team-project")
            self.assertTrue(page["capabilities"]["canModerateComments"])
            self.assertFalse(page["capabilities"]["canImportComments"])
            self.assertEqual(self.head("team-project"), before)
            self.repo._table.update_item(Key=key, UpdateExpression="SET user_id=:u", ExpressionAttributeValues={":u": "owner"})

    def test_import_reply_racing_resolution_or_reopen_preserves_the_current_thread_state(self):
        root, _ = self.seed()
        for version, resolved in ((1, True), (2, False)):
            with self.race(lambda: self.post(resolution_payload(root["thread_id"], version, resolved))):
                result = self.post(self.reply(root))
            self.assertEqual(result[0], 200, result)
            thread = result[1]["entries"][0]["thread"]
            self.assertEqual((thread["version"], thread["status"]), (version + 1, "resolved" if resolved else "open"))
            if resolved:
                self.assertEqual(thread["resolutionProvenance"], "serverVerified")
            else:
                self.assertNotIn("resolutionProvenance", thread)

    def test_account_and_session_revocation_at_import_commit_prevent_partial_history(self):
        for account in (False, True):
            for reply in (False, True):
                root, _ = self.seed()
                payload = self.reply(root) if reply else import_payload()
                table = self.accounts._auth_accounts if account else self.accounts._auth_sessions
                key = {"user_id": "owner"} if account else {"session_id": "owner"}
                saved = table.get_item(Key=key, ConsistentRead=True)["Item"]
                before = self.head()
                def revoke():
                    if account:
                        table.update_item(Key=key, UpdateExpression="SET #s=:s", ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "disabled"})
                    else:
                        table.delete_item(Key=key)
                with self.race(revoke):
                    self.assertEqual(self.post(payload)[0], 401)
                self.assertEqual(self.head(), before)
                self.assertEqual(self.post(root)[0], 401)
                table.put_item(Item=saved)

    def test_cross_frozen_imports_use_one_document_and_require_actual_member(self):
        self.repo._table.update_item(Key={"entity_id": "cloud_project_group#cp-1"}, UpdateExpression="SET family_version=:v", ExpressionAttributeValues={":v": 1})
        original = self.repo.get_cloud_project("cp-1")
        self.repo._table.put_item(Item={**original, "entity_id": "cloud_project#frozen", "project_id": "frozen", "member_kind": "frozen"})
        root, created = self.seed(project="frozen")
        reply = self.reply(root)
        response = self.post(reply)
        self.assertEqual(response[0], 200, response)
        self.assertEqual(response[1]["acknowledgement"]["document_id"], created["acknowledgement"]["document_id"])
        before = self.head()
        with self.race(lambda: self.repo._table.delete_item(Key={"entity_id": "cloud_project#frozen"})):
            self.assertEqual(self.post(self.reply(root))[0], 404)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.post(reply)[0], 404)

    def test_import_capacity_and_stale_cursors_fail_without_partial_entities(self):
        root, _ = self.seed()
        cursor = self.request(query={"limit": "1"})[1]["next_cursor"]
        self.assertEqual(self.post(self.reply(root))[0], 200)
        self.assertEqual(self.request(query={"limit": "1", "cursor": cursor})[0], 409)
        key = {"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"}
        for field, maximum, payload in (("thread_count", 1000, import_payload()),
                ("message_count", 10000, self.reply(root)), ("logical_bytes", DOCUMENT_BYTES, self.reply(root))):
            saved = self.head()
            self.table.update_item(Key=key, UpdateExpression="SET #f=:v", ExpressionAttributeNames={"#f": field}, ExpressionAttributeValues={":v": maximum})
            before = self.rows()
            result = self.post(payload)
            self.assertEqual(result[1]["code"], "COMMENTS_CAPACITY_REACHED")
            self.assertEqual(sorted(self.rows(), key=lambda row: row["entity_key"]), sorted(before, key=lambda row: row["entity_key"]))
            self.table.put_item(Item=saved)

    def test_import_cannot_turn_authenticated_link_view_into_ownership(self):
        links_module = importlib.import_module("common.cloud_project_links")
        for patch in (mock.patch.object(self.handler.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", True),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME", "/fixture/share-key"),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_PUBLIC_API_BASE_URL", "https://app.test/dev"),
                mock.patch.object(links_module, "get_parameter_string", return_value="isolated-comments-link-key-at-least-32-bytes")):
            patch.start()
            self.addCleanup(patch.stop)
        links = self.sharing_fixture.sharing.links()
        links.change("owner", "owner", "cp-1", {"operation_id": "import-link", "expected_link_version": links.settings("owner", "cp-1")["link_version"],
            "general_access": "anyone", "enabled": True})
        token = links_module.token_for(self.repo.get_cloud_project_group("cp-1")["share_link_id"])
        root, _ = self.seed()
        for payload in (import_payload(), self.reply(root)):
            self.assertEqual(self.post(payload, actor="recipient", token=token)[0], 403)
        self.assertFalse(self.snapshot(actor="recipient", token=token)["capabilities"]["canImportComments"])

    def test_normal_post_after_import_is_verified_and_imported_author_stays_historical(self):
        root, _ = self.seed()
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        messages = [entry["message"] for entry in self.snapshot()["entries"][1:]]
        self.assertEqual([message["provenance"] for message in messages], ["imported", "serverVerified"])
        self.assertEqual(messages[0]["authorDisplaySnapshot"]["displayName"], "민수")
