"""Comment HTTP, authorization and cross-table transactions on DynamoDB Local."""
import copy
from datetime import datetime, timezone
import importlib
import json
import os
import threading
from pathlib import Path
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock
from uuid import uuid4

import test_cloud_upload_dynamodb as integration
import test_cloud_editor_sharing_dynamodb as shared

if integration.ENDPOINT:
    from test_project_comments import create_payload
    from test_cloud_project_permissions import project_record
    from common.project_comments_contract import document_identity
    from common.cloud_project_comments import CloudProjectComments
    from common.project_comments_contract import CommentError
    from common.cloud_project_permissions import resolve_cloud_project_group_access


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class ProjectCommentsDynamoDBTests(unittest.TestCase):
    def setUp(self):
        self.sharing_fixture = shared.EditorSharingDynamoDBTests()
        self.sharing_fixture.setUp()
        self.addCleanup(self.sharing_fixture.doCleanups)
        self.repo, self.accounts = self.sharing_fixture.repo, self.sharing_fixture.accounts
        # The upload unit fixture installs list stubs; exercise real workspace reads here.
        self.repo.__dict__.pop("list_memberships", None)
        self.repo.__dict__.pop("_list_by_index", None)
        self.resource = integration.boto3.resource("dynamodb", endpoint_url=integration.ENDPOINT, region_name="us-east-1",
            aws_access_key_id="localtest", aws_secret_access_key="localtest")
        self.table = self.resource.create_table(TableName="project-comments-test-" + uuid4().hex,
            KeySchema=[{"AttributeName": "document_key", "KeyType": "HASH"}, {"AttributeName": "entity_key", "KeyType": "RANGE"}],
            AttributeDefinitions=[{"AttributeName": "document_key", "AttributeType": "S"},
                {"AttributeName": "entity_key", "AttributeType": "S"}], BillingMode="PAY_PER_REQUEST")
        self.addCleanup(self.table.delete)
        self.api = CloudProjectComments(self.repo, self.accounts, table=self.table)
        self.handler = importlib.import_module("src.handlers.api_project_comments")
        for patch in (mock.patch.object(self.handler, "repo", self.repo), mock.patch.object(self.handler, "accounts", self.accounts),
                mock.patch.object(self.handler, "CloudProjectComments", return_value=self.api),
                mock.patch.object(self.handler, "rate_limiter", None),
                mock.patch.object(self.handler.config, "CLOUD_PROJECT_COMMENTS_ENABLED", True)):
            patch.start()
            self.addCleanup(patch.stop)

    def request(self, method="GET", project="cp-1", actor="owner", payload=None, query=None, token=None):
        result = self.handler.handler({"httpMethod": method,
            "path": f"/v1/cloud-projects/{project}/comments" + ("/operations" if method == "POST" else ""),
            "headers": {"Authorization": self.sharing_fixture.bearer_for(actor),
                **({"X-Mixroom-Share-Token": token} if token else {})},
            "body": json.dumps(payload) if payload is not None else None, "queryStringParameters": query}, None)
        return result["statusCode"], json.loads(result["body"])

    def post(self, payload=None, **kwargs):
        return self.request("POST", payload=payload or create_payload(), **kwargs)

    def rows(self):
        return self.table.scan(ConsistentRead=True)["Items"]

    def source_rows(self):
        return {row["entity_id"]: row for row in self.repo._table.scan(ConsistentRead=True)["Items"]}

    def head(self, project="cp-1"):
        return self.table.get_item(Key={"document_key": document_identity(project)[0], "entity_key": "HEAD"},
            ConsistentRead=True).get("Item", {})

    def race(self, callback):
        original, fired = self.api.client.transact_write_items, False
        def write(**kwargs):
            nonlocal fired
            if not fired:
                fired = True
                callback()
            return original(**kwargs)
        return mock.patch.object(self.api.client, "transact_write_items", side_effect=write)

    def workspace(self, *, education=False):
        records = [
            {"entity_id": "organization#org-1", "entity_type": "organization", "organization_id": "org-1",
             "status": "active", "plan_code": "education" if education else "team", "shared_workspace_enabled": True},
            {"entity_id": "workspace#ws-1", "entity_type": "workspace", "workspace_id": "ws-1", "organization_id": "org-1",
             "user_id": "owner", "status": "active", "visibility": "organization", "default_project_privacy": "workspace"},
            project_record(entity_id="cloud_project#team-project", project_id="team-project", workspace_id="ws-1", organization_id="org-1"),
            {"entity_id": "membership#org-1:recipient", "entity_type": "membership", "organization_id": "org-1",
             "user_id": "recipient", "status": "active", "role": "student" if education else "member", "access_expires_at": "2099-01-01T00:00:00+00:00"}]
        for record in records:
            record.setdefault("updated_at", "2026-10-16T00:00:00Z")
            self.repo._table.put_item(Item=record)
        return records

    def test_live_author_profiles_follow_current_access_without_mutating_history(self):
        self.sharing_fixture.invite(role='viewer')
        payload = create_payload()
        self.assertEqual(self.post(payload, actor='recipient')[0], 200)
        self.accounts._users.update_item(Key={'user_id': 'recipient'}, UpdateExpression='SET display_name=:n, avatar_url=:a',
            ExpressionAttributeValues={':n': 'Current recipient', ':a': 'https://photo.test/public.jpg'})
        page = self.api.read('owner', 'owner', 'cp-1')
        profile = page['author_profiles']['recipient']
        self.assertEqual(profile['displayName'], 'Current recipient')
        self.assertEqual(profile['avatarUrl'], 'https://photo.test/public.jpg')
        self.assertEqual(profile['accessLabel'], 'Viewer')
        messages = [e['message'] for e in page['entries'] if e['kind'] == 'message']
        self.assertNotIn('avatarUrl', messages[0]['authorDisplaySnapshot'])
        self.sharing_fixture.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'editor')
        changed = self.api.read('owner', 'owner', 'cp-1')
        self.assertEqual(changed['author_profiles']['recipient']['accessLabel'], 'Editor')
        self.assertEqual(changed['revision'], page['revision'])
        self.accounts._users.delete_item(Key={'user_id': 'recipient'})
        removed = self.api.read('owner', 'owner', 'cp-1')
        self.assertEqual(removed['author_profiles']['recipient'], {'displayName': 'Deleted member', 'accessLabel': 'Deleted member'})

    def test_empty_read_is_stable_and_has_no_writes_or_music_effects(self):
        before = self.source_rows()
        first = self.request()
        self.assertEqual(first[0], 200, first)
        self.assertEqual(first, self.request())
        self.assertEqual(first[1]["revision"], 0)
        self.assertEqual(first[1]["entries"], [])
        self.assertEqual(first[1]["capabilities"]["operations"],
            ["create_thread", "add_reply", "set_resolved", "move_thread", "edit_message", "delete_message", "delete_thread", "import_thread", "import_reply"])
        self.assertEqual(self.rows(), [])
        self.assertEqual(self.source_rows(), before)

    def legacy_music_replacement(self, project, **scope):
        self.assertEqual(self.post(project=project)[0], 200)
        before = copy.deepcopy(self.rows())
        snapshot = self.request(project=project)
        current = self.repo.get_cloud_project(project)
        body = b"legacy standalone music bundle without annotations"
        upload = self.repo.create_cloud_project_upload("owner", {
            "project_id": project, "name": "Older music save", "size_bytes": len(body),
            "expected_revision": current.get("document_revision", 0), **scope})
        # The legacy API has no signed checksum condition. The fixture's upload()
        # models newer checksum-bound PUTs; populate this legacy signed object.
        objects = self.sharing_fixture.fixture.objects
        params = objects.urls[upload["upload_url"]]
        self.assertNotIn("ContentMD5", params)
        objects.objects[(params["Bucket"], params["Key"])] = body
        result = self.repo.complete_personal_cloud_project_upload("owner", project)
        self.assertEqual(result["document_revision"], current.get("document_revision", 0) + 1)
        self.assertEqual(result["document_size_bytes"], len(body))
        self.assertCountEqual(self.rows(), before)
        self.assertEqual(self.request(project=project), snapshot)

    def test_legacy_personal_music_upload_without_annotations_retains_canonical_comments(self):
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.legacy_music_replacement("personal")

    def test_legacy_workspace_music_upload_without_annotations_retains_canonical_comments(self):
        self.workspace()
        self.legacy_music_replacement("team-project", workspace_id="ws-1", organization_id="org-1")

    def test_comments_do_not_relax_existing_shared_legacy_write_restrictions(self):
        self.assertEqual(self.post()[0], 200)
        comments, sources = copy.deepcopy(self.rows()), self.source_rows()
        with self.assertRaises(PermissionError):
            self.repo.create_cloud_project_upload("owner", {"project_id": "cp-1",
                "name": "Legacy shared write", "size_bytes": 12})
        with self.assertRaises(PermissionError):
            self.repo.update_user_cloud_project("owner", "cp-1", {
                "expected_revision": 5, "document": {"tempoBpm": 137}})
        self.assertCountEqual(self.rows(), comments)
        self.assertEqual(self.source_rows(), sources)

    def test_snapshot_binding_is_server_derived_for_personal_shared_frozen_and_workspace(self):
        self.sharing_fixture.invite(role="viewer")
        shared = self.request(actor="recipient")[1]["project_binding"]
        self.assertEqual(shared, {"account_user_id": "recipient", "project_id": "cp-1",
            "canonical_project_id": "cp-1", "scope": "shared", "owner_user_id": "owner", "group_id": "cp-1"})
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        personal = self.request(project="personal")[1]["project_binding"]
        self.assertEqual(personal, {"account_user_id": "owner", "project_id": "personal",
            "canonical_project_id": "personal", "scope": "personal", "owner_user_id": "owner"})
        self.workspace()
        workspace = self.request(project="team-project", actor="recipient")[1]["project_binding"]
        self.assertEqual(workspace, {"account_user_id": "recipient", "project_id": "team-project",
            "canonical_project_id": "team-project", "scope": "workspace", "workspace_id": "ws-1", "organization_id": "org-1"})
        self.repo._table.update_item(Key={"entity_id": "cloud_project_group#cp-1"},
            UpdateExpression="SET family_version=:v", ExpressionAttributeValues={":v": 1})
        original = self.repo.get_cloud_project("cp-1")
        self.repo._table.put_item(Item={**original, "entity_id": "cloud_project#frozen", "project_id": "frozen", "member_kind": "frozen"})
        code, page = self.request(project="frozen", actor="recipient")
        self.assertEqual(code, 200, page)
        self.assertEqual(page["project_binding"], {**shared, "project_id": "frozen"})
        self.assertEqual(page["document_id"], self.request(actor="recipient")[1]["document_id"])

    def test_owner_viewer_editor_post_with_verified_authors_and_unchanged_sources(self):
        self.assertEqual(self.sharing_fixture.invite(role="viewer")[0], 200)
        self.assertEqual(self.sharing_fixture.invite(operation="editor", role="editor", recipient="other")[0], 200)
        before = self.source_rows()
        for actor in ("owner", "recipient", "other"):
            request = create_payload()
            code, result = self.post(request, actor=actor)
            self.assertEqual(code, 200, result)
            message = next(row["message"] for row in result["entries"] if row["kind"] == "message")
            self.assertEqual(message["authorRef"], actor)
            self.assertEqual(message["provenance"], "serverVerified")
            self.assertEqual(message["originalText"], request["text"])
            self.assertNotIn("email", json.dumps(result))
            thread = next(row["thread"] for row in result["entries"] if row["kind"] == "thread")
            self.assertEqual(thread["creationContext"], request["creation_context"])
        code, snapshot = self.request(actor="recipient")
        self.assertEqual(code, 200, snapshot)
        self.assertEqual(len(snapshot["entries"]), 6)
        self.assertEqual(snapshot["revision"], 3)
        self.assertEqual(self.source_rows(), before)
        output = os.environ.get("PRO11_COMMENT_CONTRACT_OUTPUT")
        if output:
            Path(output).write_text(json.dumps(snapshot))

    def test_personal_owner_and_group_conversion_keep_discussion_identity(self):
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        created = self.post(project="personal")
        self.assertEqual(created[0], 200, created)
        self.assertEqual(self.request(project="personal", actor="recipient")[0], 403)
        self.repo.ensure_cloud_project_group("owner", "personal")
        after = self.request(project="personal")
        self.assertEqual(after[0], 200, after)
        self.assertEqual(after[1]["document_id"], created[1]["acknowledgement"]["document_id"])
        self.assertEqual(after[1]["revision"], 1)

    def test_frozen_member_uses_same_document_but_independent_project_does_not(self):
        self.sharing_fixture.invite(role="viewer")
        self.repo._table.update_item(Key={"entity_id": "cloud_project_group#cp-1"},
            UpdateExpression="SET family_version=:version", ExpressionAttributeValues={":version": 1})
        original = self.repo.get_cloud_project("cp-1")
        self.repo._table.put_item(Item={**original, "entity_id": "cloud_project#frozen", "project_id": "frozen", "member_kind": "frozen"})
        self.post(actor="recipient")
        frozen = self.post(project="frozen", actor="recipient")
        self.assertEqual(frozen[0], 200, frozen)
        snapshot = self.request(project="frozen", actor="recipient")[1]
        self.assertEqual(snapshot["revision"], 2)
        self.assertEqual({entry["thread"]["memberRef"] for entry in snapshot["entries"] if entry["kind"] == "thread"}, {"cp-1", "frozen"})
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#copy", project_id="copy"))
        copied = self.request(project="copy")
        self.assertEqual(copied[0], 200)
        self.assertNotEqual(copied[1]["document_id"], snapshot["document_id"])
        self.assertEqual(copied[1]["entries"], [])

    def test_workspace_members_comment_without_personal_invitation_even_when_music_is_read_only(self):
        self.workspace()
        self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"}, UpdateExpression="SET #s=:s",
            ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "locked"})
        self.assertFalse(self.repo._cloud_project_access_context("recipient", "team-project")["can_write"])
        before = self.source_rows()
        code, result = self.post(project="team-project", actor="recipient")
        self.assertEqual(code, 200, result)
        self.assertFalse(self.request(project="team-project", actor="recipient")[1]["capabilities"]["canModerateComments"])
        self.assertEqual(self.request(project="team-project", actor="other")[0], 403)
        self.assertEqual(self.source_rows(), before)

    def test_education_privacy_membership_expiry_and_cross_organization_are_preserved(self):
        self.workspace(education=True)
        self.repo._table.update_item(Key={"entity_id": "cloud_project#team-project"}, UpdateExpression="SET visibility=:v",
            ExpressionAttributeValues={":v": "private"})
        self.assertEqual(self.post(project="team-project", actor="recipient")[0], 403)
        self.assertEqual(self.request(project="team-project", actor="owner")[0], 403)
        self.repo._table.update_item(Key={"entity_id": "cloud_project#team-project"}, UpdateExpression="REMOVE visibility")
        self.assertEqual(self.post(project="team-project", actor="recipient")[0], 200)
        self.repo._table.update_item(Key={"entity_id": "membership#org-1:recipient"}, UpdateExpression="SET access_expires_at=:v",
            ExpressionAttributeValues={":v": "2000-01-01T00:00:00Z"})
        self.assertEqual(self.request(project="team-project", actor="recipient")[0], 403)
        self.repo._table.update_item(Key={"entity_id": "cloud_project#team-project"}, UpdateExpression="SET organization_id=:v",
            ExpressionAttributeValues={":v": "other-org"})
        self.assertEqual(self.request(project="team-project", actor="recipient")[0], 404)

    def test_identical_operation_retries_once_and_altered_content_conflicts(self):
        payload = create_payload()
        first = self.post(payload)
        self.assertEqual(first[0], 200, first)
        self.assertEqual(self.post(payload), first)
        self.assertEqual(self.post({**payload, "text": "changed"})[0], 409)
        self.assertEqual((self.head()["revision"], self.head()["thread_count"]), (1, 1))
        self.assertEqual(len(self.rows()), 5)

    def test_finite_portable_music_facts_and_midi_beats_round_trip_without_decimal_loss(self):
        payload = create_payload(anchor={"type": "clip", "clipRef": "midi-1", "sourcePosition": {"unit": "beats", "value": 2.5}})
        payload["creation_context"]["clipRef"] = "midi-1"
        payload["creation_context"]["facts"] = {"verySmall": 1e-200, "veryLarge": 1e200, "fraction": .12345678901234567}
        response = self.post(payload)
        self.assertEqual(response[0], 200, response)
        thread = next(entry["thread"] for entry in self.request()[1]["entries"] if entry["kind"] == "thread")
        self.assertEqual(thread["anchor"], payload["anchor"])
        self.assertEqual(thread["creationContext"], payload["creation_context"])

    def test_inconsistent_context_and_invalid_language_never_create_saved_entries(self):
        for payload in (create_payload(original_language=""), create_payload(original_language=" en"),
                create_payload(anchor={"type": "timeline", "timeUs": 1500000, "laneRef": "1"}),
                create_payload(anchor={"type": "clip", "clipRef": "other", "sourcePosition": {"unit": "beats", "value": 0}})):
            with self.subTest(payload=payload):
                response = self.post(payload)
                self.assertEqual((response[0], response[1].get("code")), (400, "INVALID_COMMENT"), response)
                self.assertEqual(self.rows(), [])

    def test_matching_timeline_and_midi_contexts_remain_portable(self):
        timeline = create_payload(anchor={"type": "timeline", "timeUs": 1500000, "laneRef": "1"})
        timeline["creation_context"].pop("clipRef")
        timeline.pop("original_language")
        midi = create_payload(anchor={"type": "clip", "clipRef": "midi-1", "sourcePosition": {"unit": "beats", "value": 2.5}})
        midi["creation_context"]["clipRef"] = "midi-1"
        for payload in (timeline, midi):
            response = self.post(payload)
            self.assertEqual(response[0], 200, response)
        code, snapshot = self.request()
        self.assertEqual(code, 200, snapshot)
        output = os.environ.get("PRO11_COMMENT_EDGE_CONTRACT_OUTPUT")
        if output:
            Path(output, "actual-anchors.json").write_text(json.dumps(snapshot))

    def test_invalid_share_header_does_not_override_existing_direct_access(self):
        self.sharing_fixture.invite(role="viewer")
        self.assertEqual(self.post(actor="recipient", token="bad-old-link")[0], 200)
        self.assertEqual(self.request(token="bad-old-link")[0], 200)

    def test_concurrent_duplicate_and_independent_posts_survive_without_head_conflicts(self):
        duplicate = create_payload()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.post, [duplicate, duplicate]))
        self.assertTrue(all(code == 200 for code, _ in results), results)
        self.assertEqual(results[0], results[1])
        head, barrier, local = self.api._head, threading.Barrier(4), threading.local()
        def simultaneous_heads(context):
            result = head(context)
            if not getattr(local, "arrived", False):
                local.arrived = True
                barrier.wait(timeout=10)
            return result
        with mock.patch.object(self.api, "_head", side_effect=simultaneous_heads), ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(self.post, [create_payload() for _ in range(4)]))
        self.assertTrue(all(code == 200 for code, _ in results), results)
        self.assertEqual((self.head()["revision"], self.head()["thread_count"]), (5, 5))
        self.assertEqual(len(self.request()[1]["entries"]), 10)

    def test_duplicate_committing_between_receipt_and_entity_reads_returns_original_ack(self):
        payload, read, winner = create_payload(), self.api._read, []
        def interleave(partition, key):
            if key == "THREAD#" + payload["thread_id"] + "#0" and not winner:
                winner.append(None)
                winner[0] = self.post(payload)
            return read(partition, key)
        with mock.patch.object(self.api, "_read", side_effect=interleave):
            result = self.post(payload)
        self.assertEqual(result[0], 200, result)
        self.assertEqual(result, winner[0])
        self.assertEqual(self.head()["revision"], 1)

    def test_lost_successful_response_recovers_durable_receipt(self):
        write, first = self.api.client.transact_write_items, True
        def lose(**kwargs):
            nonlocal first
            result = write(**kwargs)
            if first:
                first = False
                raise integration.botocore.exceptions.BotoCoreError()
            return result
        payload = create_payload()
        with mock.patch.object(self.api.client, "transact_write_items", side_effect=lose):
            result = self.post(payload)
        self.assertEqual(result[0], 200, result)
        self.assertEqual(self.post(payload), result)
        self.assertEqual(self.head()["revision"], 1)

    def test_revocation_at_commit_blocks_create_and_old_receipt_does_not_grant_access(self):
        self.sharing_fixture.invite(role="viewer")
        payload = create_payload()
        self.assertEqual(self.post(payload, actor="recipient")[0], 200)
        with self.race(lambda: self.sharing_fixture.remove()):
            denied = self.post(actor="recipient")
        self.assertEqual(denied[0], 403, denied)
        self.assertEqual(self.post(payload, actor="recipient")[0], 403)
        self.assertEqual(self.request(actor="recipient")[0], 403)
        self.assertEqual(self.head()["revision"], 1)

    def test_downgrade_to_viewer_preserves_comments_without_changing_source_permissions(self):
        self.sharing_fixture.invite(role="editor")
        self.assertEqual(self.post(actor="recipient")[0], 200)
        changed = self.sharing_fixture.request("PATCH", "/v1/cloud-projects/groups/cp-1/grants/recipient",
            {"operation_id": "downgrade", "role": "viewer", "expected_grant_version": self.sharing_fixture.version()})
        self.assertEqual(changed[0], 200, changed)
        self.assertEqual(self.post(actor="recipient")[0], 200)
        group = self.repo.get_cloud_project_group("cp-1")
        grant = self.repo.get_cloud_project_group_grant("cp-1", "recipient")
        self.assertFalse(resolve_cloud_project_group_access("recipient", group, grant)["can_write"])

    def test_session_deletion_account_disable_and_project_deletion_races_are_atomic(self):
        for action in ("session", "account", "project"):
            with self.subTest(action=action):
                # Restore only synthetic fixture records before each independent race.
                self.accounts._auth_sessions.put_item(Item={"session_id": "owner", "user_id": "owner"})
                self.accounts._auth_accounts.update_item(Key={"user_id": "owner"}, UpdateExpression="REMOVE #s",
                    ExpressionAttributeNames={"#s": "status"})
                project = self.repo.get_cloud_project("cp-1")
                def revoke():
                    if action == "session":
                        self.accounts._auth_sessions.delete_item(Key={"session_id": "owner"})
                    elif action == "account":
                        self.accounts._auth_accounts.update_item(Key={"user_id": "owner"}, UpdateExpression="SET #s=:v",
                            ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":v": "disabled"})
                    else:
                        self.repo._table.delete_item(Key={"entity_id": "cloud_project#cp-1"})
                with self.race(revoke):
                    response = self.post()
                self.assertIn(response[0], (401, 404), response)
                self.assertEqual(self.rows(), [])
                self.repo._table.put_item(Item=project)

    def test_workspace_visibility_and_expiry_changes_at_commit_do_not_write(self):
        self.workspace()
        with self.race(lambda: self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"},
                UpdateExpression="SET visibility=:v", ExpressionAttributeValues={":v": "private"})):
            self.assertEqual(self.post(project="team-project", actor="recipient")[0], 403)
        self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"}, UpdateExpression="SET visibility=:v",
            ExpressionAttributeValues={":v": "organization"})
        with self.race(lambda: self.repo._table.update_item(Key={"entity_id": "membership#org-1:recipient"},
                UpdateExpression="SET access_expires_at=:v", ExpressionAttributeValues={":v": "2000-01-01T00:00:00Z"})):
            self.assertEqual(self.post(project="team-project", actor="recipient")[0], 403)
        self.assertEqual(self.rows(), [])

    def test_membership_time_is_checked_again_before_issuing_the_write(self):
        self.workspace()
        access_module = importlib.import_module("common.project_comment_access")
        with mock.patch.object(access_module, "datetime") as clock:
            clock.now.return_value = datetime(2100, 1, 1, tzinfo=timezone.utc)
            response = self.post(project="team-project", actor="recipient")
        self.assertEqual(response[0], 403, response)
        self.assertEqual(self.rows(), [])

    def test_first_post_during_empty_snapshot_requires_restart_without_false_corruption(self):
        query = self.table.query
        def first_post(**kwargs):
            self.assertEqual(self.post()[0], 200)
            return query(**kwargs)
        with mock.patch.object(self.table, "query", side_effect=first_post):
            response = self.request()
        self.assertEqual((response[0], response[1]["code"]), (409, "COMMENT_SNAPSHOT_CHANGED"))

    def test_snapshot_pages_bind_revision_account_member_session_and_signature(self):
        self.sharing_fixture.invite(role="viewer")
        self.post()
        self.post()
        first = self.request(query={"limit": "1"})[1]
        self.assertIsNotNone(first["next_cursor"])
        page, entries = first, list(first["entries"])
        while page["next_cursor"]:
            code, page = self.request(query={"limit": "1", "cursor": page["next_cursor"]})
            self.assertEqual(code, 200, page)
            entries.extend(page["entries"])
        self.assertEqual(len(entries), 4)
        self.assertEqual(self.request(actor="recipient", query={"cursor": first["next_cursor"]})[0], 400)
        self.assertEqual(self.request(query={"cursor": first["next_cursor"] + "x"})[0], 400)
        self.post()
        stale = self.request(query={"cursor": first["next_cursor"]})
        self.assertEqual((stale[0], stale[1]["code"]), (409, "COMMENT_SNAPSHOT_CHANGED"))

    def test_large_discussion_reads_all_entries_across_dynamodb_byte_limited_pages(self):
        expected = set()
        for _ in range(40):
            payload = create_payload()
            payload["creation_context"]["facts"] = {"observation": "한" * 10000}
            response = self.post(payload)
            self.assertEqual(response[0], 200, response)
            expected.add(payload["thread_id"])
        code, page = self.request(query={"limit": "100"})
        self.assertEqual(code, 200, page)
        self.assertIsNotNone(page["next_cursor"])
        entries = list(page["entries"])
        while page["next_cursor"]:
            code, page = self.request(query={"limit": "100", "cursor": page["next_cursor"]})
            self.assertEqual(code, 200, page)
            self.assertEqual(page["revision"], 40)
            entries.extend(page["entries"])
        self.assertEqual(len(entries), 80)
        self.assertEqual({entry["thread"]["id"] for entry in entries if entry["kind"] == "thread"}, expected)
        self.assertEqual({entry["thread_id"] for entry in entries if entry["kind"] == "message"}, expected)

    def test_reads_discard_mixed_revision_and_recheck_revoked_access(self):
        self.sharing_fixture.invite(role="viewer")
        self.post()
        query = self.table.query
        def change(**kwargs):
            result = query(**kwargs)
            self.assertEqual(self.post()[0], 200)
            return result
        with mock.patch.object(self.table, "query", side_effect=change):
            response = self.request()
        self.assertEqual((response[0], response[1]["code"]), (409, "COMMENT_SNAPSHOT_CHANGED"))
        def revoke(**kwargs):
            result = query(**kwargs)
            self.sharing_fixture.remove()
            return result
        with mock.patch.object(self.table, "query", side_effect=revoke):
            response = self.request(actor="recipient")
        self.assertEqual(response[0], 403)
        self.assertNotIn("entries", response[1])

    def test_message_ids_are_unique_and_capacity_errors_create_no_partial_entities(self):
        payload = create_payload()
        self.post(payload)
        self.assertEqual(self.post(create_payload(message_id=payload["message_id"]))[0], 409)
        before = self.rows()
        self.table.update_item(Key={"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"},
            UpdateExpression="SET thread_count=:v, message_count=:v", ExpressionAttributeValues={":v": 1000})
        result = self.post()
        self.assertEqual((result[0], result[1]["code"]), (409, "COMMENTS_CAPACITY_REACHED"))
        self.assertEqual(len(self.rows()), len(before))

    def test_deleted_document_or_reused_project_id_cannot_recover_old_bodies(self):
        payload = create_payload()
        self.post(payload)
        self.table.update_item(Key={"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"},
            UpdateExpression="SET #s=:v", ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":v": "deleted"})
        self.assertEqual(self.request()[0], 404)
        self.assertEqual(self.post(payload)[0], 404)
        self.table.update_item(Key={"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"},
            UpdateExpression="SET #s=:v", ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":v": "active"})
        self.repo._table.put_item(Item=project_record(user_id="other"))
        self.assertNotEqual(self.request(actor="other")[0], 200)

    def test_deleted_author_and_parent_tombstone_do_not_expose_stale_profile_or_text(self):
        self.sharing_fixture.invite(role="viewer")
        payload = create_payload()
        self.post(payload, actor="recipient")
        original = next(entry["message"] for entry in self.request()[1]["entries"] if entry["kind"] == "message")["authorDisplaySnapshot"]
        self.accounts._users.update_item(Key={"user_id": "recipient"}, UpdateExpression="SET display_name=:v",
            ExpressionAttributeValues={":v": "Changed later"})
        unchanged = next(entry["message"] for entry in self.request()[1]["entries"] if entry["kind"] == "message")["authorDisplaySnapshot"]
        self.assertEqual(unchanged, original)
        self.accounts._users.delete_item(Key={"user_id": "recipient"})
        page = self.request()[1]
        message = next(entry["message"] for entry in page["entries"] if entry["kind"] == "message")
        self.assertEqual(message["authorDisplaySnapshot"], {"displayName": "Deleted member"})
        partition = document_identity("cp-1")[0]
        key = {"document_key": partition, "entity_key": "THREAD#" + payload["thread_id"] + "#0"}
        record = self.table.get_item(Key=key, ConsistentRead=True)["Item"]
        data = json.loads(record["data_json"])
        data["deletedAtUtc"] = "2026-10-16T00:00:00Z"
        record["data_json"] = json.dumps(data)
        self.table.put_item(Item=record)
        message = next(entry["message"] for entry in self.request()[1]["entries"] if entry["kind"] == "message")
        self.assertEqual(message["originalText"], "")
        self.assertEqual(message.get("deletedAtUtc"), data["deletedAtUtc"])
        replay = self.post(payload, actor="recipient")
        self.assertEqual(replay[0], 200, replay)
        self.assertEqual(next(entry["message"] for entry in replay[1]["entries"] if entry["kind"] == "message")["originalText"], "")
        output = os.environ.get("PRO11_COMMENT_EDGE_CONTRACT_OUTPUT")
        if output:
            Path(output, "actual-tombstone.json").write_text(json.dumps(self.request()[1]))

    def test_unauthorized_member_bodies_are_filtered_even_at_a_page_boundary(self):
        payload = create_payload()
        self.post(payload)
        partition = document_identity("cp-1")[0]
        key = {"document_key": partition, "entity_key": "THREAD#" + payload["thread_id"] + "#0"}
        parent = self.table.get_item(Key=key, ConsistentRead=True)["Item"]
        data = json.loads(parent["data_json"])
        data["memberRef"] = "private-member"
        parent["data_json"] = json.dumps(data)
        self.table.put_item(Item=parent)
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#private-member", project_id="private-member", user_id="other"))
        first = self.request(query={"limit": "1"})[1]
        self.assertEqual(first["entries"], [])
        code, second = self.request(query={"limit": "1", "cursor": first["next_cursor"]})
        self.assertEqual(code, 200, second)
        self.assertEqual(second["entries"], [])

    def test_authenticated_link_viewer_and_reset_race_use_existing_link_authority(self):
        links_module = importlib.import_module("common.cloud_project_links")
        patches = [mock.patch.object(self.handler.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", True),
            mock.patch.object(self.handler.config, "CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME", "/fixture/share-key"),
            mock.patch.object(self.handler.config, "CLOUD_PROJECT_PUBLIC_API_BASE_URL", "https://app.test/dev"),
            mock.patch.object(links_module, "get_parameter_string", return_value="isolated-comments-link-key-at-least-32-bytes")]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        links = self.sharing_fixture.sharing.links()
        settings = links.settings("owner", "cp-1")
        links.change("owner", "owner", "cp-1", {"operation_id": "link", "expected_link_version": settings["link_version"],
            "general_access": "anyone", "enabled": True})
        token = links_module.token_for(self.repo.get_cloud_project_group("cp-1")["share_link_id"])
        self.assertEqual(self.post(actor="recipient", token=token)[0], 200)
        self.assertEqual(self.request(actor="recipient")[0], 403)
        def reset():
            links.change("owner", "owner", "cp-1", {"operation_id": "reset", "expected_link_version": links.settings("owner", "cp-1")["link_version"]}, reset=True)
        with self.race(reset):
            self.assertNotEqual(self.post(actor="recipient", token=token)[0], 200)
        self.assertNotEqual(self.request(actor="recipient", token=token)[0], 200)
        self.assertEqual(self.head()["revision"], 1)
