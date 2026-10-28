import copy
import unittest

import support  # Initializes the repository's test environment.
from src.common.apple_app_store import initial_paid_transaction_evidence


class ApplePaidEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.tx = {
            "transactionId": "1001", "originalTransactionId": "1001",
            "environment": "Production", "transactionReason": "PURCHASE",
            "inAppOwnershipType": "PURCHASED", "type": "Auto-Renewable Subscription",
            "price": 9990, "currency": "USD", "productId": "producer_monthly",
            "purchaseDate": 1793088000000,
        }

    def evidence(self, transaction=None, notification=False):
        tx = self.tx if transaction is None else transaction
        payload = {"transaction": tx, "notificationType": "SUBSCRIBED"} if notification else tx
        return initial_paid_transaction_evidence({"provider_payload": payload})

    def test_signed_direct_or_notification_evidence_uses_verified_price(self):
        for notification in (False, True):
            event = self.evidence(notification=notification)
            self.assertEqual(event["amount"], "9.99")
            self.assertEqual(event["currency"], "USD")
            self.assertEqual(event["transaction_id"], "1001")

    def test_excludes_renewals_refunds_sandbox_zero_price_and_family_sharing(self):
        mutations = [
            ("transactionId", "1002"), ("transactionReason", "RENEWAL"),
            ("environment", "Sandbox"), ("price", 0), ("price", True),
            ("inAppOwnershipType", "FAMILY_SHARED"), ("revocationDate", 1793088000000),
            ("currency", "usd"), ("type", "Consumable"),
        ]
        for key, value in mutations:
            with self.subTest(key=key, value=value):
                changed = copy.deepcopy(self.tx)
                changed[key] = value
                self.assertIsNone(self.evidence(changed))

    def test_missing_verified_money_and_legacy_receipts_are_not_paid_evidence(self):
        del self.tx["price"]
        self.assertIsNone(self.evidence())
        self.assertIsNone(initial_paid_transaction_evidence({"provider_payload": {"latest_receipt_info": []}}))


if __name__ == "__main__":
    unittest.main()
