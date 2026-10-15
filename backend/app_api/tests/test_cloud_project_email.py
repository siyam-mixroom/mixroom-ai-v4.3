import copy
import io
import json
import time
import urllib.error
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_access_management import AccessFixture
from test_cloud_project_upload_sessions import error
from src.common import cloud_project_email as module


class EmailFixture(AccessFixture):
    def setUp(self):
        super().setUp()
        for name, value in {'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED': True,
            'CLOUD_PROJECT_INVITATION_LINKS_ENABLED': True, 'CLOUD_PROJECT_SHARING_ENABLED': True,
            'CLOUD_PROJECT_PUBLIC_API_BASE_URL': 'https://api.test/prod',
            'APP_AUTH_EMAIL_FROM_ADDRESS': 'contact@mixroom.ai'}.items():
            patch = mock.patch.object(module.config, name, value); patch.start(); self.addCleanup(patch.stop)
        self.send = mock.Mock(return_value='provider-message-1')
        self.delivery = module.CloudProjectEmailDelivery(self.repository, self.accounts, self.send)
        self.delivery.client = self.client
        self.table.query.side_effect = lambda **_: {'Items': copy.deepcopy(self.records('cloud_project_email_event'))}

    def event(self, kind='project_invitation'):
        return next(r for r in self.records('cloud_project_email_event') if r['event_type'] == kind)

    def process(self, kind='project_invitation'):
        return self.delivery.process(self.event(kind)['entity_id'])


class EditorEmailTests(EmailFixture):
    def test_branded_invitation_uses_existing_delivery_boundary(self):
        with mock.patch.object(module.config, 'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL',
                'https://www.mixroom.ai', create=True):
            _, reason, invitation = self.delivery._context(self.event())
            self.assertIsNone(reason)
            self.assertIn('https://www.mixroom.ai/projects/cp-1/members/cp-1', invitation['TextBody'])
            self.assertNotIn('https://api.test', invitation['TextBody'])
            self.send.assert_not_called()

    def test_removal_copy_describes_direct_access_and_possible_link_access_in_all_locales(self):
        self.remove(operation='remove-for-copy')
        self.project()['name'] = '<Song & mix>'
        for locale in ['en', 'ko-KR', 'ja-JP']:
            self.accounts._users.items['recipient']['locale_code'] = locale
            _, reason, payload = self.delivery._context(self.event('project_access_removed'))
            self.assertIsNone(reason)
            if locale == 'en':
                self.assertIn('direct access', payload['TextBody'])
                self.assertIn('Anyone link', payload['TextBody'])
                self.assertNotIn('Future cloud access is blocked', payload['TextBody'])
            elif locale.startswith('ja'):
                self.assertIn('直接のアクセス権', payload['TextBody'])
                self.assertIn('全員向けリンク', payload['TextBody'])
            else:
                self.assertIn('직접 접근 권한', payload['TextBody'])
                self.assertIn('모든 사용자용 링크', payload['TextBody'])
            self.assertIn('&lt;Song &amp; mix&gt;', payload['HtmlBody'])
            self.assertNotIn('<Song & mix>', payload['HtmlBody'])

    def editor_event(self):
        self.remove(operation="remove-viewer")
        invitation = self.invite(operation="editor-invitation", role="editor")
        return next(row for row in self.records('cloud_project_email_event') if row.get('invitation_id') == invitation['invitation_id'])

    def test_editor_invitation_copy_accepts_once_and_does_not_change_access(self):
        event = self.editor_event()
        before = copy.deepcopy(self.repository.get_cloud_project_group_grant('cp-1', 'recipient'))
        self.assertEqual(self.delivery.process(event['entity_id']), 'accepted')
        self.assertEqual(self.delivery.process(event['entity_id']), 'ignored')
        payload = self.send.call_args.args[0]
        self.assertIn('invited you to edit', payload['TextBody'])
        self.assertIn('Shared with Me', payload['TextBody'])
        self.assertEqual(self.repository.get_cloud_project_group_grant('cp-1', 'recipient'), before)
        self.send.assert_called_once()

    def test_editor_korean_copy_and_html_escaping(self):
        event = self.editor_event()
        self.accounts._users.items['recipient']['locale_code'] = 'ko'
        self.project()['name'] = '<Editor & project>'
        self.assertEqual(self.delivery.process(event['entity_id']), 'accepted')
        payload = self.send.call_args.args[0]
        self.assertIn('편집 권한', payload['TextBody'])
        self.assertIn('&lt;Editor &amp; project&gt;', payload['HtmlBody'])
        self.assertNotIn('<Editor & project>', payload['HtmlBody'])

    def test_japanese_invitation_escapes_names_and_unknown_locale_falls_back(self):
        event = self.editor_event()
        self.accounts._users.items['recipient']['locale_code'] = 'ja-JP'
        self.project()['name'] = '<曲 & mix>'
        _, reason, payload = self.delivery._context(event)
        self.assertIsNone(reason)
        self.assertIn('編集', payload['TextBody'])
        self.assertIn('&lt;曲 &amp; mix&gt;', payload['HtmlBody'])
        self.assertNotIn('<曲 & mix>', payload['HtmlBody'])
        self.accounts._users.items['recipient']['locale_code'] = 'fr'
        _, reason, payload = self.delivery._context(event)
        self.assertIsNone(reason)
        self.assertIn('invited you to edit', payload['TextBody'])

    def test_editor_invitation_must_match_the_current_grant_role(self):
        event = self.editor_event()
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'viewer')
        self.assertEqual(self.delivery.process(event['entity_id']), 'skipped')
        self.send.assert_not_called()

    def test_missing_or_invalid_recorded_role_cannot_send_edit_email(self):
        event = self.editor_event()
        operation = self.table.items[event['invitation_id']]
        for role in (None, 'owner', []):
            operation['result']['role'] = role
            _, reason, payload = self.delivery._context(event)
            self.assertEqual(reason, 'SUPERSEDED')
            self.assertIsNone(payload)
        self.send.assert_not_called()

    def test_editor_removal_copy_and_old_events_are_superseded(self):
        event = self.editor_event()
        self.remove(operation='remove-editor')
        removal = next(row for row in self.records('cloud_project_email_event') if row.get('removal_id') == self.sharing.removal_id('owner', 'remove-editor'))
        self.assertEqual(self.delivery.process(event['entity_id']), 'skipped')
        self.assertEqual(self.delivery.process(removal['entity_id']), 'accepted')
        self.assertIn('Previously downloaded content', self.send.call_args.args[0]['TextBody'])
        self.send.assert_called_once()


class EmailTests(EmailFixture):
    def test_real_event_identity_fits_postmark_metadata_limits(self):
        invitation = self.event()
        _, reason, payload = self.delivery._context(invitation)
        self.assertIsNone(reason)
        examples = [(invitation, payload)]
        self.remove(operation='metadata-removal')
        removal = self.event('project_access_removed')
        _, reason, payload = self.delivery._context(removal)
        self.assertIsNone(reason)
        examples.append((removal, payload))
        for event, payload in examples:
            self.assertEqual(payload['Tag'], event['entity_id'])
            self.assertTrue(all(len(key) <= 20 and len(value) <= 80
                for key, value in payload['Metadata'].items()))
            self.assertEqual('cloud_project_email_event#' + payload['Metadata']['event_id'], event['entity_id'])

    def test_accepted_once_without_changing_access_content_quota_or_receipt(self):
        before = copy.deepcopy({k:v for k,v in self.table.items.items() if not k.startswith('cloud_project_email_event#')})
        with self.assertLogs(module.log, level='INFO') as captured:
            self.assertEqual(self.process(), 'accepted')
        outcome = next(r for r in captured.records if r.msg == 'cloud_project_email_attempt_outcome')
        self.assertEqual(outcome.event_id, self.event()['entity_id'])
        self.assertEqual(outcome.attempt_id, self.event()['lease_id'])
        self.assertEqual(outcome.outcome_code, 'PROVIDER_ACCEPTED')
        self.assertNotIn(self.event()['destination_email'], repr(outcome.__dict__))
        self.assertEqual(self.process(), 'ignored')
        self.send.assert_called_once()
        payload = self.send.call_args.args[0]
        self.assertIn('https://api.test/prod/v1/cloud-projects/open?group_id=cp-1&project_id=cp-1', payload['TextBody'])
        self.assertIn('Shared with Me', payload['TextBody'])
        self.assertFalse(payload['TrackOpens']); self.assertEqual(payload['TrackLinks'], 'None')
        self.assertEqual(payload['Tag'], self.event()['entity_id'])
        self.assertEqual('cloud_project_email_event#' + payload['Metadata']['event_id'], self.event()['entity_id'])
        self.assertEqual(self.event()['provider_message_id'], 'provider-message-1')
        self.assertEqual(before, {k:v for k,v in self.table.items.items() if not k.startswith('cloud_project_email_event#')})

    def test_concurrent_claims_send_once(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: self.process(), range(2)))
        self.assertIn('accepted', results); self.send.assert_called_once()

    def test_invitation_revoked_before_claim_is_skipped(self):
        self.remove()
        self.assertEqual(self.process(), 'skipped'); self.send.assert_not_called()

    def test_reinvitation_supersedes_removal_and_old_invitation(self):
        self.remove(); self.invite('new-invite')
        self.assertEqual(self.process(), 'skipped')
        self.assertEqual(self.process('project_access_removed'), 'skipped')
        self.assertEqual(self.delivery.process(self.records('cloud_project_email_event')[-1]['entity_id']), 'accepted')
        self.send.assert_called_once()

    def test_removal_does_not_depend_on_storage_or_source(self):
        self.remove(); self.table.items.pop('cloud_project#cp-1', None)
        with mock.patch.object(self.repository, 'get_cloud_project', return_value={}):
            self.assertEqual(self.process('project_access_removed'), 'accepted')
        self.assertIn('Previously downloaded', self.send.call_args.args[0]['TextBody'])

    def test_changed_destination_or_deleted_profile_does_not_redirect(self):
        self.accounts._auth_accounts.items['recipient']['email_lc'] = 'changed@example.com'
        self.assertEqual(self.process(), 'skipped'); self.send.assert_not_called()

    def test_captured_email_cannot_send_to_a_recipient_list(self):
        email = 'recipient@example.com,other@example.com'
        self.accounts._auth_accounts.items['recipient']['email_lc'] = email
        self.event()['destination_email'] = email
        self.assertEqual(self.process(), 'skipped')
        self.send.assert_not_called()

    def test_database_failure_fetches_no_provider(self):
        with mock.patch.object(self.accounts._users, 'get_item', side_effect=error('InternalServerError')):
            with self.assertRaises(module.ClientError): self.process()
        self.send.assert_not_called(); self.assertEqual(self.event()['status'], 'pending')

    def test_revocation_racing_claim_is_conditioned(self):
        self.client.before = lambda: self.remove()
        self.assertEqual(self.process(), 'skipped'); self.send.assert_not_called()

    def test_account_deactivation_racing_claim_prevents_provider_send(self):
        self.client.before = lambda: self.accounts._auth_accounts.items['recipient'].update(status='inactive')
        self.assertEqual(self.process(), 'skipped')
        self.send.assert_not_called()

    def test_lost_claim_response_is_authoritatively_resolved(self):
        self.client.after = lambda: (_ for _ in ()).throw(error('InternalServerError'))
        self.assertEqual(self.process(), 'accepted'); self.send.assert_called_once()

    def test_lost_acceptance_response_does_not_send_again(self):
        def send(payload):
            self.client.after = lambda: (_ for _ in ()).throw(error('InternalServerError'))
            return 'provider-message-1'
        self.send.side_effect = send
        self.assertEqual(self.process(), 'accepted'); self.send.assert_called_once()
        self.assertEqual(self.process(), 'ignored')

    def test_retry_transient_respects_due_time_and_max_attempts(self):
        self.send.side_effect = module.ProjectEmailError('transient', 'PROVIDER_UNAVAILABLE', 900)
        with self.assertLogs(module.log, level='INFO') as captured:
            self.assertEqual(self.process(), 'attempted')
        self.assertEqual(captured.records[0].outcome_code, 'PROVIDER_UNAVAILABLE')
        self.assertGreaterEqual(self.event()['next_attempt_at_epoch'], int(time.time()) + 899)
        self.assertEqual(self.process(), 'ignored')
        for _ in range(5):
            self.event()['next_attempt_at_epoch'] = 0
            self.process()
        self.assertEqual(self.event()['status'], 'failed'); self.assertEqual(self.send.call_count, 6)

    def test_expired_lease_recovers_uncertain_attempt_with_backoff(self):
        self.event().update(status='sending', attempt_count=1, lease_id='lost', lease_expires_at_epoch=0)
        self.assertEqual(self.process(), 'pending'); self.send.assert_not_called()
        self.assertGreater(self.event()['next_attempt_at_epoch'], int(time.time()))
        self.event()['next_attempt_at_epoch'] = 0
        self.assertEqual(self.process(), 'accepted')

    def test_suppression_is_terminal_and_configuration_is_pending(self):
        self.send.side_effect = module.ProjectEmailError('configuration', 'PROVIDER_CONFIGURATION')
        self.assertEqual(self.process(), 'configuration'); self.assertEqual(self.event()['attempt_count'], 0)
        self.event()['next_attempt_at_epoch'] = 0
        self.send.side_effect = module.ProjectEmailError('suppressed', 'SUPPRESSED')
        self.process(); self.assertEqual(self.event()['status'], 'skipped')

    def test_missing_destination_configuration_stops_without_claim(self):
        with mock.patch.object(module.config, 'CLOUD_PROJECT_PUBLIC_API_BASE_URL', ''):
            self.assertEqual(self.process(), 'configuration')
        self.assertEqual(self.event()['status'], 'pending'); self.send.assert_not_called()

    def test_disabled_run_and_disable_after_claim_send_nothing(self):
        with mock.patch.object(module.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', False):
            self.assertTrue(self.delivery.run()['disabled'])
        self.client.after = lambda: setattr(module.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', False)
        self.assertEqual(self.process(), 'disabled'); self.send.assert_not_called()
        self.assertEqual(self.event()['status'], 'pending')

    def test_cursor_and_skipped_events_are_retained(self):
        self.delivery.run(); self.delivery.run()
        self.assertIn(module.CURSOR_ID, self.table.items); self.send.assert_called_once()
        self.assertEqual(self.table.query.call_args.kwargs['Limit'], 100)

    def test_malformed_event_is_retained_failed_without_starving_next_event(self):
        self.event()['group_id'] = 'invalid/path'
        self.invite('other-invitation', 'other')
        self.delivery.run()
        self.assertEqual(self.event()['status'], 'failed')
        self.assertEqual(self.event()['last_outcome_code'], 'INVALID_EVENT')
        self.send.assert_called_once()

    def test_corrupt_attempt_count_fails_closed(self):
        self.event()['attempt_count'] = -1
        self.assertEqual(self.process(), 'failed'); self.send.assert_not_called()

    def test_acceptance_recording_failure_never_resends_within_invocation(self):
        original = self.delivery._write
        def fail_acceptance(event, changes, checks=()):
            if changes.get('status') == 'accepted': raise error('InternalServerError')
            return original(event, changes, checks)
        with mock.patch.object(self.delivery, '_write', side_effect=fail_acceptance):
            with self.assertRaises(RuntimeError): self.process()
        self.send.assert_called_once()
        self.assertEqual(self.event()['status'], 'sending')
        self.assertEqual(self.process(), 'ignored')
        # The acknowledged provider call could not be persisted. Lease recovery
        # and bounded retry may send a duplicate; there is no exactly-once claim.
        self.event()['lease_expires_at_epoch'] = 0
        self.assertEqual(self.process(), 'pending')
        self.event()['next_attempt_at_epoch'] = 0
        self.assertEqual(self.process(), 'accepted')
        self.assertEqual(self.send.call_count, 2)

    def test_retry_schedule_and_permanent_failure(self):
        self.send.side_effect = module.ProjectEmailError('uncertain', 'UNCERTAIN')
        for count, delay in enumerate(module.RETRY_SECONDS, 1):
            self.event()['next_attempt_at_epoch'] = 0
            with mock.patch.object(module.time, 'time', return_value=1000): self.process()
            self.assertEqual(self.event()['attempt_count'], count)
            self.assertEqual(self.event()['next_attempt_at_epoch'], 1000 + delay)
        self.event()['next_attempt_at_epoch'] = 0
        self.send.side_effect = module.ProjectEmailError('permanent', 'INVALID_PAYLOAD')
        self.process(); self.assertEqual(self.event()['status'], 'failed')

    def test_korean_copy_escapes_display_names_and_preserves_verified_destination(self):
        self.accounts._users.items['recipient']['locale_code'] = 'ko-KR'
        self.accounts._users.items['owner']['display_name'] = '<script>owner</script>'
        self.assertEqual(self.process(), 'accepted')
        payload = self.send.call_args.args[0]
        self.assertIn('보기 권한', payload['TextBody'])
        self.assertNotIn('<script>', payload['HtmlBody'])
        self.assertIn('&lt;script&gt;', payload['HtmlBody'])
        self.assertEqual(payload['To'], 'recipient@example.com')

    def test_missing_account_and_unverified_destination_are_skipped(self):
        self.accounts._auth_accounts.items.pop('recipient')
        self.assertEqual(self.process(), 'skipped'); self.send.assert_not_called()

    def test_index_failure_does_not_send_or_advance_cursor(self):
        self.table.query.side_effect = error('InternalServerError')
        with self.assertRaises(module.ClientError): self.delivery.run()
        self.send.assert_not_called(); self.assertNotIn(module.CURSOR_ID, self.table.items)


class ProjectAdapterTests(EmailFixture):
    def test_provider_contract_returns_receipt_and_uses_ten_second_timeout(self):
        response = mock.MagicMock(); response.__enter__.return_value.read.return_value = b'{"ErrorCode":0,"MessageID":"message-1"}'
        response.__enter__.return_value.status = 200
        opener = mock.Mock(); opener.open.return_value = response
        with mock.patch.object(module, 'load_postmark_server_token', return_value='synthetic-secret'), \
             mock.patch.object(module.urllib.request, 'build_opener', return_value=opener):
            self.assertEqual(module.send_project_email({'From':'sender','To':'recipient'}), 'message-1')
        self.assertEqual(opener.open.call_args.kwargs['timeout'], 10)

    def test_timeout_and_malformed_success_are_uncertain(self):
        opener = mock.Mock(); opener.open.side_effect = TimeoutError()
        with mock.patch.object(module, 'load_postmark_server_token', return_value='synthetic-secret'), \
             mock.patch.object(module.urllib.request, 'build_opener', return_value=opener):
            with self.assertRaises(module.ProjectEmailError) as caught: module.send_project_email({})
            self.assertEqual(caught.exception.kind, 'uncertain')

    def test_malformed_provider_receipts_remain_uncertain(self):
        for receipt in ({'ErrorCode':False,'MessageID':'id'}, {'ErrorCode':0},
                {'ErrorCode':0,'MessageID':'invalid\nreceipt'}, {'ErrorCode':0,'MessageID':'invalid\x00receipt'},
                {'ErrorCode':0,'MessageID':'invalid\x7freceipt'}, {'ErrorCode':0,'MessageID':''}):
            response = mock.MagicMock(); response.__enter__.return_value.read.return_value = json.dumps(receipt).encode()
            response.__enter__.return_value.status = 200
            opener = mock.Mock(); opener.open.return_value = response
            with mock.patch.object(module, 'load_postmark_server_token', return_value='synthetic-secret'), \
                    mock.patch.object(module.urllib.request, 'build_opener', return_value=opener):
                with self.assertRaises(module.ProjectEmailError) as caught: module.send_project_email({})
                self.assertEqual(caught.exception.kind, 'uncertain')

    def test_valid_provider_retry_delay_can_exceed_one_week(self):
        self.assertEqual(module._retry_after('1209600'), 14 * 86400)
        self.assertEqual(module._retry_after('invalid'), 0)

    def test_suppression_rate_limit_auth_and_validation_errors(self):
        for status, code, expected in ((422,406,'suppressed'), (429,100,'transient'), (401,10,'configuration'),
                (404,None,'configuration'), (415,None,'configuration'), (422,300,'permanent'), (302,None,'configuration')):
            opener = mock.Mock(); opener.open.side_effect = urllib.error.HTTPError('https://api.test/email',status,'private body',{},io.BytesIO(json.dumps({'ErrorCode':code}).encode()))
            with mock.patch.object(module, 'load_postmark_server_token', return_value='synthetic-secret'), \
                 mock.patch.object(module.urllib.request, 'build_opener', return_value=opener):
                with self.assertRaises(module.ProjectEmailError) as caught: module.send_project_email({})
                self.assertEqual(caught.exception.kind, expected)
