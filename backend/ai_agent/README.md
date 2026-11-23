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
  graphs/       LangGraph graphs per mode + dispatch registry (milestones 3-6)
  quota/        per-plan limits (limits.yaml), reserve/finalize/release, entitlement lookup
  storage/      SQLAlchemy models, async engine; alembic/ migrations
  workers/      stream consumer running the mode handlers
  observability/ structlog config (Langfuse callback in milestone 2)
fake_daw/       stdlib fake Mixroom client: 60 commands, 11 queries, atomic batches, undo
tools/          catalog extractor, contract checker
```

## Milestones

| # | Status | Scope |
|---|---|---|
| 0 | done | contracts, catalog, fake client, ADR 0003 draft |
| 1 | done | Docker stack, gateway, auth, relay, worker, storage, quotas (skeleton handler, no model) |
| 2 | done | model registry (`llm/models.yaml`, roles → LangChain models with fallbacks, tier downgrade, admin overrides), usage/cost callback with budget guard, Anthropic cache hook, checkpointer factory, Langfuse callbacks, `make smoke` cross-provider check, LangChain tool wrappers, backend CI workflow |
| 3+ | planned | Quick Action, Conversational + docs, skills, Composer, Goal, … (see PLAN.md §11) |
