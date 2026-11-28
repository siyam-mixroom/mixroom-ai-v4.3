# Mixroom AI Agent backend (V4)

FastAPI + LangGraph service that runs the Conversational, Quick Action, Goal and Composer agents for the Mixroom DAW. Plan: [`PLAN.md`](PLAN.md). Validation against the repo: [`VALIDATION.md`](VALIDATION.md). Architecture decision: [`docs/engineering/adr/0003-ai-v4-agent-architecture.md`](../../docs/engineering/adr/0003-ai-v4-agent-architecture.md). Contracts shared with the Flutter client: [`contracts/`](contracts/README.md).

## Run locally

```bash
cd backend/ai_agent
make up                 # Postgres (pgvector), Redis, MinIO, Langfuse, gateway (:8000, loopback), 2 workers
make dev-token          # prints an App-API-compatible JWT for local use (SESSION_STORE=static)
FAKE_DAW_TOKEN=<token> make sim   # fake DAW connects, sends "set the tempo to 100", prints the streamed reply
make logs
```

Gateway: http://127.0.0.1:8000/healthz (OpenAPI at `/docs` locally). Langfuse: http://127.0.0.1:3000 (dev@mixroom.ai / devpassword1).

To connect a real Mixroom build on this Mac: `--dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:8000/v1/ai/ws`. For a phone on the LAN set `GATEWAY_BIND=0.0.0.0` in `.env` (opt-in; the default is loopback-only like the repo's other local servers).

## Tests

```bash
make test               # inside the image (pytest, includes fakeredis-based bridge tests)
make test-local         # uv run pytest -q
make evals              # live Quick Action score; needs a provider key and is not part of pytest
make evals-conversation # live Conversational grounding score; same requirement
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
  graphs/       LangGraph graphs per mode (Conversation, Quick Action, Goal)
  docs/         approved customer knowledge validation, chunking, and pgvector ingestion
  skills/       Markdown modules selected by agent, genre, role, and platform
  knowledge/    genre profiles, action examples, user preferences (`python -m ai_agent.knowledge.ingest`)
  composer/     brief, rules renderer, validator, pattern library (`python -m ai_agent.composer.ingest_patterns`), and the compose expansion
  evals/        Quick Action cases, Conversational grounding cases, and the Composer listening rubric
  quota/        per-plan limits (limits.yaml), reserve/finalize/release, entitlement lookup
  storage/      SQLAlchemy models, async engine; alembic/ migrations
  workers/      stream consumer running the mode handlers
  observability/ structlog config (Langfuse callback in milestone 2)
fake_daw/       stdlib fake Mixroom client: 61 commands, 11 queries, atomic batches, undo
tools/          catalog extractor, contract checker
```

## Milestones

| # | Status | Scope |
|---|---|---|
| 0 | done | contracts, catalog, fake client, ADR 0003 draft |
| 1 | done | Docker stack, gateway, auth, relay, worker, storage, quotas (skeleton handler, no model) |
| 2 | done | model registry (`llm/models.yaml`, roles → LangChain models with fallbacks, tier downgrade, admin overrides), usage/cost callback with budget guard, Anthropic cache hook, checkpointer factory, Langfuse callbacks, `make smoke` cross-provider check, LangChain tool wrappers, backend CI workflow |
| 3 | done | Quick Action graph: one `CommandBatch`, manifest checks, destructive `ask.user` confirm, one client transaction, `mix.apply_goal`. Eval set seeded from `tools/live_chatbar_prompts.json` and the V3 state-contract cases. `QUICK_ACTION_INLINE` stays off; `queue_ms` / `quick_action.queue_hop` are the measurement |
| 4 | done | Conversational graph on `conversation_id`: snapshot, history trim, `docs_search` plus query tools, streamed answer. Customer reference articles come only from `knowledge_base/catalog.yaml`; legacy manuals, engineering documents, and capability fallbacks are excluded. See the knowledge-base maintenance guide. Grounding cases run with no model |
| 4b | done | Skill loader (`skills/`, pinned `v3_rules` and `language`), per-agent modules, `action_examples` seeded from the Quick Action gold plans, six `genre_profiles`, `user_preferences` at `/v1/ai/me/preferences` |
| 5 | done | Composer v1: `compose` in Quick Action expands through a brief, a rules renderer, and a validator into one `midi.create_clip`. Samples and fx stay unavailable. Flutter renderers are not in this backend |
| 6 | done | Goal graph: one genre question, plan approval, setup, composition through the composer, arrangement copies, budget stop, and a sweeper for runs left waiting. Mix and master stay in milestone 8 |
| 7 | done | Pattern library: original Mixroom patterns, `patterns` table, ingest with a license check, search in the Composer prompt, and a listening rubric. No listening session has been scored |
| 8 | done | Goal mix and master: measured mix.apply_goal passes, a master preview check, a review against the genre targets, diff plans for an open project, and an A/B copy for a wide rewrite |
| 9+ | planned | Local hardening, mix-resolve, … (see PLAN.md §11) |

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
