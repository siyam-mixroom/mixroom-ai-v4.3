"""Rollback/re-enable rehearsals on retained real DynamoDB Local records."""
import copy
import unittest

import test_cloud_upload_dynamodb as upload_tests


@unittest.skipUnless(upload_tests.ENDPOINT, 'Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for rollback checks')
class CloudRollbackDynamoDBTests(unittest.TestCase):
    def setUp(self):
        upload_tests.CloudUploadDynamoDBTests.setUp(self)

    def restored_repository(self):
        restored = type(self.repo)()
        restored._table = self.table
        restored._object_client = self.fixture.repository._object_client
        restored._personal_cloud_quota_entitlement = self.repo._personal_cloud_quota_entitlement
        restored.list_memberships = self.repo.list_memberships
        restored._list_by_index = self.repo._list_by_index
        return restored

    def test_pending_reservation_survives_invalidation_and_reconciled_restore(self):
        first_size = len(self.fixture.body)
        self.fixture.upload()
        winning = self.fixture.complete()
        self.fixture.body = b'a' * 180
        self.fixture.upload(operation_id='next', expected_revision=5, size_bytes=180,
            content_md5=upload_tests.base64.b64encode(upload_tests.hashlib.md5(self.fixture.body).digest()).decode())
        source = self.repo.get_cloud_project('cp-1')
        group = self.repo.get_cloud_project_group('cp-1')
        invalid = self.repo.invalidate_cloud_project_owner_quota('owner')
        self.assertFalse(invalid['ready'])
        self.assertEqual(int(invalid['reserved_bytes']), 180 - first_size)
        with self.assertRaisesRegex(ValueError, 'not ready'):
            self.repo.complete_cloud_project_upload_session('owner', 'next')
        restored = self.restored_repository()
        self.assertEqual(restored.get_cloud_project('cp-1'), source)
        self.assertEqual(restored.get_cloud_project_group('cp-1'), group)
        self.assertIn(('projects', winning['document_key']), self.fixture.objects.objects)
        # Old request shapes remain usable for an ungrouped project while
        # ledgers are unready. Restoration reconciles that pending growth too.
        restored.create_cloud_project_upload('owner', {'project_id': 'legacy', 'size_bytes': 32})
        ready = restored.reconcile_cloud_project_owner_quota('owner')
        self.assertTrue(ready['ready'])
        self.assertEqual((int(ready['project_count']), int(ready['published_bytes']), int(ready['reserved_bytes'])),
                         (2, first_size, 180 - first_size + 32))
        result = restored.complete_cloud_project_upload_session('owner', 'next')
        self.assertEqual(int(result['document_revision']), 6)
        quota = restored._cloud_quota().read('owner')
        self.assertEqual((int(quota['published_bytes']), int(quota['reserved_bytes'])), (180, 32))
        self.assertEqual(restored.complete_cloud_project_upload_session('owner', 'next'), result)
        self.assertIn(('projects', winning['document_key']), self.fixture.objects.objects)

    def test_restored_backend_keeps_grouped_legacy_writes_blocked_and_receipt(self):
        self.fixture.upload()
        winner = self.fixture.complete()
        before = copy.deepcopy(self.repo.get_cloud_project('cp-1'))
        self.repo.invalidate_cloud_project_owner_quota('owner')
        restored = self.restored_repository()
        with self.assertRaisesRegex((PermissionError, ValueError), '(?i)(updat|sharing|shared)'):
            restored.create_cloud_project_upload('owner', {'project_id': 'cp-1', 'size_bytes': 180})
        with self.assertRaisesRegex((PermissionError, ValueError), '(?i)(updat|sharing|shared)'):
            restored.delete_personal_cloud_project('owner', 'cp-1')
        self.assertEqual(restored.get_cloud_project('cp-1'), before)
        self.assertIn(('projects', winner['document_key']), self.fixture.objects.objects)
        restored.reconcile_cloud_project_owner_quota('owner')
        self.assertEqual(restored.complete_cloud_project_upload_session('owner', 'save-1'), winner)
