"""Public upload behavior; cross-table conditions also execute in DynamoDB Local."""
import copy
import importlib
import json
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from test_cloud_project_upload_sessions import UploadFixture, error
from test_cloud_project_sharing import IdentityTable

module = importlib.import_module('common.cloud_project_owner_uploads')
handler = importlib.import_module('src.handlers.api_cloud_project_uploads')


class OwnerUploadTests(UploadFixture):
    def setUp(self):
        super().setUp()
        for patch in (
            mock.patch.object(importlib.import_module('common.config'), 'CLOUD_PROJECT_DOCUMENTS_BUCKET', 'projects'),
            mock.patch.object(importlib.import_module('common.config'), 'CLOUD_PROJECT_STORAGE_PROVIDER', 's3'),
            mock.patch.object(importlib.import_module('common.cloud_project_upload_sessions').time, 'time', side_effect=lambda: self.clock),
        ):
            patch.start(); self.addCleanup(patch.stop)
        self.accounts = SimpleNamespace(
            _auth_accounts=IdentityTable('accounts', 'user_id', {'user_id': 'owner'}),
            _auth_sessions=IdentityTable('sessions', 'session_id', {'session_id': 'owner', 'user_id': 'owner'}))
        def verify(_):
            if 'owner' not in self.accounts._auth_sessions.items:
                raise module.AppAuthTokenError('Revoked')
            return {'sub': 'owner', 'sid': 'owner'}
        patch = mock.patch.object(module, 'verify_app_bearer', side_effect=verify)
        patch.start(); self.addCleanup(patch.stop)
        original = self.table.transact_write_items
        def transaction(*, TransactItems):
            with self.table.lock:
                auth_tables = {t.name: t for t in (self.accounts._auth_accounts, self.accounts._auth_sessions)}
                for entry in TransactItems:
                    op = next(iter(entry.values()))
                    if op['TableName'] in auth_tables:
                        record = auth_tables[op['TableName']].items.get(next(iter(op['Key'].values())), {})
                        if not self.table._condition_matches(op, record):
                            raise error('ConditionalCheckFailedException')
                original(TransactItems=[e for e in TransactItems if next(iter(e.values()))['TableName'] not in auth_tables])
        self.table.meta.client = SimpleNamespace(transact_write_items=transaction)
        self.api = module.CloudProjectOwnerUploads(self.repository, self.accounts, 'Bearer test')

    def initialize_api(self, **changes):
        return self.api.initialize('cp-1', {**self.payload, **changes})

    def request(self, method, suffix='', payload=None, enabled=True):
        with mock.patch.object(handler, 'repo', self.repository), mock.patch.object(handler, 'accounts', self.accounts), \
                mock.patch.object(handler.config, 'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED', enabled):
            response = handler.handler({'path': '/v1/cloud-projects/cp-1/upload-sessions' + suffix,
                'httpMethod': method, 'headers': {'Authorization': 'Bearer test'},
                'body': json.dumps(payload) if payload is not None else None}, None)
        return response['statusCode'], json.loads(response['body'])

    def test_initialization_receipt_is_sanitized_and_retry_reserves_once(self):
        first = self.initialize_api()
        self.assertEqual(first['status'], 'pending')
        reservation = copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        self.initialize_api()
        self.assertEqual(self.table.items['cloud_project_quota#owner'], reservation)
        for key in ('document_key', 'document_bucket', 'storage_location', 'source_snapshot', 'staging_key'):
            self.assertNotIn(key, first)
        self.assertEqual(first['upload_headers']['content-md5'], self.payload['content_md5'])

    def test_legacy_original_preparation_accepts_missing_member_kind_without_migration(self):
        self.assertNotIn('member_kind', self.table.items['cloud_project#cp-1'])
        status, initialized = self.request('POST', payload={**self.payload, 'required_frozen': []})
        self.assertEqual(status, 200, initialized)
        # Preparing has not attached or rewritten the legacy source yet.
        self.assertNotIn('member_kind', self.table.items['cloud_project#cp-1'])
        self.objects.upload(initialized['upload_url'], self.body)
        status, receipt = self.request('POST', '/save-1/complete')
        self.assertEqual(status, 200, receipt)
        self.assertEqual(receipt['cloud_project']['member_kind'], 'original')
        self.assertEqual(receipt['publication']['revision'], 5)
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['remaining_frozen'], [])
        self.assertEqual(self.table.items['cloud_project_quota#owner']['project_count'], 1)

    def test_public_initialization_accepts_the_bounded_family_inventory(self):
        from common.cloud_project_family import frozen_cloud_project_id
        self.table.items['cloud_project#cp-1']['member_kind'] = 'original'
        inventory = [{'local_project_id': 'frozen-' + str(index),
            'project_id': frozen_cloud_project_id('owner', 'cp-1', 'owner', 'frozen-' + str(index))}
            for index in range(128)]
        payload = {**self.payload, 'required_frozen': inventory}
        self.assertGreater(len(json.dumps(payload)), 4096)
        status, result = self.request('POST', payload=payload)
        self.assertEqual(status, 200, result)
        self.assertEqual(len(self.table.items['cloud_project_group#cp-1']['required_frozen']), 128)

    def test_legacy_preparation_default_does_not_relax_explicit_kind_or_ownership(self):
        source = copy.deepcopy(self.project())
        quota = copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        for change in ({'member_kind': None}, {'member_kind': ''},
                {'member_kind': 'frozen'}, {'member_kind': 'unsupported'},
                {'user_id': 'other'}, {'workspace_id': 'workspace'}, {'status': 'deleted'}):
            with self.subTest(change=change):
                self.table.items['cloud_project#cp-1'] = {**source, **change}
                status, _ = self.request('POST', payload={**self.payload, 'required_frozen': []})
                self.assertIn(status, (403, 409))
                self.assertNotIn('cloud_project_group#cp-1', self.table.items)
                self.assertEqual(self.table.items['cloud_project_quota#owner'], quota)

    def test_unready_accounting_does_not_prepare_or_reserve(self):
        self.table.items['cloud_project_quota#owner']['ready'] = False
        status, result = self.request('POST', payload=self.payload)
        self.assertEqual((status, result['code']), (503, 'ACCOUNTING_NOT_READY'))
        self.assertNotIn('cloud_project_group#cp-1', self.table.items)
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_completed_status_keeps_winner_after_newer_save_or_deleted_source(self):
        first = self.initialize_api()
        self.objects.upload(first['upload_url'], self.body)
        result = self.api.complete('cp-1', 'save-1')
        self.upload(operation_id='later', expected_revision=5)
        self.complete('later')
        self.assertEqual(self.api.status('cp-1', 'save-1'), result)
        del self.table.items['cloud_project#cp-1']
        self.assertEqual(self.api.status('cp-1', 'save-1'), result)
        self.assertEqual(result['publication']['revision'], 5)
        self.assertNotIn('document_key', result['cloud_project'])

    def test_disabled_publication_still_allows_status_and_abort(self):
        self.initialize_api()
        self.assertEqual(self.request('POST', payload=self.payload, enabled=False)[1]['code'], 'PUBLICATION_DISABLED')
        self.assertEqual(self.request('POST', '/save-1/complete', enabled=False)[1]['code'], 'PUBLICATION_DISABLED')
        self.assertEqual(self.request('GET', '/save-1', enabled=False)[1]['status'], 'pending')
        self.assertEqual(self.request('POST', '/save-1/abort', enabled=False)[1]['status'], 'aborted')
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_route_mismatch_and_altered_intents_fail_without_publication(self):
        self.initialize_api()
        with self.assertRaises(PermissionError): self.api.complete('another', 'save-1')
        self.assertEqual(self.request('POST', payload={**self.payload, 'name': 'different'})[1]['code'], 'OPERATION_ID_CONFLICT')
        self.assertEqual(self.request('POST', payload={**self.payload, 'project_id': 'another'})[0], 400)
        self.assertEqual(self.request('POST', payload={**self.payload, 'operation_id': 'x' * 129})[0], 400)

    def test_rejected_owner_scope_and_public_limit(self):
        for change in ({'user_id': 'other'}, {'workspace_id': 'workspace'}, {'member_kind': 'frozen'}, {'status': 'deleted'}):
            with self.subTest(change=change):
                original = copy.deepcopy(self.project()); self.project().update(change)
                self.assertIn(self.request('POST', payload=self.payload)[0], (403, 409))
                self.table.items['cloud_project#cp-1'] = original
        self.assertEqual(self.request('POST', payload={**self.payload, 'size_bytes': module.PUBLIC_MAX_BYTES + 1})[0], 400)

    def test_revocation_during_copy_cannot_publish(self):
        init = self.initialize_api(); self.objects.upload(init['upload_url'], self.body)
        self.objects.before_copy = lambda: self.accounts._auth_sessions.items.clear()
        self.assertEqual(self.request('POST', '/save-1/complete')[0], 401)
        self.assertEqual(self.project()['document_revision'], 4)
        self.assertEqual(self.session()['status'], 'pending')

    def test_missing_upload_and_wrong_size_are_structured(self):
        init = self.initialize_api()
        self.assertEqual(self.request('POST', '/save-1/complete')[1]['code'], 'UPLOAD_INCOMPLETE')
        params = self.objects.urls[init['upload_url']]
        self.objects.objects[(params['Bucket'], params['Key'])] = b'wrong'
        self.assertEqual(self.request('POST', '/save-1/complete')[1]['code'], 'UPLOAD_INTEGRITY_FAILED')

    def test_changed_routing_preserves_status_but_blocks_completion(self):
        self.initialize_api()
        with mock.patch.object(importlib.import_module('common.cloud_project_upload_sessions').config,
                'CLOUD_PROJECT_DOCUMENTS_BUCKET', 'different'):
            self.assertEqual(self.request('POST', '/save-1/complete')[1]['code'], 'STORAGE_CONFIGURATION_CHANGED')
            self.assertEqual(self.request('GET', '/save-1')[1]['status'], 'pending')

    def test_lost_completed_response_returns_same_receipt_without_second_copy(self):
        init = self.initialize_api(); self.objects.upload(init['upload_url'], self.body)
        self.api.complete('cp-1', 'save-1')
        copies = self.objects.copy_object.call_count
        self.assertEqual(self.request('POST', '/save-1/complete')[1]['publication']['revision'], 5)
        self.assertEqual(self.objects.copy_object.call_count, copies)

    def test_malformed_json_is_validation_not_dependency_failure(self):
        with mock.patch.object(handler, 'repo', self.repository), mock.patch.object(handler, 'accounts', self.accounts), \
                mock.patch.object(handler.config, 'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED', True):
            response = handler.handler({'path': '/v1/cloud-projects/cp-1/upload-sessions',
                'httpMethod': 'POST', 'headers': {'Authorization': 'Bearer test'}, 'body': '{'}, None)
        self.assertEqual(response['statusCode'], 400)

    def test_completed_retry_survives_deleted_source(self):
        init = self.initialize_api(); self.objects.upload(init['upload_url'], self.body)
        expected = self.api.complete('cp-1', 'save-1')
        del self.table.items['cloud_project#cp-1']
        self.assertEqual(self.api.complete('cp-1', 'save-1'), expected)
