"""Verify password setup against DynamoDB Local without contacting AWS."""
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import sys
import unittest
from unittest import mock
from uuid import uuid4

ENDPOINT = os.environ.get('CLOUD_UPLOAD_DYNAMODB_ENDPOINT', '')
if ENDPOINT:
    from urllib.parse import urlsplit
    if urlsplit(ENDPOINT).hostname not in ('localhost', '127.0.0.1', '::1'):
        raise RuntimeError('Password tests require DynamoDB Local.')
    import boto3
    import boto3.dynamodb.conditions
    import boto3.dynamodb.types
    import botocore.exceptions
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    import test_native_auth as fixture
    from src.common.repository import BillingRepository
    from src.common import native_auth


@unittest.skipUnless(ENDPOINT, 'Set CLOUD_UPLOAD_DYNAMODB_ENDPOINT for DynamoDB Local')
class SocialPasswordDynamoDBTests(unittest.TestCase):
    def setUp(self):
        resource = boto3.resource('dynamodb', endpoint_url=ENDPOINT, region_name='us-east-1',
            aws_access_key_id='localtest', aws_secret_access_key='localtest')
        table = resource.create_table(TableName='social-password-' + uuid4().hex,
            KeySchema=[{'AttributeName': 'user_id', 'KeyType': 'HASH'}],
            AttributeDefinitions=[{'AttributeName': 'user_id', 'AttributeType': 'S'}],
            BillingMode='PAY_PER_REQUEST')
        self.addCleanup(table.delete)
        self.repo = fixture._FakeRepo()
        real = BillingRepository.__new__(BillingRepository)
        real._auth_accounts = table
        self.repo.update_auth_account_fields = real.update_auth_account_fields
        self.repo.put_auth_account = real.put_auth_account
        self.repo.create_auth_account_if_absent = real.create_auth_account_if_absent
        self.repo.get_auth_account = lambda user_id: table.get_item(
            Key={'user_id': user_id}, ConsistentRead=True).get('Item')
        self.repo.get_auth_account_by_email = lambda email: self.repo.get_auth_account('same-owner')
        self.repo.put_auth_account({'user_id': 'same-owner', 'email': 'owner@example.com',
            'email_lc': 'owner@example.com', 'email_verified': True, 'auth_provider': 'google'})
        self.repo.entitlements['same-owner'] = {'plan_code': 'studio'}
        self.repo.sessions['old'] = {'user_id': 'same-owner'}
        with mock.patch.object(native_auth, 'send_auth_email'), mock.patch.object(
                native_auth, '_generate_numeric_code', return_value='654321'):
            native_auth.request_password_reset(self.repo, email='owner@example.com')

    def test_only_one_confirmation_consumes_code_and_identity_survives(self):
        def confirm(_):
            try:
                return native_auth.confirm_password_reset(self.repo, email='owner@example.com',
                    code='654321', new_password='CorrectHorseBatteryStaple1!')
            except native_auth.AppUserAuthError as exc:
                return exc.code
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(confirm, range(2)))
        self.assertEqual(results.count({'reset': True}), 1)
        self.assertEqual(results.count('INVALID_RESET_CODE'), 1)
        account = self.repo.get_auth_account('same-owner')
        self.assertEqual(account['user_id'], 'same-owner')
        self.assertEqual(account['auth_provider'], 'google')
        self.assertEqual(self.repo.entitlements['same-owner']['plan_code'], 'studio')
        self.assertFalse(self.repo.sessions)
        self.assertTrue(account['password_hash'])
        self.assertEqual(account['password_reset_code_hash'], '')

    def test_stale_social_update_and_reset_rollback_preserve_credentials(self):
        account = self.repo.get_auth_account('same-owner')
        native_auth.confirm_password_reset(self.repo, email='owner@example.com',
            code='654321', new_password='CorrectHorseBatteryStaple1!')
        self.assertTrue(self.repo.update_auth_account_fields('same-owner',
            {'updated_at': 'social-login'}, expected={'email_lc': 'owner@example.com'}))
        self.assertFalse(self.repo.update_auth_account_fields('same-owner',
            {'password_reset_code_hash': 'stale'},
            expected={'password_reset_code_hash': account['password_reset_code_hash']}))
        current = self.repo.get_auth_account('same-owner')
        self.assertTrue(current['password_hash'])
        self.assertEqual(current['password_reset_code_hash'], '')

    def test_missing_account_repair_cannot_replace_existing_credentials(self):
        native_auth.confirm_password_reset(self.repo, email='owner@example.com',
            code='654321', new_password='CorrectHorseBatteryStaple1!')
        existing = self.repo.get_auth_account('same-owner')
        self.assertFalse(self.repo.create_auth_account_if_absent({
            'user_id': 'same-owner', 'email_lc': 'owner@example.com', 'password_hash': ''}))
        self.assertEqual(self.repo.get_auth_account('same-owner'), existing)
