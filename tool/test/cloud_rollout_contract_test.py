"""Public infrastructure contracts captured read-only from the deployed backend.

No AWS connection, live data, credentials or deployment is involved in these
checks. They guard the existing route/resource identities during sharing updates.
"""
import json
import re
import unittest
from pathlib import Path
from urllib.parse import urlsplit

import yaml


class _CloudFormationLoader(yaml.SafeLoader):
    pass


def _intrinsic(loader, tag, node):
    if isinstance(node, yaml.ScalarNode):
        value = loader.construct_scalar(node)
    elif isinstance(node, yaml.SequenceNode):
        value = loader.construct_sequence(node)
    else:
        value = loader.construct_mapping(node)
    return {tag if tag in {"Ref", "Condition"} else "Fn::" + tag: value}


_CloudFormationLoader.add_multi_constructor("!", _intrinsic)


class CloudRolloutContractTests(unittest.TestCase):
    def test_enabled_app_profile_covers_sharing_entry_and_recovery_checks(self):
        root = Path(__file__).resolve().parents[2]
        profile = json.loads((root / 'config/cloud_project_sharing.production.json').read_text())
        required = {
            'CLOUD_PROJECTS_ENABLED', 'CLOUD_PROJECT_COMMENTS_ENABLED',
            'CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED',
            'CLOUD_PROJECT_VIEW_MODE_ENABLED', 'CLOUD_PROJECT_EDITOR_OPENING_ENABLED',
            'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', 'CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED',
            'CLOUD_PROJECT_ACCESS_REFRESH_ENABLED', 'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED',
            'CLOUD_PROJECT_SHARING_ENABLED', 'CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED',
            'CLOUD_PROJECT_INVITATION_LINKS_ENABLED',
        }
        self.assertEqual({key for key in profile if key.endswith('_ENABLED')}, required)
        for key in required:
            self.assertIs(profile[key], True, key)

    def test_normal_app_build_matches_enabled_public_profile(self):
        root = Path(__file__).resolve().parents[2]
        profile = json.loads((root / 'config/cloud_project_sharing.production.json').read_text())
        source = (root / 'lib/config/app_api_config.dart').read_text() + (root / 'lib/helpers/daw_project_access.dart').read_text()
        defaults = dict(re.findall(
            r"(?:bool|String)\.fromEnvironment\(\s*'([A-Z_]+)'\s*,\s*defaultValue:\s*(true|false|'[^']*')", source))
        for key, value in profile.items():
            if key.endswith('_ENABLED'):
                self.assertEqual(defaults.get(key), 'true', key)
            elif key != 'APP_API_BASE_URL':
                self.assertEqual(defaults.get(key), repr(value), key)

    def test_enabled_app_profile_contains_only_public_routing_and_booleans(self):
        root = Path(__file__).resolve().parents[2]
        profile = json.loads((root / 'config/cloud_project_sharing.production.json').read_text())
        routes = {key: value for key, value in profile.items() if not key.endswith('_ENABLED')}
        self.assertEqual(set(routes), {'APP_API_BASE_URL', 'CLOUD_PROJECT_DOWNLOAD_GATEWAY_URL',
                                      'CLOUD_PROJECT_UPLOAD_STORAGE_ORIGINS',
                                      'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL'})
        self.assertTrue(urlsplit(routes['APP_API_BASE_URL']).path.rstrip('/'),
                        'The API deployment stage must be explicit')
        for key, value in routes.items():
            for origin in value.split(','):
                parsed = urlsplit(origin)
                self.assertEqual(parsed.scheme, 'https', key)
                self.assertTrue(parsed.hostname, key)
                self.assertIsNone(parsed.username, key)
                self.assertIsNone(parsed.password, key)
                self.assertFalse(parsed.query or parsed.fragment, key)
                if key in {'CLOUD_PROJECT_UPLOAD_STORAGE_ORIGINS', 'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL'}:
                    self.assertIn(parsed.path, {'', '/'})

    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[2] / "backend/app_api"
        cls.baseline = json.loads((root / "tests/fixtures/deployed_cloud_contract_20261013.json").read_text())
        cls.template = yaml.load((root / "template.yaml").read_text(), Loader=_CloudFormationLoader)

    def test_branded_link_output_is_optional_and_changes_only_its_two_consumers(self):
        parameter = self.template["Parameters"]["CloudProjectPublicLinkBaseUrl"]
        self.assertEqual(parameter["Default"], "")
        configured = set()
        for name, resource in self.template["Resources"].items():
            variables = resource.get("Properties", {}).get("Environment", {}).get("Variables", {})
            if "CLOUD_PROJECT_PUBLIC_LINK_BASE_URL" in variables:
                configured.add(name)
                self.assertEqual(variables["CLOUD_PROJECT_PUBLIC_LINK_BASE_URL"],
                                 {"Ref": "CloudProjectPublicLinkBaseUrl"})
        self.assertEqual(configured, {"CloudProjectSharingFunction", "CloudProjectEmailDeliveryFunction"})

    def test_exact_member_resolution_has_the_same_narrow_link_key_dependency(self):
        function = self.template["Resources"]["CloudProjectInvitationDestinationFunction"]["Properties"]
        self.assertEqual(function["Environment"]["Variables"]["CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME"],
                         {"Ref": "CloudProjectShareLinkSigningKeyParameterName"})
        expected = {"Fn::If": ["HasShareLinkSigningParameter", {"Statement": [{"Effect": "Allow",
            "Action": "ssm:GetParameter", "Resource": {"Fn::Sub":
            "arn:${AWS::Partition}:ssm:${AWS::Region}:${AWS::AccountId}:parameter${CloudProjectShareLinkSigningKeyParameterName}"}}]},
            {"Ref": "AWS::NoValue"}]}
        self.assertIn(expected, function["Policies"])

    def test_sharing_profile_photos_reuse_read_only_storage_configuration(self):
        download = self.template["Resources"]["CloudProjectDownloadAuthorizationFunction"]["Properties"]
        for name in ("CloudProjectInvitationDestinationFunction",):
            with self.subTest(function=name):
                function = self.template["Resources"][name]["Properties"]
                for key in ("CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_PARAMETER_NAME",
                            "CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_SECRET_ARN"):
                    self.assertEqual(function["Environment"]["Variables"][key],
                                     download["Environment"]["Variables"][key])
                statements = [statement for policy in function["Policies"]
                              if isinstance(policy, dict) for statement in policy.get("Statement", [])]
                storage = [statement for statement in statements
                           if str(statement.get("Action", "")).startswith("s3:")]
                self.assertEqual(storage, [{"Effect": "Allow", "Action": "s3:GetObject",
                    "Resource": {"Fn::Sub": "${CloudProjectDocumentsBucket.Arn}/profile-avatars/users/*"}}])
                for condition, action, resource in (
                    ("HasDownloadR2Parameter", "ssm:GetParameter", {"Fn::Sub":
                     "arn:${AWS::Partition}:ssm:${AWS::Region}:${AWS::AccountId}:parameter${CloudProjectDownloadR2SecretParameterName}"}),
                    ("HasDownloadR2SecretArn", "secretsmanager:GetSecretValue", {"Ref": "CloudProjectDownloadR2SecretArn"}),
                ):
                    self.assertIn({"Fn::If": [condition, {"Statement": [{"Effect": "Allow",
                        "Action": action, "Resource": resource}]}, {"Ref": "AWS::NoValue"}]}, function["Policies"])

    def test_workspace_preparation_uses_writer_credentials_and_scoped_object_permissions(self):
        resources = self.template["Resources"]
        function = resources["CloudProjectSharingFunction"]["Properties"]
        writer = self.template["Globals"]["Function"]
        for key in ("CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_PARAMETER_NAME",
                    "CLOUD_PROJECT_R2_SECRET_ACCESS_KEY_SECRET_ARN"):
            self.assertEqual(function["Environment"]["Variables"][key],
                             writer["Environment"]["Variables"][key])
        statements = [statement for policy in function["Policies"]
                      if isinstance(policy, dict) for statement in policy.get("Statement", [])]
        self.assertIn({"Effect": "Allow", "Action": "ssm:GetParameter", "Resource": {"Fn::Sub":
            "arn:${AWS::Partition}:ssm:${AWS::Region}:${AWS::AccountId}:parameter${CloudProjectR2SecretAccessKeyParameterName}"}}, statements)
        writes = [statement for statement in statements
                  if "s3:PutObject" in statement.get("Action", [])]
        self.assertEqual(len(writes), 1)
        self.assertEqual(writes[0]["Resource"], [
            {"Fn::Sub": "${CloudProjectDocumentsBucket.Arn}/pending-uploads/sessions/*"},
            {"Fn::Sub": "${CloudProjectDocumentsBucket.Arn}/cloud-project-groups/*"}])

    def test_deployed_resources_keep_their_identity_and_type(self):
        current = self.template["Resources"]
        for name, kind in self.baseline["resource_types"].items():
            with self.subTest(resource=name):
                self.assertIn(name, current)
                self.assertEqual(current[name]["Type"], kind)

    def test_existing_routes_keep_their_handler_and_api_binding(self):
        routes = []
        for name, resource in self.template["Resources"].items():
            for event in resource.get("Properties", {}).get("Events", {}).values():
                if event.get("Type") == "Api":
                    props = event["Properties"]
                    routes.append([name, props["Path"], props["Method"].lower(), props.get("RestApiId")])
        for route in self.baseline["routes"]:
            with self.subTest(route=route[:3]):
                self.assertIn(route, routes)

    def test_cloud_and_account_tables_remain_additive_and_retained(self):
        for name, before in self.baseline["tables"].items():
            with self.subTest(table=name):
                after = self.template["Resources"][name]
                for field in ("DeletionPolicy", "UpdateReplacePolicy"):
                    self.assertEqual(before.get(field), after.get(field))
                for field in ("TableName", "KeySchema", "BillingMode", "DeletionProtectionEnabled", "TimeToLiveSpecification"):
                    self.assertEqual(before["Properties"].get(field), after["Properties"].get(field))
                indexes = {i["IndexName"]: i for i in after["Properties"].get("GlobalSecondaryIndexes", [])}
                for index in before["Properties"].get("GlobalSecondaryIndexes", []):
                    self.assertEqual(indexes.get(index["IndexName"]), index)

    def test_sharing_rollout_requires_explicit_activation(self):
        parameters = self.template["Parameters"]
        for name in ("CloudProjectUploadSessionsEnabled", "CloudProjectEditorUploadsEnabled",
                     "CloudProjectMaintenanceEnabled", "CloudProjectAuthenticatedDownloadsEnabled",
                     "CloudProjectSharingEnabled", "CloudProjectInvitationLinksEnabled",
                     "CloudProjectEmailDeliveryEnabled"):
            with self.subTest(parameter=name):
                self.assertEqual(parameters[name]["Default"], "false")

    def test_transaction_reads_use_the_underlying_item_permission(self):
        # DynamoDB transactions authorize GetItem, not the API method name.
        # https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transaction-apis-iam.html
        def actions(value):
            found = set()
            if isinstance(value, dict):
                action = value.get("Action", [])
                found.update([action] if isinstance(action, str) else action)
                for child in value.values():
                    found.update(actions(child))
            elif isinstance(value, list):
                for child in value:
                    found.update(actions(child))
            return found
        for name in ("CloudProjectSharingFunction", "CloudProjectInvitationDestinationFunction",
                     "CloudProjectDownloadAuthorizationFunction"):
            with self.subTest(function=name):
                permitted = actions(self.template["Resources"][name]["Properties"]["Policies"])
                self.assertNotIn("dynamodb:TransactGetItems", permitted)
                self.assertNotIn("dynamodb:TransactWriteItems", permitted)
                self.assertIn("dynamodb:GetItem", permitted)

    def test_signup_can_only_seed_quota_in_an_atomic_account_birth(self):
        policies = self.template["Resources"]["SocialAuthApiFunction"]["Properties"]["Policies"]
        grants = [statement for policy in policies if isinstance(policy, dict)
                  for statement in policy.get("Statement", [])
                  if statement.get("Resource") == {"Fn::GetAtt": "CollaborationTable.Arn"}]
        self.assertEqual(len(grants), 1)
        self.assertEqual(grants[0]["Action"], "dynamodb:PutItem")
        self.assertEqual(grants[0]["Condition"], {
            "StringEquals": {"dynamodb:EnclosingOperation": "TransactWriteItems"},
            "ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["cloud_project_quota#*"]},
        })

    def test_cloud_schedules_preserve_disabled_state_through_sam(self):
        # SAM treats an intrinsic-valued Enabled property as truthy during
        # transformation. State is passed through to the EventBridge rule.
        for function, event, condition in (
            ("CloudProjectEmailDeliveryFunction", "ProjectEmailDelivery", "CloudProjectEmailDeliveryEnabledCondition"),
            ("CloudProjectMaintenanceFunction", "HourlyMaintenance", "CloudProjectMaintenanceEnabledCondition"),
        ):
            with self.subTest(function=function):
                properties = self.template["Resources"][function]["Properties"]["Events"][event]["Properties"]
                self.assertNotIn("Enabled", properties)
                self.assertEqual(properties["State"], {"Fn::If": [condition, "ENABLED", "DISABLED"]})


if __name__ == "__main__":
    unittest.main()
