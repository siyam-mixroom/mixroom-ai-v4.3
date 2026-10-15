"""Production Editor HTTP boundary against actual local cross-table transactions."""
import base64
import copy
import hashlib
import importlib
import json
import os
import sys
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest import mock

import test_cloud_owner_upload_dynamodb as owner_integration
import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, 'Requires actual DynamoDB Local')
class EditorUploadDynamoDBTests(unittest.TestCase):
    def setUp(self):
        owner_integration.OwnerUploadDynamoDBTests.setUp(self)
        # The shared historical fixture imports src.common; the production
        # handler imports common. Use the production repository namespace too,
        # so exception identities (especially contention) match deployed code.
        cls = importlib.import_module('common.collaboration_repository').CollaborationRepository
        repository = cls.__new__(cls)
        repository.__dict__.update(self.repo.__dict__)
        self.repo = self.fixture.repository = repository
        self.owner_api = self.module.CloudProjectOwnerUploads(self.repo, self.accounts, self.bearer)
        self.owner_bearer = self.bearer
        initialized = self.owner_api.initialize('cp-1', self.fixture.payload)
        self.fixture.objects.upload(initialized['upload_url'], self.fixture.body)
        self.owner_api.complete('cp-1', 'save-1')
        group = self.repo.get_cloud_project_group('cp-1')
        self.table.put_item(Item={**group, 'status': 'active'})
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'viewer')
        self.add_actor('editor')
        patch = mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', True)
        patch.start(); self.addCleanup(patch.stop)
        self.bearer = self.token('editor')
        self.api = self.module.CloudProjectOwnerUploads(self.repo, self.accounts, self.bearer)
        self.payload = {**self.fixture.payload, 'operation_id': 'editor-save', 'expected_revision': 5}

    def read(self, key):
        return self.table.get_item(Key={'entity_id': key}, ConsistentRead=True).get('Item', {})

    def add_actor(self, actor):
        self.accounts._auth_accounts.put_item(Item={'user_id': actor})
        self.accounts._auth_sessions.put_item(Item={'session_id': actor, 'user_id': actor})

    def token(self, actor):
        return 'Bearer ' + importlib.import_module('common.app_auth_tokens').mint_token({'sub': actor, 'sid': actor})

    def request(self, method, suffix='', payload=None, enabled=True):
        return owner_integration.OwnerUploadDynamoDBTests.request(self, method, suffix, payload, enabled)

    def upload(self, operation='editor-save', body=None, actor='editor', revision=5):
        body = body or self.fixture.body
        api = self.module.CloudProjectOwnerUploads(self.repo, self.accounts, self.token(actor))
        payload = {**self.payload, 'operation_id': operation, 'expected_revision': revision,
            'size_bytes': len(body), 'content_md5': base64.b64encode(hashlib.md5(body).digest()).decode()}
        result = api.initialize('cp-1', payload)
        if result['status'] == 'pending': self.fixture.objects.upload(result['upload_url'], body)
        return api

    def ledger(self):
        return self.read('cloud_project_quota#owner')

    def test_real_http_editor_publication_and_current_downloads(self):
        before = copy.deepcopy(self.ledger())
        code, initialized = self.request('POST', payload=self.payload)
        self.assertEqual(code, 200)
        self.assertEqual((initialized['owner_user_id'], initialized['uploader_user_id'], initialized['uploader_role']), ('owner', 'editor', 'editor'))
        self.fixture.objects.upload(initialized['upload_url'], self.fixture.body)
        code, result = self.request('POST', '/editor-save/complete')
        self.assertEqual(code, 200)
        self.assertEqual(result['publication']['revision'], 6)
        self.assertEqual(result['cloud_project']['user_id'], 'owner')
        self.assertFalse(result['cloud_project']['can_write'])
        self.assertNotIn('document_key', result['cloud_project'])
        self.assertEqual(self.ledger()['project_count'], before['project_count'])
        self.assertEqual(self.ledger()['reserved_bytes'], 0)
        self.assertFalse(self.read('cloud_project_quota#editor'))
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        downloads = importlib.import_module('common.cloud_project_downloads').CloudProjectDownloads(self.repo)
        for caller in ('owner', 'recipient'):
            manifest = downloads.initialize(caller, 'cp-1', 'cp-1')
            self.assertEqual((manifest['owner_user_id'], manifest['revision']), ('owner', 6))
            self.assertEqual(downloads.authorize(caller, {'method': 'HEAD', 'transfer_token': manifest['transfer_token']})['status'], 200)

    def test_public_gates_roles_and_owner_capacity_errors(self):
        before = copy.deepcopy(self.ledger())
        with mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', False):
            self.assertEqual(self.request('POST', payload=self.payload)[1]['code'], 'EDITOR_PUBLICATION_DISABLED')
        self.assertEqual(self.request('POST', payload=self.payload, enabled=False)[1]['code'], 'PUBLICATION_DISABLED')
        self.add_actor('stranger')
        for caller in ('recipient', 'stranger'):
            self.bearer = self.token(caller)
            self.assertEqual(self.request('POST', payload=self.payload)[1]['code'], 'ACCESS_DENIED')
        self.bearer = self.token('editor')
        self.repo._personal_cloud_quota_entitlement = lambda owner: {
            'capabilities': {'cloud_projects': True}, 'limits': {'cloud_projects': 0, 'storage_gb': 0}}
        code, result = self.request('POST', payload={**self.payload, 'size_bytes': len(self.fixture.body) + 1})
        self.assertEqual((code, result['code']), (403, 'STORAGE_QUOTA_EXCEEDED'))
        self.assertIn("owner's", result['error'])
        self.assertEqual(self.ledger(), before)
        self.assertFalse(self.read('cloud_project_quota#editor'))

    def test_owner_editor_and_two_editors_same_base(self):
        self.add_actor('editor-2')
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor-2', 'editor')
        for actors in (('owner', 'editor'), ('editor', 'editor-2')):
            revision = int(self.repo.get_cloud_project('cp-1')['document_revision'])
            operations = [f'{actor}-{revision}' for actor in actors]
            apis = [self.upload(op, actor=actor, revision=revision) for actor, op in zip(actors, operations)]
            def finish(index):
                try: return apis[index].complete('cp-1', operations[index])['status']
                except (ValueError, PermissionError): return 'conflict'
            with ThreadPoolExecutor(max_workers=2) as pool:
                outcomes = list(pool.map(finish, range(2)))
            self.assertEqual(sorted(outcomes), ['completed', 'conflict'])
            self.assertEqual(self.ledger()['reserved_bytes'], 0)

    def test_grant_change_after_reads_is_checked_in_actual_transaction(self):
        self.upload(body=self.fixture.body + b' growth')
        grant = self.repo.get_cloud_project_group_grant('cp-1', 'editor')
        self.fixture.objects.before_copy = lambda: self.table.put_item(Item={**grant, 'invitation_id': 'later-invitation'})
        code, result = self.request('POST', '/editor-save/complete')
        self.assertEqual((code, result['code']), (409, 'ACCESS_CHANGED'))
        self.assertEqual(self.repo.get_cloud_project('cp-1')['document_revision'], 5)
        self.assertEqual(self.ledger()['reserved_bytes'], 0)

    def test_initialization_grant_race_creates_no_reservation(self):
        original = self.table.meta.client.transact_write_items
        fired = False
        def transaction(**kwargs):
            nonlocal fired
            if not fired:
                fired = True
                grant = self.repo.get_cloud_project_group_grant('cp-1', 'editor')
                self.table.put_item(Item={**grant, 'status': 'revoked'})
            return original(**kwargs)
        with mock.patch.object(self.table.meta.client, 'transact_write_items', side_effect=transaction):
            self.assertNotEqual(self.request('POST', payload=self.payload)[0], 200)
        self.assertEqual(self.ledger()['reserved_bytes'], 0)
        self.assertFalse(self.read(self.api.sessions._session_id('editor', 'editor-save')))

    def test_revocation_downgrade_deletion_and_maintenance_release_owner_growth(self):
        for change in ('revoke', 'downgrade', 'reinvite', 'group-delete', 'source-delete'):
            with self.subTest(change=change):
                group, source = self.repo.get_cloud_project_group('cp-1'), self.repo.get_cloud_project('cp-1')
                self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
                api = self.upload(change, body=self.fixture.body + b' growth')
                def mutate():
                    if change == 'revoke': self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
                    elif change == 'downgrade': self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'viewer')
                    elif change == 'reinvite':
                        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
                        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
                    else: self.table.delete_item(Key={'entity_id': group['entity_id'] if change == 'group-delete' else source['entity_id']})
                self.fixture.objects.before_copy = mutate
                with self.assertRaises((ValueError, PermissionError, FileNotFoundError)):
                    api.complete('cp-1', change)
                self.assertEqual(self.ledger()['reserved_bytes'], 0)
                self.assertEqual(self.read(api.sessions._session_id('editor', change))['status'], 'conflicted')
                if change == 'group-delete': self.table.put_item(Item=group)
                if change == 'source-delete': self.table.put_item(Item=source)

    def test_session_and_account_invalidation_cannot_publish(self):
        self.upload()
        self.fixture.objects.before_copy = lambda: self.accounts._auth_sessions.delete_item(Key={'session_id': 'editor'})
        self.assertEqual(self.request('POST', '/editor-save/complete')[0], 401)
        self.assertEqual(self.repo.get_cloud_project('cp-1')['document_revision'], 5)
        self.add_actor('editor')
        self.fixture.objects.before_copy = lambda: self.accounts._auth_accounts.put_item(Item={'user_id': 'editor', 'status': 'inactive'})
        self.assertEqual(self.request('POST', '/editor-save/complete')[0], 401)
        self.assertEqual(self.repo.get_cloud_project('cp-1')['document_revision'], 5)

    def test_same_size_and_shrink_after_owner_quota_downgrade(self):
        for body in (self.fixture.body, b'smaller'):
            revision = int(self.repo.get_cloud_project('cp-1')['document_revision'])
            operation = 'resize-' + str(revision)
            api = self.upload(operation, body=body, revision=revision)
            entitlement = self.repo._personal_cloud_quota_entitlement
            self.repo._personal_cloud_quota_entitlement = lambda owner: {
                'capabilities': {'cloud_projects': True}, 'limits': {'cloud_projects': 0, 'storage_gb': Decimal(1) / (1024 ** 3)}}
            try: self.assertEqual(api.complete('cp-1', operation)['status'], 'completed')
            finally: self.repo._personal_cloud_quota_entitlement = entitlement
        self.assertEqual(self.ledger()['published_bytes'], len(b'smaller'))
        self.assertEqual(self.ledger()['project_count'], 1)

    def test_disable_status_abort_and_completed_retry_do_not_retarget_grant(self):
        api = self.upload()
        result = api.complete('cp-1', 'editor-save')
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
        grant = self.repo.get_cloud_project_group_grant('cp-1', 'editor')
        with mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', False):
            self.assertEqual(self.request('GET', '/editor-save', enabled=False), (200, result))
            self.assertEqual(self.request('POST', '/editor-save/abort', enabled=False), (200, result))
            self.assertEqual(self.request('POST', '/editor-save/complete'), (200, result))
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1', 'editor'), grant)
        self.upload('pending', revision=6)
        with mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', False):
            self.assertEqual(self.request('POST', '/pending/complete')[1]['code'], 'EDITOR_PUBLICATION_DISABLED')
            self.assertEqual(self.request('POST', '/pending/abort', enabled=False)[1]['status'], 'aborted')

    def test_completed_receipt_after_source_deletion_and_wrong_account(self):
        api = self.upload(); result = api.complete('cp-1', 'editor-save')
        self.table.delete_item(Key={'entity_id': 'cloud_project#cp-1'})
        self.assertEqual(self.request('GET', '/editor-save'), (200, result))
        self.assertEqual(self.request('POST', payload={**self.payload, 'operation_id': 'deleted-source'})[1]['code'], 'PROJECT_NOT_FOUND')
        self.bearer = self.owner_bearer
        self.assertEqual(self.request('GET', '/editor-save')[0], 404)

    def test_owner_reconciliation_and_maintenance_with_editor_gate_off(self):
        api = self.upload(body=self.fixture.body + b' growth')
        ledger = self.repo.reconcile_cloud_project_owner_quota('owner')
        self.assertEqual(ledger['reserved_bytes'], len(b' growth'))
        session = self.read(api.sessions._session_id('editor', 'editor-save'))
        maintenance = importlib.import_module('common.cloud_project_maintenance').CloudProjectMaintenance(self.repo)
        with mock.patch.object(self.handler.config, 'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED', False):
            maintenance.process(session)
            self.assertEqual(self.read(session['entity_id'])['status'], 'pending')
            self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
            maintenance.process(session)
        self.assertEqual(self.ledger()['reserved_bytes'], 0)

    def test_completion_racing_abort_and_expiry_releases_once(self):
        api = self.upload(body=self.fixture.body + b' growth')
        self.fixture.objects.before_copy = lambda: api.abort('cp-1','editor-save')
        code, result = self.request('POST','/editor-save/complete')
        self.assertEqual((code,result['code']), (409,'SESSION_ABORTED'))
        self.assertEqual(self.ledger()['reserved_bytes'],0)
        self.upload('expire',body=self.fixture.body + b' growth')
        # Isolate upload expiry from the shorter ordinary bearer lifetime.
        self.bearer = 'Bearer ' + importlib.import_module('common.app_auth_tokens').mint_token(
            {'sub': 'editor', 'sid': 'editor'}, ttl_seconds=7200)
        self.fixture.objects.before_copy = lambda: setattr(self.fixture,'clock',self.fixture.clock + 3601)
        self.assertEqual(self.request('POST','/expire/complete')[1]['code'],'SESSION_EXPIRED')
        self.assertEqual(self.ledger()['reserved_bytes'],0)
        self.assertEqual(self.repo.get_cloud_project('cp-1')['document_revision'],5)

    def test_lost_successful_initialization_and_completion_recover_same_operation(self):
        original = self.table.meta.client.transact_write_items
        def lost(**kwargs):
            original(**kwargs)
            raise integration.fixture_module.error('InternalServerError')
        with mock.patch.object(self.table.meta.client,'transact_write_items',side_effect=lost):
            self.assertEqual(self.request('POST',payload=self.payload)[0],503)
        ledger = self.ledger()
        code, initialized = self.request('POST',payload=self.payload)
        self.assertEqual(code,200)
        self.assertEqual(self.ledger(),ledger)
        self.fixture.objects.upload(initialized['upload_url'],self.fixture.body)
        with mock.patch.object(self.table.meta.client,'transact_write_items',side_effect=lost):
            code, receipt = self.request('POST','/editor-save/complete')
        self.assertEqual((code,receipt['status']), (200,'completed'))
        copies = self.fixture.objects.copy_object.call_count
        self.assertEqual(self.request('POST','/editor-save/complete'),(200,receipt))
        self.assertEqual(self.fixture.objects.copy_object.call_count,copies)
        self.assertEqual(self.ledger()['reserved_bytes'],0)

    def test_concurrent_owner_editor_growth_and_identical_retries_at_limit(self):
        size = len(self.fixture.body) + 10
        self.repo._personal_cloud_quota_entitlement = lambda owner: {
            'capabilities': {'cloud_projects': True},
            'limits': {'cloud_projects': 0, 'storage_gb': Decimal(size) / (1024 ** 3)}}
        def initialize(actor):
            try: return self.upload('growth-'+actor,body=b'a' * size,actor=actor).caller
            except PermissionError: return None
        with ThreadPoolExecutor(max_workers=2) as pool:
            actors = list(pool.map(initialize,('owner','editor')))
        self.assertEqual(sum(actor is not None for actor in actors),1)
        self.assertEqual(self.ledger()['reserved_bytes'],10)
        actor = next(actor for actor in actors if actor)
        api = self.upload('growth-'+actor,body=b'a' * size,actor=actor)
        self.assertEqual(self.ledger()['reserved_bytes'],10)
        api.abort('cp-1','growth-'+actor)
        self.assertEqual(self.ledger()['reserved_bytes'],0)

    def test_actual_transaction_contention_retries_three_times_without_recopy(self):
        self.upload()
        original = self.table.meta.client.transact_write_items
        calls = 0
        def contention(**kwargs):
            nonlocal calls
            calls += 1
            raise integration.fixture_module.error('TransactionConflictException')
        with mock.patch.object(self.table.meta.client,'transact_write_items',side_effect=contention):
            code, result = self.request('POST','/editor-save/complete')
        self.assertEqual((code,result['code']), (503,'UPLOAD_CONTENTION'))
        self.assertEqual(calls,3)
        self.assertEqual(self.fixture.objects.copy_object.call_count,2) # initial Owner plus this attempt
        self.assertEqual(self.read(self.api.sessions._session_id('editor','editor-save'))['status'],'pending')
        self.assertEqual(self.api.complete('cp-1','editor-save')['status'],'completed')

    def test_editor_aware_disabled_artifact_preserves_receipts_and_closes_pending(self):
        archive = Path(os.environ.get('CLOUD_EDITOR_ROLLBACK_ARCHIVE', ''))
        self.assertTrue(archive.is_file(), 'Set CLOUD_EDITOR_ROLLBACK_ARCHIVE to the Editor-aware protected artifact')
        api = self.upload(); receipt = api.complete('cp-1', 'editor-save')
        self.upload('retained-pending', revision=6, body=self.fixture.body + b' growth')
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        self.repo.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
        self.upload('retained-abort', revision=6, body=self.fixture.body + b' growth')
        source, grant = self.repo.get_cloud_project('cp-1'), self.repo.get_cloud_project_group_grant('cp-1', 'editor')
        script = '''import os, boto3
from unittest import mock
from common import config, auth, app_auth_tokens
from common.cloud_project_owner_uploads import CloudProjectOwnerUploads
from common.cloud_project_downloads import CloudProjectDownloads
from common.cloud_project_maintenance import CloudProjectMaintenance
from common import cloud_project_upload_sessions
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository
resource = boto3.resource('dynamodb', endpoint_url=os.environ['ROLLBACK_ENDPOINT'], region_name='us-east-1', aws_access_key_id='localtest', aws_secret_access_key='localtest')
repo = CollaborationRepository.__new__(CollaborationRepository)
repo._table = resource.Table(os.environ['ROLLBACK_TABLE'])
repo._object_client = lambda: mock.Mock()
accounts = BillingRepository.__new__(BillingRepository)
accounts._auth_accounts = resource.Table(os.environ['ROLLBACK_ACCOUNTS'])
accounts._auth_sessions = resource.Table(os.environ['ROLLBACK_SESSIONS'])
auth._repo = accounts
app_auth_tokens.load_app_auth_secret = lambda: 'editor-rollback-fixture'
cloud_project_upload_sessions.time.time = lambda: int(os.environ['ROLLBACK_CLOCK'])
api = CloudProjectOwnerUploads(repo, accounts, 'Bearer ' + app_auth_tokens.mint_token({'sub':'editor', 'sid':'editor'}))
assert not config.CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED
assert not config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED
assert api.status('cp-1','editor-save')['publication']['revision'] == 6
assert api.complete('cp-1','editor-save')['publication']['revision'] == 6
downloads = CloudProjectDownloads(repo)
assert downloads.initialize('owner','cp-1','cp-1')['revision'] == 6
assert downloads.initialize('recipient','cp-1','cp-1')['revision'] == 6
session = repo._get_cloud_project_record(api.sessions._session_id('editor','retained-pending'))
CloudProjectMaintenance(repo).process(session)
assert api.status('cp-1','retained-pending')['status'] == 'conflicted'
session = repo._get_cloud_project_record(api.sessions._session_id('editor','retained-abort'))
CloudProjectMaintenance(repo).process(session)
assert api.status('cp-1','retained-abort')['status'] == 'pending'
assert api.abort('cp-1','retained-abort')['status'] == 'aborted'
try: repo.create_cloud_project_upload('editor', {'project_id':'cp-1','size_bytes':25})
except (ValueError,PermissionError): pass
else: raise AssertionError('Editor legacy publication was permitted')
'''
        with tempfile.TemporaryDirectory(prefix='editor-protected-restore-') as root:
            with tarfile.open(archive) as saved: saved.extractall(root, filter='data')
            env = {**os.environ, 'PYTHONPATH': str(Path(root)/'src'), 'ROLLBACK_ENDPOINT': integration.ENDPOINT,
                'ROLLBACK_TABLE': self.table.name, 'ROLLBACK_ACCOUNTS': self.accounts._auth_accounts.name,
                'ROLLBACK_SESSIONS': self.accounts._auth_sessions.name,
                'ROLLBACK_CLOCK': str(self.fixture.clock),
                'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED': 'false', 'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED': 'false',
                'CLOUD_PROJECT_DOCUMENTS_BUCKET': 'projects', 'CLOUD_PROJECT_STORAGE_PROVIDER': 's3',
                'AWS_DEFAULT_REGION': 'us-east-1', 'AWS_EC2_METADATA_DISABLED': 'true', 'PYTHONDONTWRITEBYTECODE': '1'}
            result = subprocess.run([sys.executable, '-c', script], cwd=root, env=env,
                capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.repo.get_cloud_project('cp-1'), source)
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1','editor'), grant)
        self.assertEqual(api.status('cp-1','editor-save'), receipt)
        self.assertEqual(self.ledger()['reserved_bytes'], 0)
        api = self.upload('after-reenable', revision=6)
        self.assertEqual(api.complete('cp-1','after-reenable')['publication']['revision'], 7)
