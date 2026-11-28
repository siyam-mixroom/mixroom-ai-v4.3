# Mixroom customer knowledge base

This directory is the canonical source for `docs_search`. Twelve English articles
cover customer DAW tasks and practical music guidance. `catalog.yaml` is the
explicit allowlist. This README, the catalog, old manuals, engineering documents,
agent skills, and private data are never searchable articles.

## Editing and review

Keep one explanation per topic and link to it rather than copying it. Use plain
customer language, descriptive unique headings, short numbered procedures, and
platform qualifications. Explain audio terms when useful; do not include code,
infrastructure, credentials, private URLs, local paths, logs, or customer data.
Use original musical examples. Avoid fixed quotas, prices, unreleased behavior,
and guarantees about generated music, recovery, mastering, or privacy.

The catalog records stable article IDs, category, owner role, approval, review date,
internal verification references, and the review basis. Those fields are editorial
metadata, not model input. The initial migration was reviewed against source and
the existing manual; it does not claim a device walkthrough or external sign-off.
Approval means approved for the corpus by the source-review process, not a promise
that every platform has been tested. Complete device checks when changing UI steps.

When related product behavior changes, update the affected article, review its
claims and platform limits, update its review date, and increment the collection
revision. Product owns editorial review. A reviewer must examine the complete diff
for sensitive content: automated checks cannot prove arbitrary prose is safe.
Never add files merely to archive old content. Keep historical material outside
this directory. Review warnings older than 90 days; age alone does not remove help.

`manual_sections` maps the former English manual's sections to replacement articles.
Sections may be split across topics; 2 and 28 are intentionally excluded with reasons.
The catalog is the coverage checklist. Old manuals remain historical references,
but updating them alone no longer changes agent knowledge.

## Validate and index

From `backend/ai_agent`:

```bash
python -m ai_agent.docs.ingest --check
python -m pytest -q tests/test_conversation_docs.py tests/test_docs_postgres.py
python -m ai_agent.docs.ingest --embed provider
```

The last command writes to the configured database. Use an isolated database first.
It atomically replaces **only** `doc_chunks` and `faq_entries`; separate FAQ copies
are no longer generated. It never modifies user preferences, usage, patterns, or
other knowledge tables. Validate and back up an existing documentation index before
a separately authorized production reindex. Deploy the search boundary before
reindexing. Restart workers as part of deploying revised content.

Use `DOC_EMBEDDING_MODEL=openai:text-embedding-3-small` and a server-side
`OPENAI_API_KEY` for the default 1536-dimensional OpenAI index. Approved article
sections are embedded in a batch, and each search sends only its query to the
embedding provider. Catalog metadata is not sent. Missing credentials or provider
errors return `unavailable`; there is no silent keyword fallback.

`DOC_MIN_SIMILARITY` defaults to 0.25 cosine similarity; calibrate it against actual
retrieval examples rather than treating scores as probabilities.
Use `--embed lexical` together with `DOC_EMBEDDING_MODEL=lexical-v1` only for
explicit offline operation. Lexical ranking and semantic ranking are separate. Search returns only
current approved chunk IDs, and uses local approved content for returned excerpts;
obsolete database rows cannot become model evidence. Reindex after article changes:
content hashes invalidate stale chunks. An empty index gives `no_match`, not a fallback
to engineering documents. Database failure gives `unavailable`.

For an isolated PostgreSQL/pgvector test, set `DOCS_TEST_DATABASE_URL` to a disposable
database (a name ending in `_test`); the integration test owns its documentation tables.
No provider keys or production services are needed. The test is skipped otherwise.

## Search and packaging

The default semantic search accepts English, Korean, and Japanese queries against
the English articles; the assistant answers in the customer's language. A concise
English rephrasing can help when a query gives no match. Empty or punctuation-only
queries are rejected. Offline lexical mode still requires searchable Latin/Hangul
tokens and does not provide the same multilingual or synonym behavior.
No-match and unavailable results must not be treated as evidence that a feature exists.

The directory ships beside `ai_agent` in Docker and wheel distributions. Runtime
loading does not require the original repository `docs/` tree. The knowledge loader
accepts only catalog-listed Markdown paths within this directory. No external links
or screenshot assets are required for the initial articles.

Collection revision, indexed counts, search status, and result counts are logged.
The documentation search logger never records customer query text or excerpts.
Other agent tracing has its own configuration and is not changed by this feature.
