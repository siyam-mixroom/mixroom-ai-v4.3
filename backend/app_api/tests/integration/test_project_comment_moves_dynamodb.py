"""Moving attachments preserves history and uses existing message permissions."""
import copy
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_project_comment_threads_dynamodb as threads

integration = threads.integration
if integration.ENDPOINT:
    from common.project_comments_contract import DOCUMENT_BYTES, encoded
    from test_project_comments import import_payload, message_change_payload, move_payload, reply_payload


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class ProjectCommentMovesDynamoDBTests(unittest.TestCase):
    setUp = threads.ProjectCommentThreadsDynamoDBTests.setUp
    request = threads.ProjectCommentThreadsDynamoDBTests.request
    post = threads.ProjectCommentThreadsDynamoDBTests.post
    head = threads.ProjectCommentThreadsDynamoDBTests.head
    rows = threads.ProjectCommentThreadsDynamoDBTests.rows
    source_rows = threads.ProjectCommentThreadsDynamoDBTests.source_rows
    race = threads.ProjectCommentThreadsDynamoDBTests.race
    root = threads.ProjectCommentThreadsDynamoDBTests.root
    parent = threads.ProjectCommentThreadsDynamoDBTests.parent

    def test_move_preserves_historical_context_updates_version_and_storage_accounting(self):
        root = self.root()
        before, sources = self.head(), self.source_rows()
        original = json.loads(self.parent(root["thread_id"])["data_json"])
        payload = move_payload(root["thread_id"])
        code, result = self.post(payload)
        self.assertEqual(code, 200, result)
        moved = result["entries"][0]["thread"]
        self.assertEqual(moved["locationAnchor"], payload["location_anchor"])
        self.assertEqual(moved["anchor"], root["anchor"])
        self.assertEqual(moved["creationContext"], root["creation_context"])
        self.assertEqual(moved["version"], 2)
        self.assertEqual(self.head()["logical_bytes"] - before["logical_bytes"], len(encoded(moved)) - len(encoded(original)))
        self.assertEqual(self.head()["message_count"], before["message_count"])
        self.assertEqual(self.source_rows(), sources)
        code, page = self.request()
        self.assertEqual(code, 200, page)
        self.assertTrue(page["capabilities"]["canMoveThread"])
        self.assertIn("move_thread", page["capabilities"]["operations"])
        self.assertEqual(page["entries"][0]["thread"], moved)

    def test_only_live_root_author_can_move_including_viewers_but_not_moderators(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        before = self.head()
        self.assertEqual(self.post(move_payload(root["thread_id"]))[0], 403)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.post(move_payload(root["thread_id"]), actor="recipient")[0], 200)
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        deleted = message_change_payload(root["thread_id"], root["message_id"], delete=True)
        self.assertEqual(self.post(deleted, actor="recipient")[0], 200)
        before = self.head()
        code, error = self.post(move_payload(root["thread_id"], 2), actor="recipient")
        self.assertEqual((code, error["code"]), (409, "COMMENT_MESSAGE_DELETED"))
        self.assertEqual(self.head(), before)

    def test_move_retries_recover_receipt_and_return_current_attachment(self):
        root = self.root()
        payload, write = move_payload(root["thread_id"]), self.api.client.transact_write_items
        first = True
        def lose(**kwargs):
            nonlocal first
            result = write(**kwargs)
            if first:
                first = False
                raise integration.botocore.exceptions.BotoCoreError()
            return result
        with mock.patch.object(self.api.client, "transact_write_items", side_effect=lose):
            code, result = self.post(payload)
        self.assertEqual(code, 200, result)
        self.assertEqual(self.post(payload), (code, result))
        self.assertEqual(self.post({**payload, "location_anchor": root["anchor"]})[0], 409)
        self.assertEqual(self.post(move_payload(root["thread_id"]))[0], 409)
        self.assertEqual(self.post(move_payload(root["thread_id"], 2, location_anchor=root["anchor"]))[0], 200)
        replay = self.post(payload)
        self.assertEqual(replay[1]["acknowledgement"], result["acknowledgement"])
        self.assertEqual(replay[1]["entries"][0]["thread"]["locationAnchor"], root["anchor"])
        self.assertEqual(self.head()["revision"], 3)

    def test_concurrent_moves_with_same_version_commit_only_once(self):
        root = self.root()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.post, [move_payload(root["thread_id"]) for _ in range(2)]))
        self.assertEqual(sorted(code for code, _ in results), [200, 409], results)
        self.assertEqual(self.head()["revision"], 2)

    def test_root_deletion_and_revoked_access_at_commit_prevent_move(self):
        self.sharing_fixture.invite(role="viewer")
        root = self.root(actor="recipient")
        self.assertEqual(self.post(reply_payload(root["thread_id"]))[0], 200)
        write, fired = self.api.client.transact_write_items, False
        def delete_then_move(**kwargs):
            nonlocal fired
            if not fired:
                fired = True
                payload = message_change_payload(root["thread_id"], root["message_id"], delete=True)
                self.assertEqual(self.post(payload, actor="recipient")[0], 200)
            return write(**kwargs)
        with mock.patch.object(self.api.client, "transact_write_items", side_effect=delete_then_move):
            code, error = self.post(move_payload(root["thread_id"]), actor="recipient")
        self.assertEqual((code, error["code"]), (409, "COMMENT_MESSAGE_DELETED"))
        root = self.root(actor="recipient")
        before = self.head()
        with self.race(self.sharing_fixture.remove):
            self.assertEqual(self.post(move_payload(root["thread_id"]), actor="recipient")[0], 403)
        self.assertEqual(self.head(), before)

    def test_imported_own_comment_can_move_without_rewriting_historical_authorship(self):
        for author in ("owner", "account:owner"):
            payload = import_payload()
            payload["source_document_id"] = payload["thread_id"]
            payload["historical_message"]["authorRef"] = author
            payload["historical_thread"]["locationAnchor"] = move_payload(payload["thread_id"])["location_anchor"]
            code, imported = self.post(payload)
            self.assertEqual(code, 200, imported)
            thread = imported["entries"][0]["thread"]
            original_message = imported["entries"][1]["message"]
            self.assertEqual(thread["locationAnchor"], payload["historical_thread"]["locationAnchor"])
            move = move_payload(payload["thread_id"], location_anchor={"type": "timeline", "timeUs": 9000000})
            code, moved = self.post(move)
            self.assertEqual(code, 200, moved)
            self.assertEqual(moved["entries"][0]["thread"]["locationAnchor"], move["location_anchor"])
            self.assertEqual(moved["entries"][0]["thread"]["anchor"], payload["anchor"])
            self.assertEqual(self.post(move), (code, moved))
            read_code, page = self.request()
            self.assertEqual(read_code, 200, page)
            message = next(e["message"] for e in page["entries"]
                           if e.get("kind") == "message" and e.get("thread_id") == payload["thread_id"])
            self.assertEqual(message, original_message)

    def test_imported_other_author_cannot_be_moved_by_importer_or_moderator(self):
        self.sharing_fixture.invite(role="viewer")
        payload = import_payload()
        payload["historical_message"]["authorRef"] = "account:recipient"
        code, imported = self.post(payload)
        self.assertEqual(code, 200, imported)
        before = self.head()
        self.assertEqual(self.post(move_payload(payload["thread_id"]))[0], 403)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.post(move_payload(payload["thread_id"]), actor="recipient")[0], 200)

    def test_capacity_rejection_leaves_history_and_counters_unchanged(self):
        root = self.root()
        head = self.head()
        self.table.update_item(Key={"document_key": head["document_key"], "entity_key": "HEAD"},
            UpdateExpression="SET logical_bytes=:b", ExpressionAttributeValues={":b": DOCUMENT_BYTES})
        before = copy.deepcopy(self.rows())
        payload = move_payload(root["thread_id"], location_anchor={"type": "timeline", "timeUs": 2500000, "laneRef": "long-lane"})
        code, error = self.post(payload)
        self.assertEqual((code, error["code"]), (409, "COMMENTS_CAPACITY_REACHED"))
        self.assertEqual(self.rows(), before)
