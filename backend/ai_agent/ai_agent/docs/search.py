"""Rank chunks and FAQ entries, and fall back to the capability manifest.

The graph calls `lookup`. A filled store answers from the manual. An empty
store (ingestion has not run, or Postgres is down) answers from command and
query descriptions on this device's manifest. That fallback is the behavior
the plan requires until the index exists.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Protocol

from ..contracts import Contracts
from .chunk import Chunk, Faq
from .embed import tokens


@dataclass(frozen=True)
class Hit:
    source: str
    heading: str
    text: str
    audience: str
    language: str
    score: float
    kind: str

    def to_json(self) -> dict[str, Any]:
        return {
            "source": self.source, "heading": self.heading, "audience": self.audience,
            "language": self.language, "kind": self.kind, "score": round(self.score, 3),
            "text": self.text[:700],
        }


class DocStore(Protocol):
    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]:
        ...


class MemoryDocStore:
    """In-process index used by tests and by the live eval before a database ingest."""

    def __init__(self, chunks: list[Chunk], faqs: list[Faq] | None = None):
        self.chunks = list(chunks)
        self.faqs = list(faqs or [])

    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]:
        del app_version
        hits: list[Hit] = []
        audiences = ("user", "engineering") if audience == "any" else (audience,)
        for chunk in self.chunks:
            if chunk.audience not in audiences:
                continue
            score = _score(query, chunk.search_text, chunk.heading, chunk.language, language)
            if score <= 0:
                continue
            hits.append(Hit(chunk.source, chunk.heading, chunk.text, chunk.audience, chunk.language, score, "doc"))
        for faq in self.faqs:
            if audience == "engineering":
                continue
            score = _score(query, faq.search_text, faq.question, faq.language, language)
            if score <= 0:
                continue
            hits.append(Hit(faq.source, faq.question, faq.answer, "user", faq.language, score + 0.05, "faq"))
        hits.sort(key=lambda h: h.score, reverse=True)
        if audience == "user":
            hits = [h for h in hits if h.audience == "user"]
        return hits[:limit]


def manifest_hits(query: str, manifest: dict[str, Any], contracts: Contracts, *, limit: int = 4) -> list[Hit]:
    hits: list[Hit] = []
    for name in manifest.get("commands") or []:
        spec = contracts.commands.get(name)
        if spec is None:
            continue
        score = _score(query, f"{name} {spec.description}", name, None, None)
        if score <= 0:
            continue
        hits.append(Hit("capability_manifest", name, spec.description, "user", "en", score, "manifest"))
    for name in manifest.get("queries") or []:
        spec = contracts.queries.get(name)
        if spec is None:
            continue
        score = _score(query, f"{name} {spec.description}", name, None, None)
        if score <= 0:
            continue
        hits.append(Hit("capability_manifest", name, spec.description, "user", "en", score, "manifest"))
    hits.sort(key=lambda h: h.score, reverse=True)
    return hits[:limit]


async def lookup(query: str, store: DocStore | None, manifest: dict[str, Any], contracts: Contracts, *,
                 audience: str = "user", language: str | None = None, limit: int = 4, app_version: str | None = None) -> list[Hit]:
    hits: list[Hit] = []
    if store is not None:
        try:
            hits = await store.search(query, audience=audience, language=language, limit=limit, app_version=app_version)
        except Exception:
            hits = []
        if not hits and audience == "user":
            try:
                hits = await store.search(query, audience="engineering", language=language, limit=max(1, limit // 2), app_version=app_version)
            except Exception:
                hits = []
    if not hits:
        hits = manifest_hits(query, manifest, contracts, limit=limit)
    return hits[:limit]


def _score(query: str, text: str, heading: str, language: str | None, preferred: str | None) -> float:
    wanted = tokens(query)
    if not wanted:
        return 0.0
    have = set(tokens(text))
    overlap = sum(1 for tok in wanted if tok in have)
    if overlap == 0:
        return 0.0
    score = overlap / len(set(wanted))
    if any(tok in set(tokens(heading)) for tok in wanted):
        score += 0.1
    if preferred and language == preferred:
        score += 0.15
    return score
