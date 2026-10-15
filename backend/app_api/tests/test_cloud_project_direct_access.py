"""Direct-access behavior; the corresponding expressions run on DynamoDB Local."""
import copy
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_access_management import AccessFixture
from src.common.cloud_project_direct_access import CloudProjectDirectAccess
from src.common.cloud_project_sharing import BotoCoreError
from test_cloud_project_email import EmailFixture
from src.common import cloud_project_email


class DirectAccessTests(AccessFixture):
    def setUp(self):
        super().setUp()
        self.direct = CloudProjectDirectAccess(self.sharing)
        self.accounts._auth_sessions.items['recipient-session'] = {'session_id': 'recipient-session', 'user_id': 'recipient'}
        self.table.query.side_effect = lambda **args: {'Items': [
            {'entity_id': r['entity_id'], 'group_id': r['group_id']} for r in self.table.items.values()
            if r.get('entity_type') == ('cloud_project_edit_request' if 'edit_request' in
                str(args.get('ExpressionAttributeValues')) else 'cloud_project_grant')]}

    def request(self, operation='request-1'):
        return self.direct.create_request('recipient', 'recipient-session', 'cp-1', {'operation_id': operation, 'kind': 'edit'})

    def change(self, role, operation='change-1', version=None):
        return self.direct.change_role('owner', 'owner-session', 'cp-1', 'recipient',
            {'operation_id': operation, 'role': role, 'expected_grant_version': version or self.version()})

    def decide(self, request, decision='approve', operation='decide-1'):
        return self.direct.decide('owner', 'owner-session', 'cp-1', request['request_id'],
            {'operation_id': operation, 'decision': decision, 'expected_request_version': request['request_version']})

    def test_role_changes_preserve_publication_quota_and_invitation(self):
        source, quota = copy.deepcopy(self.project()), copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        old = self.version()
        result = self.change('editor', version=old)
        self.assertEqual(result['outcome'], 'changed')
        self.assertEqual(self.change('editor', version=old), result)
        grant = self.repository.get_cloud_project_group_grant('cp-1', 'recipient')
        self.assertEqual(grant['invitation_id'], self.invitation['invitation_id'])
        self.assertEqual(self.project(), source)
        self.assertEqual(self.table.items['cloud_project_quota#owner'], quota)
        self.failure('ACCESS_CHANGED', lambda: self.change('viewer', 'stale', old))
        self.change('viewer', 'back-to-view')
        self.assertNotEqual(old, self.version())
        self.assertEqual(self.change('editor', version=old), result)
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'viewer')

    def test_role_change_does_not_overwrite_concurrent_publication_title(self):
        self.client.before = lambda: self.table.items['cloud_project_group#cp-1'].update(title='Newly published')
        self.change('editor')
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['title'], 'Newly published')

    def test_same_role_noop_and_altered_operation_conflict(self):
        version = copy.deepcopy(self.table.items['cloud_project_group#cp-1'])
        count = len(self.records('cloud_project_email_event'))
        self.assertEqual(self.change('viewer')['outcome'], 'already_has_role')
        self.assertEqual(self.table.items['cloud_project_group#cp-1'], version)
        self.assertEqual(len(self.records('cloud_project_email_event')), count)
        self.failure('OPERATION_ID_CONFLICT', lambda: self.change('editor'))

    def test_request_is_pending_once_and_has_owner_email_without_access_change(self):
        group = copy.deepcopy(self.table.items['cloud_project_group#cp-1'])
        request = self.request()
        self.assertEqual(self.request(), request)
        self.assertEqual(self.request('duplicate')['outcome'], 'already_pending')
        self.assertEqual(self.table.items['cloud_project_group#cp-1'], group)
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'viewer')
        events = [e for e in self.records('cloud_project_email_event') if e['event_type'] == 'project_edit_request']
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]['recipient_user_id'], 'owner')
        self.assertEqual(events[0]['destination_email'], 'owner@example.com')
        self.assertEqual(len(self.direct.pending('owner', 'cp-1')['requests']), 1)
        self.assertEqual(self.direct.mine('recipient', 'cp-1')['request']['status'], 'pending')
        self.assertIsNone(self.direct.mine('other', 'cp-1')['request'])

    def test_decline_repeat_approve_and_historical_receipts(self):
        first = self.request()['request']
        old_version = self.table.items['cloud_project_group#cp-1']['access_version']
        declined = self.decide(first, 'decline')
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['access_version'], old_version)
        second = self.request('request-2')['request']
        self.assertNotEqual(first['request_cycle_id'], second['request_cycle_id'])
        self.assertEqual(self.decide(first, 'decline'), declined)
        self.failure('REQUEST_CHANGED', lambda: self.decide(first, operation='stale-decision'))
        approved = self.decide(second, operation='approve-2')
        self.assertEqual(approved['outcome'], 'approved')
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'editor')
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['access_version'], old_version + 1)
        self.assertEqual(self.direct.pending('owner', 'cp-1')['requests'], [])
        self.assertEqual(len([e for e in self.records('cloud_project_email_event') if e['event_type'] == 'project_edit_request_approved']), 1)
        self.assertEqual(len([e for e in self.records('cloud_project_email_event') if e['event_type'] == 'project_access_changed']), 0)

    def test_promotion_fulfills_and_removal_closes_pending_request(self):
        request = self.request()['request']
        self.change('editor')
        self.assertEqual(self.direct.mine('recipient', 'cp-1')['request']['status'], 'fulfilled')
        self.failure('REQUEST_CHANGED', lambda: self.decide(request))
        self.change('viewer', 'downgrade')
        later = self.request('second')['request']
        self.remove()
        self.assertEqual(self.direct.mine('recipient', 'cp-1')['request']['status'], 'closed')
        self.invite('re-invite')
        self.failure('REQUEST_CHANGED', lambda: self.decide(later))
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'viewer')

    def test_approved_request_is_closed_after_downgrade_and_old_retry_cannot_resolve_new_cycle(self):
        first=self.request()['request'];approved=self.decide(first)
        self.change('viewer','downgrade-after-approval')
        self.assertEqual(self.direct.mine('recipient','cp-1')['request']['status'],'closed')
        later=self.request('fresh-after-downgrade')['request']
        self.assertEqual(self.decide(first),approved)
        self.assertEqual(self.direct.mine('recipient','cp-1')['request']['request_cycle_id'],later['request_cycle_id'])
        self.assertEqual(self.direct.mine('recipient','cp-1')['request']['status'],'pending')

    def test_missing_email_does_not_block_request_or_reduction(self):
        self.accounts._auth_accounts.items['owner']['email_verified'] = False
        self.assertEqual(self.request()['email_event'], {'status': 'skipped', 'reason': 'no_verified_email'})
        self.change('editor')
        self.accounts._auth_accounts.items.pop('recipient')
        self.accounts._users.items.pop('recipient')
        self.project().pop('document_upload_session_id')
        self.assertEqual(self.change('viewer', 'reduce')['outcome'], 'changed')

    def test_decline_without_publication_or_recipient_profile(self):
        request = self.request()['request']
        self.project().pop('document_upload_session_id')
        self.accounts._users.items.pop('recipient')
        self.assertEqual(self.decide(request, 'decline')['outcome'], 'declined')

    def test_requests_and_edit_upgrades_require_the_current_completed_receipt(self):
        request = self.request()['request']
        receipt = self.table.items[self.project()['document_upload_session_id']]
        receipt['status'] = 'pending'
        for action in (lambda: self.request('new-request'), lambda: self.change('editor'), lambda: self.decide(request)):
            self.failure('PUBLICATION_NOT_READY', action)
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'viewer')
        self.assertEqual(self.decide(request, 'decline')['outcome'], 'declined')

    def test_concurrent_decisions_and_lost_success_have_one_outcome(self):
        request = self.request()['request']
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.decide(request), range(2)))
        self.assertEqual(results[0], results[1])
        version = self.version()
        self.client.after = lambda: (_ for _ in ()).throw(BotoCoreError())
        result = self.change('viewer', version=version)
        self.assertEqual(self.change('viewer', version=version), result)

    def test_authorization_source_deletion_and_session_loss_fail_closed(self):
        request = self.request()['request']
        self.failure('OWNER_REQUIRED', lambda: self.direct.change_role('recipient', 'recipient-session', 'cp-1', 'other',
            {'operation_id': 'x', 'role': 'editor', 'expected_grant_version': self.version()}))
        self.failure('OWNER_GRANT_FIXED', lambda: self.direct.change_role('owner', 'owner-session', 'cp-1', 'owner',
            {'operation_id': 'x', 'role': 'viewer', 'expected_grant_version': self.version()}))
        self.accounts._auth_sessions.items.pop('owner-session')
        self.failure('AUTHENTICATION_REQUIRED', lambda: self.decide(request))
        self.accounts._auth_sessions.items['owner-session'] = {'user_id': 'owner', 'session_id': 'owner-session'}
        self.table.items.pop('cloud_project#cp-1')
        self.failure('PROJECT_UNAVAILABLE', lambda: self.decide(request))
        self.assertEqual(self.direct.mine('recipient', 'cp-1')['request']['status'], 'closed')

    def test_rate_limit_bypasses_retries_pending_and_listing_failure_propagates(self):
        self.request()
        self.request()
        self.request('another')
        self.assertEqual(self.limiter.enforce.call_count, 2)  # one invitation + one request
        with mock.patch.object(self.table.query, 'side_effect', RuntimeError('database')):
            with self.assertRaises(RuntimeError): self.direct.pending('owner', 'cp-1')

    def test_inactive_requester_profile_is_ineligible(self):
        self.accounts._users.items['recipient']['profile_status']='inactive'
        self.failure('RECIPIENT_UNAVAILABLE',self.request)
        self.assertEqual(self.records('cloud_project_edit_request'),[])

    def test_filtered_pagination_and_cursor_binding(self):
        request = self.request()['request']
        self.decide(request, 'decline')
        self.table.query.side_effect = None
        self.table.query.return_value = {'Items': [{'entity_id': request['request_id'], 'group_id': 'cp-1'}],
            'LastEvaluatedKey': {'entity_id': request['request_id'], 'group_id': 'cp-1'}}
        page = self.direct.pending('owner', 'cp-1')
        self.assertEqual(page['requests'], [])
        self.assertIsNotNone(page['next_cursor'])
        self.direct.pending('owner', 'cp-1', cursor=page['next_cursor'])
        self.failure('INVALID_CURSOR', lambda: self.direct.pending('owner', 'cp-1', cursor=page['next_cursor']+'x'))


class DirectAccessEmailTests(EmailFixture):
    def test_branded_request_and_outcome_keep_delivery_and_replay_semantics(self):
        with mock.patch.object(cloud_project_email.config, 'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL',
                'https://www.mixroom.ai', create=True):
            row = self.request()
            self.assertEqual(self.process('project_edit_request'), 'accepted')
            self.assertIn('https://www.mixroom.ai/projects/cp-1/members/cp-1',
                self.send.call_args.args[0]['TextBody'])
            self.decide(row, 'decline')
            self.assertEqual(self.process('project_edit_request_declined'), 'accepted')
            self.assertIn('https://www.mixroom.ai/projects/cp-1/members/cp-1',
                self.send.call_args.args[0]['HtmlBody'])
            self.assertEqual(self.process('project_edit_request_declined'), 'ignored')
            self.assertEqual(self.send.call_count, 2)

    def setUp(self):
        super().setUp()
        self.direct=CloudProjectDirectAccess(self.sharing)
        self.accounts._auth_sessions.items['recipient-session']={'user_id':'recipient','session_id':'recipient-session'}

    def request(self, operation='request-one'):
        return self.direct.create_request('recipient','recipient-session','cp-1',{'operation_id':operation,'kind':'edit'})['request']

    def decide(self,row,decision='approve'):
        return self.direct.decide('owner','owner-session','cp-1',row['request_id'],{'operation_id':decision,
            'expected_request_version':row['request_version'],'decision':decision})

    def change(self,role,operation):
        return self.direct.change_role('owner','owner-session','cp-1','recipient',{'operation_id':operation,
            'expected_grant_version':self.version(),'role':role})

    def test_request_approval_and_role_change_fit_provider_metadata_limits(self):
        request = self.request()
        examples = []
        def capture(kind):
            event = self.event(kind)
            _, reason, payload = self.delivery._context(event)
            self.assertIsNone(reason)
            examples.append((event, payload))
        capture('project_edit_request')
        self.decide(request)
        capture('project_edit_request_approved')
        self.change('viewer', 'metadata-downgrade')
        capture('project_access_changed')
        for event, payload in examples:
            self.assertTrue(all(len(key) <= 20 and len(value) <= 80
                for key, value in payload['Metadata'].items()))
            self.assertEqual(payload['Tag'], event['entity_id'])
            self.assertEqual('cloud_project_email_event#' + payload['Metadata']['event_id'], event['entity_id'])

    def test_owner_request_and_approved_recipient_copy_accept_once(self):
        row=self.request()
        self.assertEqual(self.process('project_edit_request'),'accepted')
        self.assertIn('requested Edit access',self.send.call_args.args[0]['TextBody'])
        self.assertEqual(self.send.call_args.args[0]['To'],'owner@example.com')
        self.decide(row)
        self.assertEqual(self.process('project_edit_request_approved'),'accepted')
        self.assertIn('Edit access',self.send.call_args.args[0]['TextBody'])
        self.assertEqual(self.send.call_args.args[0]['To'],'recipient@example.com')
        self.assertEqual(self.process('project_edit_request_approved'),'ignored')
        self.assertEqual(self.send.call_count,2)

    def test_declined_mail_and_superseded_new_request(self):
        row=self.request();self.decide(row,'decline')
        self.assertEqual(self.process('project_edit_request'),'skipped')
        self.assertEqual(self.process('project_edit_request_declined'),'accepted')
        self.assertIn('View access is unchanged',self.send.call_args.args[0]['TextBody'])
        self.request('later')
        self.assertEqual(self.process('project_edit_request_declined'),'ignored')

    def test_role_cycle_never_revives_old_invitation_or_role_email(self):
        self.change('editor','up');old=self.event('project_access_changed')['entity_id']
        self.change('viewer','down');self.change('editor','up-again')
        self.assertEqual(self.delivery.process(old),'skipped')
        self.assertEqual(self.process('project_invitation'),'skipped')
        self.send.assert_not_called()

    def test_role_copy_korean_escaping_and_changed_destination(self):
        self.accounts._users.items['recipient']['locale_code']='ko'
        self.project()['name']='<Unsafe & title>'
        self.change('editor','up')
        self.assertEqual(self.process('project_access_changed'),'accepted')
        self.assertIn('편집',self.send.call_args.args[0]['TextBody'])
        self.assertIn('&lt;Unsafe &amp; title&gt;',self.send.call_args.args[0]['HtmlBody'])
        self.change('viewer','down')
        event=[r for r in self.records('cloud_project_email_event') if r.get('role')=='viewer'][0]
        self.accounts._auth_accounts.items['recipient']['email_verified']=False
        self.assertEqual(self.delivery.process(event['entity_id']),'skipped')

    def test_request_reinvite_and_database_failure_send_nothing(self):
        self.request();self.remove();self.invite('again')
        self.assertEqual(self.process('project_edit_request'),'skipped')
        self.send.assert_not_called()

    def test_inactive_requester_does_not_send_owner_request_email(self):
        self.request();self.accounts._users.items['recipient']['profile_status']='inactive'
        self.assertEqual(self.process('project_edit_request'),'skipped')
        self.send.assert_not_called()
