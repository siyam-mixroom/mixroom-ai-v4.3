"""Editor invitation/removal over real authenticated handlers and transactions."""
import base64
import copy
import hashlib
import importlib
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_cloud_owner_upload_dynamodb as owner_tests
import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, 'Requires actual DynamoDB Local')
class EditorSharingDynamoDBTests(unittest.TestCase):
    def setUp(self):
        owner_tests.OwnerUploadDynamoDBTests.setUp(self)
        repository = importlib.import_module('common.collaboration_repository').CollaborationRepository.__new__(
            importlib.import_module('common.collaboration_repository').CollaborationRepository)
        repository.__dict__.update(self.repo.__dict__)
        self.repo = self.fixture.repository = repository
        uploads = importlib.import_module('common.cloud_project_owner_uploads')
        self.owner_api = uploads.CloudProjectOwnerUploads(self.repo, self.accounts, self.bearer)
        initialized = self.owner_api.initialize('cp-1', self.fixture.payload)
        self.fixture.objects.upload(initialized['upload_url'], self.fixture.body)
        self.owner_api.complete('cp-1', 'save-1')
        self.handler = importlib.import_module('src.handlers.api_cloud_project_sharing')
        self.module = importlib.import_module('common.cloud_project_sharing')
        self.sharing = self.module.CloudProjectSharing(self.repo, self.accounts)
        for patch in (mock.patch.object(self.handler, 'repo', self.repo),
                mock.patch.object(self.handler, 'accounts', self.accounts),
                mock.patch.object(self.handler, 'rate_limiter', None),
                mock.patch.object(self.handler.config, 'CLOUD_PROJECT_SHARING_ENABLED', True),
                mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', True)):
            patch.start(); self.addCleanup(patch.stop)

    def read(self, key):
        return self.table.get_item(Key={'entity_id': key}, ConsistentRead=True).get('Item', {})

    def bearer_for(self, actor):
        return 'Bearer ' + importlib.import_module('common.app_auth_tokens').mint_token({'sub': actor, 'sid': actor})

    def request(self, method, path, payload=None, actor='owner', query=None, **extra):
        result = self.handler.handler({'httpMethod': method, 'path': path,
            'headers': {'Authorization': self.bearer_for(actor)}, 'body': json.dumps(payload) if payload else None,
            'queryStringParameters': query, **extra}, None)
        return result['statusCode'], json.loads(result['body'])

    def invite(self, operation='editor-invite', role='editor', recipient='recipient'):
        return self.request('POST', '/v1/cloud-projects/groups/cp-1/grants',
            {'operation_id': operation, 'recipient': recipient, 'role': role})

    def version(self):
        return self.sharing.grant_version(self.repo.get_cloud_project_group_grant('cp-1', 'recipient'))

    def remove(self, operation='editor-remove', expected=None):
        return self.request('DELETE', '/v1/cloud-projects/groups/cp-1/grants/recipient',
            {'operation_id': operation, 'expected_grant_version': expected or self.version()})

    def editor_upload(self, operation='editor-save'):
        body = self.fixture.body + b'editor growth'
        payload = {**self.fixture.payload, 'operation_id': operation, 'expected_revision': 5,
            'size_bytes': len(body), 'content_md5': base64.b64encode(hashlib.md5(body).digest()).decode()}
        api = importlib.import_module('common.cloud_project_owner_uploads').CloudProjectOwnerUploads(
            self.repo, self.accounts, self.bearer_for('recipient'))
        initialized = api.initialize('cp-1', payload)
        self.fixture.objects.upload(initialized['upload_url'], body)
        return api

    def test_actual_http_editor_activation_and_backwards_compatible_listing(self):
        source, quota = self.read('cloud_project#cp-1'), self.read('cloud_project_quota#owner')
        self.assertEqual(self.invite()[0], 200)
        self.assertEqual(self.repo.get_cloud_project_group('cp-1')['status'], 'active')
        for opt_in, expected in ((None, []), ('false', []), ('true', ['editor'])):
            code, page = self.request('GET', '/v1/cloud-projects/groups/me', actor='recipient',
                query={'view': 'shared', **({'include_editor': opt_in} if opt_in is not None else {})})
            self.assertEqual(code, 200)
            self.assertEqual([p['role'] for p in page['cloud_projects']], expected)
            for row in page['cloud_projects']: self.assertFalse(row['can_write'])
        self.assertEqual(source, self.read('cloud_project#cp-1'))
        self.assertEqual(quota, self.read('cloud_project_quota#owner'))

    def test_concurrent_opposite_invitations_have_one_winning_role(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda role: self.invite(operation=role, role=role), ('viewer', 'editor')))
        self.assertEqual(sorted(code for code, _ in results), [200, 409])
        winning = next(row for code, row in results if code == 200)
        self.assertEqual(next(row['code'] for code, row in results if code == 409), 'EXISTING_ACCESS_DIFFERS')
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1', 'recipient')['role'], winning['role'])

    def test_old_operations_and_delayed_removal_cannot_change_reinvitation(self):
        original = self.invite()[1]
        expected = self.version()
        removed = self.remove(expected=expected)[1]
        current = self.invite(operation='viewer-reinvite', role='viewer')[1]
        self.assertEqual(self.invite()[1], original)
        self.assertEqual(self.remove(expected=expected)[1], removed)
        self.assertEqual(self.remove(operation='delayed', expected=expected)[1]['code'], 'ACCESS_CHANGED')
        grant = self.repo.get_cloud_project_group_grant('cp-1', 'recipient')
        self.assertEqual((grant['status'], grant['role'], grant['invitation_id']), ('active', 'viewer', current['invitation_id']))

    def test_editor_same_role_noop_and_altered_operation_conflict(self):
        result = self.invite()[1]
        version = self.repo.get_cloud_project_group('cp-1')['access_version']
        repeated = self.invite(operation='same-role')[1]
        self.assertEqual(repeated['outcome'], 'already_has_access')
        self.assertEqual(repeated['email_event'], {'status': 'not_queued'})
        self.assertEqual(self.invite()[1], result)
        self.assertEqual(self.invite(role='viewer')[1]['code'], 'OPERATION_ID_CONFLICT')
        self.assertEqual(self.repo.get_cloud_project_group('cp-1')['access_version'], version)

    def test_cursor_mode_is_bound_in_real_paginated_index(self):
        self.invite()
        page = self.sharing.shared('recipient', include_editor=True, limit=1)
        self.assertIsNotNone(page['next_cursor'])
        with self.assertRaises(self.module.SharingError) as raised:
            self.sharing.shared('recipient', cursor=page['next_cursor'])
        self.assertEqual(raised.exception.code, 'INVALID_CURSOR')
        self.sharing.shared('recipient', include_editor=True, cursor=page['next_cursor'])

    def test_pending_growth_removal_releases_owner_reservation_once(self):
        self.invite()
        api = self.editor_upload()
        self.assertGreater(self.read('cloud_project_quota#owner')['reserved_bytes'], 0)
        self.assertEqual(self.remove()[0], 200)
        with self.assertRaises(importlib.import_module('common.cloud_upload_errors').UploadDenied) as raised:
            api.complete('cp-1', 'editor-save')
        self.assertEqual(raised.exception.code, 'ACCESS_DENIED')
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'], 0)
        api.abort('cp-1', 'editor-save')
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'], 0)
        self.assertEqual(self.read('cloud_project#cp-1')['document_revision'], 5)
        self.assertFalse(self.read('cloud_project_quota#recipient'))

    def test_committed_editor_publication_survives_real_removal_and_owner_viewer_downloads(self):
        self.invite(); self.invite(operation='viewer', role='viewer', recipient='other')
        api = self.editor_upload()
        result = api.complete('cp-1', 'editor-save')
        self.assertEqual(result['publication']['revision'], 6)
        self.remove()
        downloads = importlib.import_module('common.cloud_project_downloads').CloudProjectDownloads(self.repo)
        for actor in ('owner', 'other'):
            manifest = downloads.initialize(actor, 'cp-1', 'cp-1')
            self.assertEqual(manifest['revision'], 6)
            self.assertEqual(manifest['owner_user_id'], 'owner')
        with self.assertRaises(importlib.import_module('common.cloud_project_downloads').DownloadError):
            downloads.initialize('recipient', 'cp-1', 'cp-1')
        self.assertEqual(api.status('cp-1', 'editor-save')['publication'], result['publication'])

    def test_real_editor_email_and_removal_acceptance_preserve_other_records(self):
        result = self.invite()[1]
        module = importlib.import_module('common.cloud_project_email')
        sender = mock.Mock(return_value='local-editor-message')
        delivery = module.CloudProjectEmailDelivery(self.repo, self.accounts, sender)
        with mock.patch.object(module.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', True), \
                mock.patch.object(module.config, 'CLOUD_PROJECT_INVITATION_LINKS_ENABLED', True), \
                mock.patch.object(module.config, 'CLOUD_PROJECT_PUBLIC_API_BASE_URL', 'https://api.test/prod'):
            event = 'cloud_project_email_event#' + result['invitation_id'].split('#')[1]
            self.assertEqual(delivery.process(event), 'accepted')
            self.assertIn('invited you to edit', sender.call_args.args[0]['TextBody'])
            self.assertEqual(delivery.process(event), 'ignored')
            removed = self.remove()[1]
            event = 'cloud_project_email_event#' + hashlib.sha256(removed['removal_id'].encode()).hexdigest()
            self.assertEqual(delivery.process(event), 'accepted')
            self.assertIn('Previously downloaded', sender.call_args.args[0]['TextBody'])

    def test_protected_editor_sharing_artifact_replays_retained_roles_and_receipts(self):
        import os
        from pathlib import Path
        import subprocess
        import sys
        import tarfile
        import tempfile
        archive = Path(os.environ.get('CLOUD_EDITOR_SHARING_ROLLBACK_ARCHIVE', ''))
        self.assertTrue(archive.is_file(), 'Set the verified Editor-sharing rollback archive')
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(),
            '2ec09837f50684d149aad5c2ffc198b18f77513729112b313e9bd56ed056301a')
        invitation = self.invite()[1]
        version = self.version()
        removal = self.remove(expected=version)[1]
        current = self.invite(operation='editor-reinvite')[1]
        event = next(row for row in self.table.scan(ConsistentRead=True)['Items']
            if row.get('invitation_id') == invitation['invitation_id'] and row['entity_type'] == 'cloud_project_email_event')
        event.update(status='accepted', message_id='retained-provider-receipt')
        self.table.put_item(Item=event)
        before = {row['entity_id']: row for row in self.table.scan(ConsistentRead=True)['Items']}
        script = '''
import json, os, boto3
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository
from common.cloud_project_sharing import CloudProjectSharing
from common.cloud_project_email import CloudProjectEmailDelivery
from common import config
resource = boto3.resource('dynamodb', endpoint_url=os.environ['ROLLBACK_ENDPOINT'], region_name='us-east-1',
    aws_access_key_id='localtest', aws_secret_access_key='localtest')
repo = CollaborationRepository.__new__(CollaborationRepository)
repo._table = resource.Table(os.environ['ROLLBACK_TABLE'])
accounts = BillingRepository.__new__(BillingRepository)
for field, name in json.loads(os.environ['ROLLBACK_ACCOUNTS']).items(): setattr(accounts, field, resource.Table(name))
config.CLOUD_PROJECT_SHARING_ENABLED = config.CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED = True
config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED = True
config.CLOUD_PROJECT_STORAGE_PROVIDER = 's3'; config.CLOUD_PROJECT_DOCUMENTS_BUCKET = 'projects'
sharing = CloudProjectSharing(repo, accounts)
assert sharing.shared('recipient')['cloud_projects'] == []
assert sharing.shared('recipient', include_editor=True)['cloud_projects'][0]['role'] == 'editor'
assert sharing.invite('owner','owner','cp-1',{'operation_id':'editor-invite','recipient':'recipient','role':'editor'})['invitation_id'] == os.environ['OLD_INVITATION']
assert sharing.remove('owner','owner','cp-1','recipient',{'operation_id':'editor-remove','expected_grant_version':os.environ['OLD_VERSION']})['removal_id'] == os.environ['OLD_REMOVAL']
assert repo.get_cloud_project_group_grant('cp-1','recipient')['invitation_id'] == os.environ['CURRENT_INVITATION']
def forbidden_send(payload): raise AssertionError('Accepted events must never send again')
assert CloudProjectEmailDelivery(repo, accounts, forbidden_send).process(os.environ['ACCEPTED_EVENT']) == 'ignored'
print(json.dumps({'editor_sharing_rollback':True,'retained_editor_role':True,'accepted_event_not_resent':True}))
'''
        with tempfile.TemporaryDirectory(prefix='cloud-editor-sharing-rollback-') as root:
            with tarfile.open(archive) as source: source.extractall(root, filter='data')
            environment = {**os.environ, 'PYTHONPATH': str(Path(root) / 'src'), 'PYTHONDONTWRITEBYTECODE': '1',
                'ROLLBACK_ENDPOINT': integration.ENDPOINT, 'ROLLBACK_TABLE': self.table.name,
                'ROLLBACK_ACCOUNTS': json.dumps({field:getattr(self.accounts, field).name for field in
                    ('_users', '_auth_accounts', '_auth_sessions', '_username_claims')}),
                'OLD_INVITATION': invitation['invitation_id'], 'OLD_VERSION': version,
                'OLD_REMOVAL': removal['removal_id'], 'CURRENT_INVITATION': current['invitation_id'],
                'ACCEPTED_EVENT': event['entity_id'], 'AWS_DEFAULT_REGION': 'us-east-1', 'AWS_EC2_METADATA_DISABLED': 'true'}
            result = subprocess.run([sys.executable, '-c', script], cwd=root, env=environment,
                capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(json.loads(result.stdout)['editor_sharing_rollback'])
        after = {row['entity_id']: row for row in self.table.scan(ConsistentRead=True)['Items']}
        self.assertEqual(after, before)
