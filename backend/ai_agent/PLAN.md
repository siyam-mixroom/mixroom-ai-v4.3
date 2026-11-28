# Mixroom AI Agent Backend (V4) — Implementation Plan

> Historical design record. The current runtime and delivery decisions are in [ADR 0004](../../docs/engineering/adr/0004-unified-agent-runtime.md).

**Stack:** Python 3.12 · FastAPI · **LangGraph + LangChain** · Postgres (pgvector) · Redis · Docker Compose locally → AWS later
**Providers:** Claude (Anthropic), GPT (OpenAI), Gemini (Google), switchable per mode and per request via LangChain chat models
**Decisions already made:** **reuse Mixroom App API auth (user JWTs) and entitlements** · **replace `backend/llm_proxy` and the V3 planner transport; keep and wrap the V3 Flutter executor, command handlers, context builder, analysis and mixing engine** (see §0) · **reuse the GoalVector + rule engine + producer-trained ONNX mixing pipeline as the mixing tool** · **V4 owns AI usage limits in Postgres with the existing per-plan semantics plus a new `ai_goal_runs_daily`** · **Composer writes MIDI and places library samples** · **local Docker Compose first, AWS (ap-northeast-2) only after the local checklist passes** · music engine lives inside the DAW (Flutter + JUCE) · backend keeps only transient project state · docs retrieval from the existing user manual in milestone 4 · production-ready from day one · **no workflow engine**: Goal runs are short (seconds to a couple of minutes); LangGraph's Postgres checkpointer gives resumability · **framework over hand-rolled loops**: all three modes are LangGraph graphs

Validation of this plan against the repo: `VALIDATION.md` (2026-11-23).

---

## 0. Relationship to the existing repo

The new system replaces the *planning* side of the current AI stack (one-shot planner, Lambda proxy, no streaming, no multi-turn, no tracing) and keeps the *execution* side, which is well built. It lives in the same monorepo as a new service and ships behind a client flag until it fully supersedes V3.

| Existing code | Decision | Notes |
|---|---|---|
| `backend/app_api` (users, auth, entitlements, billing, cloud projects) | **Reuse as-is** | The new service verifies App API JWTs and reads entitlements; it never re-implements accounts. |
| `juce_audio_engine/` (JUCE engine, ~222 method-channel methods) | **Reuse; small additions** | Execution surface. Existing: offline `exportMix`, `analyzeAudioForPrompt` (estimated LUFS, true peak, spectral, stereo), `renderInstrumentClip`, meters. Backlog: true EBU R128 master meter, chord detection, beat/downbeat grid. |
| Flutter client (`lib/`) | **Reuse** | Screens, project model (`TimelineRow` / `AudioTrack` clips / `MidiNote`), project manager, cloud services, chat UI (`flutter_chat_ui`, `AiV3ClarificationOptions`). |
| `lib/ai/v3/ai_v3_transaction.dart`, `EditorUndoManager.captureActions` + `CompoundUndoAction`, the per-command handlers behind `_applyAssistantActions`, `AiV3CoreContextBuilder`, `ProjectStateBuilder`, `AiV3LibraryIndex` | **Keep and wrap** | This is the executor: prepare → apply (captured) → verify → readback → commit one undo entry, rollback on failure; typed commands with stable IDs; snapshot with `state_digest`, instrument catalog incl. `playable_pitch_ranges`, analysis stats. `lib/ai_agent/` adds the WebSocket session and manifest and calls these through a thin `EditorCommandFacade`. |
| `lib/ai/local_mixing_model.dart`, `magnitude_predictor*.dart`, `ai_v3_mix_materializer.dart`, `one_button_mix_profiles.dart`, `goal_vector.dart` | **Keep as the mixing engine** | GoalVector → rule-based `MixAction`s → producer-trained ONNX keep/drop/scale → transaction. V4 exposes it as the `mix.apply_goal` tool (§3.5, §3.12). |
| `lib/ai/basic_pitch_transcriber.dart`, `spleeter_stem_separator.dart`, `instrument_classifier.dart` (YAMNet), `tempo_detection.dart`, key estimation in `project_state_builder.dart` | **Keep** | Analysis capabilities used by improve-existing flows and the library index (§3.13). |
| `lib/ai/v3/ai_v3_planner_service.dart`, `cloud_llm_service.dart`, `chat_pipeline.dart` request logic, V3 contract client, `ai_chat_connection.dart` | **Retire** | Replaced by the WebSocket session in `lib/ai_agent/session/`. Keep V3's idempotency-key, 202-polling and foreground-replay *ideas* for the mobile resume path. |
| `backend/llm_proxy` | **Retire** | Replaced by `backend/ai_agent`. Keep deployed for released clients on `/v1/llm/*` until they are retired. Port: `auth.py` (JWT verify), `ai_limits` semantics, the `mix_resolve` ONNX service (§3.12), `v3_contract_assets` rules worth keeping (§3.11 shared skills). |
| `backend/training/` (mix-refinement model training from producer captures) | **Keep** | Goal-mode mix outcomes with feedback feed the same pipeline. |
| `tool/ai_v3_eval/v3_capabilities.yaml`, `llm_proxy/src/common/v3_contract_assets/v3_contract_metadata.json` (55 command types), `tools/live_chatbar_prompts.json` (123 prompts), `test/fixtures/ai_v3_state_contract_cases.json` | **Reuse** | Seed for the V4 command catalog (§4) and the eval sets (§10). |
| `docs/MIXROOM_DAW_USER_MANUAL_EN.md` / `_KO.md` (29 sections), `docs/engineering/*` | **Reuse as retrieval corpus** | Conversational knowledge base from milestone 4; FAQ seeded from manual sections 21–27 (AI chat). |
| `docs/engineering/ai_v3_adaptive_planner.md` §MusicSpecV3 / `GeneratedMusicBundleV3` (designed, never implemented) | **Adopt as the Composer's lineage** | §3.8's brief/spec follow its fields; ADR 0003 cites it. |
| `docs/engineering/adr/0002-ai-v3-architecture.md` | **Supersede** | Write `0003-ai-v4-agent-architecture.md`. It must explicitly reverse, with reasons, the adaptive planner's stated non-goals: "LangGraph orchestration", "open-ended tool loop", "automatic per-request model routing", "direct GPT mutation tools". Reasons: users unsatisfied with one-shot V3; need multi-turn clarification, live progress, specialist delegation, and provider choice. Until accepted, V4 is "experimental" in the repo. |
| `tool/check_ai_ip_boundary.dart` | **Keep enforcing** | V4 satisfies it: prompts, tool schemas, model names and provider keys exist only in `backend/ai_agent`. Extend its path list to `backend/ai_agent/` and `lib/ai_agent/`. |

What V4 keeps from V3 (right the first time): stable IDs rather than names as targets, typed per-operation commands, deterministic risk classification by the client, one undo entry per AI action, receipts from verified readback, "never invent IDs", "reply in the language of the request", "clarify only when it changes the result, one question with distinct options", "imitate style traits, never a protected work", composition within `playable_pitch_ranges`.

What V4 changes: the backend runs the agent loop and may execute several tool calls per turn with live feedback; multi-turn clarification and multi-phase Goal runs are first-class; a specialist Composer agent; model routing per role; streaming; conversation history server-side; tracing and evals.

**Pinned framework versions (check latest before starting):** `langgraph` ≥ 1.0, `langchain-core` ≥ 1.0, `langchain-anthropic`, `langchain-openai`, `langchain-google-genai`, `langgraph-checkpoint-postgres`.

---

## 1. What the backend is responsible for

The backend is the brain; the DAW is the hands. The backend never touches audio or MIDI generation directly. It:

1. Keeps a persistent connection to each DAW client and relays **commands** (do this) and **queries** (tell me this) to it.
2. Runs one LangGraph graph per mode: **Conversational**, **Quick Action**, **Goal**.
3. Abstracts the AI providers through LangChain chat models so any graph can run on Claude, GPT, or Gemini by changing a registry entry.
4. Makes Goal-mode runs resumable across worker restarts, deploys, and mobile app suspension through LangGraph's Postgres checkpointer and `interrupt()`.
5. Enforces quotas, tracks cost, records traces, and feeds evals.

Everything the DAW can do is described by a **capability manifest** the client sends on connect (see §4). The backend builds the model's tool list from that manifest, so the AI can only ever call things the DAW on *that* device actually supports.

---

## 2. High-level architecture

```
┌──────────────────────┐  WebSocket (JSON frames)   ┌────────────────────┐      ┌──────────────┐
│ Mixroom Flutter app  │◄──────────────────────────►│  Gateway service   │─────►│ App API      │
│  lib/ai_agent/       │   Bearer: App API JWT      │  (ws + REST)       │ JWT  │ (existing)   │
│   ↕ method channel   │                            └─────────┬──────────┘ +    └──────────────┘
│  juce_audio_engine   │                                      │ entitlements
└──────────────────────┘                                      │ Redis pub/sub (route frames to the right replica)
                                                      │
                                                      │ Redis streams (job queues)
                              ┌───────────────────────┴───────────────────────────────────┐
                              ▼                                                           ▼
                   ┌───────────────────────────┐                                  ┌──────────────┐
                   │ Agent workers (one type)  │  N replicas                      │ Docs indexer │
                   │  LangGraph graphs:        │                                  │ (later)      │
                   │   conversation_graph      │                                  └──────┬───────┘
                   │   quick_action_graph      │                                         │
                   │   goal_graph              │                                         │
                   └─────────────┬─────────────┘                                         │
                                 ▼                                                       ▼
             ┌──────────────────┐     ┌───────────────┐     ┌──────────────┐     ┌─────────────────┐
             │ LangChain chat   │     │ Postgres      │     │ Redis        │     │ MinIO / S3      │
             │ models + model   │     │ + pgvector    │     │ cache/queues │     │ exports/previews│
             │ registry         │     │ + LangGraph   │     │ /sessions    │     │ /run artifacts  │
             │ (Claude/GPT/     │     │   checkpoints │     │              │     │                 │
             │  Gemini)         │     │               │     │              │     │                 │
             └──────────────────┘     └───────────────┘     └──────────────┘     └─────────────────┘
                       │
             ┌──────────────────┐
             │ Langfuse (OTel)  │  traces, cost, evals
             └──────────────────┘
```

Two deployable units, one codebase (a single Python package, two entrypoints):

| Unit | Runs | Scales on |
|---|---|---|
| `gateway` | FastAPI app: WebSocket endpoint, REST endpoints, App API JWT verification | open connections / CPU |
| `agent-worker` | All three modes, consuming from Redis streams and invoking the LangGraph graphs (§3.5) | queue depth (stream lag) |

Three Redis streams (`jobs:chat`, `jobs:quick`, `jobs:goal`) with separate consumer groups, so a burst of Goal runs cannot starve Quick Action latency. Workers can be given different stream weights, or split into two ECS services later, without code changes.

---

## 3. Service inventory

### 3.1 Gateway (FastAPI)

All endpoints require `Authorization: Bearer <App API access token>` (see §9). Base path `/v1/ai` so it can sit behind the same API domain as App API later.

**REST**
- `GET  /v1/ai/me/quota` → remaining budget per mode, derived from the user's entitlement tier
- `POST /v1/ai/runs/{run_id}/cancel`
- `GET  /v1/ai/runs/{run_id}` → status, step list, cost (for a "history" screen)
- `POST /v1/ai/feedback` → thumbs up/down + optional text, attached to a run
- `GET  /healthz`, `GET /readyz`

**WebSocket `/v1/ai/ws`** — one connection per open project in the editor. All three modes go over it. Frame types:

```
client → server
  hello            { access_token, app_version, platform, project_id, capability_manifest }
  project.snapshot { level: "summary"|"full", project }      (reply to a query, or pushed on change)
  user.message     { mode, text, attachments?, conversation_id }
  user.choice      { run_id, question_id, answer }           (Goal-mode clarifying answers / plan approval)
  command.result   { command_id | batch_id, ok, receipts | error, state_digest }
  query.result     { query_id, result | error }
  run.cancel       { run_id }

server → client
  session.ready    { session_id, limits }
  assistant.delta  { conversation_id, text }                 (streaming tokens)
  assistant.done   { conversation_id, message_id, usage }
  command.exec_batch { batch_id, run_id, transaction_id, commands: [ { command_id, name, args } ] }   (atomic on the client)
  command.exec     { command_id, run_id, transaction_id, name, args }                                 (batch of one)
  job.status       { job_id, command_id, progress, state }                                           (staged jobs: export, stems, audio→MIDI)
  query.exec       { query_id, name, args }
  ask.user         { run_id, question_id, type, prompt, options[] }
  run.status       { run_id, phase, progress, message }
  error            { code, message, retryable }
```

Because the gateway is stateless and replicated, a worker that needs to send `command.exec` / `command.exec_batch` to a client publishes to Redis channel `session:{session_id}`; whichever gateway replica holds the socket forwards it. Results come back the same way (`result:{command_id}`).

### 3.2 DAW Bridge (library used by all workers)

A thin async client that exposes the DAW as awaitable Python calls:

```python
result = await bridge.batch([("row.delete", {"row_id": 7}), ("project.set_tempo", {"bpm": 120})], transaction=phase_id, timeout=10)
snap   = await bridge.query("project.snapshot", {"profile": "essential"})
```

- Every batch and command carries a UUID. The client treats repeats of the same UUID as no-ops (idempotency), so retries are safe.
- **Transactions:** a batch is applied atomically on the client (capture → verify → readback → one undo entry, or rollback). Quick Action = one batch; Goal = one batch per phase, so one Cmd-Z reverts a phase and repeated Cmd-Z walks back the run.
- Single-command `bridge.command(...)` is a batch of one.
- Timeouts and "client disconnected" become typed exceptions the agent loop can reason about.

**Client side (`lib/ai_agent/`, Dart).** The counterpart wraps what V3 already has rather than rebuilding it:

- `EditorCommandFacade` exposes the existing per-command handlers (the ones behind `_applyAssistantActions` in `audio_editor.dart`) under the V3 command names, plus the few new commands (§4). Handlers keep their prepare / apply / undo / readback semantics.
- **Transactions, not single commands.** The facade executes a *batch* through the same steps as `AiV3LocalTransaction.run`: `EditorUndoManager.captureActions` → verify → observe/readback → commit one `CompoundUndoAction` (or roll back everything on failure). Quick Action sends its whole `CommandBatch` as one transaction. Goal mode opens one transaction per phase; the run is a stack of phase entries, and cancel rolls back the current phase and leaves earlier phases as separate undo entries.
- Engine calls address clips by list index while the model uses `clipId`; the facade keeps the mapping, as V3 does.
- Idempotency: every batch and command carries a UUID; the facade records applied UUIDs for the session and treats repeats as no-ops, so replay after a reconnect is safe (V3 had the same via `Idempotency-Key`).
- The facade also emits the capability manifest from the registered handlers, so the manifest cannot drift from what the client can run.
- Snapshots and analysis come from `AiV3CoreContextBuilder` (profiles essential / enriched / rich, `state_digest`) and `ProjectStateBuilder`; queries in the manifest map onto them.

### 3.3 Model layer (provider abstraction via LangChain)

LangChain's chat-model interface is the provider abstraction. Graphs never import `anthropic`, `openai`, or `google-genai`; they receive a `BaseChatModel` from the registry. All three providers speak the same `messages + tools → AIMessage(tool_calls)` contract, so the graph code is provider-agnostic.

**Model registry** (YAML/DB table, hot-reloadable; model IDs below are illustrative, pin the current ones when you build):

```yaml
roles:
  quick_action:  { primary: anthropic:claude-haiku-4-5, fallback: openai:gpt-5-mini }
  conversation:  { primary: anthropic:claude-sonnet-4-5, fallback: google_genai:gemini-2.5-flash }
  goal_planner:  { primary: anthropic:claude-opus-4-5,  fallback: openai:gpt-5 }
  goal_executor: { primary: anthropic:claude-sonnet-4-5, fallback: google_genai:gemini-2.5-pro }
  composer:      { primary: anthropic:claude-opus-4-5,  fallback: openai:gpt-5 }        # §3.8, musical quality matters most
  judge:         { primary: google_genai:gemini-2.5-pro }
embeddings:      { primary: openai:text-embedding-3-small }
```

`registry.model(role)` does:

```python
primary  = init_chat_model(cfg.primary,  **cfg.params)   # langchain.chat_models.init_chat_model
fallback = init_chat_model(cfg.fallback, **cfg.params)
return primary.with_retry(stop_after_attempt=3).with_fallbacks([fallback])
```

Graphs ask for a **role**, never a model name. Swap providers by editing the registry. Per-tenant overrides later (e.g. customers who allow only one vendor).

Provider-specific cost features, applied inside the registry so graphs stay neutral:
- **Anthropic prompt caching:** the registry wraps the system prompt and tool list with `cache_control` blocks when the resolved provider is Anthropic.
- **Gemini context caching:** same hook for the large static context (manifest + system prompt).
- **OpenAI:** automatic prompt caching needs no code, just stable prefixes (the Context Builder guarantees that ordering).

Usage, latency, provider, and USD are captured for every call by a LangChain callback handler and written to `llm_calls`; Langfuse's LangChain integration picks up the same callbacks for tracing.

> Why not LiteLLM: LangChain already ships maintained adapters for all three providers and plugs straight into LangGraph. Add LiteLLM only if you later need providers LangChain lacks.

### 3.4 Tool Registry

Converts the capability manifest into LangChain `StructuredTool`s (name, description, `args_schema` generated from the manifest's JSON Schema, and a coroutine that calls the DAW Bridge). Backend-only tools are ordinary `@tool` functions. Tool execution in graphs uses LangGraph's prebuilt `ToolNode`, which handles parallel tool calls and error-to-message conversion.

| Tool group | Source | Used by |
|---|---|---|
| `daw.command.*` | manifest commands using the V3 vocabulary: `row.*`, `clip.*`, `midi.*`, `effect.*`, `automation.*`, `group.*`, `sample.*`, `transport.*`, `project.set_tempo`, plus new `project.set_key`, `project.set_time_signature`, `project.export`, `midi.import_file`, hosted-plugin `effect.*` on desktop (§4) | Mode 2, Mode 3 |
| `daw.query.*` | manifest queries: `project.snapshot` (essential/enriched/rich), `rows.list`, `clips.list`, `instruments.catalog`, `effects.catalog`, `plugins.hosted` (desktop), `library.search`, `analysis.clip`, `analysis.master` (render → analyze), `analysis.key_tempo`, `analysis.roles` | all modes |
| `mix.apply_goal` | manifest command; the agent states mixing intent as a `GoalVector`; the client's rule engine + ONNX refinement produce and apply the concrete changes (§3.12) | Mode 2, Mode 3 |
| `daw.music.*` | client-side renderers (render_chords, render_drums, render_bass, render_melody, humanize) and `sample.place` for sample-based parts | Composer agent only |
| `compose` | backend; invokes the Composer subgraph (§3.8) with a `CompositionBrief` | Mode 2 (creative requests), Mode 3 |
| `pattern.search` | pgvector over the curated pattern library (§3.8) | Composer agent only |
| `instrument.catalog` | the device's 36 built-in + 21 SFZ instruments with tags and `playable_pitch_ranges` (from the manifest) | Composer agent only |
| `user.preferences` | backend; read/write long-term taste memory (§3.11) | Mode 3, Composer |
| `docs.search` | pgvector over the user manual and selected engineering docs (milestone 4) | Mode 1 |
| `ask_user` | backend; calls LangGraph `interrupt()` and sends `ask.user` | Mode 3 |
| `propose_plan` | backend; `interrupt()` with the song plan for approval | Mode 3 |

Tool descriptions are the single biggest lever on agent accuracy. Keep them in the manifest (owned by `lib/ai_agent/facade/`, starting from the V3 descriptions) and write evals against them (§10).

### 3.5 Mode graphs (LangGraph)

All three modes are compiled `StateGraph`s. Shared conventions:

- **Checkpointer:** `AsyncPostgresSaver` (from `langgraph-checkpoint-postgres`) on the main RDS instance. `thread_id` = `conversation_id` for Mode 1, `run_id` for Modes 2 and 3.
- **State** is a `TypedDict` with `messages` (using `add_messages` reducer) plus mode-specific fields. Runtime objects that must not be serialized (the DAW bridge, the model registry) are passed through `config["configurable"]`, not state.
- **Streaming:** graphs are invoked with `astream_events`; the worker forwards `on_chat_model_stream` tokens as `assistant.delta` frames and node transitions as `run.status` frames.
- **Tool execution:** prebuilt `ToolNode`; the DAW tools call the bridge, which does the Redis round trip to the device.

**Mode 1 — Conversational** (`conversation_graph`)

```
START → build_context → agent ──(tool_calls?)──► tools → agent
                           └──(no tools)──────► END
```
- `build_context`: loads the compact project snapshot and recent history, trims to the role's token budget (`trim_messages`), writes a rolling summary into state when it overflows.
- `agent`: `registry.model("conversation").bind_tools([docs_search, *daw_query_tools])`.
- Grounding rule in the system prompt: *"Only claim a feature exists if it appears in the capability manifest or a docs.search result. Otherwise say it is not available."*
- The Postgres checkpointer stores the thread, so conversation history persists per `conversation_id` with no extra tables.
- Until ingestion runs, `docs_search` returns the relevant slice of the capability manifest; later it switches to pgvector with no change to the graph.

**Mode 2 — Quick Action** (`quick_action_graph`)

```
START → plan_commands → needs_confirmation? ──yes──► interrupt(confirm) → execute → END
                                             └──no──► execute → END
```
- `plan_commands`: one call to `registry.model("quick_action").with_structured_output(CommandBatch)` with a compact snapshot (track names, indices, BPM, key, selection) + command schemas. `CommandBatch = { commands: [...], reason: str }`.
- A command in the batch may be `compose(brief)`. Mechanical requests ("transpose clip up a fifth", "delete track 2") become plain commands; creative ones ("add a lo-fi drum loop here", "write a bassline under these chords") become one `compose` call, which runs the Composer subgraph (§3.8) and inserts the result. This is the only place Quick Action spends more than one model call, and the UI shows a progress state for it.
- `needs_confirmation` is computed from the manifest (`destructive: true` on any command), not by the model.
- `execute`: sends the whole batch as **one transaction** (`command.exec_batch`); the client prepares every command against the current `state_digest`, applies them captured, verifies, reads back, and commits one undo entry, or rolls back all and reports which command failed. This keeps V3's "no partial mutation" guarantee.
- Subjective mix requests ("make the vocal warmer") become one `mix.apply_goal` command; explicit ones ("vocal up 2 dB") become direct `row.adjust_gain_db` etc.
- Target latency: < 1.5 s end-to-end (excluding `compose`). Haiku-class model, prompt caching on the tool list. **If the ws → Redis stream → worker → ws path breaks this target, run Quick Action inline in the gateway process** (same graph code, no queue); the queue stays for Goal.

**Mode 3 — Goal** (`goal_graph`)

```
START → load_context → clarify ⇄ interrupt(ask_user)   (loop until enough info, max N questions)
      → feasibility → build_plan → interrupt(approve_plan)
      → [approved]  → setup → composition → arrangement → mix ⇄ (analyze, ≤ 3 iterations) → master → review → finalize → END
      → [edited]    → build_plan (with edits)
      → [rejected]  → finalize (nothing built)
```

- **Each execution node** (setup, composition, arrangement, mix, master) is a **subgraph** built with `create_react_agent(registry.model("goal_executor"), tools=phase_tools, ...)` and a phase-specific system prompt, so each phase is a bounded agent loop over only the tools it needs. Target < 30 s per phase. Each phase's commands are committed as one client transaction (one undo entry per phase).
- **Mix phase = measure → intent → engine → measure.** The agent reads `analysis.clip` per row (the ~40 stats `ProjectStateBuilder` already computes: loudness, spectral, masking/overlap) and the `genre_profiles` targets, then emits `mix.apply_goal` with a `GoalVector` (intents such as `eq:mud_cut`, `compressor`, `reverb`, `balance`, with targets, intensity and a profile from `OneButtonMixProfiles`). The client's rule engine materializes concrete actions and the producer-trained ONNX models keep/drop/scale them (§3.12). The agent re-measures and iterates ≤ 3 times. Direct mixer commands are used only for explicit numeric requests.
- **Master phase uses render-and-analyze.** `analysis.master` has the client `exportMix` a short preview offline and run `analyzeAudioForPrompt` on it (estimated integrated LUFS, true peak, spectral slope, stereo width). The agent compares against genre targets, applies master-bus goals/effects, and re-renders ≤ 2 times. The preview file is uploaded to object storage so the `review` node can optionally pass it to an audio-capable judge model. (True EBU R128 metering is an engine backlog item; this path works today.)
- **Reference track.** If the user supplies a reference file, `analysis.clip` on it yields loudness/spectral/width targets that override the genre defaults, using `GoalVector`'s existing reference mode.
- **The composition phase delegates to the Composer agent (§3.8).** It walks the song plan and issues one `compose(brief)` per (section, track role), in dependency order: drums → bass → chords/pad → melody/lead → extras, so each brief can include what is already on the other tracks. Independent briefs (e.g. drums for verse and chorus) run in parallel via LangGraph's `Send` fan-out, bounded by a concurrency limit.
- **Waiting for the user is `interrupt()`.** `ask_user` and `approve_plan` nodes call `interrupt(payload)`. LangGraph persists the checkpoint and the graph run returns; the worker sends the `ask.user` frame and is free for other jobs. When the answer arrives on the WebSocket, the gateway pushes `{run_id, answer}` onto `jobs:goal`; the next worker resumes with `graph.ainvoke(Command(resume=answer), config={"thread_id": run_id})`. A suspended phone just leaves the thread paused. Runs idle > 24 h are marked `abandoned` by a small sweeper that reads `runs`.
- **Crash recovery.** Every node completion is checkpointed. If a worker dies mid-node, the job's Redis stream message is unacknowledged, gets reclaimed, and the next worker re-invokes the graph: LangGraph replays from the last checkpoint (restarting the interrupted node). Because every DAW command carries a UUID the DAW ignores on repeat, replaying is safe.
- **Cancellation:** gateway sets `runs.status = cancelled`; a pre-node hook checks it and routes to `finalize`.
- **Existing project / "improve" / "convert to style X"** is the same graph with a richer `load_context`: `analysis.key_tempo` (chroma key estimation + onset-based tempo detection), `analysis.roles` (YAMNet: vocals/drums/bass/guitar/synth), per-row stats, and section detection. Where the project is audio, the plan may use existing capabilities to get symbolic material: `clip.separate_stems` (Spleeter vocals/accompaniment) and `clip.convert_to_midi` (Basic Pitch) so the Composer can re-harmonize or re-arrange. `build_plan` produces a **diff plan** ("what I will change"). Execution targets a project copy (`project.duplicate`) so the user can A/B. Chord detection and a beat/downbeat grid are engine backlog items that will improve style conversion.
- **Budget guard:** the callback handler accumulates USD per thread; a conditional edge after each phase routes to `finalize` when the per-run ceiling is exceeded.
- **Later, if runs grow long:** LangGraph Platform or Temporal can host the same graph; the node structure does not change.

### 3.6 Context Builder

Shared by all graphs (used inside their `build_context` nodes). Produces the prompt from: role system prompt, capability manifest (cached block), project snapshot at the right level, conversation/run memory. Enforces a token budget per role using `langchain_core.messages.trim_messages` and summarizes history when it overflows. Place the stable, large parts first (system prompt, tools, manifest) so provider caching hits.

### 3.7 Docs Indexer (milestone 4)

- A CLI (`python -m ai_agent.docs.ingest docs/`) ingests `docs/MIXROOM_DAW_USER_MANUAL_EN.md` and `_KO.md` first (29 sections, screenshots referenced by path), then selected `docs/engineering/` topics; chunks by section heading, embeds (embedding model is also behind the registry), stores in `doc_chunks` (pgvector, HNSW index). Run it in CI on docs changes. A Japanese manual does not exist yet; the Conversational agent answers in Japanese from the English chunks until one is written.
- Not everything in `docs/engineering/` is user-facing. Tag chunks by audience (`user`, `engineering`) from their path and have Conversational mode search `user` first; engineering chunks are useful for "how does X work" questions but must not leak internal roadmap or legal drafts, so keep an exclude list (`docs/engineering/evidence/`, `docs/engineering/adr/`, legal docs).
- Versioned by `app_version` range so docs for an old app version don't describe features a device doesn't have.
- Until ingestion runs, `docs.search` is a stub over the manifest as noted above.

### 3.8 Composer agent (text → music specialist)

A dedicated subgraph whose only job is writing good music for Mixroom's instruments and sample library. The main agents decide *what the user wants*; the Composer decides *what to play*; the app's music engine decides *the exact MIDI events or sample placements*. Keeping these three apart is what makes the output both musical and correct.

**Lineage.** This is the implementation of the `MusicSpecV3` / `GeneratedMusicBundleV3` design in `docs/engineering/ai_v3_adaptive_planner.md` (never built): the model owns style, mood, sections, harmony, groove and relationships to existing material and never emits raw note arrays by default; a provider realizes bounded events; candidate providers were "GPT compact pattern + deterministic expansion", "curated pattern provider", and a hybrid. The Composer uses all three: the model writes the compact spec, the pattern library supplies curated material, and the client renderer expands deterministically.

**Why a separate agent, and why it does not write raw notes.** A prompted model drifts out of time and key when asked for hundreds of note events, and it burns tokens doing so. Models like MIDI-LLM avoid this only because they were *trained* on MIDI tokens. So the Composer writes music in a compact notation the engine renders deterministically. That keeps the output always in key and in time, cheap, editable, and testable, while the musical choices still come from a model with real musical knowledge.

**Contract**

```
CompositionBrief (main agent → composer)            fields follow MusicSpecV3 naming
  project_digest: state_digest the brief was built against
  project:      { key, scale, meter, tempo_bpm }
  target:       { row_id | new_row: { name, instrument_hint }, start_beat, length_bars (8–16) }
  role:         drums | bass | chords | pad | melody | lead | arp | fx | samples
  style_tags:   [≤8]   mood_tags: [≤8]   energy: 0-1   density: low|med|high
  harmony:      { harmonic_rhythm, chords | degrees }   (given when another part already defines it)
  groove:       { swing, syncopation, humanization } (given when drums already exist)
  relationships:[ { row_id | clip_id, relation: "follow"|"complement"|"avoid_range" } ]
  constraints:  { range?: [lo, hi], avoid_notes?: [...], max_notes: 512 }
  user_text:    original wording, verbatim (for nuance the fields cannot carry)
  seed:         optional, for reproducible regeneration

CompositionSpec (composer → engine)                 realized by the client into a GeneratedMusicBundle
  instrument:   { id (mixroom.* | sfz.*), preset?, reason }   or for role=samples: { library_asset_ids[], placement }
  notation:     role-specific compact form, e.g.
                  chords:  "| Am . . . | F . . . | C . . . | G . . . |"  + voicing: pad|piano|stab, inversion policy
                  drums:   16-step grid per lane: { kick: "x...x...x...x...", snare: "....x.......x...", hat: "x.x.x.x.x.x.x.x." }, fills: [...]
                  bass:    ABC-like string with chord-relative degrees
                  melody:  ABC-like string in the project key
                  samples: [ { asset_id, start_beat, length_beats, gain_db, tempo_follow } ]
  performance:  { swing: 0-1, velocity: soft|med|hard, humanize: 0-1, articulation hints }
  summary:      one sentence for the main agent and the user
  seed:         echoed
```

Both schemas live in `backend/ai_agent/contracts/` and are mirrored in Dart; the engine validates a spec before rendering and rejects anything out of range instead of guessing. Units are **beats** (matching `MidiNote.startBeat` / `lengthBeats`, velocity 0–1); parts longer than 512 notes are inserted as several `midi.append_notes` calls.

**Graph**

```
composer_graph(brief)
  START → load_skills → retrieve_patterns → write_spec → validate ──ok──► render_and_insert → END
                                                            └─fail (≤2)──► write_spec (with validator errors)
```

- `load_skills`: picks 1–3 skill modules by `role` and `style.genre` (see below) and adds them to the system prompt.
- `retrieve_patterns`: `pattern.search(role, genre, tempo, energy, k=5)` over the pattern library; results go into context as examples to adapt, never to copy verbatim.
- `write_spec`: `registry.model("composer").with_structured_output(CompositionSpec)`, with `instrument.catalog` available as a tool so instrument choice is grounded in the device's manifest.
- `validate`: deterministic checks on the backend before anything hits the app: notes in key (or deliberate chromaticism flagged), bar count matches the brief, density within constraint, instrument exists on the device, every pitch inside the instrument's `playable_pitch_ranges`, note count ≤ 512 per chunk, sample assets exist in the library index.
- `render_and_insert`: calls `daw.music.render_<role>(spec)` on the client, which converts notation → `MidiNote`s (voicing, beat timing, humanization from the seed) and inserts them via `midi.create_clip` / `midi.append_notes`, or places samples via `sample.place`, inside the current phase transaction, then reads back.
- **Candidates (optional, Goal mode):** for melody/lead roles the brief can request `n_candidates: 2–3` with different seeds; `validate` scores them (in-key ratio, density match, range, groove match to existing drums) and either picks the best or returns all for the user to audition via `renderInstrumentClip` previews. "Again, but busier" re-runs with the same seed family and a changed density.

**Samples role.** For drums, percussion, textures and FX the Composer may choose library material instead of MIDI: it calls `library.search(role, bpm_range, tags)` over `AiV3LibraryIndex` (bundled packs, project audio, user samples) and emits a `samples` spec; the client places them with `sample.place` (tempo-follow on). Role tagging of the library should move from filename guessing to the YAMNet classifier (`InstrumentClassifier`) during indexing.

Target: one model call per brief, 3–8 s. The subgraph has its own checkpoint namespace so a crash mid-composition resumes at the right section.

**Knowledge sources (all editable without retraining)**

| Source | What it is | Where |
|---|---|---|
| **Skills** | Short Markdown prompt modules per genre or task: typical tempo ranges, drum feel, chord vocabulary, arrangement habits, what to avoid. Written and improved by musicians on the team. | `backend/ai_agent/ai_agent/composer/skills/*.md`, versioned in git |
| **Pattern library** | Curated MIDI patterns (drum grooves, basslines, chord voicings, melodic motifs, arps) stored in the same compact notation, tagged by genre, role, tempo range, energy, meter, with a text description for embedding. Only content Mixroom owns, has licensed, or is public domain. | Postgres `patterns` (pgvector), ingested by `python -m ai_agent.composer.ingest_patterns` from MIDI files + a tags CSV |
| **Instrument catalog** | The device's instruments and presets with musical tags ("warm pad", "punchy 808", "bright pluck"), derived from the manifest plus a backend tag table. | manifest + `instrument_tags` table |
| **Music-theory helpers** | Chord parsing, scale membership, voice-leading, used by the validator and the engine. | `ai_agent/composer/theory.py` (backend) and `lib/ai_agent/music/theory.dart` (client); one shared test fixture keeps them in agreement |

**Future renderers.** The spec → notes step is the slot for a neural generator later (a fine-tuned MIDI model such as a MIDI-LLM-style Llama, hosted on a GPU service). It would be another renderer behind the same `CompositionSpec`, with the engine post-processing its output (quantize to tempo, transpose to key, trim to bars, map instruments). Nothing above the Composer changes. The pattern library and accepted Composer outputs (with user feedback) are the training data for it, so log them from day one with user consent.

**Evals (see §10).** Automatic: in-key ratio, bar-count match, density, range, instrument validity, and spec-validator pass rate, run per provider in CI. Human: blind listening sessions comparing Composer output across skills versions and models, scored on a fixed rubric. Track "accepted without edits" from real usage as the production metric.

### 3.9 Quota & Cost service

V4 **owns** AI usage limits, in Postgres, and keeps the semantics users and admins already know from `llm_proxy/src/config/ai_limits.ts` and `app_api/plan_catalog.py`.

- **Limits per plan** (initial values, tune later): existing `ai_prompts_daily` / `ai_prompts_weekly` (free 100/400, starter 400/1,500, producer & studio 1,000/4,000, education 400/1,500, enterprise custom) and a **new `ai_goal_runs_daily`** (free 3, starter 10, producer 30, studio 30, education 10, enterprise custom) plus a USD ceiling per Goal run by tier. Conversational and Quick Action turns cost 1 prompt; a Goal run costs 1 goal run (its internal model calls are not prompts). The unused `ai_model_tier` field maps to which models a plan may use (standard → Haiku/Flash class for Modes 1–2; advanced → Sonnet/Opus for Goal and Composer).
- **Enforcement:** atomic reserve → finalize/release around each turn or run (same pattern as `AiUsageRepository`), counters in Postgres with Redis caching, lazy UTC day/week reset. Per-user overrides and the admin **prompt bank** (`grant-prompts`) are honoured.
- **Admin controls:** port the three existing admin surfaces to V4 endpoints (`/v1/ai/admin/limits`, `/v1/ai/admin/users/{id}/grant`, `/v1/ai/admin/runtime` for per-role model/prompt overrides) and repoint `admin_site/` to them in the cutover milestone. Editor rights stay an email allowlist as today.
- **Coexistence:** while old clients still use `llm_proxy`, its DynamoDB counters stay separate; a user on both could briefly get double allowance. Accepted; the old route is retired in milestone 12.
- **Status endpoint:** `GET /v1/ai/me/quota` returns `{daily, weekly, goal_runs, can_submit, blocked_by, extra_prompts_remaining}`, compatible in spirit with `/v1/llm/limits` so the client UI needs minimal change.
- Cost computed from the model registry price table at call time; stored on every `llm_call` row; per-run totals on `runs`.

### 3.10 Observability

- Langfuse's `CallbackHandler` attached to every graph invocation captures nodes, model calls, tool calls, tokens, and cost automatically. (LangSmith is the drop-in alternative if you prefer LangChain's own tool.)
- OpenTelemetry on FastAPI and workers for infra metrics, exported to CloudWatch/Grafana.
- Every run has a trace keyed by `run_id`; every DAW command is a span with args and result.
- Structured JSON logs with `user_id`, `run_id`, `mode`, `model`.

### 3.11 Skills and knowledge bases per agent

Every agent gets the same two mechanisms the Composer uses: **skills** (short Markdown modules in git, selected per request and prepended to the system prompt) and **knowledge** (tables in Postgres, some with pgvector retrieval). Skills are editable by non-engineers; every change runs the evals in CI.

```
ai_agent/skills/
  loader.py            select(agent, context) → [SkillModule]; selection by tags in each file's front-matter
  conversation/        howto.md, tutor.md, platform_differences.md, troubleshooting.md
  quick_action/        rows.md, clips.md, midi_editing.md, mixer.md, automation.md, export.md, units.md, references.md, confirmation.md
  goal/                clarify.md, feasibility.md, arrangement/<genre>.md, mix_procedure.md, master_procedure.md, improve_existing.md, reference_track.md
  composer/            <genre>.md, <role>.md   (as in §3.8)
  shared/              daw_identity.md, grounding_rules.md, safety.md, language.md, v3_rules.md
```

`shared/v3_rules.md` carries over the proven rules from `v3_instructions.txt`: never invent IDs; reply in the language of the user's request (en/ko/ja), not of the context; clarify only when ambiguity changes the result, one question with distinct options; imitate style traits, never a protected work; compose within `playable_pitch_ranges`; success messages come from receipts.

| Agent | Knowledge (retrieval / tables) | Skills (prompt modules) |
|---|---|---|
| **Conversational** | user manual EN/KO (`doc_chunks`, §3.7); capability manifest; instrument catalog (57 built-in/SFZ on every platform) and hosted plugins (desktop only); live project snapshot; **FAQ & troubleshooting bank** (`faq_entries`, pgvector; seeded from manual sections 21–27, support tickets and existing feedback/comment data, curated by support staff) | how-to answering using real UI names and steps; music-production tutor for concept questions; per-platform differences (AU/VST3 on macOS, VST3 on Windows, no hosting on iOS/Android); troubleshooting flow (ask for symptom → check known issues → steps) |
| **Quick Action** | capability manifest with rich command descriptions; live snapshot; **examples bank** (`action_examples`, pgvector): a few hundred request → command-batch pairs seeded from `tools/live_chatbar_prompts.json` (123 categorized prompts) and `test/fixtures/ai_v3_state_contract_cases.json`, the 5 most similar retrieved as few-shot examples per request (this bank doubles as the eval set) | per-domain cookbooks (rows, clips, MIDI editing, mixer incl. when to use `mix.apply_goal` vs direct commands, automation, export); unit conversion rules (dB/percent/beats/BPM); reference resolution ("the second row", "this clip" = selection); confirmation policy |
| **Goal** | **genre profiles** (`genre_profiles` table: structure templates, section lengths, tempo ranges, instrumentation, mix targets such as LUFS / low-end balance / width; shared with the Composer so both agree on what a genre means); `OneButtonMixProfiles` (Mixroom Producer, Warm & Spacious, Punchy & Energetic) as taste presets; instrument catalog; song-plan and diff-plan schemas; analysis results from the device; **user preferences** (`user_preferences`: favourite genres, instruments, default mix profile, language, past accepted plans summary) | clarification (which questions for which request type, phrased as tappable options); feasibility rules; arrangement per genre; mix procedure (measure → `GoalVector` intent → engine → re-measure); master procedure (render → analyze → adjust); improve-existing (analysis, stems/audio-to-MIDI when needed → diff plan → A/B copy); reference-track matching |
| **Composer** | pattern library, instrument tags, library index (samples), genre profiles, user preferences (§3.8) | genre and role modules (§3.8) |
| **Shared** | capability manifest, instrument catalog, genre profiles | `daw_identity.md` (who the assistant is, tone), `grounding_rules.md` (only claim features in the manifest/docs), `safety.md` (destructive actions, copyright: imitate style, not melodies), `language.md` (en/ko/ja; answer in the request's language), `v3_rules.md` |

Selection rules: `loader.select` reads front-matter tags (`agent`, `genre`, `role`, `platform`, `language`) and picks modules matching the request context, capped by a token budget per agent. Skills are placed in the stable prefix of the prompt so provider caching still hits.

New tables: `faq_entries` (question, answer, tags, embedding, app_version range), `action_examples` (request, snapshot_summary, commands JSONB, embedding, source: curated|accepted_run), `genre_profiles` (genre, structure_templates JSONB, tempo_min/max, instrumentation JSONB, mix_targets JSONB), `user_preferences` (user_id, genres[], instruments[], mix_profile, language, notes JSONB, updated_at; written from accepted runs and explicit user statements, readable and clearable by the user). Accepted real runs (after user feedback) feed `action_examples` and the Composer's `compositions`, with consent and review, so the knowledge grows from usage.

### 3.12 Mixing engine (reused from V3)

Mixing is not done by the model setting faders. The pipeline that already exists on the client is the mixing tool, exposed as the `mix.apply_goal` command:

```
agent intent (GoalVector) → LocalMixingModel (rules: goal + ProjectState analysis → MixActions)
                          → MixingMagnitudePredictor.refine (ONNX: apply-classifier + magnitude-regressor, trained on producer sessions)
                          → scope/capability checks → phase transaction → readback
```

- `GoalVector` (`lib/models/goal_vector.dart`): intents of kind gain / pan / eq / reverb / delay / compressor / limiter / clipper / deesser / distortion / balance, direction, descriptor (`mud_cut`, `air_boost`, …), target rows, intensity, execution profile, audibility, optional reference. The agent fills this from analysis + genre targets + user wording; it is far easier for a model to get right than raw parameter values.
- The ONNX refinement runs on-device (`OnnxMixingMagnitudePredictor`) or remotely. The remote endpoint moves from `llm_proxy` `/v1/mix/resolve` to `backend/ai_agent` `/v1/ai/mix/resolve` (same `mix_refine_v1` contract, `onnxruntime` in the worker image) so `llm_proxy` can be retired; models still ship via the existing CloudFront manifest.
- Only parameters the UI exposes can change; built-in effects only for now (hosted plugins on desktop are an addition in §4).
- Every Goal-mode mix with user feedback is captured in the existing producer-capture format and feeds `backend/training/` (`train_human_refinement.py`) so the refinement models improve from V4 usage. Promotion still requires blind listening.
- Direct mixer commands (`row.set_gain_db`, `effect.ensure_configured`, …) remain for explicit numeric requests and for the agent to correct a specific measured problem the goal pipeline did not address.

### 3.13 Analysis capabilities (existing, exposed as queries)

| Query | Backed by | Notes |
|---|---|---|
| `analysis.clip(clip_id)` | `analyzeAudioForPrompt` via `ProjectStateBuilder` | est. integrated/short-term LUFS, LRA, true peak, clip ratio, spectral centroid/flatness/rolloff/slope/flux, band energies, phase corr, side ratio, onset rate, noise floor; 16 kHz mono estimate, not EBU R128 |
| `analysis.master(bars)` | `exportMix` (offline, progress-polled) → `analyzeAudioForPrompt` | the measurement step for mastering; preview uploaded for the judge |
| `analysis.key_tempo` | chroma key estimation (`_estimateProjectKey`), `MixroomTempoDetection` | with confidence; chord detection and beat grid are engine backlog |
| `analysis.roles` | `InstrumentClassifier` (YAMNet) | vocals/drums/bass/guitar/synth/other per clip; also improves `library.search` tags |
| `analysis.overlap` | `ProjectStateBuilder` overlap / overlap-ratio matrices | masking between rows, used by the mix phase |
| `clip.convert_to_midi`, `clip.separate_stems` | Basic Pitch, Spleeter (commands, not queries) | give the Composer symbolic material from audio in improve-existing flows; both are slow and run as staged jobs with progress |

---

## 4. Capability manifest (contract between `backend/ai_agent` and `lib/ai_agent`)

The Flutter client sends this on `hello`. It is the source of truth for what the agent can do on this device.

**Command catalog = the V3 vocabulary plus a few additions.** Start from the 55 typed command types in `llm_proxy/src/common/v3_contract_metadata.json` and their strict argument schemas in `v3_submit_plan_tool.json` (`automation.*`, `clip.*` (19), `effect.ensure_configured|remove|set_bypassed`, `group.*`, `midi.create_clip|append_notes|replace_notes|chop_notes|transpose`, `mix.apply_goal`, `project.set_tempo|set_tempo_from_clip`, `row.*` (14), `sample.place|replace`, `transport.*`), cross-checked against `v3_capabilities.yaml` per-operation status (drop `broken` / `unreachable`). Add:

| New command | Backed by | Why |
|---|---|---|
| `project.export` | engine `exportMix` (+ `getExportProgress`) | "export the project" was a headline request; staged job with progress |
| `project.set_key`, `project.set_time_signature` | `_ProjectKeyChangeAction`, time-signature state | Goal mode needs them; undo action for key exists |
| `midi.import_file` | new Dart MIDI parser (or JUCE `MidiFile` via a bridge method) | pattern library import, user MIDI files |
| `effect.*` for hosted plugins (desktop) | `insertEffect` with plugin ids from `scanPlugins`, `getPluginParameters` | today AI covers the 17 built-in effects only |
| `row.set_instrument` already exists | — | Composer uses it for new rows |

Naming stays `domain.verb`, targets are stable IDs (`row_id`, `clip_id`, `effect_instance_id`), new resources are referenced by the producing command's output (`v3_submit_plan_tool_resource_refs.json` shows the pattern).

```json
{
  "schema_version": "1.0",
  "app_version": "2.3.0",
  "platform": "ios",
  "commands": [
    {
      "name": "project.set_tempo",
      "description": "Set the project tempo in beats per minute.",
      "params": { "type": "object", "properties": { "bpm": { "type": "number", "minimum": 20, "maximum": 400 } }, "required": ["bpm"] },
      "destructive": false,
      "execution": "transactional"
    },
    {
      "name": "row.delete",
      "description": "Delete a row by its stable row_id.",
      "params": { "...": "..." },
      "destructive": true,
      "execution": "transactional"
    },
    { "name": "clip.separate_stems", "destructive": false, "execution": "staged_job" },
    { "name": "mix.apply_goal", "params": { "$ref": "GoalVector" }, "destructive": false, "execution": "transactional" }
  ],
  "queries": [
    { "name": "project.snapshot", "params": { "profile": "essential|enriched|rich" }, "returns": "CoreContextV3" },
    { "name": "analysis.clip", "params": { "clip_id": "string" }, "returns": "ClipAnalysis" },
    { "name": "analysis.master", "params": { "bars?": "number" }, "returns": "MasterAnalysis" },
    { "name": "library.search", "params": { "role?": "string", "bpm_min?": "number", "bpm_max?": "number", "tags?": ["string"], "limit": "number" }, "returns": "[LibraryAsset]" }
  ],
  "music_engine": { "renderers": ["chords", "drums", "bass", "melody", "arp", "pad", "samples"] },
  "instruments": [ { "id": "mixroom.analog_poly | sfz.vsco_strings | ...", "name": "...", "kind": "builtin|sfz", "categories": ["synth"], "playable_pitch_ranges": [[36, 96]] } ],
  "effects":     [ { "id": "...", "kind": "builtin|au|vst3", "parameters": [ ... ] } ],
  "limits": { "max_rows": 64, "max_notes_per_command": 512, "max_project_minutes": 20 }
}
```

Hosted (`au`/`vst3`) effects appear only on macOS/Windows manifests; iOS and Android manifests contain built-ins only.

The backend validates it against a JSON Schema, hashes it, and caches the derived `StructuredTool`s by hash so identical manifests (same app version, same plugins) are converted once.

---

## 5. Data model (Postgres)

| Table | Purpose | Notes |
|---|---|---|
| `users` | user_id (App API `sub`), entitlement_tier (cached), created_at, last_seen | no account data duplicated; App API stays the source of truth |
| `devices` | device_id, user_id, platform, app_version, last_seen | for per-platform capability stats and debugging |
| `sessions` | ws session per connection, manifest_hash, started/ended | short-lived rows, pruned |
| `conversations` | Mode 1 threads per user/project: conversation_id (= LangGraph thread_id), title, last_active | message content lives in LangGraph checkpoints |
| `usage_counters`, `usage_events` | per-user prompt/goal-run counters by UTC day/week; event ledger (feature, model, tokens, cost, status) | replaces `AiUsageMetricsTable` / `AiUsageEventsTable` (§3.9) |
| `admin_overrides` | free-tier limits, per-user grants, per-role runtime overrides | replaces `AiPromptLimitSettingsTable` |
| `user_preferences` | long-term taste memory (§3.11) | user-visible and clearable |
| `runs` | all modes: mode, status (`queued`/`running`/`waiting_user`/`done`/`failed`/`cancelled`/`abandoned`), current_node, started/finished, cost_usd, token totals, summary | run_id = LangGraph thread_id; full state is in the checkpoint tables |
| `checkpoints`, `checkpoint_writes`, `checkpoint_blobs` | created and owned by `langgraph-checkpoint-postgres` | call `checkpointer.setup()` in a migration; prune threads older than the retention window |
| `run_steps` | ordered steps: phase, type (llm/command/query/ask_user), payload, result, duration | the audit trail |
| `llm_calls` | provider, model, role, in/out/cached tokens, latency, cost, trace_id | for cost & evals |
| `capability_manifests` | manifest_hash → JSONB, derived tools | |
| `doc_chunks` | text, embedding vector, app_version_min/max, source | pgvector HNSW |
| `patterns` | id, role, genre[], tempo_min/max, meter, energy, notation (compact form), description, embedding, license, source | Composer pattern library; pgvector HNSW |
| `faq_entries` | question, answer, tags[], embedding, app_version_min/max | Conversational knowledge (§3.11) |
| `action_examples` | request, snapshot_summary, commands (JSONB), embedding, source | Quick Action few-shot bank and eval set (§3.11) |
| `genre_profiles` | genre, structure_templates (JSONB), tempo_min/max, instrumentation (JSONB), mix_targets (JSONB) | shared by Goal and Composer (§3.11) |
| `instrument_tags` | instrument_id, tags[], role_fit[] | musical tags for the device catalog |
| `compositions` | run_id, brief (JSONB), spec (JSONB), validator_result, accepted (bool, from feedback/edits) | training data and evals for the Composer |
| `quota_ledger` | principal_id, mode, period, used | durable counters |
| `feedback` | run_id, rating, text | eval seed |
| `eval_cases` / `eval_results` | §10 | |

Project snapshots are **not** persisted beyond the run; the full snapshot lives in Redis (`snapshot:{run_id}`, TTL = run lifetime), and only the compact summary goes into graph state (and therefore into checkpoints). Keep checkpoint state small: large blobs in state make every checkpoint write slow. Exported previews (e.g. a rendered MP3 for the judge model) go to object storage (MinIO locally, S3 later) with a 7-day lifecycle rule.

---

## 6. Redis usage

- Pub/sub: `device:{id}` (server → client frames), `result:{command_id}` (client → worker results).
- Streams: `jobs:chat`, `jobs:quick`, `jobs:goal` with consumer groups (at-least-once; handlers are idempotent). Unacknowledged messages older than 60 s are reclaimed with `XAUTOCLAIM`; the reclaiming worker re-invokes the graph, which resumes from its last LangGraph checkpoint.
- Keys: session presence, snapshot cache, rate-limit counters, manifest→tools cache, provider circuit-breaker state.
- Locally: the `redis:7` container. On AWS later: ElastiCache (cluster mode disabled, Multi-AZ). Same client code.

---

## 7. Environments: local Docker first, AWS later

The backend is developed and validated entirely on Docker Compose. AWS deployment (§7.3) happens only after the local checklist (§7.2) is green. Nothing in the application code knows which environment it is in; the only difference is configuration.

### 7.1 Local Docker Compose stack

```yaml
# docker-compose.yml (sketch)
services:
  gateway:      build: .   command: uvicorn daw_ai.api:app --host 0.0.0.0 --port 8000 --reload
                ports: ["8000:8000"]   volumes: [".:/app"]   env_file: .env
  worker:       build: .   command: python -m daw_ai.workers.worker
                volumes: [".:/app"]   env_file: .env   deploy: { replicas: 2 }
  postgres:     image: pgvector/pgvector:pg16     ports: ["5432:5432"]   volumes: [pgdata:/var/lib/postgresql/data]
  redis:        image: redis:7-alpine             ports: ["6379:6379"]
  langfuse:     image: langfuse/langfuse          ports: ["3000:3000"]   (uses the same postgres, separate database)
  minio:        image: minio/minio                ports: ["9000:9000", "9001:9001"]   # S3-compatible for exports/previews
  fake-daw:     build: ./fake_daw   profiles: ["sim"]   # optional: simulated DAW client for tests and demos
volumes: { pgdata: {} }
```

- **One `Dockerfile`** (multi-stage, `python:3.12-slim`, `uv` or `pip` install, non-root user) used by both `gateway` and `worker`, and later pushed unchanged to ECR. Dev mode mounts the source for hot reload; the production image copies it in.
- **Configuration via environment only** (`pydantic-settings`): `DATABASE_URL`, `REDIS_URL`, `S3_ENDPOINT` (MinIO locally, real S3 later), `S3_BUCKET`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GOOGLE_API_KEY`, `LANGFUSE_*`, `DEVICE_TOKEN_SECRET`, `MODEL_REGISTRY_PATH`. `.env.example` is committed; `.env` is not.
- **Running two worker replicas locally** from day one is deliberate: it exercises the Redis pub/sub relay, stream consumer groups, and checkpoint resume across processes, which are exactly the things that break when you later scale on AWS.
- **Migrations** run on gateway start (`alembic upgrade head`, plus `checkpointer.setup()` once) so `docker compose up` gives a working system from a clean clone.
- **Connecting a real DAW build:** macOS/Windows builds hit `ws://127.0.0.1:8000/v1/ai/ws` (`--dart-define=AI_AGENT_BASE_URL=...`, the same mechanism as `LLM_PROXY_API_BASE_URL`). The repo convention is loopback-only local servers; binding the gateway on the LAN for phone testing is **opt-in** (`GATEWAY_BIND=0.0.0.0` in `.env`) and never the default. For a device outside the network use a tunnel such as ngrok or Cloudflare Tunnel.
- **Secrets hygiene:** provider keys and `APP_AUTH_SECRET` only in `.env` (git-ignored). Do not repeat the plain-text PostHog key / Sentry DSN pattern found in `llm_proxy/samconfig.toml`.
- **Day-to-day workflow:** `docker compose up` → edit code (reload) → `docker compose run --rm gateway pytest` → `docker compose --profile sim up fake-daw` for end-to-end runs → `make evals` to run the eval suites against all three providers.
- **Langfuse UI** at `localhost:3000` shows every graph run, tool call, and cost while you develop.

### 7.2 "Ready to deploy" checklist (gate for §7.3)

- [ ] All three modes pass their eval suites (§10) on all three providers.
- [ ] Goal-mode run survives `docker compose restart worker` mid-run and resumes from checkpoint.
- [ ] Goal-mode run survives the client disconnecting during an `interrupt()` and resumes on reconnect.
- [ ] Two worker replicas handle concurrent runs for two simulated devices without crosstalk.
- [ ] Quick Action p95 latency < 1.5 s against the fake DAW (excluding `compose` calls, which have their own < 8 s target).
- [ ] Composer: validator pass rate ≥ 95% on the eval set across all three providers; at least one blind listening session scored.
- [ ] Per-device quotas and per-run USD ceiling enforced and visible in Langfuse.
- [ ] Real DAW builds on at least macOS and one mobile platform complete end-to-end runs.
- [ ] Secrets only in env; `docker compose config` shows no hard-coded keys.
- [ ] Load test (e.g. `locust` with simulated ws clients) establishes baseline capacity per worker.

### 7.3 AWS deployment (later; region **ap-northeast-2**, same as `app_api` and `llm_proxy`)

This is the repo's first container-based backend and its first backend CI; `app_api` and `llm_proxy` are SAM/Lambda deployed by hand with `sam deploy`. Keep the same AWS account, SSM `/mixroom/prod/*` secret conventions, WAF (`ops/prod_waf`) and alerting (`ops/prod_alerts`).

| Concern | Choice |
|---|---|
| Compute | ECS Fargate: `gateway` (behind ALB, WebSocket idle timeout ≥ 10 min, sticky not required thanks to Redis pub/sub) and `agent-worker`. Same image as local. |
| Database | RDS Postgres 16 with pgvector, Multi-AZ, RDS Proxy for connection pooling |
| Cache/queues | ElastiCache Redis (streams are the job queue; no separate queue service) |
| Object storage | S3 (replaces MinIO by changing `S3_ENDPOINT`), lifecycle rules |
| Secrets | Secrets Manager injected as task env vars |
| Networking | VPC, private subnets for tasks/DB/Redis, NAT for outbound provider calls, ALB in public subnets |
| Scaling | gateway on ALB active connections; agent-worker on Redis stream lag (custom CloudWatch metric published by the workers) |
| IaC | Terraform, one stack per env: `staging`, `prod` |
| CI/CD | GitHub Actions: lint (ruff), type-check (pyright), tests, evals on prompt/tool changes → build image → ECR → ECS rolling update |
| Observability | Langfuse Cloud (or self-hosted on ECS), CloudWatch for infra |

Cost control from day one (local included): prompt caching for all roles, per-run USD ceilings, cheaper fallback models, and the Langfuse cost dashboard per mode.

---

## 8. Project layout (single package, two entrypoints)

Lives at `backend/ai_agent/` in the monorepo, next to `app_api` and (for now) `llm_proxy`. Its tests run with `unittest`/`pytest` from the repo root like the other backends.

```
backend/ai_agent/
 ai_agent/
  api/            FastAPI app, routers, ws handler, auth deps
  auth.py         App API JWT verification (ported from llm_proxy), SessionStore interface
  bridge/         DAW bridge, frame models, manifest schema & loader
  llm/            registry.py (init_chat_model + fallbacks), caching hooks, pricing, usage callback handler
  tools/          registry, builders (manifest → StructuredTool), backend tools (ask_user, propose_plan, docs_search)
  context/        prompt templates, context builder, trim/summarize helpers
  graphs/
    common.py     state TypedDicts, checkpointer factory, streaming adapter (graph events → ws frames)
    conversation/ graph.py, nodes.py
    quick_action/ graph.py, nodes.py, schemas.py (CommandBatch)
    goal/         graph.py, nodes/, phases/ (one create_react_agent subgraph per phase), schemas.py (SongPlan, DiffPlan), sweeper.py
  composer/       graph.py, schemas.py (CompositionBrief, CompositionSpec), validator.py, theory.py, ingest_patterns.py
  skills/         loader.py + per-agent Markdown modules (§3.11)
  knowledge/      ingestion CLIs for faq_entries, action_examples, genre_profiles
  music/          song-plan Pydantic schemas (shared contract with the client's music engine)
  docs/           ingestion, chunking, embeddings (stub initially)
  quota/          limiter, ledger, pricing
  storage/        SQLAlchemy models, repositories, migrations (Alembic)
  observability/  otel setup, langfuse, logging
  workers/        worker.py (consumes jobs:chat, jobs:quick, jobs:goal), sweeper
  evals/          datasets, runners, scorers
 tests/
 fake_daw/        Python simulator of the Flutter client protocol (manifest + command execution)
 Dockerfile       single image for gateway and worker
 docker-compose.yml
 .env.example
 Makefile         up, test, evals, lint shortcuts
 infra/           terraform (added at deployment time, §7.3)

lib/ai_agent/     (Flutter, new; wraps the kept parts of lib/ai/, replaces its planner transport)
  session/        ws client (web_socket_channel), reconnect/resume by run_id, token refresh via AuthService.getIdTokenOrNull, frame models, idempotency store
  facade/         EditorCommandFacade: V3 command names → existing handlers; batch execution via AiV3LocalTransaction-style capture/verify/commit; clipId↔index mapping; manifest emitter
  commands_new/   project.export, project.set_key, project.set_time_signature, midi.import_file, hosted-plugin effect handlers
  queries/        CoreContextV3 snapshot (profiles), ProjectStateBuilder analysis, analysis.master (exportMix → analyzeAudioForPrompt), library.search
  music/          renderers: CompositionSpec → MidiNote (beats), sample placement, humanize, theory.dart, 512-note chunking, MIDI file parsing
  ui/             existing chat surface + AiV3ClarificationOptions reused; new: structured plan card, per-phase progress, streaming text, candidate audition, A/B toggle
```

Share the frame and manifest schemas as JSON Schema files in `backend/ai_agent/contracts/`; generate the Dart models from them (`json_serializable`) so both sides stay in sync.

Key libraries: `fastapi`, `uvicorn`, `pydantic` v2, `sqlalchemy` 2 async + `asyncpg`, `alembic`, `redis` (asyncio), `langgraph`, `langgraph-checkpoint-postgres`, `langchain-core`, `langchain-anthropic`, `langchain-openai`, `langchain-google-genai`, `langchain-postgres` (pgvector store, later), `langfuse` (LangChain callback), `opentelemetry-*`, `structlog`.

Keep framework surface area deliberate: use LangGraph (graphs, checkpointer, interrupts, `ToolNode`, `create_react_agent`) and LangChain's chat models, tools, and message utilities. Avoid LangChain's higher-level chains and legacy agents; they add abstraction without benefit here.

---

## 9. Auth, security, abuse

- **Identity = App API user.** The app already holds an App API access token (HS256 JWT with `iss`, `aud`, `sub`, `sid`, `token_use`, `exp`). The new service verifies it the same way `llm_proxy/src/common/auth.py` does today: check signature with the shared `APP_AUTH_SECRET`, check issuer/audience/expiry, then confirm the session (`sid`) and account (`sub`) still exist. Port that function into `ai_agent/auth.py` behind a `SessionStore` interface: `DynamoSessionStore` in AWS, `StaticSessionStore` locally (accepts any token signed with the dev secret), so local dev needs no DynamoDB.
- **WebSocket auth:** the token goes in the `hello` frame (not a header, since browsers and some ws clients can't set headers). Tokens are short-lived, so the gateway re-verifies on a timer and closes the socket with a `reauth` error when it expires; the client refreshes through the normal App API path and reconnects.
- **Quotas by entitlement tier.** `GET /v1/entitlements/me` on App API yields the user's tier; the quota service maps tier → daily limits per mode and USD per Goal run. Cached in Redis for 5 minutes.
- Provider keys live only on the backend. `tool/check_ai_ip_boundary.dart` continues to enforce that no prompt, model name or key reaches Flutter; add `lib/ai_agent/` and `backend/ai_agent/` to its path list.
- Prompt-injection surface: project data (track names, plugin names, comments) and docs are untrusted text. Mark them as data in prompts, and never let model output run anything other than manifest-validated commands with schema-validated args.
- PII: logs keyed by `user_id` and `run_id`; chat content and run history follow the same retention policy as App API data (default 90 days, configurable). Viewer-only cloud projects (shared, non-owner) must have mutation commands refused at the client, matching the existing `DawProjectAccessPolicy`.

---

## 10. Evals and quality

- **Quick Action:** dataset of (snapshot, utterance) → expected command list, seeded from `tools/live_chatbar_prompts.json` (direct_command, mix_problem, interpretive categories) and `test/fixtures/ai_v3_state_contract_cases.json`, then grown from accepted runs. Scored by exact/semantic match and by executing against the fake client (no partial mutation, correct targets). Run in CI; block merges below threshold.
- **Mixing:** regression on `GoalVector` emission for the mix_problem prompts (expected intent kinds/targets), and before/after analysis deltas on fixture projects moving toward genre targets.
- **Conversational:** question → must-cite facts / must-not-claim features. Judge model scores groundedness against the manifest and docs.
- **Composer:** brief → spec cases scored automatically (in-key ratio, bar count, density, range, instrument validity, validator pass rate) per provider; blind listening sessions on rendered output with a fixed rubric; production metric is "accepted without edits".
- **Goal:** rubric scoring of the song plan (structure, key consistency, feasibility) plus end-to-end runs against the fake DAW checking the command sequence is valid; periodic human listening sessions on real renders.
- Every provider swap or prompt edit runs all three suites across **all three providers** so you know the mode still works on Claude, GPT, and Gemini.

---

## 11. Build order (milestones)

| # | Milestone | Deliverable | Depends on |
|---|---|---|---|
| 0 | Contracts + ADR | ADR 0003 draft (explicitly superseding the adaptive-planner non-goals, citing MusicSpecV3), WebSocket frame schema, capability manifest JSON Schema seeded from `v3_contract_metadata.json` + `v3_capabilities.yaml`, `CompositionBrief`/`CompositionSpec` and song-plan schemas, fake client simulator that implements the 55 V3 commands | — (do this first) |
| 1 | Skeleton (local) | Dockerfile + Compose stack, FastAPI gateway, App API JWT verification with local stub, ws session, Redis relay, Postgres migrations, Langfuse wired, `docker compose up` works from a clean clone | 0 |
| 2 | Model layer | registry over `init_chat_model`, fallbacks, caching hooks, usage callback → `llm_calls`, Postgres checkpointer setup, a smoke test that runs the same tool-calling prompt on all three providers | 1 |
| 3 | Quick Action | manifest → `StructuredTool`s, `quick_action_graph`, batch execution through the client transaction (`EditorCommandFacade`), `mix.apply_goal` wiring, confirmation interrupt, eval suite seeded from `live_chatbar_prompts.json` + state-contract fixtures, latency measurement (inline fallback decision) | 2 + client `session/` + `facade/` |
| 4 | Conversational + docs | `conversation_graph`, streaming adapter, user-manual ingestion (EN/KO) into pgvector, `faq_entries` seeded from manual §21–27, grounding evals | 2 |
| 4b | Skills & knowledge v1 | skill loader, shared (`v3_rules.md`, `language.md`) + per-agent skill modules, `action_examples` bank, `genre_profiles` for 5–6 genres, `user_preferences` | 3, 4 |
| 5 | Composer v1 | `CompositionBrief`/`CompositionSpec` contracts, `composer_graph`, validator + theory helpers, first skills (3–4 genres), client renderers for chords/drums/bass/melody, `compose` tool wired into Quick Action, automatic evals | 3 + client `music/` |
| 6 | Goal mode core | `goal_graph` with clarify/plan interrupts, resume path via `Command(resume=…)`, setup phase, composition phase fanning out to the Composer, arrangement phase, budget guard, sweeper | 5 |
| 7 | Pattern library | ingestion tool, first curated set (own/licensed/public-domain), `pattern.search` wired into the Composer, listening-session baseline | 5 (parallel with 6) |
| 8 | Goal mode mix/master | analysis-driven mix and master phases, judge review, existing-project diff plans, A/B copy | 6 + DAW analysis queries |
| 9 | Local hardening | quotas, retention, restart/reconnect resilience tests, local load test, real DAW builds connected; complete the §7.2 checklist | 3–8 |
| 10 | Mix-resolve + admin port | `/v1/ai/mix/resolve` (onnxruntime, `mix_refine_v1`), admin limits/grant/runtime endpoints, `admin_site/` repointed; engineering docs ingestion with audience tags | 8, 9 |
| 11 | AWS deployment | Terraform stack in ap-northeast-2, ECR + ECS services, RDS/ElastiCache/S3, Secrets Manager (share `APP_AUTH_SECRET` with App API), first backend CI/CD pipeline, staging → prod | 9 (checklist green) |
| 12 | Cutover | client flag `ai_v4_enabled` on by default in a release; `llm_proxy` kept for older clients; retire the V3 planner transport and `llm_proxy` once the old client population is gone (the kept executor/mixing code stays) | 10, 11 |
| later | Neural renderer | fine-tuned MIDI model (MIDI-LLM-style) on a GPU service as an alternative renderer behind `CompositionSpec`; trained on the pattern library + accepted compositions | 7 + enough accepted data |

Flutter work runs in parallel from milestone 0: `lib/ai_agent/session` and `facade` are needed by milestone 3, `music/` renderers by milestone 5, `queries/analysis.master` and `commands_new` by milestone 8. The fake client simulator (implementing the 55 V3 commands with an in-memory project) lets the backend progress ahead of the Flutter work.

---

## 12. Open items for the Flutter/JUCE side (the backend depends on them)

1. **`EditorCommandFacade`** in `lib/ai_agent/facade/`: exposes the existing V3 handlers under their command names; executes a batch via `EditorUndoManager.captureActions` → verify → readback → one `CompoundUndoAction` (as `AiV3LocalTransaction.run` does), with rollback on failure; keeps the `clipId` ↔ engine index mapping; records applied command/batch UUIDs for idempotent replay; emits the capability manifest from the registered handlers. Expect coupling with `audio_editor.dart` (~104k lines, owns handlers, undo and chat UI); wrap, don't extract.
2. **New commands:** `project.export` (over `exportMix` + progress), `project.set_key`, `project.set_time_signature`, `midi.import_file`, hosted-plugin `effect.*` on desktop.
3. **Snapshot:** reuse `AiV3CoreContextBuilder` profiles (essential / enriched / rich) and `state_digest`; default to essential and let the agent query for detail. Watch the 4 MB canonical cap and the ~13.5k-token median seen in V3 captures.
4. **Analysis queries:** `analysis.clip` (existing `analyzeAudioForPrompt` stats), `analysis.master` (new: `exportMix` short preview → `analyzeAudioForPrompt`, with upload of the preview), `analysis.key_tempo`, `analysis.roles`, `analysis.overlap`. Engine backlog: true EBU R128 master metering, live master loudness, chord detection, beat/downbeat grid.
5. **Renderers:** `render_chords`, `render_drums`, `render_bass`, `render_melody`, `render_samples` → `MidiNote` lists in beats (velocity 0–1), chunked at 512 notes per `midi.append_notes`; `playable_pitch_ranges` enforced; `theory.dart` agrees with backend `theory.py` via one shared test fixture.
6. **Library index:** replace filename-based role/BPM guessing with `InstrumentClassifier` (YAMNet) and `MixroomTempoDetection` at index time; expose `library.search`.
7. **Session:** add `web_socket_channel`; token via `AuthService.getIdTokenOrNull()`; on reconnect send `{run_id, last_applied_command_id}`; treat a dropped socket during a Goal phase as pause, not failure; replay unacknowledged `command.exec` frames with the same UUIDs (V3's idempotency-key + foreground-replay behaviour, moved to the socket).
8. **Mix-resolve client:** point `RemoteMixingMagnitudePredictor` at `/v1/ai/mix/resolve` behind the `ai_v4_enabled` flag.
9. **Access policy:** refuse mutation commands for Viewer-only cloud projects, reusing `DawProjectAccessPolicy`.
10. **UI:** reuse the chat surface and `AiV3ClarificationOptions`; add a structured plan card (sections, instruments, what will change), per-phase progress, streaming text, candidate audition with `renderInstrumentClip` previews, and an A/B toggle for improve-existing runs.
11. **Docs:** new engine methods go into `docs/engineering/flutter_native_bridge.md`; new AI paths into `tool/check_ai_ip_boundary.dart` and `docs/engineering/docs_manifest.json`, as the repo conventions require.
