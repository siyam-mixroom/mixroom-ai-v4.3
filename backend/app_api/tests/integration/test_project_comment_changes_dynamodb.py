"""Author edits and moderated tombstones through actual HTTP/DynamoDB transactions."""
import importlib
import json
import os
from pathlib import Path
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock
from uuid import uuid4

import test_project_comment_threads_dynamodb as threads

foundation, integration = threads.foundation, threads.integration
if integration.ENDPOINT:
    from test_project_comments import (create_payload, reply_payload, resolution_payload,
        message_change_payload, thread_delete_payload)
    from common.project_comments_contract import DOCUMENT_BYTES, document_identity, encoded


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class ProjectCommentChangesDynamoDBTests(unittest.TestCase):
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

    def change(self, root, *, version=1, delete=False, **kwargs):
        return self.post(message_change_payload(root["thread_id"], root["message_id"], version, delete=delete), **kwargs)

    def message(self, root):
        partition = document_identity("cp-1")[0]
        guard = self.table.get_item(Key={"document_key": partition, "entity_key": "MESSAGE#" + root["message_id"]},
            ConsistentRead=True)["Item"]
        return self.table.get_item(Key={"document_key": partition,
            "entity_key": guard.get("message_key", "THREAD#" + root["thread_id"] + "#1#" + root["message_id"])},
            ConsistentRead=True)["Item"]

    def export(self, name):
        output = os.environ.get("PRO11_COMMENT_CHANGE_CONTRACT_OUTPUT")
        if output:
            Path(output, name).write_text(json.dumps(self.snapshot()))

    def test_viewer_edits_and_deletes_own_verified_root_without_music_or_thread_version_changes(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        before, original = self.source_rows(), json.loads(self.message(root)["data_json"])
        result = self.change(root, actor="recipient")
        self.assertEqual(result[0], 200, result)
        message = result[1]["entries"][1]["message"]
        self.assertEqual((message["version"], result[1]["acknowledgement"]["thread_version"]), (2, 1))
        self.assertIn("editedAtUtc", message)
        for key in ("authorRef", "provenance", "authorDisplaySnapshot", "createdAtUtc", "serverCreatedAtUtc", "originalLanguage"):
            self.assertEqual(message[key], original[key])
        deleted = self.change(root, version=2, delete=True, actor="recipient")
        self.assertEqual(deleted[0], 200, deleted)
        self.assertEqual(deleted[1]["entries"][1]["message"]["originalText"], "")
        self.assertEqual(json.loads(self.message(root)["data_json"])["originalText"], "")
        self.assertEqual((self.head()["thread_count"], self.head()["message_count"]), (1, 1))
        self.assertEqual(self.source_rows(), before)

    def test_others_including_moderator_cannot_edit_but_owner_can_delete(self):
        self.sharing_fixture.invite(role="editor")
        self.sharing_fixture.invite(operation="other-viewer", role="viewer", recipient="other")
        root = self.root(actor="recipient")
        before = self.rows()
        for actor in ("owner", "other"):
            self.assertEqual(self.change(root, actor=actor)[0], 403)
        self.assertEqual(self.change(root, actor="other", delete=True)[0], 403)
        self.assertEqual(self.rows(), before)
        self.assertEqual(self.change(root, delete=True)[0], 200)

    def test_workspace_moderation_uses_existing_active_roles_only(self):
        self.workspace()
        for role in ("member", "owner", "admin", "manager"):
            root = self.root(project="team-project")
            self.repo._table.update_item(Key={"entity_id": "membership#org-1:recipient"}, UpdateExpression="SET #r=:r",
                ExpressionAttributeNames={"#r": "role"}, ExpressionAttributeValues={":r": role})
            self.assertEqual(self.change(root, project="team-project", actor="recipient")[0], 403)
            expected = 403 if role == "member" else 200
            self.assertEqual(self.change(root, delete=True, project="team-project", actor="recipient")[0], expected)
            whole = self.root(project="team-project")
            self.assertEqual(self.post(thread_delete_payload(whole["thread_id"]), project="team-project", actor="recipient")[0], expected)

    def test_imported_attribution_does_not_grant_edit_or_own_delete(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        record = self.message(root)
        message = json.loads(record["data_json"])
        message["provenance"] = "imported"
        self.table.put_item(Item={**record, "data_json": json.dumps(message)})
        self.assertEqual(self.change(root, actor="recipient")[0], 403)
        self.assertEqual(self.change(root, actor="recipient", delete=True)[0], 403)
        self.assertEqual(self.change(root, delete=True)[0], 200)

    def test_reply_lookup_and_legacy_root_guard_remain_compatible(self):
        root = self.root()
        reply = reply_payload(root["thread_id"])
        self.assertEqual(self.post(reply)[0], 200)
        self.assertEqual(self.change(reply)[0], 200)
        self.assertEqual(self.change(reply, version=2, delete=True)[0], 200)
        self.table.update_item(Key={"document_key": document_identity("cp-1")[0], "entity_key": "MESSAGE#" + root["message_id"]},
            UpdateExpression="REMOVE message_key")
        self.assertEqual(self.change(root)[0], 200)

    def test_pre_reserve_rows_and_original_receipts_remain_mutable_and_redacted(self):
        root = self.root()
        partition, reserve = document_identity("cp-1")[0], 0
        for row in self.rows():
            if row.get("kind") in {"thread", "message"}:
                reserve += int(row.pop("deletion_reserve"))
            if row.get("kind") == "message_identity":
                row.pop("message_key")
            if row.get("kind") == "operation":
                row.pop("entry_keys")
            self.table.put_item(Item=row)
        self.table.update_item(Key={"document_key": partition, "entity_key": "HEAD"},
            UpdateExpression="SET logical_bytes=:b", ExpressionAttributeValues={":b": self.head()["logical_bytes"] - reserve})
        self.assertEqual(self.change(root)[0], 200)
        self.assertEqual(self.change(root, version=2, delete=True)[0], 200)
        replay = self.post(root)
        self.assertEqual(replay[0], 200, replay)
        self.assertEqual(replay[1]["entries"][1]["message"]["originalText"], "")

    def test_wrong_thread_missing_message_and_broken_pointer_fail_without_writes(self):
        root, other = self.root(), self.root()
        before = self.head()
        for payload in (message_change_payload(root["thread_id"], str(uuid4())),
                message_change_payload(other["thread_id"], root["message_id"])):
            self.assertEqual(self.post(payload)[0], 404)
        guard = {"document_key": document_identity("cp-1")[0], "entity_key": "MESSAGE#" + root["message_id"]}
        self.table.update_item(Key=guard, UpdateExpression="SET message_key=:k", ExpressionAttributeValues={":k": "HEAD"})
        self.assertEqual(self.change(root)[0], 503)
        self.assertEqual(self.head(), before)

    def test_message_versions_conflict_independently_of_replies_and_resolution(self):
        root = self.root()
        with self.race(lambda: self.post(reply_payload(root["thread_id"]))):
            edited = self.change(root)
        self.assertEqual(edited[0], 200, edited)
        self.assertEqual(self.post(resolution_payload(root["thread_id"]))[0], 200)
        self.assertEqual(self.change(root, version=2)[0], 200)
        before = self.head()
        self.assertEqual(self.change(root, version=2, delete=True)[0], 409)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.change(root, version=3, delete=True)[0], 200)
        self.assertEqual(self.change(root, version=4)[0], 409)

    def test_two_competing_edits_have_one_winner_and_no_lost_update(self):
        root = self.root()
        original, barrier, local = self.api._existing_message, threading.Barrier(2), threading.local()
        def simultaneous(*args):
            result = original(*args)
            if not getattr(local, "arrived", False):
                local.arrived = True
                barrier.wait(timeout=10)
            return result
        payloads = [message_change_payload(root["thread_id"], root["message_id"], text=text) for text in ("first", "second")]
        with mock.patch.object(self.api, "_existing_message", side_effect=simultaneous), ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.post, payloads))
        self.assertEqual(sorted(code for code, _ in results), [200, 409], results)
        winner = next(body for code, body in results if code == 200)
        self.assertEqual(json.loads(self.message(root)["data_json"]), winner["entries"][1]["message"])
        self.assertEqual(self.head()["revision"], 2)

    def test_independent_message_edits_merge_and_reply_is_not_a_thread_delete_conflict(self):
        root = self.root()
        reply = reply_payload(root["thread_id"])
        self.assertEqual(self.post(reply)[0], 200)
        with self.race(lambda: self.change(reply)):
            edited = self.change(root)
        self.assertEqual(edited[0], 200, edited)
        self.assertEqual(json.loads(self.message(reply)["data_json"])["version"], 2)
        with self.race(lambda: self.post(reply_payload(root["thread_id"]))):
            deleted = self.post(thread_delete_payload(root["thread_id"]))
        self.assertEqual(deleted[0], 200, deleted)
        self.assertEqual(deleted[1]["acknowledgement"]["thread_version"], 2)

    def test_delete_root_preserves_replies_and_anchor_and_last_message_tombstones_the_thread(self):
        root = self.root()
        reply = reply_payload(root["thread_id"])
        self.assertEqual(self.post(reply)[0], 200)
        self.assertEqual(self.change(root, delete=True)[0], 200)
        page = self.snapshot()
        self.assertNotIn("deletedAtUtc", page["entries"][0]["thread"])
        self.assertEqual(page["entries"][0]["thread"]["anchor"], root["anchor"])
        self.assertEqual([entry["message"]["originalText"] for entry in page["entries"][1:]], ["", reply["text"]])
        self.export("root-deleted.json")
        self.assertEqual(self.change(reply, delete=True)[0], 200)
        self.assertTrue(all(entry["message"].get("deletedAtUtc") for entry in self.snapshot()["entries"][1:]))
        self.assertIn("deletedAtUtc", self.parent(root["thread_id"])["data_json"])
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 409)

    def test_thread_deletion_is_moderator_only_and_blocks_all_fresh_mutations(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        reply = reply_payload(root["thread_id"])
        self.assertEqual(self.post(reply, actor="recipient")[0], 200)
        self.assertEqual(self.post(thread_delete_payload(root["thread_id"]), actor="recipient")[0], 403)
        result = self.post(thread_delete_payload(root["thread_id"]))
        self.assertEqual(result[0], 200, result)
        self.assertEqual(len(result[1]["entries"]), 1)
        self.export("thread-deleted.json")
        for payload in (reply_payload(root["thread_id"]), resolution_payload(root["thread_id"], 2),
                message_change_payload(root["thread_id"], root["message_id"]),
                message_change_payload(root["thread_id"], reply["message_id"], delete=True),
                thread_delete_payload(root["thread_id"], 2)):
            self.assertEqual(self.post(payload)[0], 409)
        for payload in (root, reply):
            replay = self.post(payload, actor="recipient")
            self.assertEqual(replay[0], 200, replay)
            self.assertEqual(replay[1]["entries"][1]["message"]["originalText"], "")
            self.assertIn("deletedAtUtc", replay[1]["entries"][1]["message"])

    def test_deletion_wins_over_inflight_edit_reply_and_resolution(self):
        for operation in ("edit", "reply", "resolve"):
            root = self.root()
            payload = {"edit": message_change_payload(root["thread_id"], root["message_id"]),
                "reply": reply_payload(root["thread_id"]), "resolve": resolution_payload(root["thread_id"])}[operation]
            with self.race(lambda: self.post(thread_delete_payload(root["thread_id"]))):
                result = self.post(payload)
            self.assertEqual((result[0], result[1].get("code")), (409, "COMMENT_THREAD_DELETED"))

    def test_edit_delete_and_thread_delete_recover_after_lost_response_without_second_mutation(self):
        root = self.root()
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        payloads = [message_change_payload(root["thread_id"], root["message_id"]),
            message_change_payload(root["thread_id"], root["message_id"], 2, delete=True), thread_delete_payload(root["thread_id"])]
        for payload in payloads:
            write, fired = self.api.client.transact_write_items, False
            def lose(**kwargs):
                nonlocal fired
                result = write(**kwargs)
                if not fired:
                    fired = True
                    raise integration.botocore.exceptions.BotoCoreError()
                return result
            before = self.head()["revision"]
            with mock.patch.object(self.api.client, "transact_write_items", side_effect=lose):
                result = self.post(payload)
            self.assertEqual(result[0], 200, result)
            self.assertEqual(self.post(payload), result)
            self.assertEqual(self.head()["revision"], before + 1)
            self.assertEqual(self.post({**payload, "thread_id": str(uuid4())})[0], 409)

    def test_duplicate_commits_between_initial_receipt_and_target_reads_recover(self):
        for operation in ("edit", "delete_message", "delete_thread"):
            root, read, winner = self.root(), self.api._read, []
            payload = thread_delete_payload(root["thread_id"]) if operation == "delete_thread" else message_change_payload(
                root["thread_id"], root["message_id"], delete=operation == "delete_message")
            def interleave(partition, key):
                if key == "THREAD#" + root["thread_id"] + "#0" and not winner:
                    winner.append(None)
                    winner[0] = self.post(payload)
                return read(partition, key)
            with mock.patch.object(self.api, "_read", side_effect=interleave):
                result = self.post(payload)
            self.assertEqual(result, winner[0])
            self.assertEqual(result[0], 200, result)

    def test_receipt_recovery_cannot_return_old_text_across_concurrent_deletion(self):
        root = self.root()
        read, fired = self.api._read, False
        def interleave(partition, key):
            nonlocal fired
            result = read(partition, key)
            if key == "THREAD#" + root["thread_id"] + "#0" and not fired:
                fired = True
                self.assertEqual(self.post(thread_delete_payload(root["thread_id"]))[0], 200)
            return result
        with mock.patch.object(self.api, "_read", side_effect=interleave):
            replay = self.post(root)
        self.assertEqual(replay[0], 200, replay)
        self.assertEqual(replay[1]["entries"][1]["message"]["originalText"], "")
        self.assertIn("deletedAtUtc", replay[1]["entries"][0]["thread"])

    def test_edit_and_message_delete_races_preserve_the_winner_and_require_current_version(self):
        for delete_first in (True, False):
            root = self.root()
            self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
            edit = message_change_payload(root["thread_id"], root["message_id"])
            delete = message_change_payload(root["thread_id"], root["message_id"], delete=True)
            winner, loser = (delete, edit) if delete_first else (edit, delete)
            committed, before = [], self.head()["revision"]
            with self.race(lambda: committed.append(self.post(winner))):
                response = self.post(loser)
            self.assertEqual(committed[0][0], 200, committed)
            self.assertEqual(response[0], 409, response)
            expected_code = "COMMENT_MESSAGE_DELETED" if delete_first else "COMMENT_VERSION_CONFLICT"
            self.assertEqual(response[1].get("code"), expected_code)
            current = json.loads(self.message(root)["data_json"])
            self.assertEqual(current, committed[0][1]["entries"][1]["message"])
            self.assertEqual((self.head()["revision"], current["version"]), (before + 1, 2))
            if not delete_first:
                self.assertEqual(self.change(root, version=2, delete=True)[0], 200)
            self.assertEqual(self.post(winner)[1]["entries"][1]["message"]["originalText"], "")

    def test_receipt_recovery_retries_when_message_changes_after_its_body_was_read(self):
        root = self.root()
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        edited = self.post(message_change_payload(root["thread_id"], root["message_id"]))
        self.assertEqual(edited[0], 200, edited)
        key = self.message(root)["entity_key"]
        read, fired = self.api._read, False
        def interleave(partition, entity):
            nonlocal fired
            record = read(partition, entity)
            if entity == key and not fired:
                fired = True
                self.assertEqual(self.change(root, version=2, delete=True)[0], 200)
            return record
        with mock.patch.object(self.api, "_read", side_effect=interleave):
            replay = self.post(root)
        self.assertEqual(replay[0], 200, replay)
        self.assertEqual(replay[1]["acknowledgement"]["revision"], 1)
        current = replay[1]["entries"][1]["message"]
        self.assertEqual((current["version"], current["originalText"]), (3, ""))
        self.assertIn("deletedAtUtc", current)
        self.assertNotIn("deletedAtUtc", replay[1]["entries"][0]["thread"])

    def test_old_edit_receipts_return_current_message_and_never_store_body_copies(self):
        root = self.root()
        edit = message_change_payload(root["thread_id"], root["message_id"])
        original = self.post(edit)
        self.assertEqual(original[0], 200)
        self.assertEqual(self.change(root, version=2, delete=True)[0], 200)
        replay = self.post(edit)
        self.assertEqual(replay[1]["acknowledgement"], original[1]["acknowledgement"])
        self.assertEqual(replay[1]["entries"][1]["message"]["originalText"], "")
        self.assertEqual(replay[1]["entries"][1]["message"]["version"], 3)
        for row in self.rows():
            if row.get("kind") == "operation":
                self.assertNotIn("originalText", encoded(row).decode())
                self.assertNotIn("text", row)

    def test_moderator_demotion_and_membership_expiry_at_commit_remove_deletion_rights(self):
        self.workspace(education=True)
        key = {"entity_id": "membership#org-1:recipient"}
        membership = self.repo._table.get_item(Key=key, ConsistentRead=True)["Item"]
        self.repo._table.put_item(Item={**membership, "entity_id": "membership#org-1:owner", "user_id": "owner", "role": "owner"})
        for expired in (False, True):
            for thread_delete in (False, True):
                self.repo._table.update_item(Key=key, UpdateExpression="SET #r=:r, access_expires_at=:x",
                    ExpressionAttributeNames={"#r": "role"}, ExpressionAttributeValues={":r": "admin", ":x": "2099-01-01T00:00:00Z"})
                root = self.root(project="team-project")
                record = self.repo._table.get_item(Key=key, ConsistentRead=True)["Item"]
                payload = thread_delete_payload(root["thread_id"]) if thread_delete else message_change_payload(
                    root["thread_id"], root["message_id"], delete=True)
                before = self.head("team-project")
                def revoke():
                    self.repo._table.put_item(Item={**record, "role": "student",
                        **({"access_expires_at": "2000-01-01T00:00:00Z"} if expired else {})})
                with self.race(revoke):
                    self.assertEqual(self.post(payload, project="team-project", actor="recipient")[0], 403)
                self.assertEqual(self.head("team-project"), before)

    def test_access_revocation_blocks_new_operations_and_old_receipts(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        edit = message_change_payload(root["thread_id"], root["message_id"])
        self.assertEqual(self.post(edit, actor="recipient")[0], 200)
        with self.race(lambda: self.sharing_fixture.remove()):
            self.assertEqual(self.change(root, version=2, delete=True, actor="recipient")[0], 403)
        for payload in (root, edit):
            self.assertEqual(self.post(payload, actor="recipient")[0], 403)

    def test_actual_frozen_member_must_remain_accessible_for_changes_and_receipts(self):
        self.repo._table.update_item(Key={"entity_id": "cloud_project_group#cp-1"}, UpdateExpression="SET family_version=:v", ExpressionAttributeValues={":v": 1})
        project = self.repo.get_cloud_project("cp-1")
        self.repo._table.put_item(Item={**project, "entity_id": "cloud_project#frozen", "project_id": "frozen", "member_kind": "frozen"})
        root = self.root(project="frozen")
        edit = message_change_payload(root["thread_id"], root["message_id"])
        self.assertEqual(self.post(edit)[0], 200)
        with self.race(lambda: self.repo._table.delete_item(Key={"entity_id": "cloud_project#frozen"})):
            self.assertEqual(self.change(root, version=2, delete=True)[0], 404)
        self.assertEqual(self.post(edit)[0], 404)

    def test_authenticated_link_viewer_can_change_own_message_until_link_reset(self):
        links_module = importlib.import_module("common.cloud_project_links")
        for patch in (mock.patch.object(self.handler.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", True),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME", "/fixture/share-key"),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_PUBLIC_API_BASE_URL", "https://app.test/dev"),
                mock.patch.object(links_module, "get_parameter_string", return_value="isolated-comments-link-key-at-least-32-bytes")):
            patch.start()
            self.addCleanup(patch.stop)
        links = self.sharing_fixture.sharing.links()
        result = self.sharing_fixture.request("PATCH", "/v1/cloud-projects/groups/cp-1/link",
            {"operation_id": "comment-change-link", "enabled": True, "general_access": "anyone",
             "expected_link_version": links.settings("owner", "cp-1")["link_version"]})
        self.assertEqual(result[0], 200, result)
        token = links_module.token_for(self.repo.get_cloud_project_group("cp-1")["share_link_id"])
        root = self.root(actor="recipient", token=token)
        edit = message_change_payload(root["thread_id"], root["message_id"])
        self.assertEqual(self.post(edit, actor="recipient", token=token)[0], 200)
        self.assertEqual(self.post(thread_delete_payload(root["thread_id"]), actor="recipient", token=token)[0], 403)
        with self.race(lambda: self.sharing_fixture.request("POST", "/v1/cloud-projects/groups/cp-1/link/reset",
                {"operation_id": "comment-change-reset", "expected_link_version": links.settings("owner", "cp-1")["link_version"]})):
            self.assertEqual(self.change(root, version=2, delete=True, actor="recipient", token=token)[0], 403)
        self.assertEqual(self.post(edit, actor="recipient", token=token)[0], 403)

    def test_resolution_racing_thread_delete_requires_current_thread_version(self):
        root = self.root()
        with self.race(lambda: self.post(resolution_payload(root["thread_id"]))):
            result = self.post(thread_delete_payload(root["thread_id"]))
        self.assertEqual((result[0], result[1].get("code")), (409, "COMMENT_VERSION_CONFLICT"))
        deleted = self.post(thread_delete_payload(root["thread_id"], 2))
        self.assertEqual(deleted[0], 200, deleted)
        self.assertEqual(deleted[1]["entries"][0]["thread"]["status"], "resolved")
        self.assertEqual(deleted[1]["acknowledgement"]["thread_version"], 3)

    def test_edit_response_redacts_an_unavailable_profile_without_rewriting_saved_attribution(self):
        root = self.root()
        self.accounts._users.delete_item(Key={"user_id": "owner"})
        result = self.change(root)
        self.assertEqual(result[0], 200, result)
        self.assertEqual(result[1]["entries"][1]["message"]["authorDisplaySnapshot"], {"displayName": "Deleted member"})

    def test_deletion_remains_available_at_byte_and_entity_caps_while_growing_edit_is_rejected(self):
        root = create_payload(text="x")
        self.assertEqual(self.post(root)[0], 200)
        whole = self.root()
        key = {"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"}
        self.table.update_item(Key=key, UpdateExpression="SET logical_bytes=:b, thread_count=:t, message_count=:m",
            ExpressionAttributeValues={":b": DOCUMENT_BYTES, ":t": 1000, ":m": 10000})
        before = self.head()
        self.assertEqual(self.change(root)[0], 409)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.change(root, delete=True)[0], 200)
        self.assertIn("deletedAtUtc", self.parent(root["thread_id"])["data_json"])
        self.assertEqual(self.post(thread_delete_payload(whole["thread_id"]))[0], 200)
        self.assertLessEqual(self.head()["logical_bytes"], DOCUMENT_BYTES)

    def test_empty_thread_detection_paginates_and_concurrent_last_deletions_do_not_revive_it(self):
        root = self.root()
        reply = reply_payload(root["thread_id"])
        self.assertEqual(self.post(reply)[0], 200)
        query = self.table.query
        with mock.patch.object(self.table, "query", side_effect=lambda **kwargs: query(**{**kwargs, "Limit": 1})):
            with self.race(lambda: self.change(reply, delete=True)):
                result = self.change(root, delete=True)
        self.assertEqual(result[0], 200, result)
        self.assertEqual(result[1]["entries"][0]["thread"]["version"], 2)
        self.assertIn("deletedAtUtc", result[1]["entries"][0]["thread"])
        self.assertTrue(all(entry["message"]["originalText"] == "" for entry in self.snapshot()["entries"][1:]))

    def test_reply_committing_during_last_message_deletion_keeps_thread_and_new_reply(self):
        root = self.root()
        reply = reply_payload(root["thread_id"])
        with self.race(lambda: self.post(reply)):
            result = self.change(root, delete=True)
        self.assertEqual(result[0], 200, result)
        self.assertNotIn("deletedAtUtc", result[1]["entries"][0]["thread"])
        self.assertEqual(result[1]["acknowledgement"]["thread_version"], 1)
        self.assertEqual(self.snapshot()["entries"][2]["message"]["originalText"], reply["text"])

    def test_edited_and_deleted_snapshots_parse_in_portable_model_and_invalidate_old_cursors(self):
        root = self.root()
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        cursor = self.request(query={"limit": "1"})[1]["next_cursor"]
        edit = message_change_payload(root["thread_id"], root["message_id"], text="Clearer drums, please. 🎵", original_language="en")
        self.assertEqual(self.post(edit)[0], 200)
        self.export("edited.json")
        self.assertEqual(self.request(query={"limit": "1", "cursor": cursor})[0], 409)
        self.assertEqual(self.change(root, version=2, delete=True)[0], 200)
        self.export("message-deleted.json")
        self.assertEqual(self.post(thread_delete_payload(root["thread_id"]))[0], 200)
        self.export("all-deleted.json")
