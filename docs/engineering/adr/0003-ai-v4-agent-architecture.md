# 0003: AI V4 Uses Server-Side Agents With A Client-Side Transactional Executor

Status: Superseded for primary-agent and delivery decisions by [ADR 0004](0004-unified-agent-runtime.md).
Date: 2026-11-23
Owner: AI Engineering
Supersedes: [0002](0002-ai-v3-architecture.md) for planning, orchestration and
model policy. 0002's execution rules (§6–§11) are carried forward unchanged.
Update trigger: Revisit when the mode set, the command catalog ownership, the
Composer contract, the transaction boundary, or the provider policy changes.

## Context

V3 shipped "one semantic planner → one transactional executor" (ADR 0002). The
executor side worked: typed commands with stable IDs, one atomic transaction,
verified readback, receipts, rollback. The planning side did not satisfy users:

- one model call per request, so the assistant cannot ask, check, and continue;
- no streaming or progress, so anything beyond a quick edit feels stuck;
- no multi-step work, so "make me a lo-fi track" or "improve this mix" cannot
  be done at all, and composition is capped at 8 bars of model-written notes;
- a single provider in production, prompts frozen as byte-pinned assets, no
  tracing, and no labeled evaluation set, so quality cannot be measured or
  compared across models;
- the Lambda proxy cannot hold a connection, so every step is a new request.

`docs/engineering/ai_v3_adaptive_planner.md` listed as non-goals: "multiple
semantic agents or LangGraph orchestration", "an open-ended tool loop",
"automatic per-request model routing", and "direct GPT mutation tools". V4
reverses the first three deliberately and keeps the fourth. The same document's
`MusicSpecV3` / `GeneratedMusicBundleV3` design, never implemented, is adopted
as the composition contract.

## Decision

V4 is a new backend service, `backend/ai_agent` (Python, FastAPI, LangGraph),
talking to the app over one WebSocket per open project, plus a thin Flutter
layer `lib/ai_agent/` that wraps the existing V3 executor. Plan and
validation: `backend/ai_agent/PLAN.md`, `backend/ai_agent/VALIDATION.md`.
Contracts: `backend/ai_agent/contracts/`.

### Rules carried forward from 0002 (unchanged)

1. Flutter is the sole authority for command preparation, local execution,
   undo, rollback and readback.
2. Commands are typed and operation-specific; targets are stable IDs; new
   resources are referenced through the producing command's output.
3. Factual preparation is operation-local; the client never reinterprets intent.
4. Model output never mutates the project while the model is still planning
   *within a batch*: a batch is prepared completely, applied as one transaction,
   verified, and committed as one undo entry, or rolled back.
5. Risk (destructive / staged job) is deterministic metadata on the catalog,
   not a model judgement; destructive batches require confirmation.
6. Success messages for mutations come from verified receipts.
7. External and asynchronous work (export, stems, audio→MIDI) runs as staged
   jobs with progress, never pretended to be atomic.
8. Prompts, tool schemas, model names and provider credentials live only on the
   backend (`tool/check_ai_ip_boundary.dart` continues to enforce this).

### Rules that change

9. **Multi-step agents are allowed.** The backend runs LangGraph graphs: one
   per mode (Conversational, Quick Action, Goal) plus a Composer specialist.
   A turn may contain several model calls and several command batches, each
   batch still atomic under rule 4. Quick Action remains one batch per turn.
10. **Multi-turn interaction is first-class.** Clarifying questions, plan
    approval, destructive confirmation and candidate selection are LangGraph
    interrupts; the run is checkpointed in Postgres and resumes when the user
    answers, including after the mobile app was suspended.
11. **Per-role model routing is allowed.** Roles (`quick_action`,
    `conversation`, `goal_planner`, `goal_executor`, `composer`, `judge`) map to
    models in a registry with fallbacks; Claude, GPT and Gemini are all
    supported through LangChain chat models. Routing is per role, not per
    request content.
12. **The command catalog is generated, not hand-maintained.** The 55 V3 command
    types plus five additions form `contracts/command_catalog.json`; the client
    sends the subset it implements in a capability manifest, and the backend
    exposes tools only for that subset.
13. **Composition is spec-based.** The Composer writes a `CompositionSpec`
    (compact notation: chord symbols, drum grids, ABC-like lines, sample
    placements) and the client renders exact notes deterministically, honouring
    `playable_pitch_ranges` and the 512-note budget. The model never writes raw
    note arrays by default. This implements `MusicSpecV3`.
14. **Mixing goes through the existing engine.** The agent states intent with
    `mix.apply_goal` (`GoalVector`); the rule engine and producer-trained ONNX
    refinement choose concrete changes; the agent re-measures through analysis
    queries. Direct mixer commands are for explicit numeric requests.
15. **Conversation history, tracing and usage live server-side** (Postgres,
    Langfuse). Per-plan prompt limits keep their semantics; a new
    `ai_goal_runs_daily` limit is added.
16. **Knowledge is editable without retraining:** per-agent skill modules in
    git and retrieval tables (user manual, FAQ, action examples, genre
    profiles, pattern library, user preferences), all gated by evals in CI.

### What is retired

`backend/llm_proxy` and the V3 planner transport in `lib/ai/` (planner service,
cloud LLM service, chat pipeline request logic) after the installed client
population has moved. The V3 executor, undo capture, command handlers, context
builder, analysis and mixing engine are kept and wrapped.

## Consequences

Users get conversations that ask and continue, visible progress, multi-section
composition with real instruments and samples, and mixing/mastering driven by
measurement. Engineering gets one place for prompts and models, tracing on every
run, and an eval suite that runs across providers.

The costs: a persistent connection and a container-based service (the repo's
first; Docker locally, ECS later), more model calls per Goal run (bounded by a
per-run budget), and a client transaction API that must be exposed from
`audio_editor.dart` without destabilising it. Each Goal phase is one undo entry,
so a cancelled run can leave earlier phases applied; this is intentional and
visible in the undo history.

Rejected alternatives: extending `llm_proxy` with multi-turn (Lambda cannot
hold the connection or the run state); rebuilding the Flutter executor (the
existing one is correct and tested); a hosted workflow engine for Goal runs
(runs are seconds to minutes; LangGraph checkpoints suffice); hand-written
provider adapters (LangChain's are maintained); a neural MIDI model as the only
composer (uncontrolled output, GPU cost; kept as a later renderer).

## Evaluation gate for acceptance

Before this ADR moves from Proposed to Accepted: Quick Action passes its eval
set on all three providers with no partial mutations against the fake client
and a real macOS build; Goal mode completes an 8-bar two-section composition on
a real device with one undo entry per phase; a blind listening session scores
Composer output at least on par with V3's note-level output; and the readiness
checklist in `PLAN.md` §7.2 is green.
