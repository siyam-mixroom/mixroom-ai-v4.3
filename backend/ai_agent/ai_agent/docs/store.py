"""Postgres retrieval. Connection failures return no hits so the tool can use the manifest."""
from __future__ import annotations

from sqlalchemy import text

from ..config import get_settings
from ..observability.logging import get_logger
from ..storage import db as database
from .embed import embed_text
from .search import Hit

log = get_logger("docs")

_DOC_SQL = """
SELECT source, heading, text, audience, language, app_version_min, app_version_max,
       1 - (embedding <=> CAST(:q AS vector)) AS score
FROM doc_chunks
WHERE audience = :audience AND embedding_model = :model
ORDER BY embedding <=> CAST(:q AS vector)
LIMIT :limit
"""

_FAQ_SQL = """
SELECT source, question AS heading, answer AS text, language, app_version_min, app_version_max,
       1 - (embedding <=> CAST(:q AS vector)) AS score
FROM faq_entries
WHERE embedding_model = :model
ORDER BY embedding <=> CAST(:q AS vector)
LIMIT :limit
"""


class PostgresDocStore:
    def __init__(self, model: str | None = None):
        self.model = model or get_settings().doc_embedding_model

    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]:
        try:
            return await self._search(query, audience=audience, language=language, limit=limit, app_version=app_version)
        except Exception as e:
            log.warning("docs.search_failed", error=str(e))
            return []

    async def _search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None) -> list[Hit]:
        literal = "[" + ",".join(f"{v:.6f}" for v in embed_text(query, self.model)) + "]"
        audiences = ("user", "engineering") if audience == "any" else (audience,)
        hits: list[Hit] = []
        async with database.session() as s:
            for aud in audiences:
                rows = (await s.execute(text(_DOC_SQL), {"q": literal, "audience": aud, "model": self.model, "limit": limit})).mappings().all()
                hits.extend(_rows(rows, kind="doc", app_version=app_version))
            if audience != "engineering":
                rows = (await s.execute(text(_FAQ_SQL), {"q": literal, "model": self.model, "limit": limit})).mappings().all()
                hits.extend(_rows(rows, kind="faq", app_version=app_version))
        hits.sort(key=lambda h: h.score + (0.15 if language and h.language == language else 0.0), reverse=True)
        if audience == "user":
            user_hits = [h for h in hits if h.audience == "user"]
            hits = user_hits or hits
        return hits[:limit]


def _rows(rows, *, kind: str, app_version: str | None) -> list[Hit]:
    hits: list[Hit] = []
    for row in rows:
        if not _version_ok(row["app_version_min"], row["app_version_max"], app_version):
            continue
        body = row["text"] if kind == "doc" else f"{row['heading']}\n{row['text']}"
        hits.append(Hit(
            row["source"], row["heading"], body, row["audience"] if kind == "doc" else "user",
            row["language"], float(row["score"]) + (0.05 if kind == "faq" else 0.0), kind,
        ))
    return hits


def _version_ok(low: str | None, high: str | None, app: str | None) -> bool:
    if not app or (not low and not high):
        return True
    from packaging.version import Version

    try:
        current = Version(app.split("+", 1)[0])
        if low and current < Version(low):
            return False
        if high and current > Version(high):
            return False
    except Exception:
        return True
    return True
