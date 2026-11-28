"""Per-user taste memory. Readable and clearable by the user (PLAN.md §3.11)."""
from __future__ import annotations

from typing import Any

from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from ..observability.logging import get_logger
from ..storage.models import User, UserPreferences

log = get_logger("knowledge")

MIX_PROFILES = frozenset({"mixroom_producer", "warm_spacious", "punchy_energetic"})
LANGUAGES = frozenset({"en", "ko", "ja"})
EMPTY: dict[str, Any] = {"genres": [], "instruments": [], "mix_profile": None, "language": None, "notes": {}}


class PreferencesIn(BaseModel):
    genres: list[str] = Field(default_factory=list)
    instruments: list[str] = Field(default_factory=list)
    mix_profile: str | None = None
    language: str | None = None
    notes: dict[str, Any] = Field(default_factory=dict)


def normalize(body: PreferencesIn) -> dict[str, Any]:
    genres = _strings(body.genres, "genres")
    instruments = _strings(body.instruments, "instruments")
    mix_profile = _choice(body.mix_profile, MIX_PROFILES, "mix_profile")
    language = _choice(body.language, LANGUAGES, "language")
    if not isinstance(body.notes, dict):
        raise ValueError("notes must be an object")
    notes = {str(key)[:40]: value for key, value in list(body.notes.items())[:20]}
    return {"genres": genres, "instruments": instruments, "mix_profile": mix_profile, "language": language, "notes": notes}


def to_json(row: UserPreferences | None) -> dict[str, Any]:
    if row is None:
        return dict(EMPTY)
    return {
        "genres": list(row.genres or []),
        "instruments": list(row.instruments or []),
        "mix_profile": row.mix_profile,
        "language": row.language,
        "notes": dict(row.notes or {}),
    }


async def load_preferences(user_id: str) -> dict[str, Any] | None:
    """Return stored preferences, or None when there is no row or the store is down."""
    try:
        from ..storage import db as database

        async with database.session() as s:
            row = await s.get(UserPreferences, user_id)
            if row is None:
                return None
            return to_json(row)
    except Exception as e:
        log.warning("preferences.load_failed", error=str(e))
        return None


async def save_preferences(session: AsyncSession, user_id: str, body: PreferencesIn) -> dict[str, Any]:
    data = normalize(body)
    if await session.get(User, user_id) is None:
        session.add(User(user_id=user_id, entitlement_tier="free"))
        await session.flush()
    row = await session.get(UserPreferences, user_id)
    if row is None:
        row = UserPreferences(user_id=user_id, genres=[], instruments=[], notes={})
        session.add(row)
    row.genres = data["genres"]
    row.instruments = data["instruments"]
    row.mix_profile = data["mix_profile"]
    row.language = data["language"]
    row.notes = data["notes"]
    await session.flush()
    return to_json(row)


async def clear_preferences(session: AsyncSession, user_id: str) -> dict[str, Any]:
    row = await session.get(UserPreferences, user_id)
    if row is not None:
        await session.delete(row)
        await session.flush()
    return dict(EMPTY)


def _strings(values: list[str], label: str) -> list[str]:
    if len(values) > 12:
        raise ValueError(f"{label} accepts at most 12 entries")
    cleaned: list[str] = []
    for value in values:
        text = " ".join(str(value).split())
        if not text:
            continue
        if len(text) > 40:
            raise ValueError(f"{label} entries must be 40 characters or fewer")
        if text not in cleaned:
            cleaned.append(text)
    return cleaned


def _choice(value: str | None, allowed: frozenset[str], label: str) -> str | None:
    if value is None or not str(value).strip():
        return None
    cleaned = str(value).strip().lower().replace("-", "_").replace(" ", "_").replace("&", "")
    cleaned = cleaned.replace("__", "_")
    if cleaned not in allowed:
        raise ValueError(f"{label} must be one of {', '.join(sorted(allowed))}")
    return cleaned
