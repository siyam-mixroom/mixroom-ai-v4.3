import json
import unittest
from unittest import mock

import support  # noqa: F401
from support import decode_json_response
import test_api_billing as billing_tests
from src.common.billing_catalog import default_catalog
from src.common.billing_catalog_repository import BillingCatalogRepository
from src.common.events import normalize_webhook
from src.common import providers

module = billing_tests.module


class YearlyBillingTests(unittest.TestCase):
    setUp = billing_tests.ApiBillingTests.setUp
    tearDown = billing_tests.ApiBillingTests.tearDown
    seed_toss_one_time_checkout_order = billing_tests.ApiBillingTests.seed_toss_one_time_checkout_order

    def configure(self, plan="starter", enabled=True):
        catalog = default_catalog()
        catalog["provider_products"] = [
            item for item in catalog["provider_products"]
            if item["code"] != f"paddle_{plan}_yearly"
        ]
        catalog["provider_products"].append({
            "code": f"paddle_{plan}_yearly", "provider": "paddle",
            "product_code": f"{plan}_yearly", "provider_product_id": f"pri_{plan}_annual",
            "enabled": enabled,
        })
        module.catalog_repo.get_catalog.return_value = catalog
        module.catalog_repo.get_product.side_effect = lambda code: next(
            (p for p in catalog["products"] if p["code"] == code), {}
        )
        return catalog

    def test_production_default_catalog_uses_provided_prices_in_both_regions(self):
        catalog = default_catalog()
        module.catalog_repo.get_catalog.return_value = catalog
        module.catalog_repo.get_product.side_effect = lambda code: next(
            (product for product in catalog["products"] if product["code"] == code), {}
        )
        prices = {
            "starter": "pri_01m4w0a24kz0fw30apm8q72h44",
            "producer": "pri_01m4w08kbxnkc8tyqaw5cv2x9a",
        }
        for plan, price in prices.items():
            for region in ("KR", "US"):
                with self.subTest(plan=plan, region=region):
                    response = self.request("checkout-session", {"region_code": region, "product_code": f"{plan}_yearly"})
                    self.assertEqual(response["statusCode"], 200)
                    payload = decode_json_response(response)
                    self.assertEqual(payload["provider"], "paddle")
                    self.assertEqual(payload["paddle"]["items"], [{"priceId": price, "quantity": 1}])

    def request(self, path, body):
        return module.handler({
            "rawPath": "/v1/billing/web/" + path,
            "requestContext": {"http": {"method": "POST"}},
            "body": json.dumps(body),
        }, object())

    def seed_subscription(self, provider="paddle", plan="starter", cycle="monthly", billing_key=True):
        sub = {
            "subscription_id": "sub_annual_test", "user_id": "user-1",
            "provider": provider, "status": "active", "plan_code": plan,
            "product_code": f"{plan}_{cycle}", "billing_cycle": cycle,
            "billing_currency": "USD", "billing_amount": 500,
        }
        if provider == "toss" and billing_key:
            sub["billing_key_parameter_name"] = "/test/key"
        self.repo.upsert_subscription(sub)
        self.repo.put_entitlement({
            "user_id": "user-1", "source_provider": provider,
            "source_subscription_id": sub["subscription_id"],
            "plan_code": plan, "status": "active", "revision": 1,
        })
        return sub

    def test_both_yearly_tiers_use_paddle_in_kr_and_internationally(self):
        for plan in ("starter", "producer"):
            self.configure(plan)
            for region in ("KR", "US"):
                with self.subTest(plan=plan, region=region):
                    response = self.request("checkout-session", {"region_code": region, "product_code": f"{plan}_yearly"})
                    self.assertEqual(response["statusCode"], 200)
                    payload = decode_json_response(response)
                    self.assertEqual(payload["provider"], "paddle")
                    self.assertNotIn("toss", payload)
                    self.assertEqual(payload["paddle"]["items"], [{"priceId": f"pri_{plan}_annual", "quantity": 1}])
                    self.assertIn(f"product_code={plan}_yearly", payload["checkout_url"])

    def test_disabled_yearly_price_rejects_checkout_without_persisting_session(self):
        self.configure(enabled=False)
        response = self.request("checkout-session", {"region_code": "KR", "product_code": "starter_yearly"})
        self.assertEqual(response["statusCode"], 409)
        self.assertEqual(self.repo.billing_events, {})

    def test_toss_yearly_checkout_rejects_before_issuing_key_or_charging(self):
        module.issue_toss_billing_key = mock.Mock()
        module.charge_toss_billing_key = mock.Mock()
        for plan in ("starter", "producer"):
            self.configure(plan)
            response = self.request("toss/billing-key", {
                "product_code": f"{plan}_yearly", "auth_key": "auth", "customer_key": "customer",
                "order_id": "order",
            })
            self.assertEqual(response["statusCode"], 409)
        module.issue_toss_billing_key.assert_not_called()
        module.charge_toss_billing_key.assert_not_called()
        self.assertEqual(self.repo.customer_links, {})

    def test_toss_yearly_change_and_preview_reject_without_mutation(self):
        self.configure()
        original = self.seed_subscription("toss")
        for path in ("subscription/change/preview", "subscription/change", "toss/subscription"):
            response = self.request(path, {"product_code": "starter_yearly"})
            self.assertEqual(response["statusCode"], 409)
            self.assertIn("Toss", decode_json_response(response)["error"])
            self.assertEqual(self.repo.subscriptions[original["subscription_id"]], original)

    def test_legacy_toss_one_time_subscription_cannot_renew_yearly(self):
        self.configure()
        self.seed_subscription("toss", billing_key=False)
        self.assertEqual(self.request("subscription/change", {"product_code": "starter_yearly"})["statusCode"], 409)

    def test_toss_old_yearly_payment_confirmation_never_calls_provider(self):
        self.configure()
        self.seed_toss_one_time_checkout_order(product_code="starter_yearly", plan_code="starter", amount=77000)
        module.confirm_toss_payment = mock.Mock()
        response = self.request("toss/confirm", {"payment_key": "payment", "order_id": "order-1", "amount": 77000})
        self.assertEqual(response["statusCode"], 409)
        module.confirm_toss_payment.assert_not_called()

    def test_active_toss_subscription_blocks_second_provider_checkout(self):
        self.configure()
        self.seed_subscription("toss")
        self.assertEqual(self.request("checkout-session", {"region_code": "KR", "product_code": "starter_yearly"})["statusCode"], 409)
        self.assertEqual(self.repo.billing_events, {})

    def test_interval_change_preview_and_update_use_identical_proration(self):
        for plan in ("starter", "producer"):
            for old, new in (("monthly", "yearly"), ("yearly", "monthly")):
                with self.subTest(plan=plan, old=old, new=new):
                    self.configure(plan)
                    self.seed_subscription(plan=plan, cycle=old)
                    provider_result = {"data": {
                        "id": "sub_annual_test", "status": "active", "currency_code": "KRW",
                        "next_billed_at": "2030-01-01T00:00:00Z",
                        "next_transaction": {"currency_code": "KRW", "details": {"totals": {"total": "77000"}}},
                    }}
                    with mock.patch.object(module, "_paddle_preview_subscription", return_value=provider_result) as preview, mock.patch.object(module, "_paddle_patch_subscription", return_value=provider_result) as update:
                        body = {"product_code": f"{plan}_{new}"}
                        quote = self.request("subscription/change/preview", body)
                        response = self.request("subscription/change", body)
                    self.assertEqual(quote["statusCode"], 200)
                    self.assertEqual(response["statusCode"], 200)
                    self.assertEqual(preview.call_args.args[1], update.call_args.args[1])
                    self.assertEqual(update.call_args.args[1]["proration_billing_mode"], "prorated_immediately")
                    self.assertEqual(update.call_args.args[1]["on_payment_failure"], "prevent_change")
                    self.assertEqual(len(update.call_args.args[1]["items"]), 1)
                    self.assertEqual(decode_json_response(quote)["target"]["price_formatted"], "₩77,000")
                    self.assertEqual(self.repo.subscriptions["sub_annual_test"]["billing_cycle"], new)

    def test_failed_paddle_interval_change_keeps_subscription(self):
        self.configure()
        original = self.seed_subscription()
        with mock.patch.object(module, "_paddle_patch_subscription", side_effect=module.ProviderVerificationError("Payment failed", status_code=502)):
            response = self.request("subscription/change", {"product_code": "starter_yearly"})
        self.assertEqual(response["statusCode"], 502)
        self.assertEqual(self.repo.subscriptions[original["subscription_id"]], original)

    def test_paddle_yearly_webhooks_use_interval_even_with_stale_metadata(self):
        for plan in ("starter", "producer"):
            normalized = normalize_webhook("paddle", {"event_type": "subscription.updated", "data": {
                "id": "sub_test", "custom_data": {"product_code": f"{plan}_monthly", "plan_key": plan},
                "billing_cycle": {"interval": "year", "frequency": 1},
            }})
            self.assertEqual(normalized["product_code"], f"{plan}_yearly")
            self.assertEqual(normalized["billing_cycle"], "yearly")

    def test_annual_subscription_update_retains_provider_recurring_total(self):
        self.configure()
        self.seed_subscription()
        data = {
            "id": "sub_annual_test", "status": "active", "currency_code": "KRW",
            "recurring_transaction_details": {"totals": {"total": "77000", "currency_code": "KRW"}},
        }
        with mock.patch.object(module, "_paddle_patch_subscription", return_value={"data": data}):
            response = self.request("subscription/change", {"product_code": "starter_yearly"})
        self.assertEqual(response["statusCode"], 200)
        self.assertEqual(self.repo.subscriptions["sub_annual_test"]["billing_amount"], 77000)
        normalized = normalize_webhook("paddle", {"event_type": "subscription.updated", "data": {
            **data, "custom_data": {"plan_key": "starter"}, "billing_cycle": {"interval": "year"},
        }})
        self.assertEqual(normalized["billing_amount"], 77000)
        self.assertEqual(normalized["billing_currency"], "KRW")

    def test_paddle_price_mapping_resolves_yearly_without_metadata(self):
        catalog = self.configure("producer")
        with mock.patch("src.common.billing_catalog_repository.BillingCatalogRepository.get_catalog", return_value=catalog):
            normalized = normalize_webhook("paddle", {"event_type": "subscription.updated", "data": {
                "id": "sub_test", "items": [{"price": {"id": "pri_producer_annual"}}],
            }})
        self.assertEqual(normalized["plan_code"], "producer")
        self.assertEqual(normalized["product_code"], "producer_yearly")

    def test_remote_toss_yearly_mapping_cannot_reenable_purchase(self):
        repo = BillingCatalogRepository()
        repo._table = mock.Mock()
        repo._scan_managed_items = mock.Mock(return_value=[{
            "provider_product_key": "billing_provider_product#toss_starter_yearly",
            "code": "toss_starter_yearly", "payload": {
                "code": "toss_starter_yearly", "provider": "toss", "product_code": "starter_yearly",
                "provider_product_id": "mixroom_starter_yearly", "enabled": True,
            },
        }])
        yearly = [item for item in repo.get_catalog()["provider_products"] if item["provider"] == "toss" and item["product_code"].endswith("_yearly")]
        self.assertTrue(yearly)
        self.assertTrue(all(not item["enabled"] for item in yearly))

    def test_desktop_checkout_preserves_existing_url_parameters_and_fragment(self):
        with mock.patch.object(providers.config, "DEFAULT_CHECKOUT_URL", "https://www.mixroom.ai/?lang=en#pricing"):
            url = providers.checkout_url("paddle", "session", product_code="producer_yearly")
        self.assertEqual(url, "https://www.mixroom.ai/?lang=en&product_code=producer_yearly#pricing")
