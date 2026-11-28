"""Read-only retrieval with an approved-source boundary and explicit failure states."""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Protocol

from ..contracts import Contracts
from ..observability.logging import get_logger
from .catalog import load_catalog
from .chunk import Chunk, Faq, load_corpus
from .embed import LEXICAL, embed_lexical, tokens

log = get_logger('docs')


class DocsUnavailable(RuntimeError):
    """An index or the approved collection could not be accessed."""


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
            'source': self.source, 'heading': self.heading, 'audience': self.audience,
            'language': self.language, 'score': round(self.score, 3), 'kind': self.kind,
            'text': self.text,
        }


@dataclass(frozen=True)
class SearchResult:
    status: str
    hits: tuple[Hit, ...] = ()

    def to_json(self) -> dict[str, Any]:
        return {'status': self.status, 'results': [hit.to_json() for hit in self.hits]}


class DocStore(Protocol):
    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]: ...


def rank_chunks(query: str, chunks: list[Chunk], *, limit: int = 4) -> list[Hit]:
    """Shared eligibility and ranking for both database and in-memory candidates."""
    wanted = set(tokens(query))
    if not wanted:
        return []
    vector = embed_lexical(query)
    scored: list[tuple[float, str, Chunk]] = []
    for chunk in chunks:
        words = set(tokens(chunk.search_text))
        # Hash collisions and zero/negative vector scores are not evidence.
        if not wanted.intersection(words):
            continue
        other = embed_lexical(chunk.search_text)
        cosine = sum(a * b for a, b in zip(vector, other, strict=True))
        if not math.isfinite(cosine) or cosine <= 0:
            continue
        score = cosine + (0.1 if wanted.intersection(tokens(chunk.heading)) else 0)
        scored.append((score, chunk.id, chunk))
    scored.sort(key=lambda entry: (-entry[0], entry[1]))
    return [Hit(c.source, c.heading, c.text, 'user', 'en', score, 'doc') for score, _, c in scored[:limit]]


class MemoryDocStore:
    model = LEXICAL

    def __init__(self, chunks: list[Chunk], faqs: list[Faq] | None = None):
        # FAQs are intentionally ignored, including legacy records passed by a caller.
        approved, _ = load_corpus()
        approved_by_id = {c.id: c for c in approved}
        self.chunks = [approved_by_id[c.id] for c in chunks if c.id in approved_by_id]

    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]:
        if audience not in {'user', 'any'}:
            return []
        return rank_chunks(query, self.chunks, limit=limit)


async def search_documents(query: str, store: DocStore | None, *, audience: str = 'user',
                           language: str | None = None, limit: int = 4, app_version: str | None = None) -> SearchResult:
    if audience not in {'user', 'any'}:
        return SearchResult('unsupported_audience')
    if not isinstance(query, str) or not query.strip() or len(query) > 2000 or not any(c.isalnum() for c in query):
        return SearchResult('invalid_query')
    if getattr(store, 'model', LEXICAL) == LEXICAL and not tokens(query):
        return SearchResult('invalid_query')
    try:
        catalog = load_catalog()
        chunks, _ = load_corpus()
        # Defense in depth: even a custom store cannot return unapproved prose.
        approved = {(c.source, c.heading, c.text) for c in chunks}
        if store is None:
            raise DocsUnavailable('no documentation store')
        hits = await store.search(query, audience='user', language=language, limit=min(4, max(1, limit)), app_version=app_version)
        hits = [h for h in hits if h.kind == 'doc' and h.audience == 'user' and (h.source, h.heading, h.text) in approved]
        result = SearchResult('found' if hits else 'no_match', tuple(hits[:4]))
        log.info('docs.search', revision=catalog.revision, status=result.status, result_count=len(result.hits))
        return result
    except Exception:
        # Do not log exceptions: provider/database errors can contain text or connection details.
        log.warning('docs.search', status='unavailable', result_count=0)
        return SearchResult('unavailable')


async def lookup(query: str, store: DocStore | None, manifest: dict[str, Any], contracts: Contracts, *,
                 audience: str = 'user', language: str | None = None, limit: int = 4, app_version: str | None = None) -> list[Hit]:
    """Compatibility for evaluation callers. No manifest or engineering fallback."""
    result = await search_documents(query, store, audience=audience, language=language, limit=limit, app_version=app_version)
    return list(result.hits)
