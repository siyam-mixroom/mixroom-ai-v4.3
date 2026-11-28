"""Validate and atomically replace the customer-only documentation index."""
from __future__ import annotations

import argparse
import sys

from sqlalchemy import create_engine, text

from ..observability.logging import get_logger
from .catalog import load_catalog
from .chunk import MAX_CHARS, load_corpus
from .embed import LEXICAL, embed_documents

log = get_logger('docs')


def check_corpus() -> list[str]:
    try:
        catalog = load_catalog()
        chunks, faqs = load_corpus()
        if not chunks or faqs or any(len(c.text) > MAX_CHARS for c in chunks):
            return ['invalid customer corpus or chunk bounds']
        if len({c.id for c in chunks}) != len(chunks):
            return ['duplicate chunks']
        # Preserve the complete old manual coverage checklist without indexing it.
        import yaml

        from .catalog import ROOT
        data = yaml.safe_load((ROOT / 'catalog.yaml').read_text())
        covered = {n for row in data['articles'] for n in row.get('manual_sections', [])}
        excluded = data.get('excluded_manual_sections', [])
        if any(not row.get('reason') for row in excluded):
            return ['excluded manual sections need reasons']
        if (covered | {row['section'] for row in excluded}) != set(range(1, 30)):
            return ['manual coverage checklist must account for sections 1–29']
        for aid in catalog.stale():
            print(f'review due: {aid}', file=sys.stderr)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        return [f'invalid knowledge base: {exc}']
    return []


def sync_url() -> str:
    from ..config import get_settings

    url = get_settings().database_url_sync
    if url.startswith('postgresql://'):
        return url.replace('postgresql://', 'postgresql+psycopg://', 1)
    return url


def write_corpus(*, model: str, url: str | None = None) -> tuple[int, int]:
    problems = check_corpus()
    if problems:
        raise ValueError('; '.join(problems))
    catalog = load_catalog()
    chunks, _ = load_corpus()
    # Compute embeddings before the replacement transaction: failure keeps the old index intact.
    vectors = embed_documents([c.search_text for c in chunks], model)
    rows = [{
        'id': c.id, 'source': c.source, 'heading': c.heading,
        'text': c.text, 'ordinal': c.ordinal, 'embedding': _literal(vector), 'model': model,
    } for c, vector in zip(chunks, vectors, strict=True)]
    engine = create_engine(url or sync_url())
    try:
        with engine.begin() as conn:
            # Serialize reindex operations and prevent a reader seeing a partial corpus.
            conn.execute(text('LOCK TABLE doc_chunks, faq_entries IN EXCLUSIVE MODE'))
            conn.execute(text('DELETE FROM faq_entries'))
            conn.execute(text('DELETE FROM doc_chunks'))
            conn.execute(text('''
                INSERT INTO doc_chunks
                    (id, source, heading, language, audience, text, section, ordinal, embedding, embedding_model,
                     app_version_min, app_version_max)
                VALUES (:id, :source, :heading, 'en', 'user', :text, NULL, :ordinal,
                        CAST(:embedding AS vector), :model, NULL, NULL)
            '''), rows)
    finally:
        engine.dispose()
    log.info('docs.indexed', revision=catalog.revision, article_count=len(catalog.articles), chunk_count=len(chunks))
    return len(chunks), 0


def _literal(vector: list[float]) -> str:
    return '[' + ','.join(f'{v:.6f}' for v in vector) + ']'


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description='Validate or index approved Mixroom customer knowledge')
    parser.add_argument('--check', action='store_true', help='validate without database or provider calls')
    parser.add_argument('--embed', choices=('lexical', 'provider'), default=None)
    args = parser.parse_args(argv)
    problems = check_corpus()
    if problems:
        print('\n'.join(problems), file=sys.stderr)
        return 1
    if args.check:
        catalog = load_catalog()
        chunks, _ = load_corpus()
        print(f'ok knowledge base {catalog.revision} ({len(catalog.articles)} articles, {len(chunks)} chunks, no duplicate FAQs)')
        return 0
    from ..config import get_settings

    model = LEXICAL if args.embed == 'lexical' else get_settings().doc_embedding_model
    if args.embed == 'provider' and model == LEXICAL:
        model = _provider_model()
    count, _ = write_corpus(model=model)
    print(f'indexed {count} approved chunks; set DOC_EMBEDDING_MODEL={model}')
    return 0


def _provider_model() -> str:
    from .embed import OPENAI_DOC_MODEL

    return OPENAI_DOC_MODEL


if __name__ == '__main__':
    raise SystemExit(main())
