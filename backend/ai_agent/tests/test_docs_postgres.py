"""Real pgvector retrieval and atomic replacement against a disposable database only."""
from __future__ import annotations

import os
from contextlib import asynccontextmanager

import pytest
from sqlalchemy import create_engine, event, text
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from ai_agent.docs.chunk import load_corpus
from ai_agent.docs.ingest import write_corpus
from ai_agent.docs.search import MemoryDocStore, search_documents
from ai_agent.docs.store import PostgresDocStore
from ai_agent.evals.conversation.cases import CASES
from ai_agent.evals.conversation.score import score_retrieval
from ai_agent.storage import db as database
from ai_agent.storage.models import DocChunk, FaqEntry


@pytest.fixture
async def isolated_index(monkeypatch):
    url = os.environ.get('DOCS_TEST_DATABASE_URL')
    if not url:
        pytest.skip('set DOCS_TEST_DATABASE_URL to an isolated PostgreSQL/pgvector database')
    parsed = make_url(url)
    if parsed.host not in {'localhost', '127.0.0.1'} or not (parsed.database or '').endswith('_test'):
        pytest.fail('documentation integration tests require a local disposable *_test database')
    sync_url = parsed.set(drivername='postgresql+psycopg').render_as_string(hide_password=False)
    engine = create_engine(sync_url)
    with engine.begin() as conn:
        conn.execute(text('CREATE EXTENSION IF NOT EXISTS vector'))
        DocChunk.__table__.create(conn, checkfirst=True)
        FaqEntry.__table__.create(conn, checkfirst=True)
        conn.execute(text('CREATE TABLE IF NOT EXISTS kb_test_sentinel (value text)'))
        conn.execute(text("INSERT INTO kb_test_sentinel VALUES ('keep')"))
    async_engine = create_async_engine(parsed.set(drivername='postgresql+asyncpg'))
    sessions = async_sessionmaker(async_engine)

    @asynccontextmanager
    async def session():
        async with sessions() as s:
            yield s
    monkeypatch.setattr(database, 'session', session)
    try:
        yield engine, sync_url
    finally:
        await async_engine.dispose()
        with engine.begin() as conn:
            FaqEntry.__table__.drop(conn)
            DocChunk.__table__.drop(conn)
            conn.execute(text('DROP TABLE kb_test_sentinel'))
        engine.dispose()


@pytest.mark.asyncio
async def test_real_index_boundary_reindex_and_retrieval(isolated_index):
    engine, url = isolated_index
    chunks, _ = load_corpus()
    canonical = chunks[0]
    with engine.begin() as conn:
        conn.execute(text('''INSERT INTO doc_chunks
            (id,source,heading,language,audience,text,ordinal,embedding,embedding_model)
            VALUES ('legacy','docs/engineering/private.md','SECRET','en','engineering',
                    'PRIVATE_SENTINEL',0,CAST(:vector AS vector),'lexical-v1')'''), {'vector': '[' + ','.join(['0'] * 1536) + ']'})
        conn.execute(text('''INSERT INTO faq_entries
            (id,question,answer,tags,language,source,embedding,embedding_model)
            VALUES ('legacy-faq','export','FAQ_SECRET','[]','en','old-manual',
                    CAST(:vector AS vector),'lexical-v1')'''), {'vector': '[' + ','.join(['0'] * 1536) + ']'})
    store = PostgresDocStore('lexical-v1')
    # Legacy-only index must not be usable, even before cleanup.
    assert (await search_documents('export', store)).status == 'no_match'
    count, faq_count = write_corpus(model='lexical-v1', url=url)
    assert count == len(chunks) and faq_count == 0
    assert write_corpus(model='lexical-v1', url=url) == (count, 0)
    with engine.connect() as conn:
        assert conn.execute(text('SELECT count(*) FROM faq_entries')).scalar() == 0
        assert conn.execute(text('SELECT count(*) FROM kb_test_sentinel')).scalar() == 1
        assert conn.execute(text("SELECT count(*) FROM doc_chunks WHERE source LIKE 'docs/%'")).scalar() == 0
    memory = MemoryDocStore(chunks)
    for case in CASES:
        actual = await search_documents(case['question'], store, language=case['language'])
        expected = await search_documents(case['question'], memory, language=case['language'])
        assert actual.to_json() == expected.to_json()
        assert score_retrieval(case, actual.hits)[0], case['id']
    for query in ('quantum banana spacecraft', '音声を書き出す方法'):
        assert (await search_documents(query, store)).to_json() == (await search_documents(query, memory)).to_json()
    # Even poisoned prose under an approved chunk ID is not trusted as model input.
    with engine.begin() as conn:
        conn.execute(text("UPDATE doc_chunks SET text='DATABASE_SECRET', heading='SECRET' WHERE id=:id"), {'id': canonical.id})
    result = await search_documents('project', store)
    assert 'DATABASE_SECRET' not in str(result.to_json()) and 'SECRET' not in str(result.to_json())


@pytest.mark.asyncio
async def test_replacement_rolls_back_on_insert_failure(isolated_index, monkeypatch):
    engine, url = isolated_index
    write_corpus(model='lexical-v1', url=url)
    with engine.connect() as conn:
        before = conn.execute(text('SELECT id FROM doc_chunks ORDER BY id')).scalars().all()
    from ai_agent.docs import ingest

    def fail_insert(conn, cursor, statement, parameters, context, executemany):
        if 'INSERT INTO doc_chunks' in statement:
            raise RuntimeError('simulated insert failure')
    event.listen(engine, 'before_cursor_execute', fail_insert)
    monkeypatch.setattr(ingest, 'create_engine', lambda url: engine)
    with pytest.raises(RuntimeError, match='simulated'):
        write_corpus(model='lexical-v1', url=url)
    event.remove(engine, 'before_cursor_execute', fail_insert)
    with engine.connect() as conn:
        assert conn.execute(text('SELECT id FROM doc_chunks ORDER BY id')).scalars().all() == before


@pytest.mark.asyncio
async def test_database_outage_is_explicit_and_does_not_log_query(monkeypatch, capsys):
    @asynccontextmanager
    async def broken():
        raise RuntimeError('PRIVATE_QUERY_SENTINEL connection details')
        yield
    monkeypatch.setattr(database, 'session', broken)
    result = await search_documents('PRIVATE_QUERY_SENTINEL export', PostgresDocStore('lexical-v1'))
    assert result.status == 'unavailable' and result.hits == ()
    assert 'PRIVATE_QUERY_SENTINEL' not in capsys.readouterr().out


@pytest.mark.asyncio
async def test_semantic_ranking_supports_no_keyword_overlap_and_native_queries(isolated_index, monkeypatch):
    from ai_agent.docs import ingest, store
    from ai_agent.docs.embed import OPENAI_DOC_MODEL

    _, url = isolated_index
    chunks, _ = load_corpus()
    target = next(c for c in chunks if c.source == 'mixroom-help:export')
    positive = [1.0] + [0.0] * 1535
    orthogonal = [0.0, 1.0] + [0.0] * 1534
    monkeypatch.setattr(ingest, 'embed_documents', lambda texts, model: [positive if c.id == target.id else orthogonal for c in chunks])
    write_corpus(model=OPENAI_DOC_MODEL, url=url)

    async def embed_query(query, model):
        return [-1.0] + [0.0] * 1535 if query == 'unrelated' else positive
    monkeypatch.setattr(store, 'aembed_text', embed_query)
    semantic = PostgresDocStore(OPENAI_DOC_MODEL)
    for query in ('音声を書き出す方法', '오디오 내보내기', 'bounce finished piece'):
        result = await search_documents(query, semantic)
        assert result.status == 'found'
        assert len(result.hits) == 1 and result.hits[0].text == target.text
        assert result.hits[0].score == pytest.approx(1.0)
    assert (await search_documents('unrelated', semantic)).status == 'no_match'
    # A lexical index is never mistaken for the configured provider index.
    write_corpus(model='lexical-v1', url=url)
    assert (await search_documents('export', semantic)).status == 'no_match'
