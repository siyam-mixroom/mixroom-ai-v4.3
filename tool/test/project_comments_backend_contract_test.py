"""Comments infrastructure/API boundary checks; no AWS calls."""
import json
from pathlib import Path
import sys
import unittest

import yaml
import cloud_rollout_contract_test as rollout

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend/app_api/src"))
from common import project_comments_contract as contract


class ProjectCommentsBackendContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = ROOT / "backend/app_api"
        cls.template = yaml.load((root / "template.yaml").read_text(), Loader=rollout._CloudFormationLoader)
        cls.api = yaml.safe_load((root / "openapi.yaml").read_text())
        cls.function = cls.template["Resources"]["CloudProjectCommentsFunction"]["Properties"]

    def test_only_two_comment_routes_and_existing_bearer_contract(self):
        expected = {("/v1/cloud-projects/{project_id}/comments", "get"),
                    ("/v1/cloud-projects/{project_id}/comments/operations", "post")}
        events = self.function["Events"]
        actual = {(event["Properties"]["Path"], event["Properties"]["Method"]) for event in events.values()}
        self.assertEqual(actual, expected)
        self.assertEqual(self.function["Handler"], "handlers/api_project_comments.handler")
        for path, method in expected:
            operation = self.api["paths"][path][method]
            self.assertEqual(operation["security"], [{"bearerAuth": []}])
            self.assertIn("bearerAuth", self.api["components"]["securitySchemes"])
        page = self.api["components"]["schemas"]["ProjectCommentSnapshotPage"]
        self.assertIn("project_binding", page["required"])
        binding = page["properties"]["project_binding"]
        self.assertEqual(set(binding["required"]),
            {"account_user_id", "project_id", "canonical_project_id", "scope"})
        self.assertEqual(binding["properties"]["scope"]["enum"],
            ["personal", "shared", "workspace"])

    def test_enabled_by_default_and_explicit_local_table_binding(self):
        parameter = self.template["Parameters"]["CloudProjectCommentsEnabled"]
        self.assertEqual(parameter["Default"], "true")
        env = self.function["Environment"]["Variables"]
        self.assertEqual(env["CLOUD_PROJECT_COMMENTS_ENABLED"], {"Ref": "CloudProjectCommentsEnabled"})
        self.assertEqual(env["PROJECT_COMMENTS_TABLE"], {"Ref": "ProjectCommentsTable"})
        self.assertEqual(env["CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME"], {"Ref": "CloudProjectShareLinkSigningKeyParameterName"})

    def test_table_uses_base_partition_reads_and_retains_durable_receipts(self):
        resource = self.template["Resources"]["ProjectCommentsTable"]
        table = resource["Properties"]
        self.assertEqual(resource["DeletionPolicy"], "Retain")
        self.assertEqual(resource["UpdateReplacePolicy"], "Retain")
        self.assertTrue(table["DeletionProtectionEnabled"])
        self.assertTrue(table["PointInTimeRecoverySpecification"]["PointInTimeRecoveryEnabled"])
        self.assertEqual(table["KeySchema"], [{"AttributeName": "document_key", "KeyType": "HASH"},
                                             {"AttributeName": "entity_key", "KeyType": "RANGE"}])
        for key in ("GlobalSecondaryIndexes", "LocalSecondaryIndexes", "StreamSpecification", "TimeToLiveSpecification"):
            self.assertNotIn(key, table)

    def test_profile_signing_reuses_read_only_download_credentials(self):
        env = self.function["Environment"]["Variables"]
        self.assertEqual(env.get("CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_PARAMETER_NAME"),
                         {"Ref": "CloudProjectDownloadR2SecretParameterName"})
        self.assertEqual(env.get("CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_SECRET_ARN"),
                         {"Ref": "CloudProjectDownloadR2SecretArn"})
        policies = json.dumps(self.function["Policies"])
        self.assertNotIn("CloudProjectR2SecretAccessKeySecretArn", policies)
        self.assertNotIn("/r2/cloud-projects/secret-access-key", policies)
        for condition, parameter in (("HasDownloadR2Parameter", "CloudProjectDownloadR2SecretParameterName"),
                                     ("HasDownloadR2SecretArn", "CloudProjectDownloadR2SecretArn")):
            self.assertIn(condition, policies)
            self.assertIn(parameter, policies)

    def test_profile_capture_environment_omits_unused_purchase_webhook_settings(self):
        env = self.template['Resources']['UsersApiFunction']['Properties']['Environment']['Variables']
        globals_env = self.template['Globals']['Function']['Environment']['Variables']
        for key in ('GOOGLE_PUBSUB_AUDIENCE', 'GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL'):
            self.assertEqual(env[key], {'Ref': 'AWS::NoValue'})
            self.assertIn(key, globals_env)  # Purchase-webhook handlers keep their existing configuration.

    def test_iam_cannot_mutate_music_grants_accounts_or_object_storage(self):
        statements = self.function["Policies"][0]["Statement"]
        avatar_reads = 0
        for statement in statements:
            actions = statement["Action"]
            actions = [actions] if isinstance(actions, str) else actions
            if any(action.startswith("s3:") for action in actions):
                # Current author photos need read-only signing permission;
                # music objects and all object-storage mutations stay denied.
                self.assertEqual(actions, ["s3:GetObject"])
                self.assertEqual(statement["Resource"], {
                    "Fn::Sub": "${CloudProjectDocumentsBucket.Arn}/profile-avatars/users/*"})
                avatar_reads += 1
            if any(action in {"dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"} for action in actions):
                self.assertIn(statement["Resource"], [{"Fn::GetAtt": "ProjectCommentsTable.Arn"},
                                                    {"Fn::GetAtt": "AuthRateLimitsTable.Arn"}])
                if statement["Resource"] == {"Fn::GetAtt": "ProjectCommentsTable.Arn"}:
                    self.assertEqual(actions, ["dynamodb:PutItem"])
                    self.assertEqual(statement["Condition"]["StringEquals"], {"dynamodb:EnclosingOperation": "TransactWriteItems"})
                    self.assertEqual(statement["Condition"]["ForAllValues:StringLike"], {"dynamodb:LeadingKeys": ["DOCUMENT#*"]})
        self.assertEqual(avatar_reads, 1)
        self.assertIn("X-Mixroom-Share-Token", self.template["Resources"]["BillingApi"]["Properties"]["Cors"]["AllowHeaders"])
        self.assertTrue(any(statement["Resource"] == {"Fn::GetAtt": "ProjectCommentsTable.Arn"}
            and "dynamodb:ConditionCheckItem" in statement["Action"] for statement in statements))

    def test_cleanup_reuses_schedule_with_narrow_transactional_comment_writes(self):
        maintenance = self.template["Resources"]["CloudProjectMaintenanceFunction"]["Properties"]
        self.assertEqual(maintenance["Environment"]["Variables"]["PROJECT_COMMENTS_TABLE"], {"Ref": "ProjectCommentsTable"})
        statements = maintenance["Policies"][0]["Statement"]
        grants = [row for row in statements if row["Resource"] == {"Fn::GetAtt": "ProjectCommentsTable.Arn"}]
        self.assertTrue(any(row["Action"] == "dynamodb:Scan" for row in grants))
        writes = [row for row in grants if "dynamodb:DeleteItem" in row["Action"]]
        self.assertEqual(len(writes), 1)
        self.assertEqual(set(writes[0]["Action"]), {"dynamodb:PutItem", "dynamodb:DeleteItem"})
        self.assertEqual(writes[0]["Condition"], {
            "StringEquals": {"dynamodb:EnclosingOperation": "TransactWriteItems"},
            "ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["DOCUMENT#*"]}})
        account = [row for row in statements if row["Resource"] == {"Fn::GetAtt": "AuthAccountsTable.Arn"}]
        self.assertEqual(account[0]["Action"], ["dynamodb:GetItem", "dynamodb:ConditionCheckItem"])
        self.assertNotIn("CLOUD_PROJECT_COMMENTS_ENABLED", maintenance["Environment"]["Variables"])
        self.assertEqual(set(maintenance["Events"]), {"HourlyMaintenance"})

    def test_public_schema_matches_typed_operations_and_unicode_limits(self):
        schema = self.api["components"]["schemas"]["ProjectCommentCreateOperation"]
        self.assertFalse(schema["additionalProperties"])
        self.assertEqual(schema["properties"]["type"]["enum"], ["create_thread"])
        self.assertEqual(schema["properties"]["text"]["maxLength"], contract.MESSAGE_SCALARS)
        for authority in ("role", "actor", "authorRef", "memberRef", "document_id"):
            self.assertNotIn(authority, schema["properties"])
        schemas = self.api["components"]["schemas"]
        self.assertEqual({item["$ref"].rsplit("/", 1)[-1] for item in schemas["ProjectCommentOperation"]["oneOf"]},
            {"ProjectCommentCreateOperation", "ProjectCommentReplyOperation", "ProjectCommentResolutionOperation",
             "ProjectCommentEditOperation", "ProjectCommentMessageDeleteOperation", "ProjectCommentThreadDeleteOperation",
             "ProjectCommentThreadImportOperation", "ProjectCommentReplyImportOperation"})
        reply, resolution = schemas["ProjectCommentReplyOperation"], schemas["ProjectCommentResolutionOperation"]
        self.assertFalse(reply["additionalProperties"])
        self.assertEqual(reply["properties"]["type"]["enum"], ["add_reply"])
        self.assertEqual(reply["properties"]["text"]["maxLength"], contract.MESSAGE_SCALARS)
        self.assertNotIn("anchor", reply["properties"])
        self.assertFalse(resolution["additionalProperties"])
        self.assertEqual(resolution["properties"]["resolved"]["type"], "boolean")
        self.assertIn("expected_thread_version", resolution["required"])
        for name, operation, version in (("ProjectCommentEditOperation", "edit_message", "expected_message_version"),
                ("ProjectCommentMessageDeleteOperation", "delete_message", "expected_message_version"),
                ("ProjectCommentThreadDeleteOperation", "delete_thread", "expected_thread_version")):
            schema = schemas[name]
            self.assertFalse(schema["additionalProperties"])
            self.assertEqual(schema["properties"]["type"]["enum"], [operation])
            self.assertIn(version, schema["required"])
            self.assertEqual(schema["properties"][version]["maximum"], contract.MAX_INTEGER)
            for authority in ("actor", "role", "moderator", "deletedAtUtc", "editedAtUtc", "created_at_utc"):
                self.assertNotIn(authority, schema["properties"])
            for name in ("operation_id", "thread_id", "message_id"):
                if name in schema["properties"]:
                    self.assertEqual(schema["properties"][name], schemas["ProjectCommentCreateOperation"]["properties"][name])
        self.assertIn("editedAtUtc", schemas["ProjectCommentMessage"]["properties"])

    def test_import_contract_separates_history_from_server_authority(self):
        schemas = self.api["components"]["schemas"]
        for name, operation in (("ProjectCommentThreadImportOperation", "import_thread"),
                ("ProjectCommentReplyImportOperation", "import_reply")):
            schema = schemas[name]
            self.assertFalse(schema["additionalProperties"])
            self.assertEqual(schema["properties"]["type"]["enum"], [operation])
            self.assertIn("source_document_id", schema["required"])
            self.assertIn("historical_message", schema["required"])
            for key in ("operation_id", "thread_id", "message_id", "source_document_id"):
                self.assertEqual(schema["properties"][key], schemas["ProjectCommentCreateOperation"]["properties"]["operation_id"])
            for key in ("actor", "role", "memberRef", "document_id", "importedBy", "provenance"):
                self.assertNotIn(key, schema["properties"])
        self.assertIn("historical_thread", schemas["ProjectCommentThreadImportOperation"]["required"])
        self.assertNotIn("historical_thread", schemas["ProjectCommentReplyImportOperation"]["properties"])
        message = schemas["ProjectCommentHistoricalMessage"]
        self.assertFalse(message["additionalProperties"])
        self.assertFalse(message["properties"]["authorDisplaySnapshot"]["additionalProperties"])
        self.assertEqual(message["properties"]["originalText"]["maxLength"], contract.MESSAGE_SCALARS)
        for key in ("provenance", "importedBy", "version", "serverCreatedAtUtc", "avatarUrl"):
            self.assertNotIn(key, message["properties"])
        self.assertEqual(schemas["ProjectCommentMessage"]["properties"]["provenance"]["enum"], ["serverVerified", "imported"])
        self.assertIn("canImportComments", schemas["ProjectCommentSnapshotPage"]["properties"]["capabilities"]["required"])

    def test_new_schema_references_resolve_without_new_security_mechanisms(self):
        roots = [value for name, value in self.api["components"]["schemas"].items() if name.startswith("ProjectComment")]
        def walk(value):
            if isinstance(value, dict):
                if "$ref" in value:
                    reference = value["$ref"]
                    self.assertTrue(reference.startswith("#/"))
                    target = self.api
                    for part in reference[2:].split("/"):
                        target = target[part]
                for child in value.values():
                    walk(child)
            elif isinstance(value, list):
                for child in value:
                    walk(child)
        for schema in roots:
            walk(schema)
        self.assertEqual(set(self.api["components"]["securitySchemes"]), {"bearerAuth", "downloadGatewayKey", "cloudDownloadToken"})
