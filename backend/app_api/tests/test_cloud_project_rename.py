import copy

from test_cloud_project_sharing import SharingFixture
from test_cloud_project_family import FamilyFixture
from src.common.cloud_project_upload_sessions import CloudProjectUploadSessions
from src.common.cloud_project_family import member_display_name
from src.common.cloud_project_downloads import CloudProjectDownloads


class CloudProjectRenameTests(SharingFixture):
    def rename(self, name='Renamed project', expected=None, caller='owner', session='owner-session'):
        family = self.sharing.families()
        return family.rename(caller, session, 'cp-1', 'cp-1', {
            'name': name, 'expected_member_version': expected or family.member_version(self.project())})

    def test_owner_rename_retains_publication_and_quota_and_is_retryable(self):
        before = copy.deepcopy(self.project())
        quota = copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        expected = self.sharing.families().member_version(before)
        result = self.rename(expected=expected)['cloud_project']
        self.assertEqual(result['display_name'], 'Renamed project')
        self.assertEqual(self.rename(expected=expected)['cloud_project'], result)
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['name'], 'Renamed project')
        for field in ('name', 'document_revision', 'document_upload_session_id', 'document_size_bytes', 'document_key'):
            self.assertEqual(self.project()[field], before[field])
        self.assertEqual(self.table.items['cloud_project_quota#owner'], quota)
        self.assertEqual(self.sharing.downloads.initialize('owner', 'cp-1', 'cp-1')['display_name'], 'Renamed project')

    def test_editor_viewer_and_revoked_session_cannot_rename(self):
        self.invite(role='editor')
        self.failure('OWNER_REQUIRED', lambda: self.rename(caller='recipient'))
        self.accounts._auth_sessions.items.pop('owner-session')
        self.failure('AUTHENTICATION_REQUIRED', self.rename)
        self.assertNotIn('display_name_override', self.project())

    def test_stale_version_and_concurrent_name_change_do_not_overwrite(self):
        expected = self.sharing.families().member_version(self.project())
        self.rename('First name')
        self.failure('MEMBER_CHANGED', lambda: self.rename('Stale name', expected))
        current = self.sharing.families().member_version(self.project())
        self.client.before = lambda: self.table.items['cloud_project#cp-1'].update(display_name_override='Concurrent name')
        self.failure('MEMBER_CHANGED', lambda: self.rename('Another name', current))
        self.assertEqual(self.project()['display_name_override'], 'Concurrent name')

    def test_invalid_name_is_rejected(self):
        for name in ('', '   ', 'x' * 257, 'two\nlines'):
            self.failure('INVALID_REQUEST', lambda: self.rename(name))


class CloudRenamePublicationTests(FamilyFixture):
    def test_stale_content_save_preserves_cloud_rename_but_explicit_local_rename_can_replace_it(self):
        source = self.table.items['cloud_project#' + self.id]
        group = self.table.items['cloud_project_group#' + self.id]
        source['display_name_override'] = group['name'] = group['display_name_override'] = 'Cloud title'
        session = CloudProjectUploadSessions(self.repository)
        payload = {**self.payload, 'source_mode': 'replace', 'expected_revision': 1, 'operation_id': 'stale-save'}
        payload.pop('local_project_id')
        payload.pop('required_frozen')
        payload.pop('source_mode')
        response = session.initialize('owner', payload)
        self.objects.upload(response['upload_url'], self.body)
        stale = session.complete('owner', 'stale-save')
        self.assertEqual(member_display_name(stale, self.group()), 'Cloud title')
        self.assertEqual(self.group()['name'], 'Cloud title')
        payload.update(operation_id='explicit-rename', expected_revision=2, name='Local title', rename_project=True)
        response = session.initialize('owner', payload)
        self.objects.upload(response['upload_url'], self.body)
        renamed = session.complete('owner', 'explicit-rename')
        self.assertEqual(member_display_name(renamed, self.group()), 'Local title')
        self.assertEqual(self.group()['name'], 'Local title')
        receipt = self.repository._get_cloud_project_record(renamed['document_upload_session_id'])
        CloudProjectDownloads._validate_receipt(receipt, receipt['entity_id'], self.group(), renamed, current=True)
