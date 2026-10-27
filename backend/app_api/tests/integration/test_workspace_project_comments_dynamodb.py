"""Discussion continuity through workspace preparation on DynamoDB Local."""
import copy
import unittest

import test_cloud_upload_dynamodb as integration

if integration.ENDPOINT:
    import test_project_comments_dynamodb as comment_fixture
    from common.project_comment_maintenance import ProjectCommentMaintenance
    from common.project_comments_contract import document_identity


@unittest.skipUnless(integration.ENDPOINT, "Requires loopback DynamoDB Local")
class WorkspaceProjectCommentsDynamoDBTests(unittest.TestCase):
    def setUp(self):
        self.fixture = comment_fixture.ProjectCommentsDynamoDBTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.fixture.workspace(education=True)
        self.repo = self.fixture.repo
        self.repo._table.put_item(Item={"entity_id": "membership#org-1:owner", "entity_type": "membership",
            "organization_id": "org-1", "user_id": "owner", "status": "active", "role": "teacher"})

    def share(self):
        group = self.repo.ensure_cloud_project_group("owner", "team-project")
        # Attachment models the publication boundary; content/session coverage
        # belongs to the workspace publication integration suite.
        self.repo._table.update_item(Key={"entity_id": "cloud_project#team-project"},
            UpdateExpression="SET group_id=:g, member_kind=:k",
            ExpressionAttributeValues={":g": group["group_id"], ":k": "original"})
        self.repo._table.update_item(Key={"entity_id": group["entity_id"]},
            UpdateExpression="SET #s=:s", ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={":s": "active"})
        self.repo.set_cloud_project_group_grant("owner", group["group_id"], "recipient", "viewer")

    def test_preparation_preserves_history_head_binding_and_viewer_comments(self):
        fixture = self.fixture
        self.assertEqual(fixture.post(project="team-project", actor="recipient")[0], 200)
        head = copy.deepcopy(fixture.head("team-project"))
        before = fixture.request(project="team-project", actor="recipient")
        self.assertEqual(before[0], 200, before)
        self.share()
        after = fixture.request(project="team-project", actor="recipient")
        self.assertEqual(after[0], 200, after)
        self.assertEqual(after[1]["document_id"], before[1]["document_id"])
        self.assertEqual(after[1]["entries"], before[1]["entries"])
        self.assertEqual(after[1]["project_binding"]["scope"], "workspace")
        self.assertEqual(fixture.head("team-project"), head)
        self.assertEqual(fixture.post(project="team-project", actor="recipient")[0], 200)

    def test_membership_removal_cannot_be_bypassed_by_retained_view_grant(self):
        self.share()
        self.assertEqual(self.fixture.request(project="team-project", actor="recipient")[0], 200)
        self.repo._table.update_item(Key={"entity_id": "membership#org-1:recipient"},
            UpdateExpression="SET #s=:s", ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={":s": "suspended"})
        self.assertEqual(self.fixture.post(project="team-project", actor="recipient")[0], 403)
        self.assertEqual(self.fixture.rows(), [])

    def test_workspace_family_retains_comments_until_family_or_workspace_is_gone(self):
        self.share()
        self.assertEqual(self.fixture.post(project="team-project", actor="recipient")[0], 200)
        maintenance = ProjectCommentMaintenance(self.repo, table=self.fixture.table,
            accounts=self.fixture.accounts._auth_accounts)
        partition = document_identity("team-project")[0]
        rows = copy.deepcopy(self.fixture.rows())
        self.assertEqual(maintenance.process(partition), 0)
        self.repo._table.delete_item(Key={"entity_id": "cloud_project#team-project"})
        self.assertEqual(maintenance.process(partition), 0)
        self.assertCountEqual(self.fixture.rows(), rows)
        self.repo._table.update_item(Key={"entity_id": "cloud_project_group#team-project"},
            UpdateExpression="SET #s=:s", ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={":s": "deleted"})
        self.assertGreater(maintenance.process(partition), 0)
        self.assertEqual(self.fixture.head("team-project")["status"], "deleted")

    def test_workspace_shared_author_labels_follow_explicit_view_and_removal(self):
        self.share()
        self.assertEqual(self.fixture.post(project="team-project", actor="recipient")[0], 200)
        page = self.fixture.api.read("owner", "owner", "team-project")
        self.assertEqual(page["author_profiles"]["recipient"]["accessLabel"], "Viewer")
        self.repo.set_cloud_project_group_grant("owner", "team-project", "recipient", None)
        page = self.fixture.api.read("owner", "owner", "team-project")
        self.assertEqual(page["author_profiles"]["recipient"]["accessLabel"], "No current access")


if __name__ == "__main__":
    unittest.main()
