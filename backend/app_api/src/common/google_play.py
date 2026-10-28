from __future__ import annotations

import base64
import json
import re
from decimal import Decimal
from typing import Any, Dict, Optional
from urllib.parse import quote

from . import config
from .provider_support import (
    ProviderVerificationError,
    datetime_to_iso,
    first_present,
    maybe_link_customer,
    maybe_link_purchase_token,
    parse_datetime,
    resolve_access_for_product,
    resolve_purchase_user_link,
    utc_now,
)
from .repository import BillingRepository

_PLAY_SCOPE = "https://www.googleapis.com/auth/androidpublisher"
_PLAY_API_ROOT = "https://androidpublisher.googleapis.com/androidpublisher/v3"


def fetch_paid_order_evidence(
    *, package_name: str, purchase_token: str,
    subscription: Dict[str, Any], product_id: str,
) -> Optional[Dict[str, Any]]:
    """Fetch paid amount for an already-verified subscription, without altering access.

    This proves an individual charge, not that it is the first paid charge.
    Callers must independently establish history, consent and idempotency.
    """
    if not package_name or not purchase_token or not product_id:
        return None
    if "testPurchase" in subscription:
        return None
    items = subscription.get("lineItems")
    if not isinstance(items, list):
        return None
    matches = [item for item in items if isinstance(item, dict)
               and item.get("productId") == product_id]
    if len(matches) != 1:
        return None
    order_id = str(matches[0].get("latestSuccessfulOrderId") or "").strip()
    if not order_id:
        return None
    session = _authorized_google_session()
    url = (f"{_PLAY_API_ROOT}/applications/{quote(package_name, safe='')}"
           f"/orders/{quote(order_id, safe='')}")
    response = session.get(url, timeout=config.HTTP_TIMEOUT_SECONDS)
    if response.status_code != 200:
        raise ProviderVerificationError("Google Play order lookup failed.", status_code=502)
    try:
        order = response.json()
    except (ValueError, TypeError) as exc:
        raise ProviderVerificationError("Google Play order response was invalid.", status_code=502) from exc
    if (not isinstance(order, dict) or order.get("state") != "PROCESSED"
            or order.get("orderId") != order_id
            or order.get("purchaseToken") != purchase_token):
        return None
    lines = order.get("lineItems")
    if not isinstance(lines, list):
        return None
    matched = [line for line in lines if isinstance(line, dict)
               and line.get("productId") == product_id
               and isinstance(line.get("subscriptionDetails"), dict)]
    if len(matched) != 1:
        return None
    total = matched[0].get("total")
    if not isinstance(total, dict):
        return None
    currency = total.get("currencyCode")
    units, nanos = total.get("units", "0"), total.get("nanos", 0)
    if (not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency)
            or not isinstance(units, str) or not re.fullmatch(r"\d+", units)
            or isinstance(nanos, bool) or not isinstance(nanos, int)
            or nanos < 0 or nanos >= 1_000_000_000):
        return None
    amount = Decimal(units) + Decimal(nanos) / Decimal(1_000_000_000)
    if amount <= 0:
        return None
    return {"order_id": order_id, "product_id": product_id,
            "amount": format(amount, "f"), "currency": currency,
            "occurred_at": str(order.get("createTime") or "")}


def fetch_first_paid_order_evidence(
    *, package_name: str, purchase_token: str,
    subscription: Dict[str, Any], product_id: str,
) -> Optional[Dict[str, Any]]:
    """Prove a new Google subscription's initial paid charge.

    A linked purchase can be a plan change or resubscription and is excluded.
    This function must be called only on a verified purchase event; it
    does not deduplicate events or deliver a conversion by itself.
    """
    if subscription.get("linkedPurchaseToken"):
        return None
    paid = fetch_paid_order_evidence(package_name=package_name,
        purchase_token=purchase_token, subscription=subscription, product_id=product_id)
    if paid is None:
        return None
    match = re.fullmatch(r"(GPA\.\d{4}-\d{4}-\d{4}-\d{5})(?:\.\.(\d+))?", paid["order_id"])
    if not match:
        return None
    return paid if match.group(2) is None else None


def verify_google_purchase(
    repo: BillingRepository,
    *,
    purchase_token: str,
    package_name: str,
    expected_user_id: str = "",
    client_product_id: str = "",
    client_account_id: str = "",
) -> Dict[str, Any]:
    token = (purchase_token or "").strip()
    package = (package_name or config.GOOGLE_PLAY_PACKAGE_NAME).strip()
    if not token:
        raise ProviderVerificationError("Google purchase token is required.")
    if not package:
        raise ProviderVerificationError("GOOGLE_PLAY_PACKAGE_NAME is not configured.")

    payload = _fetch_subscription_purchase(package, token)
    if str(payload.get("subscriptionState") or "").strip().upper() == "SUBSCRIPTION_STATE_PENDING":
        raise ProviderVerificationError(
            "Google Play payment is still pending. Complete payment before activating this subscription.",
            status_code=409,
        )
    line_item = _select_line_item(payload)
    product_id = str(
        first_present(
            line_item.get("productId"),
            client_product_id,
        )
        or ""
    ).strip()
    if not product_id:
        raise ProviderVerificationError("Google purchase did not include a product ID.")

    external_ids = payload.get("externalAccountIdentifiers") or {}
    store_account_user = str(
        first_present(
            external_ids.get("obfuscatedExternalAccountId"),
            client_account_id,
        )
        or ""
    ).strip()
    existing_link = repo.get_purchase_token("google", token) or {}
    linked_user = str(existing_link.get("user_id") or "").strip()
    linked_subscription_id = str(existing_link.get("subscription_id") or "").strip()
    linked_purchase_token = str(
        first_present(
            payload.get("linkedPurchaseToken"),
            line_item.get("linkedPurchaseToken"),
        )
        or ""
    ).strip()
    if not linked_user and linked_purchase_token:
        linked_purchase = repo.get_purchase_token("google", linked_purchase_token) or {}
        linked_user = str(linked_purchase.get("user_id") or "").strip()
        linked_subscription_id = str(linked_purchase.get("subscription_id") or "").strip()

    order_id = str(payload.get("latestOrderId") or "").strip()
    subscription_id = order_id or token
    user_id, reclaimed_from_user_id = resolve_purchase_user_link(
        repo,
        resolved_user_id=store_account_user,
        expected_user_id=expected_user_id,
        existing_link_user_id=linked_user,
        provider="Google Play",
        subscription_id=linked_subscription_id or subscription_id,
    )

    access = resolve_access_for_product(repo, "google", product_id)
    expires_at = datetime_to_iso(line_item.get("expiryTime"))
    status = _normalize_google_status(
        subscription_state=str(payload.get("subscriptionState") or ""),
        expires_at=expires_at,
        revoked=bool(payload.get("canceledStateContext", {}).get("systemInitiatedCancellation")),
    )

    base_plan_id = str(line_item.get("basePlanId") or "").strip()
    offer_id = str(line_item.get("offerId") or "").strip()
    auto_renewing_plan = line_item.get("autoRenewingPlan")
    auto_renew_enabled = None
    if isinstance(auto_renewing_plan, dict) and "autoRenewEnabled" in auto_renewing_plan:
        auto_renew_enabled = bool(auto_renewing_plan.get("autoRenewEnabled"))

    maybe_link_purchase_token(
        repo,
        provider="google",
        token=token,
        attributes={
            # Required for scheduled server-side revalidation. This table is
            # encrypted at rest and the token is never returned to clients.
            "purchase_token": token,
            "user_id": user_id,
            "product_id": product_id,
            "subscription_id": subscription_id,
            "package_name": package,
            "base_plan_id": base_plan_id,
            "offer_id": offer_id,
            "cancel_at_period_end": (
                auto_renew_enabled is False
                or str(payload.get("subscriptionState") or "").strip().upper()
                == "SUBSCRIPTION_STATE_CANCELED"
            ),
            "linked_purchase_token": linked_purchase_token,
            "reclaimed_from_user_id": reclaimed_from_user_id,
        },
    )
    maybe_link_customer(
        repo,
        provider="google",
        customer_key=f"subscription:{subscription_id}",
        user_id=user_id,
        attributes={
            "product_id": product_id,
            "package_name": package,
        },
    )
    maybe_link_customer(
        repo,
        provider="google",
        customer_key=f"account:{store_account_user}",
        user_id=user_id,
        attributes={"package_name": package},
    )

    provider_event_id = (
        f"google:{subscription_id}:{status}:{expires_at or 'none'}"
    )

    return {
        "provider_event_id": provider_event_id,
        "user_id": user_id,
        "provider_payload": payload,
        "normalized": {
            "provider": "google",
            "subscription_id": subscription_id,
            "status": status,
            "effective_at": first_present(payload.get("startTime"), utc_now().isoformat()),
            "expires_at": expires_at,
            "source_occurred_at": first_present(
                payload.get("startTime"),
                line_item.get("expiryTime"),
            ),
            "management_channel": "google",
            "product_id": product_id,
            "product_code": access.get("product_code") or "",
            "plan_code": access.get("plan_code") or "",
            "package_name": package,
            "base_plan_id": base_plan_id,
            "offer_id": offer_id,
            "cancel_at_period_end": (
                auto_renew_enabled is False
                or str(payload.get("subscriptionState") or "").strip().upper()
                == "SUBSCRIPTION_STATE_CANCELED"
            ),
            "reclaimed_from_user_id": reclaimed_from_user_id,
        },
    }


def verify_google_webhook_request(headers: Dict[str, str]) -> None:
    if not config.GOOGLE_PUBSUB_AUDIENCE:
        return

    auth_header = headers.get("authorization") or headers.get("Authorization") or ""
    token = auth_header.replace("Bearer", "").strip()
    if not token:
        raise ProviderVerificationError("Missing Google RTDN bearer token.", status_code=401)

    try:
        from google.auth.transport.requests import Request
        from google.oauth2 import id_token
    except ImportError as exc:
        raise ProviderVerificationError(
            f"Missing google-auth dependency: {exc}",
            status_code=500,
        ) from exc

    claims = id_token.verify_oauth2_token(
        token,
        Request(),
        audience=config.GOOGLE_PUBSUB_AUDIENCE,
    )
    email = str(claims.get("email") or "").strip().lower()
    if config.GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL:
        expected = config.GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL.strip().lower()
        if email != expected:
            raise ProviderVerificationError("Unexpected Google RTDN service account.", status_code=401)


def parse_google_rtdn_body(raw_body: str) -> Dict[str, Any]:
    try:
        envelope = json.loads(raw_body or "{}")
    except json.JSONDecodeError as exc:
        raise ProviderVerificationError("Google RTDN body is not valid JSON.") from exc

    if not isinstance(envelope, dict):
        raise ProviderVerificationError("Google RTDN body must be a JSON object.")

    message = envelope.get("message") or {}
    if not isinstance(message, dict):
        raise ProviderVerificationError("Google RTDN message wrapper is missing.")

    encoded = str(message.get("data") or "").strip()
    if not encoded:
        return envelope

    padding = "=" * ((4 - len(encoded) % 4) % 4)
    decoded = base64.urlsafe_b64decode(encoded + padding).decode("utf-8")
    payload = json.loads(decoded)
    if not isinstance(payload, dict):
        raise ProviderVerificationError("Decoded Google RTDN payload must be an object.")
    payload["_pubsub_message_id"] = str(message.get("messageId") or "").strip()
    return payload


def build_google_webhook_event(
    repo: BillingRepository,
    payload: Dict[str, Any],
) -> Dict[str, Any]:
    test_notification = payload.get("testNotification")
    if isinstance(test_notification, dict):
        raise ProviderVerificationError("Google RTDN test notification received.", status_code=202)

    subscription_notification = payload.get("subscriptionNotification") or {}
    if isinstance(subscription_notification, dict) and subscription_notification:
        purchase_token = str(subscription_notification.get("purchaseToken") or "").strip()
        package_name = str(payload.get("packageName") or config.GOOGLE_PLAY_PACKAGE_NAME).strip()
        if not purchase_token:
            raise ProviderVerificationError("Google RTDN subscription notification has no purchaseToken.")

        verified = verify_google_purchase(
            repo,
            purchase_token=purchase_token,
            package_name=package_name,
        )
        provider_payload = verified.get("provider_payload")
        if isinstance(provider_payload, dict):
            verified["provider_payload"] = {
                **provider_payload,
                "subscriptionNotification": subscription_notification,
            }
        verified["provider_event_id"] = str(
            first_present(
                payload.get("_pubsub_message_id"),
                verified.get("provider_event_id"),
            )
        )
        normalized = verified.get("normalized")
        if isinstance(normalized, dict):
            normalized["source_occurred_at"] = first_present(
                payload.get("eventTimeMillis"),
                normalized.get("source_occurred_at"),
            )
        return verified

    voided_purchase = payload.get("voidedPurchaseNotification") or {}
    if isinstance(voided_purchase, dict) and voided_purchase:
        purchase_token = str(voided_purchase.get("purchaseToken") or "").strip()
        linked = repo.get_purchase_token("google", purchase_token) if purchase_token else None
        if not linked:
            raise ProviderVerificationError("Google voided purchase is not linked to any user.", status_code=202)

        product_id = str(linked.get("product_id") or "").strip()
        access = resolve_access_for_product(repo, "google", product_id)
        refund_type = str(voided_purchase.get("refundType") or "").strip()
        status = "refunded" if refund_type == "1" else "revoked"

        return {
            "provider_event_id": str(
                first_present(
                    payload.get("_pubsub_message_id"),
                    f"google-voided:{linked.get('subscription_id') or purchase_token}:{status}",
                )
            ),
            "user_id": str(linked.get("user_id") or "").strip(),
            "provider_payload": payload,
            "normalized": {
                "provider": "google",
                "subscription_id": str(linked.get("subscription_id") or purchase_token),
                "status": status,
                "effective_at": utc_now().isoformat(),
                "expires_at": utc_now().isoformat(),
                "source_occurred_at": first_present(
                    payload.get("eventTimeMillis"),
                    utc_now().isoformat(),
                ),
                "management_channel": "google",
                "product_id": product_id,
                "product_code": access.get("product_code") or "",
                "plan_code": access.get("plan_code") or "",
                "package_name": str(linked.get("package_name") or config.GOOGLE_PLAY_PACKAGE_NAME),
            },
        }

    raise ProviderVerificationError("Unsupported Google RTDN payload.", status_code=202)


def _fetch_subscription_purchase(package_name: str, purchase_token: str) -> Dict[str, Any]:
    session = _authorized_google_session()
    url = (
        f"{_PLAY_API_ROOT}/applications/{package_name}"
        f"/purchases/subscriptionsv2/tokens/{purchase_token}"
    )
    response = session.get(url, timeout=config.HTTP_TIMEOUT_SECONDS)
    if response.status_code == 404:
        raise ProviderVerificationError("Google purchase token was not found.", status_code=404)
    if response.status_code == 400:
        try:
            error = response.json().get("error") or {}
            reasons = {
                str(item.get("reason") or "")
                for item in error.get("errors", [])
                if isinstance(item, dict)
            }
        except (ValueError, AttributeError, TypeError):
            error, reasons = {}, set()
        if error.get("message") == "Invalid Value" or reasons & {
            "invalid", "invalidValue", "purchaseTokenMismatch", "subscriptionInvalidArgument",
        }:
            # A rejected token cannot become valid through repeated app retries.
            # Do not expose provider response bodies or suggest another charge.
            raise ProviderVerificationError(
                "Google Play could not verify this purchase. Restore purchases using "
                "the Google account that bought the subscription. If access is still "
                "missing, contact Mixroom support with your Google Play order number.",
                status_code=422,
            )
    if response.status_code >= 400:
        raise ProviderVerificationError(
            f"Google Play verification failed ({response.status_code}): {response.text}",
            status_code=502,
        )
    payload = response.json()
    if not isinstance(payload, dict):
        raise ProviderVerificationError("Google Play returned an invalid response.")
    return payload


def _authorized_google_session():
    try:
        from google.auth.transport.requests import AuthorizedSession
        from google.oauth2 import service_account
    except ImportError as exc:
        raise ProviderVerificationError(
            f"Missing google-auth dependency: {exc}",
            status_code=500,
        ) from exc

    from .secrets import load_google_service_account_info

    info = load_google_service_account_info()
    credentials = service_account.Credentials.from_service_account_info(
        info,
        scopes=[_PLAY_SCOPE],
    )
    return AuthorizedSession(credentials)


def _select_line_item(payload: Dict[str, Any]) -> Dict[str, Any]:
    line_items = payload.get("lineItems") or []
    if not isinstance(line_items, list) or not line_items:
        raise ProviderVerificationError("Google purchase payload has no lineItems.")

    def _sort_key(item: Any) -> tuple[int, str]:
        if not isinstance(item, dict):
            return (0, "")
        expiry = datetime_to_iso(item.get("expiryTime")) or ""
        active = 1 if parse_datetime(item.get("expiryTime")) and parse_datetime(item.get("expiryTime")) > utc_now() else 0
        return (active, expiry)

    best = sorted(
        [item for item in line_items if isinstance(item, dict)],
        key=_sort_key,
        reverse=True,
    )
    if not best:
        raise ProviderVerificationError("Google purchase payload lineItems are invalid.")
    return best[0]


def _normalize_google_status(
    *,
    subscription_state: str,
    expires_at: Optional[str],
    revoked: bool,
) -> str:
    state = (subscription_state or "").strip().upper()
    expires_dt = parse_datetime(expires_at)
    has_future_expiry = expires_dt is not None and expires_dt > utc_now()

    if revoked:
        return "revoked"
    if state == "SUBSCRIPTION_STATE_ACTIVE":
        return "active"
    if state == "SUBSCRIPTION_STATE_IN_GRACE_PERIOD":
        return "grace_period"
    if state == "SUBSCRIPTION_STATE_ON_HOLD":
        return "past_due"
    if state == "SUBSCRIPTION_STATE_PAUSED":
        return "paused"
    if state == "SUBSCRIPTION_STATE_CANCELED":
        return "active" if has_future_expiry else "expired"
    if state == "SUBSCRIPTION_STATE_PENDING":
        return "past_due"
    if state == "SUBSCRIPTION_STATE_EXPIRED":
        return "expired"
    return "active" if has_future_expiry else "expired"
