"""Opt-in real S3 SDK contract tests, with all object requests stubbed."""
import os
from pathlib import Path
import sys
import unittest
from unittest import mock
from urllib.parse import parse_qs, urlsplit

ENABLED = os.environ.get("RUN_CLOUD_UPLOAD_SDK_TESTS") == "1"
if ENABLED:
    import boto3
    import boto3.dynamodb.conditions
    import boto3.dynamodb.types
    import botocore.exceptions
    from botocore.config import Config
    from botocore.stub import ANY, Stubber
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    import test_cloud_project_upload_sessions as fixture_module
    from src.common import cloud_object_storage as storage_module
    from src.common.cloud_project_maintenance import CloudProjectMaintenance, GRACE_SECONDS
    from src.common.cloud_project_downloads import CloudProjectDownloads
    from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
    from src.common import app_auth_tokens
    import copy


@unittest.skipUnless(ENABLED, "Set RUN_CLOUD_UPLOAD_SDK_TESTS=1 in a fresh interpreter")
class CloudUploadStorageSDKTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixture_module.UploadFixture()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)

    def check_provider(self, provider):
        with mock.patch.object(storage_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", provider), \
                mock.patch.object(storage_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example" if provider == "r2" else ""):
            client = boto3.client("s3", region_name="us-east-1",
                endpoint_url="https://objects.example" if provider == "r2" else None,
                aws_access_key_id="localtest", aws_secret_access_key="localtest",
                config=Config(signature_version="s3v4"))
            self.fixture.repository._object_client = lambda: client
            initialized = self.fixture.initialize()
            signed_headers = parse_qs(urlsplit(initialized["upload_url"]).query)["X-Amz-SignedHeaders"][0]
            self.assertIn("content-md5", signed_headers.split(";"))
            self.assertIn("content-type", signed_headers.split(";"))
            self.assertEqual("x-amz-server-side-encryption" in signed_headers.split(";"), provider == "s3")
            staging = self.fixture.session()["staging_key"]
            etag = '"opaque-storage-token"'
            with Stubber(client) as stub:
                stub.add_response("head_object", {"ContentLength": len(self.fixture.body), "ETag": etag},
                    {"Bucket": "projects", "Key": staging})
                stub.add_response("copy_object", {"CopyObjectResult": {"ETag": etag},
                    **({"VersionId": "published-version"} if provider == "s3" else {})}, {
                    "Bucket": "projects", "Key": ANY,
                    "CopySource": {"Bucket": "projects", "Key": staging}, "CopySourceIfMatch": etag,
                    "ContentType": "application/octet-stream", "MetadataDirective": "REPLACE",
                    **({"ServerSideEncryption": "AES256"} if provider == "s3" else {}),
                })
                stub.add_response("head_object", {"ContentLength": len(self.fixture.body), "ETag": etag},
                    {"Bucket": "projects", "Key": ANY})
                stub.add_response("delete_object", {}, {"Bucket": "projects", "Key": staging})
                result = self.fixture.complete()
                stub.assert_no_pending_responses()
            self.assertEqual(result["document_revision"], 5)
            self.assertEqual(result["storage_provider"], provider)
            owner_receipt = copy.deepcopy(self.fixture.session())
            self.fixture.table.items['cloud_project_group#cp-1']['status'] = 'active'
            self.fixture.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
            sessions = CloudProjectUploadSessions(self.fixture.repository, allow_editor=True)
            initialized = sessions.initialize('editor', {**self.fixture.payload,
                'operation_id': 'editor-sdk', 'expected_revision': 5})
            editor_headers = parse_qs(urlsplit(initialized['upload_url']).query)['X-Amz-SignedHeaders'][0]
            self.assertIn('content-md5', editor_headers.split(';'))
            staging = self.fixture.table.items[sessions._session_id('editor', 'editor-sdk')]['staging_key']
            with Stubber(client) as stub:
                stub.add_response('head_object', {'ContentLength': len(self.fixture.body), 'ETag': etag},
                    {'Bucket': 'projects', 'Key': staging})
                stub.add_response('copy_object', {'CopyObjectResult': {'ETag': etag},
                    **({'VersionId': 'published-version'} if provider == 's3' else {})}, {
                    'Bucket': 'projects', 'Key': ANY, 'CopySource': {'Bucket': 'projects', 'Key': staging},
                    'CopySourceIfMatch': etag, 'ContentType': 'application/octet-stream', 'MetadataDirective': 'REPLACE',
                    **({'ServerSideEncryption': 'AES256'} if provider == 's3' else {}),
                })
                stub.add_response('head_object', {'ContentLength': len(self.fixture.body), 'ETag': etag},
                    {'Bucket': 'projects', 'Key': ANY})
                stub.add_response('delete_object', {}, {'Bucket': 'projects', 'Key': staging})
                result = sessions.complete('editor', 'editor-sdk')
                stub.assert_no_pending_responses()
            published_session = self.fixture.table.items[result['document_upload_session_id']]
            self.assertEqual((result['document_revision'], result['user_id'], result['updated_by_user_id']), (6, 'owner', 'editor'))
            self.assertEqual(self.fixture.table.items[owner_receipt['entity_id']], owner_receipt)
            # Use the real SDK to sign pinned reads; no object network requests.
            self.fixture.table.transact_get_items = lambda **args: {"Responses": [
                {"Item": copy.deepcopy(self.fixture.table.items.get(entry["Get"]["Key"]["entity_id"], {}))}
                for entry in args["TransactItems"]]}
            with mock.patch.object(app_auth_tokens, "load_app_auth_secret", return_value="sdk-secret"):
                downloads = CloudProjectDownloads(self.fixture.repository)
                manifest = downloads.initialize("owner", "cp-1", "cp-1")
                for method in ("GET", "HEAD"):
                    delivery = downloads.authorize("owner", {"transfer_token": manifest["transfer_token"],
                        "method": method, "range": "bytes=1-3"})
                    query = parse_qs(urlsplit(delivery["upstream_url"]).query)
                    signed = query["X-Amz-SignedHeaders"][0].split(";")
                    self.assertIn("if-match", signed)
                    self.assertEqual("range" in signed, method == "GET")
                    self.assertEqual(query["X-Amz-Expires"], ["60"])
                    self.assertEqual(query.get("versionId"), ["published-version"] if provider == "s3" else None)
                    self.assertEqual(delivery["upstream_headers"]["If-Match"], etag)
            self.assertFalse(result["document_key"].startswith("pending-uploads/"))
            self.fixture.clock += GRACE_SECONDS
            prefix = result["document_key"].rsplit("/", 1)[0] + "/"
            orphan = prefix + "unused.mixroom"
            with Stubber(client) as stub:
                if provider == "s3":
                    stub.add_response("list_object_versions", {"IsTruncated": False,
                        "Versions": [{"Key": staging, "VersionId": "old"}],
                        "DeleteMarkers": [{"Key": staging, "VersionId": "marker"}]},
                        {"Bucket": "projects", "Prefix": staging})
                    stub.add_response("delete_objects", {}, {"Bucket": "projects", "Delete": {
                        "Objects": [{"Key": staging, "VersionId": "old"}, {"Key": staging, "VersionId": "marker"}], "Quiet": True}})
                    stub.add_response("list_object_versions", {"IsTruncated": True,
                        "Versions": [{"Key": result["document_key"], "VersionId": "winner"}],
                        "NextKeyMarker": orphan, "NextVersionIdMarker": "continuation"},
                        {"Bucket": "projects", "Prefix": prefix})
                    stub.add_response("list_object_versions", {"IsTruncated": False,
                        "Versions": [{"Key": orphan, "VersionId": "unused"}]},
                        {"Bucket": "projects", "Prefix": prefix, "KeyMarker": orphan, "VersionIdMarker": "continuation"})
                    deleted = [{"Key": orphan, "VersionId": "unused"}]
                else:
                    stub.add_response("list_objects_v2", {"IsTruncated": False}, {"Bucket": "projects", "Prefix": staging})
                    stub.add_response("list_objects_v2", {"IsTruncated": True,
                        "Contents": [{"Key": result["document_key"]}], "NextContinuationToken": "next"},
                        {"Bucket": "projects", "Prefix": prefix})
                    stub.add_response("list_objects_v2", {"IsTruncated": False, "Contents": [{"Key": orphan}]},
                        {"Bucket": "projects", "Prefix": prefix, "ContinuationToken": "next"})
                    deleted = [{"Key": orphan}]
                stub.add_response("delete_objects", {}, {"Bucket": "projects", "Delete": {"Objects": deleted, "Quiet": True}})
                CloudProjectMaintenance(self.fixture.repository).process(published_session)
                stub.assert_no_pending_responses()

    def test_s3_signing_and_object_adapter(self):
        self.check_provider("s3")

    def test_r2_signing_and_object_adapter(self):
        self.check_provider("r2")


if __name__ == "__main__":
    unittest.main()
