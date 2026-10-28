import copy
import unittest
from unittest.mock import Mock, patch

import support  # Initializes the repository's test environment.
from src.common.google_play import fetch_paid_order_evidence, fetch_first_paid_order_evidence
from src.common.provider_support import ProviderVerificationError


class PaidOrderEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.subscription = {"lineItems": [{"productId": "monthly", "latestSuccessfulOrderId": "order-1"}]}
        self.order = {
            "state": "PROCESSED", "orderId": "order-1", "purchaseToken": "token-1",
            "createTime": "2026-10-27T00:00:00Z",
            "lineItems": [{"productId": "monthly", "subscriptionDetails": {},
                           "total": {"currencyCode": "USD", "units": "9", "nanos": 990000000}}],
        }
        self.response = Mock(status_code=200)
        self.response.json.return_value = self.order
        self.session = Mock()
        self.session.get.return_value = self.response
        self.session_patch = patch("src.common.google_play._authorized_google_session", return_value=self.session)
        self.session_patch.start()
        self.addCleanup(self.session_patch.stop)

    def evidence(self):
        return fetch_paid_order_evidence(package_name="com.example.app", purchase_token="token-1",
                                         subscription=self.subscription, product_id="monthly")

    def test_returns_provider_paid_total(self):
        value = self.evidence()
        self.assertEqual(value["amount"], "9.99")
        self.assertEqual(value["currency"], "USD")
        self.assertEqual(value["order_id"], "order-1")

    def test_rejects_trial_test_purchase_and_legacy_order_id(self):
        self.subscription["testPurchase"] = {}
        self.assertIsNone(self.evidence())
        self.session.get.assert_not_called()
        self.subscription = {"latestOrderId": "order-1", "lineItems": [{"productId": "monthly"}]}
        self.assertIsNone(self.evidence())

    def test_rejects_refund_zero_amount_and_unmatched_order(self):
        for mutation in ("REFUNDED", "PENDING", "wrong_token", "wrong_product", "zero", "bad_amount"):
            with self.subTest(mutation=mutation):
                self.order = copy.deepcopy(self.response.json.return_value)
                if mutation in {"REFUNDED", "PENDING"}:
                    self.order["state"] = mutation
                elif mutation == "wrong_token":
                    self.order["purchaseToken"] = "another"
                elif mutation == "wrong_product":
                    self.order["lineItems"][0]["productId"] = "another"
                elif mutation == "zero":
                    self.order["lineItems"][0]["total"].update(units="0", nanos=0)
                else:
                    self.order["lineItems"][0]["total"]["nanos"] = 1000000000
                original = self.response.json.return_value
                self.response.json.return_value = self.order
                self.assertIsNone(self.evidence())
                self.response.json.return_value = original

    def test_unavailable_order_api_reports_failure_without_client_secrets(self):
        self.response.status_code = 403
        with self.assertRaises(ProviderVerificationError) as raised:
            self.evidence()
        self.assertNotIn("token-1", str(raised.exception))

    def test_first_charge_is_distinguished_from_renewals_and_linked_changes(self):
        order_id = "GPA.1234-1234-1234-12345"
        self.subscription["lineItems"][0]["latestSuccessfulOrderId"] = order_id
        self.order["orderId"] = order_id
        def first():
            return fetch_first_paid_order_evidence(package_name="com.example.app", purchase_token="token-1",
                                                   subscription=self.subscription, product_id="monthly")
        self.assertEqual(first()["order_id"], order_id)
        renewal = copy.deepcopy(self.order)
        renewal["orderId"] = order_id + "..0"
        self.subscription["lineItems"][0]["latestSuccessfulOrderId"] = renewal["orderId"]
        first_response = Mock(status_code=200)
        first_response.json.return_value = renewal
        self.session.get.side_effect = [first_response]
        self.assertIsNone(first())
        renewal["orderId"] = order_id + "..1"
        self.subscription["lineItems"][0]["latestSuccessfulOrderId"] = renewal["orderId"]
        self.session.get.side_effect = [first_response]
        self.assertIsNone(first())
        self.subscription["linkedPurchaseToken"] = "prior-token"
        self.session.get.reset_mock()
        self.assertIsNone(first())
        self.session.get.assert_not_called()


if __name__ == "__main__":
    unittest.main()
