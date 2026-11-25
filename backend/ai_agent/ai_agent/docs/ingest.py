"""Load manuals into doc_chunks and faq_entries.

    python -m ai_agent.docs.ingest --check
    python -m ai_agent.docs.ingest --embed lexical

`--check` never touches the database. It confirms both manuals still have
sections 1–29, sections 21–27 become FAQ entries, and excluded trees are absent.
"""
from __future__ import annotations

import argparse
import sys

from sqlalchemy import create_engine, text

from .chunk import find_repo, load_corpus
from .embed import LEXICAL, embed_text
from .search import MemoryDocStore, lookup

_REQUIRED_SECTIONS = set(range(1, 30))
_FAQ_SECTIONS = set(range(21, 28))


def check_corpus() -> list[str]:
    """Return a list of problems. Empty means the manuals and the exclude list are intact."""
    repo = find_repo()
    chunks, faqs = load_corpus(repo)
    problems: list[str] = []
    for language, source in (("en", "docs/MIXROOM_DAW_USER_MANUAL_EN.md"), ("ko", "docs/MIXROOM_DAW_USER_MANUAL_KO.md")):
        sections = {c.section for c in chunks if c.source == source and c.section is not None}
        missing = _REQUIRED_SECTIONS - sections
        if missing:
            problems.append(f"{source} missing sections {sorted(missing)}")
        faq_sections = {f.section for f in faqs if f.language == language}
        missing_faq = _FAQ_SECTIONS - faq_sections
        if missing_faq:
            problems.append(f"{language} FAQ missing sections {sorted(missing_faq)}")
    leaked = [c.source for c in chunks if "/adr/" in c.source or "/evidence/" in c.source or "legal" in c.source.lower()]
    if leaked:
        problems.append("excluded docs were indexed: " + ", ".join(sorted(set(leaked))[:5]))
    if not any(c.audience == "engineering" for c in chunks):
        problems.append("no engineering docs were indexed")
    if not any("assets/" in c.text for c in chunks):
        problems.append("screenshot paths were dropped from the manual chunks")
    return problems


def sync_url() -> str:
    from ..config import get_settings

    url = get_settings().database_url_sync
    if url.startswith("postgresql://"):
        return url.replace("postgresql://", "postgresql+psycopg://", 1)
    return url


def write_corpus(*, model: str) -> tuple[int, int]:
    from sqlalchemy import bindparam

    chunks, faqs = load_corpus()
    engine = create_engine(sync_url())
    drop_docs = text("DELETE FROM doc_chunks WHERE embedding_model = :model AND id NOT IN :ids").bindparams(bindparam("ids", expanding=True))
    drop_faqs = text("DELETE FROM faq_entries WHERE embedding_model = :model AND id NOT IN :ids").bindparams(bindparam("ids", expanding=True))
    with engine.begin() as conn:
        for chunk in chunks:
            conn.execute(text(
                """
                INSERT INTO doc_chunks
                    (id, source, heading, language, audience, text, section, ordinal, embedding, embedding_model, app_version_min, app_version_max)
                VALUES
                    (:id, :source, :heading, :language, :audience, :text, :section, :ordinal, CAST(:embedding AS vector), :model, NULL, NULL)
                ON CONFLICT (id) DO UPDATE SET
                    text = EXCLUDED.text, embedding = EXCLUDED.embedding, embedding_model = EXCLUDED.embedding_model, heading = EXCLUDED.heading
                """
            ), {
                "id": chunk.id, "source": chunk.source, "heading": chunk.heading[:300], "language": chunk.language,
                "audience": chunk.audience, "text": chunk.text, "section": chunk.section, "ordinal": chunk.ordinal,
                "embedding": _literal(embed_text(chunk.search_text, model)), "model": model,
            })
        for faq in faqs:
            conn.execute(text(
                """
                INSERT INTO faq_entries
                    (id, question, answer, tags, language, section, source, embedding, embedding_model, app_version_min, app_version_max)
                VALUES
                    (:id, :question, :answer, CAST(:tags AS json), :language, :section, :source, CAST(:embedding AS vector), :model, NULL, NULL)
                ON CONFLICT (id) DO UPDATE SET
                    question = EXCLUDED.question, answer = EXCLUDED.answer, embedding = EXCLUDED.embedding, embedding_model = EXCLUDED.embedding_model
                """
            ), {
                "id": faq.id, "question": faq.question, "answer": faq.answer, "tags": _json(list(faq.tags)),
                "language": faq.language, "section": faq.section, "source": faq.source,
                "embedding": _literal(embed_text(faq.search_text, model)), "model": model,
            })
        if chunks:
            conn.execute(drop_docs, {"model": model, "ids": [c.id for c in chunks]})
        if faqs:
            conn.execute(drop_faqs, {"model": model, "ids": [f.id for f in faqs]})
    return len(chunks), len(faqs)


def _literal(vector: list[float]) -> str:
    return "[" + ",".join(f"{v:.6f}" for v in vector) + "]"


def _json(value: list[str]) -> str:
    import json

    return json.dumps(value)


async def _sample() -> None:
    """Used by --check to prove the export question hits the export section."""
    from ..contracts import get_contracts

    chunks, faqs = load_corpus()
    hits = await lookup("How do I export?", MemoryDocStore(chunks, faqs), {"commands": [], "queries": []}, get_contracts(), language="en")
    blob = " ".join(h.text for h in hits[:3])
    if "WAV" not in blob:
        raise SystemExit("export question did not retrieve the export section")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Index Mixroom manuals into doc_chunks and faq_entries")
    parser.add_argument("--check", action="store_true", help="validate the corpus and do not write")
    parser.add_argument("--embed", choices=("lexical", "provider"), default="lexical")
    args = parser.parse_args(argv)
    problems = check_corpus()
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if args.check:
        import asyncio

        asyncio.run(_sample())
        chunks, faqs = load_corpus()
        print(f"ok docs corpus ({len(chunks)} chunks, {len(faqs)} faq entries)")
        return 0
    model = LEXICAL if args.embed == "lexical" else _provider_model()
    docs, faqs = write_corpus(model=model)
    print(f"indexed {docs} chunks and {faqs} faq entries with {model}")
    print(f"set DOC_EMBEDDING_MODEL={model} so search uses the same vectors")
    return 0


def _provider_model() -> str:
    from ..llm.registry import RegistryError, get_registry

    registry = get_registry()
    for ref in registry.embeddings:
        if ref.split(":", 1)[0] in registry.available:
            return ref
    raise RegistryError("no embedding provider is configured; rerun with --embed lexical")


if __name__ == "__main__":
    raise SystemExit(main())
