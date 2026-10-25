"""Regression tests for EY's rejected token and Sentry URL exposure."""
import importlib
import json
import unittest
from unittest import mock

from support import FakeBillingRepo, decode_json_response
from common import monitoring

api = importlib.import_module('src.handlers.api_billing')
google = importlib.import_module(api.verify_google_purchase.__module__)


class GoogleVerificationErrorTests(unittest.TestCase):
    def response(self, status, payload):
        return mock.Mock(status_code=status, text='provider-details', json=mock.Mock(return_value=payload))

    def test_invalid_token_returns_actionable_422_without_access_or_projection(self):
        repo = FakeBillingRepo()
        response = self.response(400, {'error': {'message': 'Invalid Value', 'errors': [{'reason': 'invalid'}]}})
        session = mock.Mock()
        session.get.return_value = response
        with mock.patch.object(api, 'repo', repo), mock.patch.object(
            api, 'extract_user_id_from_event', return_value='user-1'
        ), mock.patch.object(api, 'capture_exception') as capture, mock.patch.object(
            google, '_authorized_google_session', return_value=session
        ):
            result = api.handler({
                'rawPath': '/v1/billing/mobile/google/verify',
                'requestContext': {'http': {'method': 'POST'}},
                'body': json.dumps({'purchase_token': 'private-test-token', 'product_id': 'mixroom_producer_monthly'}),
            }, object())
        self.assertEqual(result['statusCode'], 422)
        message = decode_json_response(result)['error']
        self.assertIn('Restore purchases', message)
        self.assertIn('Google Play order number', message)
        self.assertNotIn('provider-details', message)
        self.assertNotIn('private-test-token', message)
        self.assertEqual(repo.billing_events, {})
        self.assertEqual(repo.purchase_tokens, {})
        self.assertEqual(repo.queued_projection_ids, [])
        capture.assert_not_called()

    def test_other_provider_failures_remain_visible_as_gateway_failures(self):
        for status, payload in [(401, {}), (403, {}), (429, {}), (500, {}), (400, {'error': {'message': 'Unknown failure'}}), (400, [])]:
            with self.subTest(status=status, payload=payload):
                session = mock.Mock()
                session.get.return_value = self.response(status, payload)
                with mock.patch.object(google, '_authorized_google_session', return_value=session):
                    with self.assertRaises(google.ProviderVerificationError) as caught:
                        google._fetch_subscription_purchase('test.package', 'private-test-token')
                self.assertEqual(caught.exception.status_code, 502)

    def test_purchase_token_mismatch_is_terminal(self):
        session = mock.Mock()
        session.get.return_value = self.response(400, {'error': {'errors': [{'reason': 'purchaseTokenMismatch'}]}})
        with mock.patch.object(google, '_authorized_google_session', return_value=session):
            with self.assertRaises(google.ProviderVerificationError) as caught:
                google._fetch_subscription_purchase('test.package', 'private-test-token')
        self.assertEqual(caught.exception.status_code, 422)


class GooglePurchaseUrlScrubbingTests(unittest.TestCase):
    def test_all_google_purchase_url_forms_are_scrubbed_in_nested_event_data(self):
        token = 'private-test-purchase-token'
        for endpoint in ['subscriptionsv2', 'productsv2', 'subscriptions/test.product', 'products/test.product']:
            with self.subTest(endpoint=endpoint):
                url = f'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/test.package/purchases/{endpoint}/tokens/{token}'
                event = {'breadcrumbs': {'values': [{'data': {'url': url}, 'message': f'GET {url}'}]}, 'extra': {'nested': [url]}, 'request': {'url': url}}
                cleaned = monitoring._scrub_google_purchase_urls(event, {})
                self.assertNotIn(token, json.dumps(cleaned))
                self.assertIn('/tokens/[redacted]', cleaned['request']['url'])
                self.assertIn('test.package', cleaned['request']['url'])

    def test_existing_sentry_scrubber_also_covers_google_url_tokens(self):
        token = 'private-test-purchase-token'
        url = f'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/test.package/purchases/subscriptionsv2/tokens/{token}'
        event = {'breadcrumbs': {'values': [{'data': {'url': url}}]}, 'exception': {'values': [{'value': f'GET {url}'}]}}
        cleaned = monitoring._before_send(event, {})
        self.assertNotIn(token, json.dumps(cleaned))
        self.assertIn('[redacted]', json.dumps(cleaned))
