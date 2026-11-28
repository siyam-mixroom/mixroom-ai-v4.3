# Mixroom AI Agent backend (V4)

FastAPI and LangGraph provide one primary assistant conversation for the DAW. The agent can answer, inspect, plan, and act through the same tools. The Composer and production workflow return structured results to that agent. Flutter applies atomic DAW commands and verifies their receipts.

See [ADR 0004](../../docs/engineering/adr/0004-unified-agent-runtime.md), the [engineering report](../../docs/engineering/ai_agent_refactor/FINAL_REFACTOR_REPORT.md), and the [shared contracts](contracts/README.md). [PLAN.md](PLAN.md) and [VALIDATION.md](VALIDATION.md) preserve the original design history.

## Run locally

```bash
cd backend/ai_agent
make up                 # Postgres (pgvector), Redis, MinIO, Langfuse, gateway (:8000, loopback), 2 workers
make dev-token          # prints an App-API-compatible JWT for local use (SESSION_STORE=static)
FAKE_DAW_TOKEN=<token> make sim   # fake DAW connects, sends "set the tempo to 100", prints the streamed reply
make logs
```

Gateway: http://127.0.0.1:8000/healthz (OpenAPI at `/docs` locally). Langfuse: http://127.0.0.1:3000 (dev@mixroom.ai / devpassword1).

To connect a real Mixroom build on this Mac: `--dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:8000/v1/ai/ws`. Use WSS and App API auth for network deployments. The loopback debug setup can mint a local fixture token.

## Tests

```bash
make test               # inside the image (pytest, includes fakeredis-based bridge tests)
UV_PYTHON=3.12 make test-local  # deterministic pytest, clear provider keys for a cost-free run
make evals              # live agent score, explicit provider call
make evals-conversation # lexical grounding by default, --live uses a provider
python3 -m unittest discover -s tests -p 'test_*.py'   # stdlib-only subset (auth, contracts, tools, fake client)
make contracts          # schema + sample validation
make lint && make typecheck
```

## Layout

```
contracts/      JSON Schemas + generated command catalog (source of truth for both sides)
ai_agent/
  api/          FastAPI gateway: ws session, REST, auth deps
  auth.py       App API HS256 token verification (port of llm_proxy auth.py) + dev minting
  bridge/       Redis relay (gateway<->worker) and the worker-side DawBridge (batch/query/ask)
  contracts.py  loads catalog/queries/schemas, validators
  tools/        manifest -> tool specs (pure) and LangChain wrappers
  llm/          model registry over LangChain chat models (milestone 2)
  context/      history trimming and the prompt assembly shared by the graphs
  graphs/       Primary LangGraph agent and bounded production workflow
  docs/         approved customer knowledge validation, chunking, and pgvector ingestion
  skills/       Markdown modules selected by agent, genre, role, and platform
  knowledge/    genre profiles, action examples, user preferences (`python -m ai_agent.knowledge.ingest`)
  composer/     brief, rules renderer, validator, pattern library (`python -m ai_agent.composer.ingest_patterns`), and the compose expansion
  evals/        Quick Action cases, Conversational grounding cases, and the Composer listening rubric
  quota/        per-plan limits (limits.yaml), reserve/finalize/release, entitlement lookup
  storage/      SQLAlchemy models, async engine; alembic/ migrations
  workers/      leased stream consumer running the primary agent
  observability/ structlog config (Langfuse callback in milestone 2)
fake_daw/       stdlib fake Mixroom client: 61 commands, 11 queries, atomic batches, undo
tools/          catalog extractor, contract checker
```

## Delivery and deployment

Gateway and worker share Postgres and Redis. Run Alembic migrations before startup, including revision `0005` for request identity and terminal replay. Redis requires AOF or equivalent persistence and an eviction policy that protects job and operation records. The V4 client negotiates ordered replay. Deploy gateway and worker together after draining active V4 jobs. See the [migration and rollback procedure](../../docs/engineering/ai_agent_refactor/MIGRATION_AND_ROLLBACK.md).

## Customer reference knowledge

[`knowledge_base/README.md`](knowledge_base/README.md) documents the canonical
English customer corpus: 12 articles about the DAW and practical music guidance.
Only approved catalog entries are searchable. Engineering documents, catalog
metadata, duplicate FAQs, and raw command descriptions are never returned by
`docs_search`. Other agent instructions and musical pattern data are unchanged.

Validate with `python -m ai_agent.docs.ingest --check`. Reindex an isolated database
with `python -m ai_agent.docs.ingest --embed provider` before a separate production
rollout. Reindexing atomically replaces documentation tables only. Existing indexes
cannot expose old content while awaiting reindex; new source/content IDs must be
indexed before they can match. Search returns `found`, `no_match`, `unavailable`,
`invalid_query`, or `unsupported_audience`, along with `results`.

Document search defaults to OpenAI `text-embedding-3-small` (1536 dimensions).
Set the server-side `OPENAI_API_KEY`; use the same `DOC_EMBEDDING_MODEL` when
indexing and querying. Article ingestion batches embeddings before the database
transaction, and search uses asynchronous query embeddings and cosine ranking.
Offline keyword mode remains available only when explicitly configured.
