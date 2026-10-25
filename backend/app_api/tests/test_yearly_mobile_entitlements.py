"""Exercise yearly store normalization through the real verification API/projector.

Only provider network/signature adapters and persistence are fake. No store
transaction or production entitlement is created by these tests.
"""
import importlib
import json
from types import SimpleNamespace
from unittest import TestCase, mock

from support import FakeBillingRepo, FakeEventBridge, decode_json_response

api = importlib.import_module('src.handlers.api_billing')
projector = importlib.import_module('src.handlers.projector')
apple = importlib.import_module(api.verify_apple_purchase.__module__)
google = importlib.import_module(api.verify_google_purchase.__module__)


class YearlyMobileEntitlementTests(TestCase):
    def setUp(self):
        self.repo = FakeBillingRepo()
        self.eventbridge = FakeEventBridge()
        for provider in ('apple', 'google'):
            for plan in ('starter', 'producer'):
                product = f'mixroom_{plan}_yearly' + ('_apple' if provider == 'apple' else '')
                self.repo.catalog_mappings[f'{provider}:{product}'] = {
                    'plan_code': plan, 'product_code': f'{plan}_yearly',
                }
        for target, attribute, value in (
            (api, 'repo', self.repo),
            (api, 'extract_user_id_from_event', lambda event: 'user-1'),
            (api, 'capture_event', mock.Mock()),
            (projector, 'repo', self.repo),
            (projector, 'eventbridge', self.eventbridge),
        ):
            patcher = mock.patch.object(target, attribute, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def reset_store(self):
        for values in (self.repo.billing_events, self.repo.subscriptions,
                       self.repo.entitlements, self.repo.customer_links,
                       self.repo.purchase_tokens):
            values.clear()
        self.repo.queued_projection_ids.clear()
        self.eventbridge.entries.clear()

    def verify(self, provider, plan, state='active', account='user-1'):
        product = f'mixroom_{plan}_yearly' + ('_apple' if provider == 'apple' else '')
        if provider == 'apple':
            transaction = SimpleNamespace(
                productId=product, originalTransactionId=f'{plan}-subscription',
                transactionId=f'{plan}-transaction', appAccountToken=account,
                purchaseDate='2030-01-01T00:00:00+00:00',
                signedDate='2030-01-01T00:00:00+00:00',
                expiresDate='2031-01-01T00:00:00+00:00',
                revocationDate='2030-01-02T00:00:00+00:00' if state == 'revoked' else None,
            )
            verifier = mock.Mock()
            verifier.verify_and_decode_signed_transaction.return_value = transaction
            patches = [
                mock.patch.object(apple, '_resolve_signed_environment', return_value='SANDBOX'),
                mock.patch.object(apple, '_signed_data_verifier', return_value=verifier),
            ]
            body = {'transaction_jws': 'header.payload.signature', 'product_id': product}
        else:
            payload = {
                'subscriptionState': 'SUBSCRIPTION_STATE_PENDING' if state == 'pending' else 'SUBSCRIPTION_STATE_ACTIVE',
                'startTime': '2030-01-01T00:00:00+00:00',
                'latestOrderId': f'{plan}-order',
                'externalAccountIdentifiers': {'obfuscatedExternalAccountId': account},
                'lineItems': [{'productId': product, 'expiryTime': '2031-01-01T00:00:00+00:00', 'basePlanId': 'yearly'}],
            }
            patches = [mock.patch.object(google, '_fetch_subscription_purchase', return_value=payload)]
            body = {'purchase_token': f'{plan}-token', 'product_id': product, 'package_name': 'ai.mixroom.test'}
        for patch in patches:
            patch.start()
        try:
            return api.handler({
                'rawPath': f'/v1/billing/mobile/{provider}/verify',
                'requestContext': {'http': {'method': 'POST'}},
                'body': json.dumps(body),
            }, object())
        finally:
            for patch in reversed(patches):
                patch.stop()

    def project(self, response):
        payload = decode_json_response(response)
        self.assertEqual(response['statusCode'], 200, payload)
        projector.handler({'Records': [{'body': json.dumps({'event_id': payload['event_id']})}]}, object())
        return self.repo.get_entitlement('user-1')

    def test_confirmed_yearly_purchases_grant_exact_plan_product_expiry_and_limits(self):
        for provider in ('apple', 'google'):
            for plan in ('starter', 'producer'):
                with self.subTest(provider=provider, plan=plan):
                    self.reset_store()
                    response = self.verify(provider, plan)
                    entitlement = self.project(response)
                    self.assertEqual(entitlement['plan_code'], plan)
                    self.assertEqual(entitlement['product_code'], f'{plan}_yearly')
                    self.assertEqual(entitlement['source_provider'], provider)
                    self.assertEqual(entitlement['status'], 'active')
                    self.assertEqual(entitlement['expires_at'], '2031-01-01T00:00:00+00:00')
                    self.assertEqual(entitlement['limits']['storage_gb'], 5 if plan == 'starter' else 250)
                    self.assertEqual(entitlement['capabilities']['advanced_ai_models'], plan == 'producer')
                    repeated = self.verify(provider, plan)
                    self.project(repeated)
                    self.assertEqual(self.repo.get_entitlement('user-1')['revision'], entitlement['revision'])
                    self.assertEqual(len(self.repo.queued_projection_ids), 1)

    def test_pending_google_yearly_purchase_does_not_grant_paid_access(self):
        for plan in ('starter', 'producer'):
            with self.subTest(plan=plan):
                self.reset_store()
                response = self.verify('google', plan, 'pending')
                self.assertEqual(response['statusCode'], 409)
                self.assertIsNone(self.repo.get_entitlement('user-1'))
                self.assertEqual(self.repo.billing_events, {})
                self.assertEqual(self.repo.purchase_tokens, {})

    def test_revoked_apple_yearly_purchase_does_not_grant_paid_access(self):
        for plan in ('starter', 'producer'):
            with self.subTest(plan=plan):
                self.reset_store()
                entitlement = self.project(self.verify('apple', plan, 'revoked'))
                self.assertEqual(entitlement['status'], 'revoked')
                self.assertFalse(entitlement['capabilities']['all_plugins'])

    def test_cross_account_yearly_purchases_cannot_grant_access(self):
        for provider in ('apple', 'google'):
            for plan in ('starter', 'producer'):
                with self.subTest(provider=provider, plan=plan):
                    self.reset_store()
                    response = self.verify(provider, plan, account='other-user')
                    self.assertEqual(response['statusCode'], 409)
                    self.assertIsNone(self.repo.get_entitlement('user-1'))
                    self.assertEqual(self.repo.queued_projection_ids, [])
