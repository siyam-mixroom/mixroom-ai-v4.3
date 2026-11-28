"""Semantic pgvector retrieval; only local approved prose becomes model evidence."""
from __future__ import annotations

import math

from sqlalchemy import bindparam, text

from ..config import get_settings
from ..storage import db as database
from .chunk import load_corpus
from .embed import LEXICAL, aembed_text, tokens
from .search import DocsUnavailable, Hit, rank_chunks

_DOC_SQL = text('''
SELECT id, 1 - (embedding <=> CAST(:q AS vector)) AS score
FROM doc_chunks
WHERE audience = 'user' AND language = 'en'
  AND embedding_model = :model AND id IN :ids AND source IN :sources
ORDER BY embedding <=> CAST(:q AS vector), id
LIMIT :candidate_limit
''').bindparams(bindparam('ids', expanding=True), bindparam('sources', expanding=True))


class PostgresDocStore:
    def __init__(self, model: str | None = None):
        self.model = model or get_settings().doc_embedding_model

    async def search(self, query: str, *, audience: str, language: str | None, limit: int, app_version: str | None = None) -> list[Hit]:
        if audience not in {'user', 'any'} or not query.strip():
            return []
        if self.model == LEXICAL and not tokens(query):
            return []
        try:
            chunks, _ = load_corpus()
            current = {chunk.id: chunk for chunk in chunks}
            vector = await aembed_text(query, self.model)
            literal = '[' + ','.join(f'{v:.8f}' for v in vector) + ']'
            async with database.session() as session:
                rows = (await session.execute(_DOC_SQL, {
                    'q': literal, 'model': self.model, 'ids': list(current),
                    'sources': sorted({c.source for c in chunks}),
                    'candidate_limit': len(current) if self.model == LEXICAL else min(4, max(1, limit)),
                })).mappings().all()
            if self.model == LEXICAL:
                return rank_chunks(query, [current[row['id']] for row in rows if row['id'] in current], limit=limit)
            # Keep provider cosine order: no keyword gate or lexical re-ranking.
            hits = []
            for row in rows:
                chunk = current.get(row['id'])
                score = float(row['score'])
                if chunk is None or not math.isfinite(score) or score < get_settings().doc_min_similarity:
                    continue
                hits.append(Hit(chunk.source, chunk.heading, chunk.text, 'user', 'en', score, 'doc'))
            return hits
        except Exception as exc:
            raise DocsUnavailable('documentation index unavailable') from exc
