"""Actual email claims and access/destination races on DynamoDB Local."""
import copy
import os
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_cloud_access_dynamodb as access_tests

ENDPOINT = access_tests.ENDPOINT
if ENDPOINT:
    from src.common import cloud_project_email as module
    from botocore.exceptions import BotoCoreError


@unittest.skipUnless(ENDPOINT, 'Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for email transaction checks')
class CloudEmailDynamoDBTests(unittest.TestCase):
    invite = access_tests.AccessManagementDynamoDBTests.invite
    remove = access_tests.AccessManagementDynamoDBTests.remove
    version = access_tests.AccessManagementDynamoDBTests.version
    records = access_tests.AccessManagementDynamoDBTests.records

    def setUp(self):
        access_tests.AccessManagementDynamoDBTests.setUp(self)
        for name, value in {'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED': True,
            'CLOUD_PROJECT_INVITATION_LINKS_ENABLED': True, 'CLOUD_PROJECT_SHARING_ENABLED': True,
            'CLOUD_PROJECT_PUBLIC_API_BASE_URL': 'https://api.test/prod',
            'APP_AUTH_EMAIL_FROM_ADDRESS': 'contact@mixroom.ai'}.items():
            patch = mock.patch.object(module.config, name, value); patch.start(); self.addCleanup(patch.stop)
        self.send = mock.Mock(return_value='provider-message')
        self.delivery = module.CloudProjectEmailDelivery(self.repo, self.accounts, self.send)

    def event(self, kind='project_invitation'):
        return next(r for r in self.records().values() if r.get('event_type') == kind)

    def process(self, kind='project_invitation'):
        return self.delivery.process(self.event(kind)['entity_id'])

    def race(self, callback):
        original, fired = self.delivery.client.transact_write_items, False
        def before(**args):
            nonlocal fired
            if not fired: fired = True; callback()
            return original(**args)
        return mock.patch.object(self.delivery.client, 'transact_write_items', side_effect=before)

    def test_real_claim_and_acceptance_preserve_every_other_record(self):
        before = {k:v for k,v in self.records().items() if not k.startswith('cloud_project_email_event#')}
        self.assertEqual(self.process(), 'accepted'); self.assertEqual(self.process(), 'ignored')
        self.send.assert_called_once()
        self.assertEqual(before, {k:v for k,v in self.records().items() if not k.startswith('cloud_project_email_event#')})

    def test_actual_concurrent_senders_claim_once(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(lambda _: self.process(), range(2)))
        self.send.assert_called_once(); self.assertEqual(self.event()['attempt_count'], 1)

    def test_revocation_racing_actual_transaction_skips_send(self):
        with self.race(self.remove): self.assertEqual(self.process(), 'skipped')
        self.send.assert_not_called()

    def test_destination_change_racing_claim_cannot_redirect(self):
        def change():
            self.accounts._auth_accounts.update_item(Key={'user_id':'recipient'},
                UpdateExpression='SET email_lc = :email', ExpressionAttributeValues={':email':'changed@example.com'})
        with self.race(change): self.assertEqual(self.process(), 'skipped')
        self.send.assert_not_called()

    def test_superseded_invite_and_removal_skip_after_reinvitation(self):
        self.remove(); self.invite('new-invite')
        self.assertEqual(self.process(), 'skipped')
        self.assertEqual(self.process('project_access_removed'), 'skipped')
        self.send.assert_not_called()

    def test_real_lost_successful_claim_response_is_recovered(self):
        original, fired = self.delivery.client.transact_write_items, False
        def lost(**args):
            nonlocal fired
            result = original(**args)
            if not fired: fired = True; raise BotoCoreError()
            return result
        with mock.patch.object(self.delivery.client, 'transact_write_items', side_effect=lost):
            self.assertEqual(self.process(), 'accepted')
        self.send.assert_called_once()

    def test_expired_lease_and_retry_exhaustion_are_durable(self):
        event = self.event(); event.update(status='sending',attempt_count=6,lease_id='lost',lease_expires_at_epoch=0)
        self.table.put_item(Item=event)
        self.assertEqual(self.process(), 'failed'); self.send.assert_not_called()

    def test_real_index_cursor_and_retained_accepted_record(self):
        self.delivery.run(); self.delivery.run()
        self.send.assert_called_once(); self.assertEqual(self.read(module.CURSOR_ID)['last_key'], {})
        self.assertEqual(self.event()['status'], 'accepted')

    def test_exact_resolution_does_not_fetch_storage_or_require_quota(self):
        result = self.sharing.resolve('recipient', 'cp-1', 'cp-1')
        self.assertEqual(result['cloud_project']['role'], 'viewer')
        self.assertNotIn('document_key', result['cloud_project'])

    def test_disable_restore_preserves_pending_and_accepted_events(self):
        before = copy.deepcopy(self.records())
        with mock.patch.object(module.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', False):
            self.assertTrue(self.delivery.run()['disabled'])
        self.assertEqual(before, self.records())
        self.assertEqual(self.process(), 'accepted')
        restarted = module.CloudProjectEmailDelivery(self.repo, self.accounts, self.send)
        self.assertEqual(restarted.process(self.event()['entity_id']), 'ignored')
        self.send.assert_called_once()

    def test_actual_index_budget_cursor_and_repeat_sweep(self):
        for index in range(11):
            user = f'email-recipient-{index}'
            self.accounts._users.put_item(Item={'user_id':user, 'username':user, 'username_lc':user, 'profile_status':'active'})
            self.accounts._auth_accounts.put_item(Item={'user_id':user, 'email_lc':f'{user}@example.com', 'email_verified':True})
            self.accounts._username_claims.put_item(Item={'username_lc':user, 'user_id':user})
            self.invite(user, user)
        first = self.delivery.run()
        self.assertEqual(first['attempted'], 10)
        self.assertTrue(self.read(module.CURSOR_ID)['last_key'])
        for _ in range(4): self.delivery.run()
        self.assertEqual(self.send.call_count, 12)
        self.assertEqual(len([r for r in self.records().values() if r.get('status') == 'accepted']), 12)
        self.delivery.run(); self.assertEqual(self.send.call_count, 12)

    def test_previous_protected_backend_restore_retains_all_delivery_outcomes(self):
        archive = Path(os.environ.get('CLOUD_EMAIL_ROLLBACK_ARCHIVE', ''))
        self.assertTrue(archive.is_file(), 'Set CLOUD_EMAIL_ROLLBACK_ARCHIVE to the protected access-management backend')
        self.assertEqual(self.process(), 'accepted')
        self.remove()
        self.accounts._auth_accounts.update_item(Key={'user_id':'recipient'}, UpdateExpression='SET email_verified = :false',
            ExpressionAttributeValues={':false':False})
        self.assertEqual(self.process('project_access_removed'), 'skipped')
        self.invite('pending-other', 'other')
        before = self.records()
        script = '''
import os, boto3
from common.collaboration_repository import CollaborationRepository
repo = CollaborationRepository.__new__(CollaborationRepository)
repo._table = boto3.resource('dynamodb', endpoint_url=os.environ['ROLLBACK_ENDPOINT'], region_name='us-east-1',
    aws_access_key_id='localtest', aws_secret_access_key='localtest').Table(os.environ['ROLLBACK_TABLE'])
repo._object_client = lambda: object()
assert repo.get_cloud_project_group_grant('cp-1', 'recipient')['status'] == 'revoked'
assert repo.get_cloud_project_group_grant('cp-1', 'other')['status'] == 'active'
assert repo.complete_cloud_project_upload_session('owner', 'save-1')['document_revision'] == 5
events = [r for r in repo._table.scan(ConsistentRead=True)['Items'] if r.get('entity_type') == 'cloud_project_email_event']
assert {r['status'] for r in events} == {'pending', 'accepted', 'skipped'}
assert repo.list_owned_cloud_projects('recipient') == []
'''
        with tempfile.TemporaryDirectory(prefix='cloud-email-rollback-') as root:
            with tarfile.open(archive) as source: source.extractall(root, filter='data')
            env = {**os.environ, 'PYTHONPATH':str(Path(root) / 'src'), 'PYTHONDONTWRITEBYTECODE':'1',
                'ROLLBACK_ENDPOINT':ENDPOINT, 'ROLLBACK_TABLE':self.table.name,
                'CLOUD_PROJECT_DOCUMENTS_BUCKET':'projects', 'CLOUD_PROJECT_STORAGE_PROVIDER':'s3',
                'AWS_DEFAULT_REGION':'us-east-1', 'AWS_EC2_METADATA_DISABLED':'true',
                'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED':'false', 'CLOUD_PROJECT_SHARING_ENABLED':'false'}
            result = subprocess.run([sys.executable, '-c', script], cwd=root, env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(before, self.records())
        self.delivery.run()
        self.assertEqual(self.send.call_count, 2)
        self.delivery.run(); self.assertEqual(self.send.call_count, 2)
