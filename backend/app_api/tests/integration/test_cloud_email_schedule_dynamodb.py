"""Real sharing transactions → scheduled handler → loopback Postmark HTTP."""
import importlib
import json
import threading
import time
import unittest
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

import test_cloud_link_sharing_dynamodb as links_tests
import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, 'Requires actual DynamoDB Local')
class ScheduledProjectEmailDynamoDBTests(unittest.TestCase):
    read = links_tests.LinkSharingDynamoDBTests.read
    bearer_for = links_tests.LinkSharingDynamoDBTests.bearer_for
    request = links_tests.LinkSharingDynamoDBTests.request
    invite = links_tests.LinkSharingDynamoDBTests.invite
    version = links_tests.LinkSharingDynamoDBTests.version
    remove = links_tests.LinkSharingDynamoDBTests.remove
    change = links_tests.LinkSharingDynamoDBTests.change
    token = links_tests.LinkSharingDynamoDBTests.token
    create = links_tests.LinkSharingDynamoDBTests.create
    decide = links_tests.LinkSharingDynamoDBTests.decide

    def setUp(self):
        links_tests.LinkSharingDynamoDBTests.setUp(self)
        self.email = importlib.import_module('common.cloud_project_email')
        self.email_handler = importlib.import_module('src.handlers.cloud_project_email_delivery')
        self.messages = []
        messages = self.messages
        self.provider_outcomes = []
        outcomes = self.provider_outcomes

        class Provider(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                if self.path != '/email' or self.headers.get('X-Postmark-Server-Token') != 'synthetic-postmark-secret':
                    self.send_error(403)
                    return
                payload = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                messages.append(payload)
                status, receipt, headers = outcomes.pop(0) if outcomes else (200, {'ErrorCode': 0, 'MessageID': f'fixture-{len(messages)}'}, {})
                body = json.dumps(receipt).encode()
                self.send_response(status)
                for key, value in headers.items():
                    self.send_header(key, value)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = ThreadingHTTPServer(('127.0.0.1', 0), Provider)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        original_opener = urllib.request.build_opener

        class LoopbackPostmark:
            def __init__(self, *handlers):
                self.opener = original_opener(*handlers)

            def open(self, request, **options):
                if request.full_url != 'https://postmark.test/email':
                    raise AssertionError('Unexpected provider origin')
                mapped = urllib.request.Request(f'http://127.0.0.1:{server.server_port}/email',
                    data=request.data, headers=dict(request.headers), method=request.method)
                return self.opener.open(mapped, **options)

        for patch in (
            mock.patch.object(self.email_handler, 'repo', self.repo),
            mock.patch.object(self.email_handler, 'accounts', self.accounts),
            mock.patch.object(self.email.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', True),
            mock.patch.object(self.email.config, 'POSTMARK_API_BASE_URL', 'https://postmark.test'),
            mock.patch.object(self.email.config, 'APP_AUTH_EMAIL_FROM_ADDRESS', 'contact@mixroom.test'),
            mock.patch.object(self.email, 'load_postmark_server_token', return_value='synthetic-postmark-secret'),
            mock.patch.object(self.email.urllib.request, 'build_opener', LoopbackPostmark),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def verify_scenario(self, kind, role='viewer', locale='en'):
        for user in ('owner', 'recipient'):
            self.accounts._users.update_item(Key={'user_id': user},
                UpdateExpression='SET locale_code = :locale', ExpressionAttributeValues={':locale': locale})
        if kind.startswith('project_access_request'):
            self.assertEqual(self.change(mode='restricted')[0], 200)
            response = self.create(kind='access')
            self.assertEqual(response[0], 200, response)
            row = response[1]['request']
        else:
            response = self.invite(role=role if kind == 'project_invitation' else 'viewer')
            self.assertEqual(response[0], 200, response)
            if kind.startswith('project_edit_request'):
                response = self.request('POST', '/v1/cloud-projects/groups/cp-1/requests',
                    {'operation_id': 'request-edit', 'kind': 'edit'}, actor='recipient')
                self.assertEqual(response[0], 200, response)
                row = response[1]['request']
        if kind.endswith('_approved') or kind.endswith('_declined'):
            response = self.decide(row, decision='approve' if kind.endswith('_approved') else 'decline',
                role=role if kind.endswith('_approved') else None)
            self.assertEqual(response[0], 200, response)
        elif kind == 'project_access_changed':
            response = self.request('PATCH', '/v1/cloud-projects/groups/cp-1/grants/recipient',
                {'operation_id': 'change-role', 'role': 'editor', 'expected_grant_version': self.version()})
            self.assertEqual(response[0], 200, response)
        elif kind == 'project_access_removed':
            self.assertEqual(self.remove()[0], 200)

        records = lambda: {r['entity_id']: r for r in self.table.scan(ConsistentRead=True)['Items']}
        before = records()
        event = next(r for r in before.values() if r.get('event_type') == kind)
        result = self.email_handler.handler({'source': 'aws.events'}, None)
        self.assertNotIn('retry', result)
        after = records()
        self.assertEqual(after[event['entity_id']]['status'], 'accepted')
        self.assertTrue(after[event['entity_id']]['provider_message_id'].startswith('fixture-'))
        recipient = 'owner@example.com' if kind in {'project_edit_request', 'project_access_request'} else 'recipient@example.com'
        payload = next(p for p in self.messages if p['Tag'] == event['entity_id'])
        self.assertEqual(payload['To'], recipient)
        if locale != 'en':
            expected = ('直接のアクセス権が削除' if locale.startswith('ja') else '직접 접근 권한이 제거') if kind == 'project_access_removed' else ('Mixroomで開く' if locale.startswith('ja') else 'Mixroom에서 열기')
            self.assertIn(expected, payload['TextBody'])
            self.assertIn(expected, payload['HtmlBody'])
            self.assertNotIn('Open in Mixroom', payload['TextBody'])
        self.assertEqual('cloud_project_email_event#' + payload['Metadata']['event_id'], event['entity_id'])
        self.assertLessEqual(len(payload['Metadata']['event_id']), 80)
        self.assertFalse(payload['TrackOpens'])
        self.assertEqual(payload['TrackLinks'], 'None')
        stable = lambda rows: {k:v for k,v in rows.items() if v.get('entity_type') not in {'cloud_project_email_event', 'cloud_project_email_delivery'}}
        self.assertEqual(stable(before), stable(after))
        count = len(self.messages)
        self.email_handler.handler({'source': 'aws.events'}, None)
        self.assertEqual(len(self.messages), count)
        self.assertEqual(len({p['Tag'] for p in self.messages}), count)
        with mock.patch.object(self.email.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', False):
            self.assertTrue(self.email_handler.handler({'source': 'aws.events'}, None)['disabled'])
        self.assertEqual(len(self.messages), count)

    def pending_invitation(self):
        self.assertEqual(self.invite()[0], 200)
        return next(row for row in self.table.scan(ConsistentRead=True)['Items']
            if row.get('event_type') == 'project_invitation')

    def scheduled(self, now):
        with mock.patch.object(self.email.time, 'time', return_value=now):
            return self.email_handler.handler({'source': 'aws.events'}, None)

    def test_scheduled_retry_after_and_acceptance_replay(self):
        event = self.pending_invitation()
        now = int(time.time())
        self.provider_outcomes.append((429, {'ErrorCode': 429}, {'Retry-After': '600'}))
        self.scheduled(now)
        pending = self.read(event['entity_id'])
        self.assertEqual(pending['status'], 'pending')
        self.assertEqual(pending['attempt_count'], 1)
        self.assertEqual(pending['next_attempt_at_epoch'], now + 600)
        self.scheduled(now + 599)
        self.assertEqual(len(self.messages), 1)
        self.scheduled(now + 600)
        accepted = self.read(event['entity_id'])
        self.assertEqual(accepted['status'], 'accepted')
        self.assertEqual(accepted['attempt_count'], 2)
        self.scheduled(now + 1200)
        self.assertEqual(len(self.messages), 2)
        self.assertEqual(self.read(event['entity_id']), accepted)

    def test_scheduled_suppression_is_terminal(self):
        event = self.pending_invitation()
        self.provider_outcomes.append((422, {'ErrorCode': 406}, {}))
        now = int(time.time())
        self.scheduled(now)
        self.assertEqual(self.read(event['entity_id'])['last_outcome_code'], 'SUPPRESSED')
        self.assertEqual(self.read(event['entity_id'])['status'], 'skipped')
        self.scheduled(now + 86400)
        self.assertEqual(len(self.messages), 1)

    def test_scheduled_uncertain_receipts_exhaust_without_waiting(self):
        event = self.pending_invitation()
        # Provider may have accepted these submissions, but its missing receipt
        # is uncertain. The explicitly bounded duplicate risk is retained.
        self.provider_outcomes.extend([(200, {'ErrorCode': 0}, {})] * 6)
        now = int(time.time())
        for attempt in range(6):
            self.scheduled(now)
            row = self.read(event['entity_id'])
            self.assertEqual(row['attempt_count'], attempt + 1)
            now = int(row['next_attempt_at_epoch'])
        self.assertEqual(row['status'], 'failed')
        self.assertEqual(row['last_outcome_code'], 'PROVIDER_OUTCOME_UNCERTAIN')
        self.scheduled(now + 86400)
        self.assertEqual(len(self.messages), 6)
        self.assertEqual(self.read(event['entity_id']), row)


for _kind, _role in [
    ('project_invitation', 'viewer'), ('project_invitation', 'editor'),
    ('project_access_removed', 'viewer'), ('project_access_changed', 'editor'),
    ('project_edit_request', 'viewer'), ('project_edit_request_approved', 'editor'),
    ('project_edit_request_declined', 'viewer'), ('project_access_request', 'viewer'),
    ('project_access_request_approved', 'viewer'), ('project_access_request_approved', 'editor'),
    ('project_access_request_declined', 'viewer'),
]:
    for _locale in ('en', 'ko-KR', 'ja-JP'):
        def _scenario(self, kind=_kind, role=_role, locale=_locale):
            self.verify_scenario(kind, role, locale)
        setattr(ScheduledProjectEmailDynamoDBTests, f'test_scheduled_{_kind}_{_role}_{_locale}', _scenario)
del _kind, _role, _scenario
