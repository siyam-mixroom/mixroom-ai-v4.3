# AI codebase audit

Baseline `c8584a968`. The working tree already contained a change in `macos/Podfile.lock`. The refactor runs on `siyam/pro-000-unified-agent-reliability` and preserves that change.

## Executable path and classification

| Source | Classification and evidence |
|---|---|
| `lib/config/llm_config.dart`, `lib/screens/audio_editor.dart` | ACTIVE. The build define selects V4. Editor prompt submission, progress, clarification, selected facts, query handlers, batch preparation and project lifecycle are the client integration. |
| `lib/ai_agent/ai_agent_session.dart` | ACTIVE. This is the V4 transport entry point. It owns the connection, handshake, correlated events and recovery. |
| `lib/ai_agent/ai_agent_protocol.dart`, `ai_agent_command_adapter.dart`, `ai_agent_operation_executor.dart` | SHARED. Wire manifest, result and snapshot adapters, ordered queue and watchdog. The command adapter builds a plan for the shared preparer, and the operation executor dispatches queries and journals mutation results. |
| `lib/ai_agent/ai_agent_journal.dart` | ACTIVE. Local run identity and batch receipts can survive the editor process. |
| `lib/ai/chat_pipeline.dart` | SHARED and COMPATIBILITY. `prepareAgentBatch` reaches the V3 preparer from V4. Its HTTP planner path continues to serve V3. |
| `lib/ai/cloud_llm_service.dart`, `lib/ai/debug_system_prompt.dart`, `lib/ai/v3/ai_v3_planner_service.dart` | COMPATIBILITY. HTTP planner/model selection and debug contract references remain in app and evaluation paths. The IP boundary scan covers shipped source. |
| `lib/ai/v3/ai_v3_context.dart`, `ai_v3_contract.dart`, `ai_v3_preparer.dart`, `ai_v3_transaction.dart`, `ai_v3_mix_materializer.dart`, `lib/ai/project_state_builder.dart` | SHARED. V4 calls project fact construction and the same typed execution and transaction paths. |
| `lib/widgets/ai_v3_clarification_options.dart` | SHARED. The editor uses the clarification UI and session for V4 questions. |
| `lib/ai/_old_action_executor_service.dart` | DEAD. See [deletion evidence](DELETION_MANIFEST.md). |
| `juce_audio_engine/lib/juce_audio_engine.dart` | SHARED. Render and analysis queries use the Flutter/JUCE bridge. The main audio method channel remains the native integration boundary. |
| `backend/ai_agent/ai_agent/api/app.py`, `api/ws.py`, `api/deps.py`, `auth.py` | ACTIVE. FastAPI registers the socket, builds the verifier, handles resume and records sessions. |
| `backend/ai_agent/ai_agent/bridge/relay.py`, `bridge/daw_bridge.py` | ACTIVE. Job, session and operation routing, command validation, timeouts and recorded receipts. |
| `backend/ai_agent/ai_agent/workers/worker.py`, `workers/runner.py` | ACTIVE. `jobs:agent`, consumer group, reclaimed jobs, worker leases, outcome persistence and quota. |
| `backend/ai_agent/ai_agent/storage/models.py`, `alembic/` | ACTIVE. Postgres schema, run history and migration compatibility. |
| `backend/ai_agent/ai_agent/graphs/agent/graph.py`, `prompt.py`, `tools.py`, `planning.py` | ACTIVE. Single runtime loop and task checkpoints. Manifest gates tools, the agent can observe and revise, and the graph owns the final reply. |
| `backend/ai_agent/ai_agent/graphs/agent/batch.py`, `check.py`, `confirm.py`, `notes_check.py`, `readers.py`, `receipts.py`, `snapshot.py` | SHARED. Typed batch construction, approval, safe reads, aliases and observed state. |
| `backend/ai_agent/ai_agent/graphs/goal/graph.py`, `plan.py`, `mix.py`, `prompt.py`, `sweeper.py` | ACTIVE. Production planning, approval, bounded execution and age-out remain reachable. Approval captures the project digest. |
| `backend/ai_agent/ai_agent/graphs/dispatch.py` | SHARED. Worker uses agent registration. Goal registration remains reachable through production test adapters. The milestone fallback for unregistered jobs was removed. |
| `backend/ai_agent/ai_agent/llm/usage.py`, `quota/service.py`, `quota/entitlements.py` | ACTIVE. Provider usage, one reserved unit per logical run, and original-period counters. Production converts the existing prompt reservation to the goal quota. |
| `backend/ai_agent/ai_agent/composer/graph.py`, `render.py`, `validate.py`, `patterns.py` | SHARED. Composition expands to existing MIDI commands through per-part generation, deterministic render, validation and pattern retrieval. |
| `backend/ai_agent/contracts/`, `tools/check_contracts.py`, `tools/generate_client_contract.py` | ACTIVE. Canonical V4 command, query and wire schemas supply Python validators and generated Flutter identifiers. CI checks drift. |
| `backend/llm_proxy/src/handlers/api_responses.py`, `api_responses_v3_rest.py`, `src/common/v3_server_contract.py`, `v3_server_contract_v1.py` | COMPATIBILITY. Deployed routes, versioned contract validation and frozen assets. |
| `backend/llm_proxy/src/common/v3_contract_assets/`, `v3_contract_assets_v1/` | COMPATIBILITY. Both source versions serve older client contracts. The V4 catalog has independent ownership. |
| `backend/llm_proxy/template.yaml`, `src/handlers/api_mix_resolve.py`, `api_comment_assistance.py` | ACTIVE. SAM publishes proxy routes beyond the planner. The V4 Docker image imports the shared mix resolver. |
| `backend/training/train_mix_refine_models.py`, `train_human_refinement.py`, `serve_local_refinement.py`, `producer_capture_converter.py` | ACTIVE offline tooling. Training, review and exports support the existing mixing system. Retirement requires operational owner evidence. |
| `backend/app_api/openapi.yaml`, `src/common/app_auth_tokens.py` | ACTIVE. App API remains authoritative for login, entitlement and producer consent at the V4 integration boundary. |
| `admin_site/index.html`, `admin_site/app.js`, `admin_site/scripts/deploy_site.sh` | ACTIVE. The static dashboard loads environment-specific API and Cognito configuration. Prompt-limit and producer-capture controls call App API. The legacy runtime override panel is hidden by `SHOW_AI_RUNTIME_ADMIN_PANEL`. |
| `backend/app_api/src/handlers/api_admin_ai_prompt_limits.py`, `api_admin_ai_runtime.py`, `api_admin_producer_capture_whitelist.py`, `backend/app_api/template.yaml` | ACTIVE. SAM registers all three settings routes. App API authenticates and authorizes settings changes. The prompt-limit repository writes values consumed by the LLM proxy, and the runtime-override repository writes model settings consumed by the legacy AI and video paths. The producer capture repository is shared with the user API. The hidden dashboard panel alone is insufficient evidence to retire its API. |
| `backend/ai_agent/ai_agent/api/routes.py`, `admin_api.py` | ACTIVE. FastAPI registers the V4 admin routes. `QuotaService` reads the Postgres limit and grant overrides. The V4 runtime route stores per-role settings, with reads confined to that administration endpoint. The admin site's API cutover and the operational contract for those settings remain open. |
| `backend/ai_agent/ai_agent/retention.py` | ACTIVE. The worker schedules Postgres run-history cleanup. The cutoff applies to finished runs and uses terminal time when available. The active-run retention regression covers queued, running and waiting approvals. Checkpoint retention and consent for future preview uploads need separate operational review. |
| `.github/workflows/ai-agent-backend.yml`, `backend/ai_agent/docker-compose.yml`, `Dockerfile` | ACTIVE. Python 3.12 CI, PostgreSQL/pgvector, Redis, container gateway and worker, and the inherited mixing source. |
| `README.md`, `CLAUDE.md`, `backend/ai_agent/README.md`, `PLAN.md`, `VALIDATION.md`, ADRs 0002–0004 | CURRENT and HISTORICAL. The runtime docs describe the implemented path. Historical planning and V3 compatibility are recorded separately. |

## Music findings

Composer render uses swing and velocity presets. The humanize control remains unapplied. Production composes parts in parallel against a shared snapshot, so the composition brief can share key, tempo and chord facts while individual parts have limited awareness of newly generated sibling parts. Validation focuses on shape, compatibility, range and musical constraints. Production's mix and master review compares measured peak and loudness where available. It does not score musical arrangement quality from audio. Producer listening and provider comparisons are open.

## Review checklist

- Reviewed gateway, relay, coordinator, session, protocol, storage, checkpoints, quota, V3 adapter, and the named editor functions.
- Traced route registration, tool capability gates, V3 asset loading, container imports, worker stream registration, and release flag references.
- Searched all tracked text for the removed executor's filename and symbol, including package and platform wiring.
- Verified selected local AI, V3 compatibility, and native integration tests as recorded in [TEST_REPORT.md](TEST_REPORT.md).
- Traced the three AI administration settings through dashboard gates, API registration and the consuming services. Ran the dashboard tests locally and the focused App API tests with stubbed AWS calls.
- Remaining per-file review includes the full training and admin implementations, every proxy handler and operational script, all AI-related integration fixtures, and all client AI and editor helpers outside the traced paths. These files are retained. Deployment and installed-client telemetry were unavailable locally.

[SOURCE_INVENTORY.tsv](SOURCE_INVENTORY.tsv) contains 564 paths, with 351 still uncertain. It records available symbols, direct imports or call sites, compatibility obligations and dispositions. Static symbol indexing is distinguished from executable source review. The final acceptance increment traced approval and receipt ownership through the gateway, worker, ledger and migration.
