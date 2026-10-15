"""Actual cross-table Owner HTTP transactions; no live providers."""
import importlib
import json
import os
import sys
import tarfile
import tempfile
import subprocess
from pathlib import Path
import unittest
from unittest import mock
from concurrent.futures import ThreadPoolExecutor
import test_cloud_upload_dynamodb as integration
from test_cloud_sharing_dynamodb import create_identity_tables

@unittest.skipUnless(integration.ENDPOINT, 'Requires DynamoDB Local')
class OwnerUploadDynamoDBTests(unittest.TestCase):
    def setUp(self):
        integration.CloudUploadDynamoDBTests.setUp(self)
        resource = integration.boto3.resource('dynamodb', endpoint_url=integration.ENDPOINT,
            region_name='us-east-1', aws_access_key_id='localtest', aws_secret_access_key='localtest')
        self.accounts = create_identity_tables(resource,self.addCleanup)
        self.module = importlib.import_module('common.cloud_project_owner_uploads')
        self.handler = importlib.import_module('src.handlers.api_cloud_project_uploads')
        auth = importlib.import_module('common.auth')
        tokens = importlib.import_module('common.app_auth_tokens')
        for patch in (mock.patch.object(auth,'_repo',self.accounts),
                mock.patch.object(tokens,'load_app_auth_secret',return_value='owner-upload-test-secret'),
                mock.patch.object(importlib.import_module('common.config'),'CLOUD_PROJECT_DOCUMENTS_BUCKET','projects'),
                mock.patch.object(importlib.import_module('common.config'),'CLOUD_PROJECT_STORAGE_PROVIDER','s3'),
                mock.patch.object(importlib.import_module('common.cloud_project_upload_sessions').time,'time',side_effect=lambda:self.fixture.clock)):
            patch.start();self.addCleanup(patch.stop)
        self.bearer='Bearer '+tokens.mint_token({'sub':'owner','sid':'owner'})
        self.api = self.module.CloudProjectOwnerUploads(self.repo,self.accounts,self.bearer)

    def request(self, method, suffix='', payload=None, enabled=True):
        with mock.patch.object(self.handler,'repo',self.repo),mock.patch.object(self.handler,'accounts',self.accounts),mock.patch.object(self.handler.config,'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED',enabled):
            response=self.handler.handler({'path':'/v1/cloud-projects/cp-1/upload-sessions'+suffix,
                'httpMethod':method,'headers':{'Authorization':self.bearer},'body':json.dumps(payload) if payload else None},None)
        return response['statusCode'],json.loads(response['body'])

    def test_legacy_original_family_preparation_without_member_kind(self):
        self.assertNotIn('member_kind', self.read('cloud_project#cp-1'))
        status, initialized = self.request('POST', payload={**self.fixture.payload, 'required_frozen': []})
        self.assertEqual(status, 200, initialized)
        self.assertNotIn('member_kind', self.read('cloud_project#cp-1'))
        self.fixture.objects.upload(initialized['upload_url'], self.fixture.body)
        status, receipt = self.request('POST', '/save-1/complete')
        self.assertEqual(status, 200, receipt)
        self.assertEqual(receipt['publication']['revision'], 5)
        self.assertEqual(receipt['cloud_project']['member_kind'], 'original')
        group = self.read('cloud_project_group#cp-1')
        self.assertEqual((group['status'], group['remaining_frozen']), ('preparing', []))
        quota = self.read('cloud_project_quota#owner')
        self.assertEqual((quota['project_count'], quota['reserved_bytes']), (1, 0))
        self.assertEqual(self.request('GET', '/save-1', enabled=False), (200, receipt))

    def test_real_http_publication_status_and_disabled_receipt(self):
        code, result=self.request('POST',payload=self.fixture.payload);self.assertEqual(code,200)
        self.fixture.objects.upload(result['upload_url'],self.fixture.body)
        code, receipt=self.request('POST','/save-1/complete');self.assertEqual(code,200)
        self.assertEqual(receipt['publication']['revision'],5)
        self.assertNotIn('document_key',receipt['cloud_project'])
        self.assertEqual(self.request('GET','/save-1',enabled=False),(200,receipt))
        self.assertEqual(self.request('POST','/save-1/abort',enabled=False),(200,receipt))
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)

    def test_session_deleted_at_group_transaction_creates_no_group_or_reservation(self):
        original=self.table.meta.client.transact_write_items
        fired=False
        def transaction(**kwargs):
            nonlocal fired
            if not fired:
                fired=True;self.accounts._auth_sessions.delete_item(Key={'session_id':'owner'})
            return original(**kwargs)
        with mock.patch.object(self.table.meta.client,'transact_write_items',side_effect=transaction):
            self.assertNotEqual(self.request('POST',payload=self.fixture.payload)[0],200)
        self.assertFalse(self.read('cloud_project_group#cp-1'))
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)

    def test_session_deleted_during_verified_copy_cannot_publish(self):
        result=self.api.initialize('cp-1',self.fixture.payload)
        self.fixture.objects.upload(result['upload_url'],self.fixture.body)
        self.fixture.objects.before_copy=lambda:self.accounts._auth_sessions.delete_item(Key={'session_id':'owner'})
        self.assertEqual(self.request('POST','/save-1/complete')[0],401)
        self.assertEqual(self.read('cloud_project#cp-1')['document_revision'],4)
        self.assertEqual(self.read(self.api.sessions._session_id('owner','save-1'))['status'],'pending')

    def test_two_public_operations_same_base_only_one_wins(self):
        for operation in ('one','two'):
            result=self.api.initialize('cp-1',{**self.fixture.payload,'operation_id':operation})
            self.fixture.objects.upload(result['upload_url'],self.fixture.body)
        def complete(operation):
            try: return self.api.complete('cp-1',operation)['status']
            except ValueError: return 'conflict'
        with ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(complete,('one','two')))
        self.assertEqual(sorted(results),['completed','conflict'])
        self.assertEqual(self.read('cloud_project#cp-1')['document_revision'],5)
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)

    def read(self,key):return self.table.get_item(Key={'entity_id':key},ConsistentRead=True).get('Item',{})

    def test_ready_ledger_invalidated_at_preparation_cannot_create_group(self):
        original=self.table.meta.client.transact_write_items
        fired=False
        def transaction(**kwargs):
            nonlocal fired
            if not fired:
                fired=True
                self.repo.invalidate_cloud_project_owner_quota('owner')
            return original(**kwargs)
        with mock.patch.object(self.table.meta.client,'transact_write_items',side_effect=transaction):
            self.assertNotEqual(self.request('POST',payload=self.fixture.payload)[0],200)
        self.assertFalse(self.read('cloud_project_group#cp-1'))
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)

    def test_previous_protected_artifact_preserves_and_closes_retained_sessions(self):
        archive=Path(os.environ.get('CLOUD_PUBLICATION_ROLLBACK_ARCHIVE',''))
        self.assertTrue(archive.is_file(),'Set CLOUD_PUBLICATION_ROLLBACK_ARCHIVE to the preceding protected backend')
        init=self.api.initialize('cp-1',self.fixture.payload)
        self.fixture.objects.upload(init['upload_url'],self.fixture.body)
        receipt=self.api.complete('cp-1','save-1')
        self.api.initialize('cp-1',{**self.fixture.payload,'operation_id':'pending','expected_revision':5})
        source=self.read('cloud_project#cp-1')
        script="import os,boto3\nfrom types import SimpleNamespace\nfrom common.collaboration_repository import CollaborationRepository\nrepo=CollaborationRepository.__new__(CollaborationRepository)\nrepo._table=boto3.resource('dynamodb',endpoint_url=os.environ['ROLLBACK_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])\nrepo._object_client=lambda:SimpleNamespace(delete_object=lambda **_:None)\nassert repo.complete_cloud_project_upload_session('owner','save-1')['document_revision']==5\nassert repo.get_cloud_project_group('cp-1')['status']=='preparing'\ntry:repo.create_cloud_project_upload('owner',{'project_id':'cp-1','size_bytes':25})\nexcept (ValueError,PermissionError):pass\nelse:raise AssertionError('Grouped legacy write was permitted')\nassert repo.abort_cloud_project_upload_session('owner','pending')['status']=='aborted'\n"
        with tempfile.TemporaryDirectory(prefix='owner-publication-rollback-') as root:
            with tarfile.open(archive) as old:old.extractall(root,filter='data')
            env={**os.environ,'PYTHONPATH':str(Path(root)/'src'),'ROLLBACK_ENDPOINT':integration.ENDPOINT,
                'ROLLBACK_TABLE':self.table.name,'CLOUD_PROJECT_DOCUMENTS_BUCKET':'projects','CLOUD_PROJECT_STORAGE_PROVIDER':'s3',
                'AWS_DEFAULT_REGION':'us-east-1','AWS_EC2_METADATA_DISABLED':'true','PYTHONDONTWRITEBYTECODE':'1'}
            result=subprocess.run([sys.executable,'-c',script],cwd=root,env=env,capture_output=True,text=True,timeout=30)
            self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(self.read('cloud_project#cp-1'),source)
        self.assertEqual(self.api.status('cp-1','save-1'),receipt)
        self.assertEqual(self.api.status('cp-1','pending')['status'],'aborted')
