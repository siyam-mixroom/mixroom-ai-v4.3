"""Resolve a user's plan tier from App API's GET /v1/entitlements/me, cached in the users table."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import httpx
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import get_settings
from ..storage.models import User

CACHE_TTL = timedelta(minutes=5)
KNOWN_TIERS = {"free", "starter", "producer", "studio", "education", "enterprise"}


async def resolve_tier(db: AsyncSession, user_id: str, access_token: str) -> str:
    settings = get_settings()
    now = datetime.now(timezone.utc)
    user = await db.get(User, user_id)
    if user and user.tier_cached_at and now - user.tier_cached_at < CACHE_TTL:
        return user.entitlement_tier
    tier = "producer" if not settings.entitlements_base_url else await _fetch_tier(settings.entitlements_base_url, access_token)
    if user is None:
        user = User(user_id=user_id, entitlement_tier=tier)
        db.add(user)
    user.entitlement_tier = tier
    user.tier_cached_at = now
    user.last_seen_at = now
    await db.flush()
    return tier


async def _fetch_tier(base_url: str, access_token: str) -> str:
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            r = await client.get(f"{base_url.rstrip('/')}/v1/entitlements/me", headers={"Authorization": f"Bearer {access_token}"})
            r.raise_for_status()
            tier = str(r.json().get("tier") or "free").lower()
            return tier if tier in KNOWN_TIERS else "free"
    except Exception:
        return "free"
