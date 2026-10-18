"""Parent/account cleanup and sharing isolation on real DynamoDB transactions."""
import copy
import importlib
import unittest
from unittest import mock
from uuid import uuid4

import test_project_comment_threads_dynamodb as threads

foundation, integration = threads.foundation, threads.integration
if integration.ENDPOINT:
    from common.project_comment_maintenance import ProjectCommentMaintenance, CURSOR_ID, MAX_DELETED_RECORDS, MAX_DOCUMENTS
    from common.project_comments_contract import document_identity
    from test_cloud_project_permissions import project_record
    from test_project_comments import create_payload, reply_payload


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class ProjectCommentLifecycleDynamoDBTests(unittest.TestCase):
    request = threads.ProjectCommentThreadsDynamoDBTests.request
    post = threads.ProjectCommentThreadsDynamoDBTests.post
    head = threads.ProjectCommentThreadsDynamoDBTests.head
    rows = threads.ProjectCommentThreadsDynamoDBTests.rows
    source_rows = threads.ProjectCommentThreadsDynamoDBTests.source_rows
    workspace = threads.ProjectCommentThreadsDynamoDBTests.workspace
    race = threads.ProjectCommentThreadsDynamoDBTests.race
    root = threads.ProjectCommentThreadsDynamoDBTests.root

    def setUp(self):
        foundation.ProjectCommentsDynamoDBTests.setUp(self)
        self.maintenance = ProjectCommentMaintenance(self.repo, table=self.table, accounts=self.accounts._auth_accounts)

    def clean(self, project="cp-1"):
        return self.maintenance.process(document_identity(project)[0])

    def status(self, entity, status):
        self.repo._table.update_item(Key={"entity_id": entity}, UpdateExpression="SET #s=:s",
            ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": status})

    def test_live_personal_shared_and_team_discussions_are_untouched(self):
        self.workspace()
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        for project in ("personal", "cp-1", "team-project"):
            self.root(project=project)
        before, parents = self.rows(), self.source_rows()
        for project in ("personal", "cp-1", "team-project"):
            self.assertEqual(self.clean(project), 0)
        self.assertEqual(self.rows(), before)
        self.assertEqual(self.source_rows(), parents)

    def test_revocation_and_nonterminal_account_status_preserve_other_members_history(self):
        self.sharing_fixture.invite(role="viewer")
        self.root(actor="recipient")
        self.sharing_fixture.remove()
        before = self.rows()
        self.assertEqual(self.clean(), 0)
        self.accounts._auth_accounts.update_item(Key={"user_id": "owner"}, UpdateExpression="SET #s=:s",
            ExpressionAttributeNames={"#s": "status"}, ExpressionAttributeValues={":s": "suspended"})
        self.assertEqual(self.clean(), 0)
        self.assertEqual(self.rows(), before)
        self.assertEqual(self.request(actor="recipient")[0], 403)

    def test_team_membership_expiry_lock_and_archival_retain_comments(self):
        self.workspace()
        self.root(project="team-project", actor="recipient")
        before = self.rows()
        self.status("membership#org-1:recipient", "removed")
        for status in ("locked", "archived", "purge_pending"):
            self.status("organization#org-1", status)
            self.status("workspace#ws-1", status)
            self.status("cloud_project#team-project", status)
            self.assertEqual(self.clean("team-project"), 0)
        self.assertEqual(self.rows(), before)

    def test_uploader_account_deletion_preserves_team_discussion_and_redacts_display(self):
        self.workspace()
        self.root(project="team-project")
        before = self.rows()
        self.accounts._auth_accounts.delete_item(Key={"user_id": "owner"})
        self.assertEqual(self.clean("team-project"), 0)
        self.assertEqual(self.rows(), before)
        code, snapshot = self.request(project="team-project", actor="recipient")
        self.assertEqual(code, 200, snapshot)
        self.assertEqual(snapshot["entries"][1]["message"]["authorDisplaySnapshot"], {"displayName": "Deleted member"})
        self.assertEqual(self.post(project="team-project", actor="recipient")[0], 200)

    def test_deleted_personal_owner_purges_only_their_discussions(self):
        self.workspace()
        self.root(project="team-project")
        self.root()
        self.accounts._auth_accounts.delete_item(Key={"user_id": "owner"})
        team = copy.deepcopy(self.head("team-project"))
        self.assertEqual(self.clean(), 4)
        self.assertEqual(self.head()["status"], "deleted")
        self.assertEqual(self.clean("team-project"), 0)
        self.assertEqual(self.head("team-project"), team)

    def test_account_tombstone_purges_without_waiting_for_physical_account_removal(self):
        self.root()
        self.accounts._auth_accounts.update_item(Key={"user_id": "owner"}, UpdateExpression="SET deleted_at=:d",
            ExpressionAttributeValues={":d": "2026-10-16T00:00:00Z"})
        self.assertEqual(self.clean(), 4)
        self.assertEqual(self.head()["status"], "deleted")

    def test_existing_personal_delete_workflow_is_discovered_and_cannot_resurrect(self):
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        payload = self.root(project="personal")
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.repo.delete_personal_cloud_project("owner", "personal")
        self.assertEqual(self.clean("personal"), 4)
        terminal = self.head("personal")
        self.assertEqual(terminal["status"], "deleted")
        # Even an accidental same-ID source recreation cannot replay an old
        # receipt or silently create a new discussion over the purged identity.
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        for request in (payload, create_payload()):
            code, error = self.post(request, project="personal")
            self.assertEqual((code, error["code"]), (404, "COMMENTS_DELETED"))
        self.assertEqual(self.head("personal"), terminal)

    def test_organization_purge_cleans_only_current_workspace_projects(self):
        self.workspace()
        self.root(project="team-project")
        self.root()
        shared_before = self.head()
        team = self.repo.get_cloud_project("team-project")
        # Stale organization discovery may include a personal/shared project.
        with mock.patch.object(self.repo, "list_cloud_projects", return_value=[team, self.repo.get_cloud_project("cp-1")]):
            self.repo.purge_organization_cloud_storage("org-1")
        self.assertEqual(self.clean("team-project"), 4)
        self.assertEqual(self.clean(), 0)
        self.assertEqual(self.head(), shared_before)

    def test_purged_organization_cleans_retained_project_records(self):
        self.workspace()
        self.root(project="team-project")
        self.status("organization#org-1", "purged")
        self.assertEqual(self.clean("team-project"), 4)
        self.assertEqual(self.repo.get_cloud_project("team-project")["status"], "active")

    def test_original_removal_preserves_frozen_family_and_last_member_delete_cleans_it(self):
        family_module = importlib.import_module("test_cloud_family_dynamodb")
        fixture = family_module.FamilyDynamoDBTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        fixture.populated()
        api = importlib.import_module("common.cloud_project_comments").CloudProjectComments(
            fixture.repo, fixture.accounts, table=self.table)
        maintenance = ProjectCommentMaintenance(fixture.repo, table=self.table, accounts=fixture.accounts._auth_accounts)
        api.mutate("owner", "owner", fixture.id, create_payload())
        api.mutate("owner", "owner", fixture.member_id, create_payload())
        partition = document_identity(fixture.id)[0]
        fixture.delete_member(fixture.id)
        self.assertEqual(maintenance.process(partition), 0)
        self.assertEqual(len(api.read("owner", "owner", fixture.member_id)["entries"]), 2)
        fixture.delete_member(fixture.member_id, operation="delete-last")
        self.assertEqual(maintenance.process(partition), 8)
        self.assertEqual(self.table.query(KeyConditionExpression="document_key=:d",
            ExpressionAttributeValues={":d": partition}, ConsistentRead=True)["Items"][0]["status"], "deleted")

    def test_existing_whole_family_delete_is_discovered_without_source_writes(self):
        self.root()
        family = self.sharing_fixture.sharing.families()
        group = self.repo.get_cloud_project_group("cp-1")
        result = family.delete("owner", "owner", "cp-1", {"operation_id": "delete-comments-parent",
            "expected_group_version": family.group_version(group)})
        self.assertTrue(result["group_deleted"])
        parents = self.source_rows()
        self.assertEqual(self.clean(), 4)
        self.assertEqual(self.source_rows(), parents)

    def test_parent_restore_or_account_reappearance_wins_before_tombstone(self):
        self.root()
        account = self.accounts.get_auth_account("owner", consistent_read=True)
        self.accounts._auth_accounts.delete_item(Key={"user_id": "owner"})
        before = self.rows()
        with self.race(lambda: self.accounts._auth_accounts.put_item(Item=account)):
            self.assertEqual(self.clean(), 0)
        self.assertEqual(self.rows(), before)
        self.status("cloud_project_group#cp-1", "deleted")
        with self.race(lambda: self.status("cloud_project_group#cp-1", "active")):
            self.assertEqual(self.clean(), 0)
        self.assertEqual(self.rows(), before)

    def test_concurrent_addition_of_workspace_binding_invalidates_personal_cleanup(self):
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        self.root(project="personal")
        self.accounts._auth_accounts.delete_item(Key={"user_id": "owner"})
        before = self.head("personal")
        def move():
            self.repo._table.update_item(Key={"entity_id": "cloud_project#personal"},
                UpdateExpression="SET workspace_id=:w, organization_id=:o",
                ExpressionAttributeValues={":w": "team-workspace", ":o": "team-org"})
        with self.race(move):
            self.assertEqual(self.clean("personal"), 0)
        self.assertEqual(self.head("personal"), before)

    def test_late_comment_write_cannot_commit_after_cleanup_tombstone(self):
        root = self.root()
        original = self.api.client.transact_write_items
        fired = False
        def write(**kwargs):
            nonlocal fired
            if not fired:
                fired = True
                self.status("cloud_project_group#cp-1", "deleted")
                self.clean()
            return original(**kwargs)
        with mock.patch.object(self.api.client, "transact_write_items", side_effect=write):
            self.assertIn(self.post(reply_payload(root["thread_id"]))[0], (403, 404))
        self.assertEqual(len(self.rows()), 1)
        self.assertEqual(self.head()["status"], "deleted")

    def test_interrupted_cleanup_and_uncertain_commit_are_repeatable(self):
        self.root()
        self.status("cloud_project_group#cp-1", "deleted")
        original, calls = self.api.client.transact_write_items, 0
        def write(**kwargs):
            nonlocal calls
            calls += 1
            response = original(**kwargs)
            if calls == 1:
                raise integration.botocore.exceptions.EndpointConnectionError(endpoint_url=integration.ENDPOINT)
            return response
        with mock.patch.object(self.api.client, "transact_write_items", side_effect=write):
            with self.assertRaises(integration.botocore.exceptions.BotoCoreError):
                self.clean()
        self.assertEqual(self.head()["status"], "deleted")
        self.assertEqual(self.clean(), 4)
        self.assertEqual(self.clean(), 0)

    def test_cleanup_is_bounded_and_removes_all_body_identity_and_receipt_rows(self):
        self.root()
        partition = document_identity("cp-1")[0]
        with self.table.batch_writer() as writer:
            for i in range(MAX_DELETED_RECORDS * 2):
                writer.put_item(Item={"document_key": partition, "entity_key": f"OP#pending-{i:04}", "kind": "operation"})
        self.status("cloud_project_group#cp-1", "deleted")
        result = self.maintenance.run()
        self.assertEqual(result["deleted_records"], MAX_DELETED_RECORDS)
        self.assertEqual(self.repo._get_cloud_project_record(CURSOR_ID)["pending_documents"], [partition])
        # Remaining work resumes without scanning the entire table again.
        with mock.patch.object(self.table, "scan", side_effect=AssertionError("Must resume pending purge")):
            self.assertEqual(self.maintenance.run()["deleted_records"], MAX_DELETED_RECORDS)
            self.assertEqual(self.maintenance.run()["deleted_records"], 4)
        self.assertEqual(self.repo._get_cloud_project_record(CURSOR_ID)["pending_documents"], [])
        self.assertEqual(self.rows(), [self.head()])

    def test_source_rebinding_missing_metadata_and_read_failure_never_delete(self):
        self.workspace()
        self.root(project="team-project")
        before = self.rows()
        self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"}, UpdateExpression="SET organization_id=:o",
            ExpressionAttributeValues={":o": "other-org"})
        with self.assertRaises(ValueError):
            self.clean("team-project")
        self.assertEqual(self.rows(), before)
        with mock.patch.object(self.maintenance.parents, "get_item", side_effect=RuntimeError("unavailable")):
            with self.assertRaises(RuntimeError):
                self.clean("team-project")
        self.assertEqual(self.rows(), before)
        head = self.head("team-project")
        del head["source_project_id"]
        self.table.put_item(Item=head)
        self.assertEqual(self.clean("team-project"), 0)
        self.assertEqual(self.head("team-project"), head)
        head.update(source_project_id="team-project", status="deleted", schema_version=99)
        self.table.put_item(Item=head)
        with self.assertRaises(ValueError):
            self.clean("team-project")
        self.assertEqual(self.head("team-project"), head)

    def test_unfinished_sharing_preparation_does_not_retain_deleted_private_history(self):
        self.repo._table.put_item(Item=project_record(entity_id="cloud_project#personal", project_id="personal"))
        self.root(project="personal")
        self.assertEqual(self.head("personal")["source_group_id"], "")
        self.repo.ensure_cloud_project_group("owner", "personal")
        self.assertEqual(self.repo.get_cloud_project_group("personal")["status"], "preparing")
        self.assertFalse(self.repo.get_cloud_project("personal").get("group_id"))
        self.assertEqual(self.clean("personal"), 0)
        self.repo.reconcile_cloud_project_owner_quota("owner")
        self.repo.delete_personal_cloud_project("owner", "personal")
        self.assertEqual(self.clean("personal"), 4)

    def test_byte_limited_cleanup_pages_keep_progress_until_the_discussion_is_empty(self):
        for _ in range(100):
            payload = create_payload(text="x" * 4000, original_language="en")
            payload["creation_context"]["facts"] = {"observations": "x" * 31000}
            self.assertEqual(self.post(payload)[0], 200)
        self.status("cloud_project_group#cp-1", "deleted")
        partition = document_identity("cp-1")[0]
        original = self.table.query
        byte_limited = []
        def query(**kwargs):
            page = original(**kwargs)
            if page.get("LastEvaluatedKey") and len(page.get("Items", [])) < kwargs.get("Limit", 0):
                byte_limited.append(True)
            return page
        with mock.patch.object(self.table, "query", side_effect=query):
            self.maintenance.run()
        self.assertTrue(byte_limited, "Exercise the actual DynamoDB byte boundary")
        self.assertEqual(self.repo._get_cloud_project_record(CURSOR_ID)["pending_documents"], [partition])
        # An unfinished purge is not deferred to a new scan of the whole table.
        with mock.patch.object(self.table, "scan", side_effect=AssertionError("Resume unfinished purge")):
            for _ in range(5):
                self.maintenance.run()
                if not self.repo._get_cloud_project_record(CURSOR_ID)["pending_documents"]:
                    break
        remaining = original(KeyConditionExpression="document_key=:d", ExpressionAttributeValues={":d": partition},
            ConsistentRead=True, ProjectionExpression="document_key, entity_key", Limit=2)
        self.assertEqual(remaining["Items"], [{"document_key": partition, "entity_key": "HEAD"}])

    def test_unprocessable_pending_document_does_not_block_other_project_cleanup(self):
        self.workspace()
        self.root(project="team-project")
        self.root()
        team = {"document_key": document_identity("team-project")[0], "entity_key": "HEAD"}
        with mock.patch.object(self.table, "scan", return_value={"Items": [team]}), \
                mock.patch.object(self.maintenance, "_deletion_checks", side_effect=RuntimeError("read interrupted")):
            with self.assertLogs("common.project_comment_maintenance", level="ERROR"):
                self.assertEqual(self.maintenance.run()["failures"], 1)
        self.repo._table.update_item(Key={"entity_id": "workspace#ws-1"}, UpdateExpression="SET organization_id=:o",
            ExpressionAttributeValues={":o": "another-org"})
        before = self.head("team-project")
        with self.assertLogs("common.project_comment_maintenance", level="ERROR"):
            self.assertEqual(self.maintenance.run()["failures"], 1)
        self.assertEqual(self.repo._get_cloud_project_record(CURSOR_ID)["pending_documents"], [])
        self.status("cloud_project_group#cp-1", "deleted")
        with self.assertLogs("common.project_comment_maintenance", level="ERROR"):
            self.maintenance.run()
        self.assertEqual(self.head()["status"], "deleted")
        self.assertEqual(self.head("team-project"), before)

    def test_legacy_head_metadata_is_added_only_by_authorized_mutation(self):
        self.root()
        key = {"document_key": document_identity("cp-1")[0], "entity_key": "HEAD"}
        self.table.update_item(Key=key, UpdateExpression="REMOVE source_project_id, source_group_id")
        legacy = self.head()
        self.assertEqual(self.request()[0], 200)
        self.assertEqual(self.head(), legacy)
        self.assertEqual(self.clean(), 0)
        self.root()
        self.assertEqual(self.head()["source_project_id"], "cp-1")
        self.assertEqual(self.head()["source_group_id"], "cp-1")

    def test_failed_body_batch_resumes_after_terminal_mark_without_restoring_text(self):
        self.root()
        self.status("cloud_project_group#cp-1", "deleted")
        with mock.patch.object(self.table, "query", side_effect=RuntimeError("interrupted batch")):
            with self.assertLogs("common.project_comment_maintenance", level="ERROR"):
                self.assertEqual(self.maintenance.run()["failures"], 1)
        self.assertEqual(self.head()["status"], "deleted")
        with mock.patch.object(self.table, "scan", side_effect=AssertionError("Must resume interrupted purge")):
            self.assertEqual(self.maintenance.run()["deleted_records"], 4)
        self.assertEqual(self.rows(), [self.head()])

    def test_scan_pagination_caps_document_work_and_preserves_overlapping_cursor(self):
        self.root()
        with mock.patch.object(self.maintenance, "process", return_value=0) as process, \
                mock.patch("common.project_comment_maintenance.SCAN_LIMIT", 2):
            for _ in range(10):
                self.maintenance.run()
            self.assertGreater(process.call_count, 0)
        candidates = [{"document_key": "DOCUMENT#" + str(i), "entity_key": "HEAD"} for i in range(MAX_DOCUMENTS + 1)]
        with mock.patch.object(self.table, "scan", return_value={"Items": candidates}), \
                mock.patch.object(self.maintenance, "process", return_value=0) as process:
            self.maintenance.run()
            self.assertEqual(process.call_count, MAX_DOCUMENTS)
        cursor = self.repo._get_cloud_project_record(CURSOR_ID)
        self.assertEqual(cursor["last_key"], candidates[MAX_DOCUMENTS - 1])
        original = self.repo._table.put_item
        def overlap(**kwargs):
            original(Item={**cursor, "cursor_version": "newer-worker", "last_key": {}})
            return original(**kwargs)
        with mock.patch.object(self.table, "scan", return_value={"Items": []}), \
                mock.patch.object(self.repo._table, "put_item", side_effect=overlap):
            self.maintenance.run()
        self.assertEqual(self.repo._get_cloud_project_record(CURSOR_ID)["cursor_version"], "newer-worker")


if __name__ == "__main__":
    unittest.main()
