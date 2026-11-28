"""Batched OpenAI document embeddings and asynchronous queries, with offline lexical support.

Index and query must use the same model and 1536-dimensional vectors.
"""
from __future__ import annotations

import hashlib
import math
import re
from functools import lru_cache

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


OPENAI_DOC_MODEL = "openai:text-embedding-3-small"


def _validate_vector(vector: list[float]) -> list[float]:
    if len(vector) != EMBEDDING_DIM:
        raise ValueError(f"embedding must have {EMBEDDING_DIM} dimensions")
    out = [float(value) for value in vector]
    if not all(math.isfinite(value) for value in out) or not any(out):
        raise ValueError("embedding must be finite and nonzero")
    return out


@lru_cache(maxsize=4)
def _provider(model: str):
    """Cache clients, never customer query text or vectors."""
    if model.startswith("openai:"):
        from langchain_openai import OpenAIEmbeddings
        from pydantic import SecretStr

        from ..config import get_settings

        key = get_settings().openai_api_key
        if not key:
            raise ValueError("OPENAI_API_KEY is required for document embeddings")
        return OpenAIEmbeddings(
            model=model.split(":", 1)[1], dimensions=EMBEDDING_DIM,
            api_key=SecretStr(key), max_retries=2, timeout=20,
            check_embedding_ctx_length=False,
        )
    from langchain.embeddings import init_embeddings

    return init_embeddings(model)


def embed_documents(texts: list[str], model: str) -> list[list[float]]:
    """Batch approved article sections before starting a replacement transaction."""
    if not texts:
        return []
    if model == LEXICAL:
        return [embed_lexical(text) for text in texts]
    vectors = _provider(model).embed_documents(texts)
    if len(vectors) != len(texts):
        raise ValueError("embedding response does not match input count")
    return [_validate_vector(vector) for vector in vectors]


def embed_text(text: str, model: str) -> list[float]:
    if model == LEXICAL:
        return embed_lexical(text)
    return _validate_vector(_provider(model).embed_query(text))


async def aembed_text(text: str, model: str) -> list[float]:
    """Keep provider network calls off the gateway/worker event loop."""
    if model == LEXICAL:
        return embed_lexical(text)
    return _validate_vector(await _provider(model).aembed_query(text))
