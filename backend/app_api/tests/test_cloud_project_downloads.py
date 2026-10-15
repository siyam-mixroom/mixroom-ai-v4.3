import base64
import copy
import hashlib
import importlib
import json
from unittest import mock

import support  # noqa: F401
from src.common import app_auth_tokens, auth
from src.common.cloud_project_downloads import CloudProjectDownloads, DownloadError, AUDIENCE, TOKEN_USE, normalize_range
from test_cloud_project_upload_sessions import UploadFixture, error


class DownloadFixture(UploadFixture):
    def setUp(self):
        super().setUp()
        self.upload()
        self.result = self.complete()
        self.downloads = CloudProjectDownloads(self.repository)
        self.secret = mock.patch.object(app_auth_tokens, 'load_app_auth_secret', return_value='test-secret')
        self.secret.start()
        self.addCleanup(self.secret.stop)
        self.table.transact_get_items = mock.Mock(side_effect=self.snapshot)

    def snapshot(self, *, TransactItems):
        with self.table.lock:
            return {'Responses': [{'Item': copy.deepcopy(self.table.items.get(item['Get']['Key']['entity_id'], {}))} for item in TransactItems]}

    def manifest(self, user='owner'):
        return self.downloads.initialize(user, 'cp-1', 'cp-1')

    def read(self, manifest=None, user='owner', **changes):
        return self.downloads.authorize(user, {'transfer_token': (manifest or self.manifest())['transfer_token'], 'method': 'GET', **changes})

    def active_grant(self, role='viewer'):
        self.table.items['cloud_project_group#cp-1']['status'] = 'active'
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', role)

    def failure(self, code, operation):
        with self.assertRaises(DownloadError) as raised:
            operation()
        self.assertEqual(raised.exception.code, code)


class DownloadTests(DownloadFixture):
    def test_publication_receipt_and_private_manifest(self):
        receipt = self.table.items[self.result['document_upload_session_id']]
        self.assertEqual(receipt['published_etag'], self.objects._head(Bucket='projects', Key=self.result['document_key'])['ETag'])
        manifest = self.manifest()
        self.assertEqual(manifest['revision'], 5)
        self.assertEqual(manifest['content_md5'], base64.b64encode(hashlib.md5(self.body).digest()).decode())
        for forbidden in ('document_key', 'document_bucket', 'upstream_url', 'download_url', 'storage_location'):
            self.assertNotIn(forbidden, manifest)
        claims = app_auth_tokens.verify_token(manifest['transfer_token'], expected_audience=AUDIENCE)
        self.assertEqual(claims['token_use'], TOKEN_USE)
        self.assertNotIn('document_key', claims)
        self.assertEqual(self.read(manifest)['status'], 200)
        self.assertEqual(self.objects.generate_presigned_url.call_args.kwargs['ExpiresIn'], 60)

    def test_preparing_owner_and_active_permission_matrix_without_entitlements(self):
        self.failure('ACCESS_DENIED', lambda: self.manifest('recipient'))
        for role in ('viewer', 'editor'):
            self.active_grant(role)
            self.repository._personal_cloud_quota_entitlement = mock.Mock(side_effect=AssertionError('Downloads must not check recipient quota'))
            self.assertEqual(self.manifest('recipient')['role'], role)
            self.read(self.manifest('recipient'), user='recipient')
            self.repository._personal_cloud_quota_entitlement.assert_not_called()
        self.failure('ACCESS_DENIED', lambda: self.manifest('stranger'))

    def test_every_request_checks_revocation_and_wrong_account(self):
        self.active_grant()
        manifest = self.manifest('recipient')
        self.failure('INVALID_TRANSFER', lambda: self.read(manifest, user='owner'))
        self.table.items['cloud_project_group#cp-1']['status'] = 'preparing'
        self.failure('ACCESS_DENIED', lambda: self.read(manifest, user='recipient', method='HEAD'))
        self.table.items['cloud_project_group#cp-1']['status'] = 'active'
        grant_id = self.repository._cloud_project_grant_entity_id('cp-1', 'recipient')
        grant = copy.deepcopy(self.table.items.pop(grant_id))
        self.failure('ACCESS_DENIED', lambda: self.read(manifest, user='recipient'))
        self.table.items[grant_id] = {**grant, 'role': 'malformed'}
        self.failure('ACCESS_DENIED', lambda: self.read(manifest, user='recipient'))
        self.table.items[grant_id] = grant
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', None)
        signed = self.objects.generate_presigned_url.call_count
        self.failure('ACCESS_DENIED', lambda: self.read(manifest, user='recipient', range='bytes=1-'))
        self.assertEqual(self.objects.generate_presigned_url.call_count, signed)

    def test_new_publication_keeps_existing_transfer_pinned(self):
        old = self.manifest()
        old_key = self.result['document_key']
        self.body = b'a newer independent bundle'
        self.upload(operation_id='second', expected_revision=5, size_bytes=len(self.body), content_md5=base64.b64encode(hashlib.md5(self.body).digest()).decode())
        latest = self.complete('second')
        self.read(old, range='bytes=1-3')
        self.assertEqual(self.objects.generate_presigned_url.call_args.kwargs['Params']['Key'], old_key)
        self.assertEqual(self.manifest()['revision'], 6)
        self.assertNotEqual(latest['document_key'], old_key)

    def test_deleted_or_changed_source_and_group_block_resume(self):
        manifest = self.manifest()
        initial = copy.deepcopy(self.table.items)
        changes = [('cloud_project#cp-1', 'status', 'archived'), ('cloud_project#cp-1', 'workspace_id', 'ws'),
            ('cloud_project#cp-1', 'organization_id', 'org'), ('cloud_project#cp-1', 'group_id', 'other'),
            ('cloud_project#cp-1', 'storage_mode', 'json'), ('cloud_project#cp-1', 'member_kind', 'frozen'),
            ('cloud_project#cp-1', 'document_upload_session_id', None),
            ('cloud_project_group#cp-1', 'access_version', 'malformed'),
            ('cloud_project_group#cp-1', 'workspace_id', 'ws'), ('cloud_project_group#cp-1', 'organization_id', 'org'),
            ('cloud_project_group#cp-1', 'owner_user_id', 'other'), ('cloud_project_group#cp-1', 'status', 'deleted')]
        for key, field, value in changes:
            self.table.items = copy.deepcopy(initial)
            self.table.items[key][field] = value
            with self.assertRaises(DownloadError):
                self.read(manifest)
        for key in ('cloud_project#cp-1', 'cloud_project_group#cp-1'):
            self.table.items = copy.deepcopy(initial)
            del self.table.items[key]
            self.failure('PROJECT_NOT_FOUND', lambda: self.read(manifest))

    def test_old_or_invalid_receipts_fail_closed(self):
        manifest = self.manifest()
        receipt_id = self.result['document_upload_session_id']
        original = copy.deepcopy(self.table.items[receipt_id])
        for field, value in [('status', 'pending'), ('status', 'aborted'), ('owner_user_id', 'other'), ('user_id', 'other'),
                ('project_id', 'other'), ('group_id', 'other'), ('published_etag', ''), ('content_md5', 'invalid'),
                ('document_bucket', 'other'), ('result', 'malformed'), ('storage_location', 'malformed')]:
            self.table.items[receipt_id] = {**copy.deepcopy(original), field: value}
            self.failure('PUBLICATION_NOT_READY', lambda: self.read(manifest))
        self.table.items[receipt_id] = copy.deepcopy(original)
        self.table.items[receipt_id]['result']['document_key'] = 'pending-uploads/unsafe.mixroom'
        self.failure('PUBLICATION_NOT_READY', lambda: self.read(manifest))
        self.table.items[receipt_id] = original
        del self.table.items['cloud_project#cp-1']['document_upload_session_id']
        self.failure('PUBLICATION_NOT_READY', self.manifest)

    def test_transfer_expiry_and_tampering(self):
        manifest = self.manifest()
        bad = {**manifest, 'transfer_token': manifest['transfer_token'] + 'x'}
        self.failure('INVALID_TRANSFER', lambda: self.read(bad))
        self.failure('INVALID_TRANSFER', lambda: self.read({**manifest, 'transfer_token': 'non-ascii.é.token'}))
        self.clock += 3600
        self.failure('TRANSFER_EXPIRED', lambda: self.read(manifest))

    def test_config_change_never_changes_storage_routing(self):
        manifest = self.manifest()
        config = importlib.import_module('src.common.config')
        with mock.patch.object(config, 'CLOUD_PROJECT_DOCUMENTS_BUCKET', 'elsewhere'):
            self.failure('STORAGE_CONFIGURATION_CHANGED', lambda: self.read(manifest))
        with mock.patch.object(config, 'CLOUD_PROJECT_STORAGE_PROVIDER', 'r2'), \
                mock.patch.object(config, 'CLOUD_PROJECT_R2_ENDPOINT_URL', 'https://objects.example'):
            self.upload(operation_id='r2', expected_revision=5)
            self.complete('r2')
            pinned = self.manifest()
            self.objects.meta = mock.Mock(endpoint_url='https://other-account.example')
            signed = self.objects.generate_presigned_url.call_count
            self.failure('STORAGE_CONFIGURATION_CHANGED', lambda: self.read(pinned))
            self.assertEqual(self.objects.generate_presigned_url.call_count, signed)
            self.objects.meta.endpoint_url = 'https://objects.example'
            self.assertEqual(self.read(pinned)['status'], 200)

    def test_single_ranges_head_and_preconditions(self):
        manifest = self.manifest()
        size = len(self.body)
        for raw, normalized in [('bytes=1-3', 'bytes=1-3'), ('bytes=2-', f'bytes=2-{size-1}'), ('bytes=-3', f'bytes={size-3}-{size-1}'), ('bytes=0-999', f'bytes=0-{size-1}')]:
            result = self.read(manifest, range=raw)
            self.assertEqual(result['status'], 206)
            self.assertEqual(result['upstream_headers']['Range'], normalized)
        for invalid in ('', 'bytes=99-', 'bytes=-0', 'bytes=4-1', 'bytes=1-2,4-5', 'items=1-3', 'bytes=-', 3):
            self.failure('INVALID_RANGE', lambda: self.read(manifest, range=invalid))
        self.failure('OBJECT_PRECONDITION_FAILED', lambda: self.read(manifest, if_match='"wrong"'))
        self.assertEqual(self.read(manifest, range='bytes=1-3', if_range='"wrong"')['status'], 200)
        self.assertEqual(self.read(manifest, method='HEAD', range='nonsense')['status'], 200)
        self.assertEqual(self.objects.generate_presigned_url.call_args.args[0], 'head_object')
        self.assertEqual(normalize_range('bytes=4999999999-', 5000000000), (4999999999, 4999999999))

    def test_contention_is_bounded_and_read_errors_propagate(self):
        self.table.transact_get_items.side_effect = error('TransactionCanceledException')
        self.failure('DOWNLOAD_CONTENTION', self.manifest)
        self.assertEqual(self.table.transact_get_items.call_count, 3)
        self.table.transact_get_items.side_effect = error('InternalServerError')
        with self.assertRaises(Exception):
            self.manifest()
        self.table.transact_get_items.side_effect = [error('TransactionCanceledException'), self.snapshot(TransactItems=[
            {'Get': {'Key': {'entity_id': key}}} for key in ['cloud_project_group#cp-1', 'cloud_project#cp-1',
             self.repository._cloud_project_grant_entity_id('cp-1', 'owner'), self.result['document_upload_session_id']]])]
        self.assertEqual(self.manifest()['revision'], 5)


class AuthorizationHandlerTests(DownloadFixture):
    def setUp(self):
        super().setUp()
        self.handler = importlib.import_module('src.handlers.cloud_project_download_authorization')
        for patch in (mock.patch.object(self.handler.config, 'CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED', True),
                mock.patch.object(self.handler.config, 'CLOUD_PROJECT_DOWNLOAD_GATEWAY_KEY_PARAMETER_NAME', '/test/key'),
                mock.patch.object(self.handler, 'get_parameter_string', return_value='gateway-key'),
                mock.patch.object(self.handler, 'verify_app_bearer', return_value={'sub': 'owner'}),
                mock.patch.object(self.handler, 'DownloadError', DownloadError),
                mock.patch.object(self.handler, 'CloudProjectDownloads', return_value=self.downloads)):
            patch.start()
            self.addCleanup(patch.stop)

    def invoke(self, **changes):
        event = {'httpMethod': 'POST', 'headers': {'Authorization': 'Bearer app', 'X-Mixroom-Download-Gateway-Key': 'gateway-key'},
            'body': json.dumps({'action': 'initialize', 'group_id': 'cp-1', 'project_id': 'cp-1'}), **changes}
        return self.handler.handler(event, None)

    def test_service_secret_and_disabled_gate(self):
        self.assertEqual(self.invoke()['statusCode'], 200)
        self.assertEqual(self.invoke(headers={'Authorization': 'Bearer app'})['statusCode'], 403)
        with mock.patch.object(self.handler.config, 'CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED', False):
            self.assertEqual(self.invoke()['statusCode'], 503)
        self.assertEqual(self.invoke(httpMethod='GET')['statusCode'], 405)

    def test_authentication_failures_and_db_failures_do_not_sign(self):
        with mock.patch.object(self.handler, 'verify_app_bearer', side_effect=self.handler.AppAuthTokenError('expired')):
            self.assertEqual(self.invoke()['statusCode'], 401)
        self.table.transact_get_items.side_effect = error('InternalServerError')
        count = self.objects.generate_presigned_url.call_count
        self.assertEqual(self.invoke()['statusCode'], 503)
        self.assertEqual(self.objects.generate_presigned_url.call_count, count)

    def test_denial_remains_actionable_without_storage_access(self):
        self.active_grant()
        manifest = self.manifest('recipient')
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', None)
        with mock.patch.object(self.handler, 'verify_app_bearer', return_value={'sub': 'recipient'}):
            response = self.invoke(body=json.dumps({'action': 'read', 'transfer_token': manifest['transfer_token'], 'method': 'GET'}))
        self.assertEqual(response['statusCode'], 403)
        self.assertEqual(json.loads(response['body'])['code'], 'ACCESS_DENIED')


class ReadOnlyAuthenticationTests(UploadFixture):
    def test_expired_actual_access_token_and_deleted_session_fail_closed(self):
        with mock.patch.object(app_auth_tokens, 'load_app_auth_secret', return_value='test-secret'), mock.patch.object(auth, '_repo') as repo:
            for malformed in ('Bearer non-ascii.é.token', 'Bearer ' + 'x' * 8193):
                with self.assertRaises(auth.AppAuthTokenError):
                    auth.verify_app_bearer(malformed)
            expired = app_auth_tokens.mint_token({'sub': 'owner', 'sid': 'session', 'exp': int(self.clock) - 1})
            with self.assertRaises(auth.AppAuthTokenError):
                auth.verify_app_bearer('Bearer ' + expired)
            repo.get_auth_session.assert_not_called()
            valid = app_auth_tokens.mint_token({'sub': 'owner', 'sid': 'session'})
            repo.get_auth_session.return_value = None
            with self.assertRaises(auth.AppAuthTokenError):
                auth.verify_app_bearer('Bearer ' + valid)
            repo.get_auth_account.assert_not_called()
            repo.delete_auth_session.assert_not_called()

    def test_strict_session_reads_and_no_cleanup_preserve_legacy_defaults(self):
        with mock.patch.object(auth, 'verify_token', return_value={'sub': 'owner', 'sid': 'session', 'token_use': 'access'}), mock.patch.object(auth, '_repo') as repo:
            repo.get_auth_session.return_value = {'user_id': 'owner'}
            repo.get_auth_account.return_value = {'user_id': 'owner'}
            self.assertEqual(auth.verify_app_bearer('Bearer token')['sub'], 'owner')
            repo.get_auth_session.assert_called_with('session', consistent_read=True)
            repo.get_auth_account.assert_called_with('owner', consistent_read=True)
            repo.get_auth_account.return_value = None
            with self.assertRaises(auth.AppAuthTokenError):
                auth.verify_app_bearer('Bearer token')
            repo.delete_auth_session.assert_not_called()
            with self.assertRaises(auth.AppAuthTokenError):
                auth._verify_native_session_claims('token')
            repo.get_auth_session.assert_called_with('session')
            repo.delete_auth_session.assert_called_once_with('session')
