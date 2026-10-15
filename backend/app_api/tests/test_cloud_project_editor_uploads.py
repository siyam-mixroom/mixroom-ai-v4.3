"""Editor publication behavior; real transaction coverage lives in integration."""
import base64
import copy
import hashlib
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_downloads import DownloadFixture
from test_cloud_project_upload_sessions import error
from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
from src.common.cloud_project_maintenance import CloudProjectMaintenance
from src.common.cloud_project_downloads import DownloadError
from src.common.cloud_upload_errors import UploadError


class EditorFixture(DownloadFixture):
    def setUp(self):
        super().setUp()
        self.table.items['cloud_project_group#cp-1']['status'] = 'active'
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'viewer')
        self.sessions = CloudProjectUploadSessions(self.repository, allow_editor=True)
        self.payload = {**self.payload, 'operation_id': 'editor-save', 'expected_revision': 5}

    def initialize_editor(self, **changes):
        payload = {**self.payload, **changes}
        if 'body' in payload:
            body = payload.pop('body')
            payload.update(size_bytes=len(body), content_md5=base64.b64encode(hashlib.md5(body).digest()).decode())
        else:
            body = self.body
        initialized = self.sessions.initialize('editor', payload)
        if initialized['status'] == 'pending':
            self.objects.upload(initialized['upload_url'], body)
        return initialized

    def editor_session(self, operation='editor-save'):
        return self.table.items[self.sessions._session_id('editor', operation)]

    def assert_code(self, code, action):
        with self.assertRaises((ValueError, PermissionError, FileNotFoundError)) as caught:
            action()
        self.assertEqual(caught.exception.code, code)


class EditorUploadTests(EditorFixture):
    def test_authorization_requires_direct_editor_and_internal_opt_in(self):
        self.assert_code('PROJECT_NOT_FOUND', lambda: CloudProjectUploadSessions(self.repository).initialize('editor', self.payload))
        for caller in ('recipient', 'stranger'):
            self.assert_code('ACCESS_DENIED', lambda: self.sessions.initialize(caller, self.payload))
        self.table.items['cloud_project_group#cp-1']['status'] = 'preparing'
        self.assert_code('ACCESS_DENIED', lambda: self.initialize_editor())

    def test_editor_cannot_prepare_or_repair_publication(self):
        del self.project()['group_id']
        before = copy.deepcopy(self.table.items)
        with self.assertRaises((ValueError, PermissionError)):
            self.initialize_editor()
        self.assertEqual(self.table.items, before)
        self.project()['group_id'] = 'cp-1'
        del self.project()['document_upload_session_id']
        self.assert_code('PUBLICATION_NOT_READY', lambda: self.initialize_editor())

    def test_publication_preserves_owner_and_charges_only_owner(self):
        entitlement = self.repository._personal_cloud_quota_entitlement
        self.repository._personal_cloud_quota_entitlement = mock.Mock(side_effect=entitlement)
        before = copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        grant = copy.deepcopy(self.repository.get_cloud_project_group_grant('cp-1', 'editor'))
        self.initialize_editor(body=self.body + b' editor changes')
        self.assertGreater(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)
        result = self.sessions.complete('editor', 'editor-save')
        ledger = self.table.items['cloud_project_quota#owner']
        self.assertEqual((result['user_id'], result['updated_by_user_id']), ('owner', 'editor'))
        self.assertEqual(ledger['project_count'], before['project_count'])
        self.assertEqual((ledger['published_bytes'], ledger['reserved_bytes']), (result['document_size_bytes'], 0))
        self.assertNotIn('cloud_project_quota#editor', self.table.items)
        self.assertEqual(grant, self.repository.get_cloud_project_group_grant('cp-1', 'editor'))
        self.assertTrue(all(call.args == ('owner',) for call in self.repository._personal_cloud_quota_entitlement.call_args_list))
        self.assertEqual(self.editor_session()['uploader_role'], 'editor')

    def test_identical_retries_and_altered_inputs(self):
        self.initialize_editor(body=self.body + b' growth')
        ledger = copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        self.initialize_editor(body=self.body + b' growth')
        self.assertEqual(ledger, self.table.items['cloud_project_quota#owner'])
        self.assert_code('OPERATION_ID_CONFLICT', lambda: self.initialize_editor(name='changed'))

    def test_owner_and_editor_same_base_exactly_one_publication(self):
        self.initialize_editor()
        self.upload(operation_id='owner-race', expected_revision=5)
        def finish(actor):
            try:
                if actor == 'owner':
                    return self.complete('owner-race')['document_revision']
                return self.sessions.complete('editor', 'editor-save')['document_revision']
            except (ValueError, PermissionError):
                return 'conflict'
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(finish, ('owner', 'editor')))
        self.assertEqual(results.count(6), 1)
        self.assertEqual(results.count('conflict'), 1)
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_revocation_downgrade_reinvitation_and_maintenance_close_once(self):
        for role in (None, 'viewer', 'editor'):
            with self.subTest(role=role):
                self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'editor')
                operation = 'changed-' + str(role)
                self.initialize_editor(operation_id=operation, body=self.body + b' growth')
                if role == 'editor':
                    self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
                self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', role)
                with self.assertRaises((ValueError, PermissionError)):
                    self.sessions.complete('editor', operation)
                self.assertEqual(self.editor_session(operation)['status'], 'conflicted')
                self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)
                CloudProjectMaintenance(self.repository).process(copy.deepcopy(self.editor_session(operation)))
                self.assertEqual(self.project()['document_revision'], 5)

    def test_direct_grant_change_without_access_version_cannot_publish(self):
        self.initialize_editor(body=self.body + b' growth')
        key = self.repository._cloud_project_grant_entity_id('cp-1', 'editor')
        self.objects.before_copy = lambda: self.table.items[key].update(invitation_id='new-invitation')
        with self.assertRaises((ValueError, PermissionError)):
            self.sessions.complete('editor', 'editor-save')
        self.assertEqual(self.project()['document_revision'], 5)
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_completed_retry_survives_revocation_advancement_and_deletion(self):
        self.initialize_editor()
        result = self.sessions.complete('editor', 'editor-save')
        copies = self.objects.copy_object.call_count
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        self.upload(operation_id='later', expected_revision=6)
        self.complete('later')
        del self.table.items['cloud_project#cp-1']
        self.assertEqual(self.sessions.complete('editor', 'editor-save'), result)
        self.assertEqual(self.sessions.initialize('editor', self.payload)['result'], result)
        self.assertEqual(self.objects.copy_object.call_count, copies + 1)

    def test_owner_viewer_download_and_pinned_prior_transfer(self):
        prior = self.manifest('recipient')
        self.initialize_editor(body=self.body + b' new revision')
        result = self.sessions.complete('editor', 'editor-save')
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        for caller in ('owner', 'recipient'):
            current = self.manifest(caller)
            self.assertEqual((current['owner_user_id'], current['revision']), ('owner', 6))
            self.assertEqual(current['content_md5'], self.editor_session()['content_md5'])
        self.assertEqual(self.read(prior, user='recipient')['manifest']['revision'], 5)
        self.assertEqual(result['document_revision'], 6)

    def test_malformed_editor_receipt_does_not_confer_read_access(self):
        self.initialize_editor()
        self.sessions.complete('editor', 'editor-save')
        receipt = self.editor_session()
        receipt['grant_snapshot']['user_id'] = 'other'
        with self.assertRaises(DownloadError):
            self.manifest()

    def test_owner_reconciliation_counts_pending_editor_growth(self):
        self.initialize_editor(body=self.body + b' growth')
        ledger = self.repository.reconcile_cloud_project_owner_quota('owner')
        self.assertEqual(ledger['reserved_bytes'], len(b' growth'))
        self.sessions.abort('editor', 'editor-save')
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_uncertain_write_retains_candidate_and_reservation(self):
        self.initialize_editor(body=self.body + b' growth')
        original = self.table.meta.client.transact_write_items
        self.table.meta.client.transact_write_items = mock.Mock(side_effect=error('InternalServerError'))
        with self.assertRaises(Exception):
            self.sessions.complete('editor', 'editor-save')
        self.assertEqual(self.editor_session()['status'], 'pending')
        self.assertGreater(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)
        self.assertTrue(any(key.startswith('cloud-project-groups/' + self.editor_session()['entity_id'].split('#')[1]) for _, key in self.objects.objects))
        self.table.meta.client.transact_write_items = original
        self.sessions.complete('editor', 'editor-save')

    def test_malformed_grants_scopes_and_unready_owner_fail_without_writes(self):
        key = self.repository._cloud_project_grant_entity_id('cp-1', 'editor')
        original = copy.deepcopy(self.table.items)
        for record, changes in (
                (key, {'entity_id': 'wrong'}), (key, {'role': 'owner'}),
                (key, {'user_id': 'other'}), (key, {'updated_at': ''}),
                ('cloud_project#cp-1', {'workspace_id': 'workspace'}),
                ('cloud_project#cp-1', {'member_kind': 'frozen'}),
                ('cloud_project_group#cp-1', {'organization_id': 'org'}),
                ('cloud_project_group#cp-1', {'access_version': -1}),
                ('cloud_project_quota#owner', {'ready': False})):
            with self.subTest(changes=changes):
                self.table.items = copy.deepcopy(original)
                self.table.items[record].update(changes)
                before = copy.deepcopy(self.table.items)
                with self.assertRaises((ValueError, PermissionError)):
                    self.initialize_editor()
                self.assertEqual(self.table.items, before)

    def test_noncanonical_owner_identity_cannot_authorize_an_editor_session(self):
        self.project()['user_id'] = ' owner '
        self.table.items['cloud_project_group#cp-1'].update(user_id=' owner ', owner_user_id=' owner ')
        ledger = self.table.items['cloud_project_quota#owner']
        self.table.items['cloud_project_quota# owner '] = {
            **ledger, 'entity_id': 'cloud_project_quota# owner ', 'owner_user_id': ' owner '}
        before = copy.deepcopy(self.table.items)
        with self.assertRaises((ValueError, PermissionError)):
            self.sessions.initialize('owner', self.payload)
        self.assertEqual(self.table.items, before)

    def test_maintenance_does_not_close_valid_editor_but_closes_revoked(self):
        self.initialize_editor(body=self.body + b' growth')
        maintenance = CloudProjectMaintenance(self.repository)
        maintenance.process(copy.deepcopy(self.editor_session()))
        self.assertEqual(self.editor_session()['status'], 'pending')
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', None)
        maintenance.process(copy.deepcopy(self.editor_session()))
        self.assertEqual(self.editor_session()['status'], 'conflicted')
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_conflict_on_put_renewal_releases_reservation(self):
        self.initialize_editor(body=self.body + b' growth')
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'editor', 'viewer')
        with self.assertRaises(PermissionError):
            self.initialize_editor(body=self.body + b' growth')
        self.assertEqual(self.table.items['cloud_project_quota#owner']['reserved_bytes'], 0)

    def test_dependency_and_invalid_session_failures_retain_pending_evidence(self):
        self.initialize_editor(body=self.body + b' growth')
        before = copy.deepcopy(self.table.items)
        with mock.patch.object(self.repository, 'get_cloud_project', side_effect=error('InternalServerError')):
            for action in (
                    lambda: self.initialize_editor(body=self.body + b' growth'),
                    lambda: self.sessions.complete('editor', 'editor-save'),
                    lambda: CloudProjectMaintenance(self.repository).process(copy.deepcopy(self.editor_session()))):
                with self.assertRaises(Exception):
                    action()
                self.assertEqual(self.table.items, before)
        maintenance = CloudProjectMaintenance(self.repository)
        with mock.patch.object(maintenance.sessions, '_session_context',
                side_effect=UploadError('INVALID_SESSION', 'Invalid retained metadata.', 503)):
            with self.assertRaises(UploadError):
                maintenance.process(copy.deepcopy(self.editor_session()))
        self.assertEqual(self.table.items, before)
