import importlib
import unittest
from types import SimpleNamespace
from unittest import mock
from support import decode_json_response

profiles = importlib.import_module('src.common.comment_author_profiles')


class CommentAuthorProfileTests(unittest.TestCase):
    def setUp(self):
        self.service = SimpleNamespace(repository=mock.Mock())
        self.context = SimpleNamespace(scope='shared', binding={'owner_user_id': 'owner'}, group_id='family', project_id='project')
        self.display = {'displayName': '민수', 'username': 'minsu'}

    def present(self, actor='other', profile=None):
        return profiles.author_presentation(self.service, actor, self.context, self.display, profile or {})

    def test_owner_editor_viewer_revocation_labels_use_current_access(self):
        self.assertEqual(self.present('owner')['accessLabel'], 'Owner')
        for role, label in [('editor', 'Editor'), ('viewer', 'Viewer')]:
            self.service.repository.get_cloud_project_group_access.return_value = {'role': role, 'can_read': True}
            self.assertEqual(self.present()['accessLabel'], label)
        self.service.repository.get_cloud_project_group_access.return_value = {'can_read': False}
        self.assertEqual(self.present()['accessLabel'], 'No current access')
        self.service.repository.get_cloud_project_group_access.side_effect = RuntimeError('offline')
        self.assertEqual(self.present()['accessLabel'], 'Access unavailable')

    def test_deleted_profiles_and_invalid_urls_never_expose_stale_personal_data(self):
        self.display = {'displayName': 'Deleted member'}
        self.assertEqual(self.present(profile={'avatar_url': 'https://photo.test/old.jpg'}),
                         {'displayName': 'Deleted member', 'accessLabel': 'Deleted member'})
        self.display = {'displayName': 'Member'}
        for url in ['file:///Users/person/photo.jpg', 'https://user:secret@photo.test/p', 'data:image/png;base64,secret']:
            self.assertNotIn('avatarUrl', self.present(profile={'avatar_url': url}))

    def test_public_and_owned_signed_photos_are_presentation_only_and_fail_independently(self):
        public = self.present('owner', {'avatar_url': 'https://photo.test/public.jpg'})
        self.assertEqual(public['avatarUrl'], 'https://photo.test/public.jpg')
        with mock.patch.object(profiles.config, 'CLOUD_PROJECT_DOCUMENTS_BUCKET', 'fixture'), mock.patch.object(profiles, 'AvatarStorage') as storage:
            storage.return_value.avatar_url.return_value = 'https://photo.test/signed?signature=temporary'
            profile = {'avatar_object_bucket': 'fixture', 'avatar_object_key': 'profile-avatars/users/owner/photo.jpg'}
            result = self.present('owner', profile)
            self.assertIn('signature', result['avatarUrl'])
            self.assertNotIn('avatarUrl', self.display)
            storage.return_value.avatar_url.side_effect = RuntimeError('photo unavailable')
            self.assertNotIn('avatarUrl', self.present('owner', profile))
            storage.return_value.avatar_url.reset_mock()
            self.present('other', profile)
            storage.return_value.avatar_url.assert_not_called()

    def test_team_owner_administrator_member_and_expired_membership_labels(self):
        self.context.scope = 'workspace'
        self.context.binding = {'workspace_id': 'workspace', 'organization_id': 'school'}
        repo = self.service.repository
        repo.get_workspace.return_value = {'user_id': 'workspace-owner'}
        repo.get_cloud_project.return_value = {'user_id': 'owner'}
        repo._get_cloud_project_record.return_value = {'plan_code': 'education'}
        repo.get_organization.side_effect = RuntimeError('Seat-summary queries are not permitted for comments.')
        repo._workspace_visible_to_user.return_value = repo._project_visible_to_user.return_value = True
        repo.get_membership.return_value = {'user_id': 'owner', 'status': 'active', 'role': 'student'}
        self.assertEqual(self.present('owner')['accessLabel'], 'Owner')
        for role, label in [('admin', 'Team administrator'), ('student', 'Team member')]:
            repo.get_membership.return_value = {'user_id': 'other', 'status': 'active', 'role': role}
            self.assertEqual(self.present()['accessLabel'], label)
        repo.get_membership.return_value['access_expires_at'] = '2020-01-01T00:00:00Z'
        self.assertEqual(self.present()['accessLabel'], 'No current access')
        repo._get_cloud_project_record.assert_called_with('organization#school')
        repo.get_organization.assert_not_called()
