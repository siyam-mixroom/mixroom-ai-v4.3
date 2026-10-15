"""Account/empty-ledger creation uses real atomic DynamoDB Local writes."""
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock
from uuid import uuid4

import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, "Requires DynamoDB Local")
class CloudOwnerBirthDynamoDBTests(unittest.TestCase):
    def setUp(self):
        integration.CloudUploadDynamoDBTests.setUp(self)
        from common import config
        from common.repository import BillingRepository, TypeSerializer
        self.auth_table = integration.boto3.resource("dynamodb", endpoint_url=integration.ENDPOINT,
            region_name="us-east-1", aws_access_key_id="localtest", aws_secret_access_key="localtest",
            config=integration.Config(connect_timeout=2, read_timeout=10,
                retries={"max_attempts": 0})).create_table(
            TableName="cloud-birth-accounts-" + uuid4().hex,
            KeySchema=[{"AttributeName": "user_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "user_id", "AttributeType": "S"}],
            BillingMode="PAY_PER_REQUEST")
        self.addCleanup(self.auth_table.delete)
        self.billing = BillingRepository.__new__(BillingRepository)
        self.billing._auth_accounts = self.auth_table
        self.billing._serializer = TypeSerializer()
        self.billing._ddb_client = integration.boto3.client("dynamodb",
            endpoint_url=integration.ENDPOINT, region_name="us-east-1",
            aws_access_key_id="localtest", aws_secret_access_key="localtest",
            config=integration.Config(connect_timeout=2, read_timeout=10, retries={"max_attempts": 0}))
        patch = mock.patch.object(config, "COLLABORATION_TABLE", self.table.name)
        patch.start()
        self.addCleanup(patch.stop)
        self.user = "user_" + uuid4().hex
        self.account = {"user_id": self.user, "email": "fresh@example.com",
                        "email_verified": False, "updated_at": "2026-10-13T00:00:00Z"}

    def read(self, key):
        return self.table.get_item(Key={"entity_id": key}, ConsistentRead=True).get("Item", {})

    def auth(self):
        return self.auth_table.get_item(Key={"user_id": self.user}, ConsistentRead=True).get("Item", {})

    def test_fresh_birth_publishes_without_operator_scan_or_an_extra_slot(self):
        from common.cloud_project_upload_sessions import personal_cloud_project_id
        self.billing.create_auth_account_with_cloud_quota(self.account)
        ledger = self.read("cloud_project_quota#" + self.user)
        self.assertTrue(ledger["ready"])
        self.assertEqual(tuple(ledger[k] for k in ("project_count", "published_bytes", "reserved_bytes")), (0, 0, 0))
        project_id = personal_cloud_project_id(self.user, "fresh-local")
        payload = {**self.fixture.payload, "project_id": project_id, "source_mode": "create_original",
                   "local_project_id": "fresh-local", "expected_revision": 0}
        with mock.patch.object(self.table, "scan", side_effect=AssertionError("No request-time scan")):
            upload = self.repo.initialize_cloud_project_upload_session(self.user, payload)
            self.fixture.objects.upload(upload["upload_url"], self.fixture.body)
            result = self.repo.complete_cloud_project_upload_session(self.user, payload["operation_id"])
        self.assertEqual(result["document_revision"], 1)
        self.assertEqual(result["user_id"], self.user)
        ledger = self.read("cloud_project_quota#" + self.user)
        self.assertEqual(tuple(ledger[k] for k in ("project_count", "published_bytes", "reserved_bytes")),
                         (1, len(self.fixture.body), 0))
        # An SDK retry of the identical birth returns its historical success and
        # cannot reset accounting already changed by publication.
        self.billing.create_auth_account_with_cloud_quota(self.account)
        self.assertEqual(self.read("cloud_project_quota#" + self.user), ledger)

    def test_existing_quota_prevents_account_creation_and_is_not_reset(self):
        ledger = {"entity_id": "cloud_project_quota#" + self.user, "owner_user_id": self.user,
                  "entity_type": "cloud_project_quota", "ready": True, "mutation_version": 7,
                  "project_count": 2, "published_bytes": 100, "reserved_bytes": 50,
                  "updated_at": "2026-10-12T00:00:00Z"}
        self.table.put_item(Item=ledger)
        with self.assertRaises(integration.botocore.exceptions.ClientError):
            self.billing.create_auth_account_with_cloud_quota(self.account)
        self.assertEqual(self.auth(), {})
        self.assertEqual(self.read(ledger["entity_id"]), ledger)

    def test_existing_account_prevents_zero_ledger_creation(self):
        existing = {**self.account, "email": "existing@example.com"}
        self.auth_table.put_item(Item=existing)
        with self.assertRaises(integration.botocore.exceptions.ClientError):
            self.billing.create_auth_account_with_cloud_quota(self.account)
        self.assertEqual(self.auth(), existing)
        self.assertEqual(self.read("cloud_project_quota#" + self.user), {})

    def test_different_births_for_one_identity_have_one_atomic_winner(self):
        def create(email):
            try:
                self.billing.create_auth_account_with_cloud_quota({**self.account, "email": email})
                return email
            except integration.botocore.exceptions.ClientError:
                return None
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(create, ["one@example.com", "two@example.com"]))
        winners = [value for value in results if value]
        self.assertEqual(len(winners), 1)
        self.assertEqual(self.auth()["email"], winners[0])
        self.assertEqual(self.read("cloud_project_quota#" + self.user)["project_count"], 0)


if __name__ == "__main__":
    unittest.main()
