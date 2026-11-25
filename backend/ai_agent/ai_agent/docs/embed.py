"""Embeddings for doc_chunks and faq_entries.

`lexical-v1` is a hashed bag of tokens. It needs no provider key, and the same
function embeds the query at search time. A provider embedding is used only
when ingest is run with `--embed provider`; the stored `embedding_model` must
then match `DOC_EMBEDDING_MODEL`, and the vector must be 1536 dimensions.
"""
from __future__ import annotations

import hashlib
import math
import re

from ..storage.models import EMBEDDING_DIM

LEXICAL = "lexical-v1"
_TOKEN = re.compile(r"[a-z0-9가-힣]{2,}")
_STOP = frozenset({
    "how", "do", "does", "did", "i", "me", "my", "the", "a", "an", "to", "what", "is", "are",
    "can", "of", "in", "on", "for", "and", "or", "this", "that", "it", "with", "from", "you",
})


def tokens(text: str) -> list[str]:
    raw = _TOKEN.findall(text.lower())
    kept = [tok for tok in raw if tok not in _STOP]
    return kept or raw


def embed_lexical(text: str) -> list[float]:
    vec = [0.0] * EMBEDDING_DIM
    for tok in tokens(text):
        digest = hashlib.sha256(tok.encode()).digest()
        idx = int.from_bytes(digest[:4], "big") % EMBEDDING_DIM
        sign = 1.0 if digest[4] & 1 else -1.0
        vec[idx] += sign
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]


def embed_text(text: str, model: str) -> list[float]:
    if model == LEXICAL:
        return embed_lexical(text)
    from langchain.embeddings import init_embeddings

    vector = init_embeddings(model).embed_query(text)
    if len(vector) != EMBEDDING_DIM:
        raise RuntimeError(f"{model} returned {len(vector)} dimensions; doc_chunks expects {EMBEDDING_DIM}")
    return [float(v) for v in vector]
