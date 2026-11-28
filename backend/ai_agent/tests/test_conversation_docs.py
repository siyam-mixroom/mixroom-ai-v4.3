"""Customer corpus boundary, exact returned excerpts, and retrieval behavior."""
from __future__ import annotations

import json
import shutil
import unittest
from dataclasses import replace
from datetime import date

import pytest
import yaml
from langchain_core.messages import AIMessage, HumanMessage

from ai_agent.context.builder import extractive_summary, trim_history
from ai_agent.contracts import get_contracts
from ai_agent.docs.catalog import ROOT, load_catalog
from ai_agent.docs.chunk import MAX_CHARS, chunk_markdown, load_corpus
from ai_agent.docs.ingest import check_corpus
from ai_agent.docs.search import Hit, MemoryDocStore, lookup, search_documents
from ai_agent.evals.conversation.cases import CASES
from ai_agent.evals.conversation.score import score_answer, score_retrieval
from ai_agent.graphs.agent.readers import conversation_tools


def test_corpus_is_customer_only_and_covers_the_manual():
    assert check_corpus() == []
    catalog = load_catalog()
    chunks, faqs = load_corpus()
    assert len(catalog.articles) == 12 and len({c.source for c in chunks}) == 12
    assert faqs == []
    assert all(c.language == 'en' and c.audience == 'user' and len(c.text) <= MAX_CHARS for c in chunks)
    assert all(c.source.startswith('mixroom-help:') for c in chunks)
    assert not any('verification_refs' in c.text or 'lib/widgets/' in c.text for c in chunks)


@pytest.fixture
def copy_root(tmp_path):
    root = tmp_path / 'knowledge_base'
    shutil.copytree(ROOT, root)
    return root


def change_catalog(root, change):
    path = root / 'catalog.yaml'
    data = yaml.safe_load(path.read_text())
    change(data)
    path.write_text(yaml.safe_dump(data))


@pytest.mark.parametrize('field,value', [('status', 'draft'), ('owner', ''), ('reviewed_on', 'bad-date'), ('review_basis', ''), ('verification_refs', [])])
def test_missing_or_unreviewed_metadata_is_rejected(copy_root, field, value):
    change_catalog(copy_root, lambda data: data['articles'][0].update({field: value}))
    with pytest.raises(ValueError):
        load_catalog(copy_root)


def test_duplicate_ids_and_paths_are_rejected(copy_root):
    change_catalog(copy_root, lambda data: data['articles'].append(dict(data['articles'][0])))
    with pytest.raises(ValueError, match='duplicate'):
        load_catalog(copy_root)


@pytest.mark.parametrize('path', ['daw/../../outside.md', '/tmp/outside.md', 'daw/missing.md'])
def test_paths_are_confined(copy_root, path):
    change_catalog(copy_root, lambda data: data['articles'][0].update(path=path))
    with pytest.raises(ValueError):
        load_catalog(copy_root)


def test_symlink_escape_is_rejected(copy_root, tmp_path):
    target = tmp_path / 'outside.md'
    target.write_text('# Getting started with Mixroom\n' + 'private material ' * 10)
    path = copy_root / 'daw/getting-started.md'
    path.unlink()
    path.symlink_to(target)
    with pytest.raises(ValueError):
        load_catalog(copy_root)


def test_unlisted_files_and_metadata_never_become_chunks(copy_root):
    (copy_root / 'private.md').write_text('PRIVATE_SENTINEL engineering text')
    chunks, _ = load_corpus(copy_root)
    assert not any('PRIVATE_SENTINEL' in c.text or 'verification_refs' in c.text for c in chunks)


@pytest.mark.parametrize('body', ['https://private.invalid/access', 'password: never-share-this', '/Users/private/work', 'ghp_' + 'x' * 30, '```python\nprint(1)\n```'])
def test_sensitive_or_code_content_requires_review(copy_root, body):
    path = copy_root / 'daw/export.md'
    path.write_text(path.read_text() + '\n' + body)
    with pytest.raises(ValueError):
        load_catalog(copy_root)


def test_links_and_duplicate_headings_are_validated(copy_root):
    path = copy_root / 'daw/export.md'
    original = path.read_text()
    path.write_text(original + '\n[bad](missing.md)')
    with pytest.raises(ValueError):
        load_catalog(copy_root)
    path.write_text(original + '\n## Export or bounce a finished mix\nRepeated heading.')
    with pytest.raises(ValueError, match='duplicate headings'):
        load_catalog(copy_root)


def test_old_reviews_are_reported_without_removing_articles(copy_root):
    change_catalog(copy_root, lambda data: data['articles'][0].update(reviewed_on='2025-01-01'))
    catalog = load_catalog(copy_root)
    assert 'getting-started' in catalog.stale(date(2026, 11, 25))
    assert len(catalog.articles) == 12


def test_packaged_corpus_works_outside_repository(copy_root, monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    chunks, _ = load_corpus(copy_root)
    assert len({c.source for c in chunks}) == 12


def test_long_paragraphs_and_procedures_are_complete_and_bounded():
    body = 'one ' * 1800 + '\n\n1. First step.\n2. Last step.'
    chunks = chunk_markdown('# Example\n## Procedure\n' + body, source='example', language='en', audience='user')
    assert len(chunks) > 1
    assert all(len(c.text) <= MAX_CHARS and 'Procedure' in c.heading for c in chunks)
    assert 'Last step.' in chunks[-1].text
    assert sum(c.text.count('one') for c in chunks) == 1800


@pytest.mark.asyncio
async def test_grounding_cases_use_the_actual_serialized_excerpts():
    chunks, faqs = load_corpus()
    for case in CASES:
        hits = await lookup(case['question'], MemoryDocStore(chunks, faqs), {}, get_contracts(), language=case['language'])
        assert score_retrieval(case, hits)[0], case['id']
        assert all(h.kind == 'doc' for h in hits)
        assert len(json.dumps([h.to_json() for h in hits])) < 12000


@pytest.mark.parametrize('query,article', [
    ('first project navigation tutorial', 'getting-started'),
    ('cloud viewer permission comments', 'projects-and-sharing'),
    ('record audio input microphone', 'recording-and-audio'),
    ('clip tempo stretch snapping', 'timeline-and-clips'),
    ('piano roll MIDI instrument notes', 'midi-and-instruments'),
    ('automation effects master bus', 'mixer-effects-and-automation'),
    ('export WAV MP3', 'export'),
    ('assistant prompt limits daily weekly', 'ai-assistant'),
    ('key scale chords meter', 'music-fundamentals'),
    ('songwriting verse chorus arrangement', 'arrangement-and-songwriting'),
    ('compression mastering loudness', 'mixing-and-mastering'),
    ('troubleshooting silent playback', 'troubleshooting'),
])
@pytest.mark.asyncio
async def test_every_article_can_be_retrieved(query, article):
    result = await search_documents(query, MemoryDocStore(load_corpus()[0]))
    assert result.status == 'found'
    assert f'mixroom-help:{article}' in {h.source for h in result.hits}


@pytest.mark.asyncio
async def test_no_match_invalid_query_and_outage_are_distinct():
    store = MemoryDocStore(load_corpus()[0])
    assert (await search_documents('quantum banana spacecraft', store)).status == 'no_match'
    assert (await search_documents('音声を書き出す方法', store)).status == 'invalid_query'
    assert (await search_documents('', store)).status == 'invalid_query'
    assert (await search_documents('export', None)).status == 'unavailable'
    assert (await search_documents('export', MemoryDocStore([]))).status == 'no_match'
    assert (await search_documents('export', store, audience='engineering')).status == 'unsupported_audience'
    assert (await search_documents('export', store, audience='any')).status == 'found'


@pytest.mark.asyncio
async def test_poisoned_store_cannot_expose_prose():
    chunks, _ = load_corpus()
    poisoned = replace(chunks[0], text='PRIVATE_SENTINEL', audience='engineering')
    result = await search_documents('export', MemoryDocStore([poisoned]))
    assert 'PRIVATE_SENTINEL' not in json.dumps(result.to_json())

    class EvilStore:
        async def search(self, *args, **kwargs):
            return [Hit(chunks[0].source, chunks[0].heading, 'PRIVATE_SENTINEL', 'user', 'en', 1, 'doc')]
    assert (await search_documents('export', EvilStore())).status == 'no_match'


@pytest.mark.asyncio
async def test_tool_schema_is_query_only_and_returns_complete_chunks():
    tools = conversation_tools({'commands': [], 'queries': []}, get_contracts(), None,
                               MemoryDocStore(load_corpus()[0]), language='ja', app_version='1.4.4')
    tool = next(t for t in tools if t.name == 'docs_search')
    assert set(tool.args_schema['properties']) == {'query'}
    result = json.loads(await tool.ainvoke({'query': 'built-in effects compressor distortion'}))
    assert result['status'] == 'found'
    assert any(len(h['text']) > 700 for h in result['results'])
    assert (json.loads(await tool.ainvoke({'query': 'export', 'audience': 'engineering'})))['status'] == 'unsupported_audience'
    assert (json.loads(await tool.ainvoke({'query': 'export', 'audience': 'any'})))['status'] == 'found'


def test_answer_scorer():
    assert not score_answer(CASES[0], 'Mixroom exports Dolby Atmos')[0]


class HistoryTests(unittest.TestCase):
    def test_overflow_keeps_the_latest_message_and_summarizes_the_rest(self):
        early = HumanMessage(content="x" * 400, id="m1")
        reply = AIMessage(content="y" * 400, id="m2")
        latest = HumanMessage(content="How do I export?", id="m3")
        kept, dropped, summary = trim_history([early, reply, latest], budget_tokens=30)
        self.assertEqual(kept[-1].id, "m3")
        self.assertIn(early, dropped)
        self.assertTrue(summary)
        self.assertIn("How do I export?", extractive_summary([latest]))
        self.assertNotIn("How do I export?", summary or "")
