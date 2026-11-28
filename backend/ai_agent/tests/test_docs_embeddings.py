"""Embedding contract checks without provider calls or secrets."""
from __future__ import annotations

from unittest.mock import AsyncMock, Mock

import pytest

from ai_agent.docs import embed
from ai_agent.docs.chunk import load_corpus
from ai_agent.docs.ingest import write_corpus
from ai_agent.storage.models import EMBEDDING_DIM


def vector(value=1.0):
    return [value] + [0.0] * (EMBEDDING_DIM - 1)


def test_openai_client_uses_server_credentials_and_fixed_dimensions(monkeypatch):
    from langchain_openai import OpenAIEmbeddings

    from ai_agent.config import Settings

    settings = Settings(_env_file=None, openai_api_key='test-not-a-real-key')
    monkeypatch.setattr('ai_agent.config.get_settings', lambda: settings)
    embed._provider.cache_clear()
    client = embed._provider(embed.OPENAI_DOC_MODEL)
    assert isinstance(client, OpenAIEmbeddings)
    assert client.model == 'text-embedding-3-small'
    assert client.dimensions == EMBEDDING_DIM
    assert client.check_embedding_ctx_length is False
    assert 'test-not-a-real-key' not in repr(client)
    embed._provider.cache_clear()


def test_missing_key_fails_without_fallback(monkeypatch):
    from ai_agent.config import Settings

    monkeypatch.setattr('ai_agent.config.get_settings', lambda: Settings(_env_file=None, openai_api_key=None))
    embed._provider.cache_clear()
    with pytest.raises(ValueError, match='OPENAI_API_KEY'):
        embed._provider(embed.OPENAI_DOC_MODEL)
    embed._provider.cache_clear()


def test_batch_documents_are_sent_together_and_validated(monkeypatch):
    provider = Mock()
    provider.embed_documents.return_value = [vector(), vector()]
    monkeypatch.setattr(embed, '_provider', lambda model: provider)
    assert embed.embed_documents(['first article', 'second article'], embed.OPENAI_DOC_MODEL) == [vector(), vector()]
    provider.embed_documents.assert_called_once_with(['first article', 'second article'])
    provider.embed_documents.return_value = [vector()]
    with pytest.raises(ValueError, match='count'):
        embed.embed_documents(['first', 'second'], embed.OPENAI_DOC_MODEL)


@pytest.mark.parametrize('bad', [[1.0], vector(float('nan')), vector(float('inf')), vector(0.0)])
def test_invalid_vectors_are_rejected(monkeypatch, bad):
    monkeypatch.setattr(embed, '_provider', lambda model: Mock(embed_query=Mock(return_value=bad)))
    with pytest.raises(ValueError):
        embed.embed_text('export', embed.OPENAI_DOC_MODEL)


@pytest.mark.asyncio
async def test_query_uses_async_provider_with_native_language(monkeypatch):
    provider = Mock(aembed_query=AsyncMock(return_value=vector()))
    monkeypatch.setattr(embed, '_provider', lambda model: provider)
    assert await embed.aembed_text('音声を書き出す方法', embed.OPENAI_DOC_MODEL) == vector()
    provider.aembed_query.assert_awaited_once_with('音声を書き出す方法')


def test_ingestion_embeddings_fail_before_database_access(monkeypatch):
    from ai_agent.docs import ingest

    chunks, _ = load_corpus()
    batch = Mock(side_effect=RuntimeError('provider unavailable'))
    engine = Mock()
    monkeypatch.setattr(ingest, 'embed_documents', batch)
    monkeypatch.setattr(ingest, 'create_engine', engine)
    with pytest.raises(RuntimeError, match='provider unavailable'):
        write_corpus(model=embed.OPENAI_DOC_MODEL)
    assert batch.call_args.args == ([chunk.search_text for chunk in chunks], embed.OPENAI_DOC_MODEL)
    engine.assert_not_called()
