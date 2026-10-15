"""Actual transactional download snapshots, using only DynamoDB Local."""
import copy
import os
import unittest
from unittest import mock

import test_cloud_upload_dynamodb as upload_integration

ENDPOINT = upload_integration.ENDPOINT

if ENDPOINT:
    from src.common import app_auth_tokens
    from src.common.cloud_project_downloads import CloudProjectDownloads, DownloadError


@unittest.skipUnless(ENDPOINT, 'Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for Local download checks')
class CloudDownloadDynamoDBTests(unittest.TestCase):
    def setUp(self):
        upload_integration.CloudUploadDynamoDBTests.setUp(self)
        self.fixture.upload()
        self.result = self.fixture.complete()
        self.downloads = CloudProjectDownloads(self.repo)
        patch = mock.patch.object(app_auth_tokens, 'load_app_auth_secret', return_value='local-download-secret')
        patch.start()
        self.addCleanup(patch.stop)

    def manifest(self, caller='owner'):
        return self.downloads.initialize(caller, 'cp-1', 'cp-1')

    def grant(self):
        group = self.repo.get_cloud_project_group('cp-1')
        self.table.put_item(Item={**group, 'status': 'active'})
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'viewer')

    def test_native_transaction_snapshot_and_revoke_before_resume(self):
        self.grant()
        manifest = self.manifest('recipient')
        payload = {'transfer_token': manifest['transfer_token'], 'method': 'GET', 'range': 'bytes=1-3'}
        self.assertEqual(self.downloads.authorize('recipient', payload)['status'], 206)
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', None)
        with self.assertRaises(DownloadError) as raised:
            self.downloads.authorize('recipient', payload)
        self.assertEqual(raised.exception.code, 'ACCESS_DENIED')

    def test_publication_racing_receipt_discovery_retries_to_consistent_manifest(self):
        original = self.repo.get_cloud_project
        fired = False
        def discover(project_id):
            nonlocal fired
            result = original(project_id)
            if not fired:
                fired = True
                self.fixture.upload(operation_id='second', expected_revision=5)
                self.fixture.complete('second')
            return result
        self.repo.get_cloud_project = discover
        manifest = self.manifest()
        self.assertEqual(manifest['revision'], 6)

    def test_prior_receipt_is_pinned_after_publication_and_deletion_blocks_access(self):
        manifest = self.manifest()
        old_key = self.result['document_key']
        self.fixture.upload(operation_id='second', expected_revision=5)
        self.fixture.complete('second')
        result = self.downloads.authorize('owner', {'transfer_token': manifest['transfer_token'], 'method': 'HEAD'})
        self.assertEqual(result['manifest']['revision'], 5)
        self.assertEqual(self.fixture.objects.generate_presigned_url.call_args.kwargs['Params']['Key'], old_key)
        self.table.delete_item(Key={'entity_id': 'cloud_project#cp-1'})
        with self.assertRaises(DownloadError):
            self.downloads.authorize('owner', {'transfer_token': manifest['transfer_token'], 'method': 'GET'})

    def test_changed_receipt_or_group_invariants_are_rejected(self):
        manifest = self.manifest()
        group = self.repo.get_cloud_project_group('cp-1')
        self.table.put_item(Item={**group, 'original_project_id': 'another'})
        with self.assertRaises(DownloadError):
            self.downloads.authorize('owner', {'transfer_token': manifest['transfer_token'], 'method': 'GET'})
