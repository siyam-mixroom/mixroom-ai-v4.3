# PLAN.md Validation — against the Mixroom repo and current agentic practice

> Historical design record. The current runtime and delivery decisions are in [ADR 0004](../../docs/engineering/adr/0004-unified-agent-runtime.md).

Date: 2026-11-23. Scope: `backend/ai_agent/PLAN.md` (V4 agent backend) checked against the actual code in this repo (Flutter client, JUCE engine, `backend/llm_proxy`, `backend/app_api`, `docs/`, `tool/`) and against the patterns that production agent systems use today.

**Verdict in one paragraph.** The plan's architecture is sound and matches current best practice: typed tools from a capability manifest, a plan → approve → execute loop with human checkpoints, an orchestrator (Goal) delegating to a specialist (Composer), durable checkpoints, retrieval for knowledge, evals and tracing from day one. The biggest problem is not the architecture but a wrong assumption about the repo: the plan treats `lib/ai/` as something to throw away, when about half of it (the transactional executor, undo grouping, the 55-command vocabulary, the context builder, the audio analysis, and a producer-trained mixing engine) is exactly what the new backend needs on the client side. Keeping those parts cuts months of Flutter work and makes the music output better. The sections below list what to correct, what to keep, and how to make the result more musical.

---

## 1. Factual corrections (plan says X, repo shows Y)

| # | Plan says | Repo shows | Impact |
|---|---|---|---|
| 1 | JUCE bridge has "~83 methods" | ~222 method-channel methods in `juce_audio_engine/lib/juce_audio_engine.dart` | Cosmetic; the surface is richer than assumed |
| 2 | Commands named `track.add`, `track.delete`, `mixer.set_gain` | The app's model is **rows** (lanes) containing **clips**; the class `AudioTrack` is actually a clip (`TODO: rename to AudioClip`). V3 already defines 55 typed commands with `row.*`, `clip.*`, `midi.*`, `effect.*`, `mix.*`, `project.*`, `transport.*`, `automation.*`, `group.*`, `sample.*` naming | Adopt the existing vocabulary. It is strict-schema ready and has client handlers |
| 3 | "Retire `lib/ai/` and `lib/ai/v3/` entirely" | `lib/ai/v3/ai_v3_transaction.dart` (`AiV3LocalTransaction`: capture → verify → observe → commit one `CompoundUndoAction` → rollback on failure), `EditorUndoManager.captureActions`, `_applyAssistantActions` with per-command handlers, `AiV3CoreContextBuilder` (snapshot with `state_digest`, rows, clips incl. notes, `instrument_catalog` with playable pitch ranges, effects, library assets, selection), `ProjectStateBuilder` (40 audio stats per row, key estimation, YAMNet roles), and the whole mixing engine (§3 below) | **Keep these.** Retire only the planner transport (`ai_v3_planner_service.dart`, `cloud_llm_service.dart`, `chat_pipeline.dart` request logic, the V3 contract client) and the one-shot planning assumption |
| 4 | Music engine works in ticks (480/quarter) | `MidiNote { pitch 0–127, startBeat, lengthBeats, velocity 0–1 }`, beats relative to the clip; clip `offset` is in seconds; 512 generated notes per command (`notes_512_v1`); V3 caps composition at 8 bars | Renderers must emit beats, respect `playable_pitch_ranges`, and chunk large parts into several `midi.append_notes` calls |
| 5 | MIDI file import exists or is easy | No MIDI file import/export anywhere (no package, no UI; JUCE `MidiFile` is vendored but unused) | `import_midi` is new client work; pattern-library ingestion on the backend can use Python (`mido`/`pretty_midi`) instead |
| 6 | Mixing = LLM reads analysis numbers and issues mixer commands | A two-stage mixing engine exists: the LLM emits a `GoalVector` (`mix.apply_goal`), `LocalMixingModel` (4.3k lines of rules) turns goal + analysis into `MixAction`s, then two ONNX models trained on producer sessions (`mix_apply_classifier`, `mix_magnitude_regressor`) keep/drop/scale each action. Served remotely by `/v1/mix/resolve` or on-device. Training pipeline in `backend/training/` with producer-capture uploads | **Reuse it** as the mixing tool (§3). This is a real asset the plan ignored |
| 7 | Loudness analysis "is new engine work" | `analyzeAudioForPrompt(path)` returns estimated integrated/short-term LUFS, LRA, true peak, clip ratio, spectral centroid/flatness/rolloff/slope/flux, band energies, stereo phase/side ratio, onset rate, noise floor. Limits: 16 kHz mono, 6×0.75 s windows, per file/clip only. `exportMix()` renders the master offline with progress. `getAllMeterValues` = peak/RMS per row + master | Master-bus measurement is possible today by **render → analyze**. True EBU R128 and live master metering remain engine work |
| 8 | Plugin availability "differs per platform" | macOS: AU + VST3; Windows: VST3; **iOS and Android host nothing**. AI effect commands cover the 17 built-in effects only. Instruments: 36 built-in `mixroom.*` + 21 SFZ presets, same on all platforms | Conversational answers about "third-party plugins" are desktop-only; Composer's instrument catalog is the same 57 everywhere |
| 9 | Client needs a WebSocket | No WebSocket code in `lib/`; `web_socket_channel` only transitive. HTTP via `http`. V3 used POST + `Idempotency-Key` + 202 polling + foreground replay | Add the package; keep V3's idempotency/replay ideas for mobile suspend/resume |
| 10 | Localization is English and Korean | `LocaleConfig.supportedLocales` = en, ko, **ja** (+ partial zh). `CLAUDE.md` is out of date | Language skill must cover ja; V3's rule "reply in the language of the request" should carry over |
| 11 | Docs retrieval "later, after studying the DAW" | A real user manual exists: `docs/MIXROOM_DAW_USER_MANUAL_EN.md` / `_KO.md` (~1,300 lines, 29 sections incl. AI chat) with screenshots | Conversational knowledge base can be built in milestone 4, not 10 |
| 12 | Quotas: messages/actions/runs per day + USD per run, new design | Existing per-plan limits in `llm_proxy/src/config/ai_limits.ts` (free 100/400, starter 400/1.5k, producer/studio 1000/4k daily/weekly prompts), atomic reserve/finalize/release in DynamoDB, admin endpoints for free-tier limits, per-user prompt grants, and per-feature runtime overrides (model, prompt, temperature). Plans also define unused `ai_basic/better/premium_prompts_daily` and `ai_model_tier` | Keep the limit semantics and admin controls; map modes onto them (§4) |
| 13 | Deployment region unspecified; CI assumed | Both SAM stacks deploy to **ap-northeast-2**; `.github/workflows` has only a Windows Flutter build; **no backend CI/CD, no Docker anywhere** | AWS section should pin ap-northeast-2; the plan introduces the repo's first backend CI, say so |
| 14 | ADR 0003 "states the new rules" | `docs/engineering/ai_v3_adaptive_planner.md` lists **explicit non-goals**: "LangGraph orchestration", "open-ended tool loop", "automatic per-request model routing", "direct GPT mutation tools". ADR 0002 is canonical | ADR 0003 must name each non-goal it reverses and give the reason (user dissatisfaction with one-shot V3, need for multi-turn and live feedback) |
| 15 | Composer design is new | `MusicSpecV3` / `GeneratedMusicBundleV3` was designed (docs + `v3_adaptive_architecture.yaml`), never implemented: GPT owns style/mood/sections/harmony/groove/relationships, never raw notes; a provider realizes bounded MIDI; candidate providers = GPT compact pattern + deterministic expansion, curated pattern provider, hybrid; selection by blind listening | The plan's Composer is the same idea. Align field names with `MusicSpecV3` and cite it as lineage; it will make ADR 0003 easier to accept |
| 16 | Eval sets must be created from scratch | `tools/live_chatbar_prompts.json` (123 categorized prompts), `test/fixtures/ai_v3_state_contract_cases.json`, row-rebuild fixtures, `v3_capabilities.yaml` with per-operation status | Seed the Quick Action and Conversational eval sets from these |
| 17 | Secrets handled via env | `llm_proxy/samconfig.toml` has a PostHog key and Sentry DSN in plain text | Do not copy that pattern; note it for cleanup |

## 2. What the plan gets right (keep as is)

- **Manifest → tools.** The client declares what it can do; the backend builds tools from it. V3 already does a weaker version (`supported_command_types` intersection). This is the right contract.
- **Stable IDs, typed commands, client-side risk classification, one undo entry per AI action, receipts from readback.** All already proven in V3 code; the plan keeps them.
- **Plan → approve → execute with `interrupt()`** for Goal mode; clarifying questions with tappable options (the widget `AiV3ClarificationOptions` already exists).
- **Model registry by role, three providers, caching hooks, fallbacks.** `llm_proxy` has adapters but no streaming, no Anthropic caching, and is OpenAI-only in production; the plan improves all three.
- **Docker-first, two deployable units, Redis streams per mode, no workflow engine.** Proportionate for the run lengths involved.
- **Composer as a separate specialist that writes notation, not notes**, with skills + pattern library + instrument catalog, and a slot for a fine-tuned renderer later.
- **Skills and knowledge per agent**, editable without code changes, gated by evals.
- **Observability and evals from day one.** The current system has no tracing and no labeled eval set; this is the single biggest process upgrade.

## 3. Comparison with standard agentic application flow

Measured against the patterns production agent systems converge on (tool-use loop with typed tools, plan-and-execute with human approval, orchestrator/worker delegation, durable execution, context engineering, retrieval, guardrails, evals, tracing):

| Pattern | Plan | Assessment |
|---|---|---|
| Typed tool loop | LangGraph `ToolNode` over manifest tools | Standard. Good |
| Plan-then-act with approval | Goal: plan → `interrupt(approve)` → phases; Quick Action: `CommandBatch` → execute | Standard. **Improve:** keep V3's "prepare all, then commit atomically" for Quick Action (the batch is already produced up front; execute it through `AiV3LocalTransaction`-style capture/verify/commit instead of command-by-command). For Goal, make each phase one compound undo entry and the run a stack of them, with run-level rollback on cancel |
| Orchestrator → specialist | Goal → Composer with `Send` fan-out | Standard. Good. Keep the Composer bounded (one model call per brief) |
| Durable execution | Postgres checkpointer + `interrupt()` | Right-sized. Add client-side idempotency by command UUID (V3 had `Idempotency-Key` + replay; carry it over) |
| Context engineering | Manifest cached, snapshot levels, `trim_messages` | Good. **Watch:** `AiV3CoreContextBuilder` allows up to 4 MB canonical bytes and real captures had median 13.5k input tokens. Enforce the `summary` level by default and fetch detail via queries |
| Retrieval | docs, examples, patterns, FAQ | Standard. The examples bank (retrieved few-shot) is the highest-leverage one for Quick Action |
| Guardrails | schema-validated commands, destructive confirmation, budget guard, injection rules | Good. Add: V3's rules "never invent IDs", "reply in the language of the request", "clarify with ≤1 question and distinct options", "imitate style traits, never a protected work" into `shared/` skills |
| Memory | short-term via checkpoints | **Gap:** no long-term user memory. Add a small `user_preferences` table (favourite genres, instruments, mix profile, language) written from accepted runs, read by Goal and Composer |
| Reflection / self-check | Composer validator, mix measure loop, judge | Good. Extend the measure loop with a **render-and-analyze** step (§4) so mastering targets are checked on actual audio |
| Multi-provider | LangChain chat models | Standard. Risk: structured-output and strict-schema differences across providers; the cross-provider smoke test in milestone 2 is essential, and Gemini's schema subset should drive the lowest common denominator for `CommandBatch`/`CompositionSpec` |
| Latency | ws → Redis stream → worker → ws | **Risk** for the Quick Action 1.5 s target: two Redis hops plus a model call. Measure early; if needed, run Quick Action inline in the gateway process (same code, no queue) and keep the queue for Goal |
| Observability / evals | Langfuse, CI evals | Standard. Good |
| Interop | first-party client only | Fine. Optional later: expose the manifest as an MCP server so external agents can drive Mixroom |

Overall: the plan is at or above the usual bar for a production agent system. The weak spots are execution atomicity (solved by reusing V3's transaction), latency on the quick path, and the missing long-term memory.

## 4. Making it better for music (the actual purpose)

These are the changes that most affect whether the output sounds good and fits the user's project.

1. **Reuse the mixing engine as the mixing tool.** Replace "LLM issues `mixer.set_gain` from numbers" with: the agent emits a `GoalVector` (`mix.apply_goal`: intents like gain/eq/compressor/reverb with descriptors such as `mud_cut`, `air_boost`, target rows, intensity, profile), the rule engine materializes concrete actions, the producer-trained ONNX models refine them, the transaction applies them, and the agent re-measures. Keep direct mixer commands only for explicit requests ("vocal up 2 dB"). This grounds mixing in real producer behaviour instead of model guesses, and every Goal run with feedback becomes training data through the existing `backend/training/` pipeline.
2. **Render-and-listen loop for mastering and review.** The engine can `exportMix` offline and `analyzeAudioForPrompt` the file. Use that as the measurement step for the master phase (integrated LUFS, true peak, spectral slope, stereo width against genre targets from `genre_profiles`), and optionally send the rendered preview to an audio-capable judge model. Engine work for true EBU R128 and a live master meter can come later; this works now.
3. **Align the Composer with `MusicSpecV3`** (sections with beat ranges/function/energy/density, roles with destination and instrument constraints, harmony with harmonic rhythm, groove with swing/syncopation/humanization/density, relationships to existing row/clip IDs, seed). It is the better-thought-out version of `CompositionBrief`, and it already distinguishes "GPT compact pattern + deterministic expansion" from a "curated pattern provider", which is exactly the plan's rule engine vs pattern library.
4. **Compose with samples, not only MIDI.** V3 has `sample.place` / `sample.replace` and a library index with role and BPM guessed from filenames; the plan only generates MIDI. Drums and textures often sound better from real one-shots and loops. Give the Composer a `samples` role option: pick from the library index by role/BPM/tags, place on a row, tempo-follow. Improve the index with the existing YAMNet classifier instead of filename guessing.
5. **Use the existing analysis for "improve my project".** Key estimation (chroma), tempo detection, YAMNet role classification, Basic Pitch audio→MIDI, and Spleeter stem separation already exist. The improve-existing flow can: detect key/tempo/roles → separate stems or transcribe audio to MIDI → re-arrange or re-harmonize → re-mix. That is a capability competitors lack; the plan should state it explicitly. Add chord detection and a beat/downbeat grid to the engine backlog, since they are the missing pieces for style conversion.
6. **Reference-track workflow.** `GoalVector` already has a reference mode. "Make it sound like this file" = analyze the reference with `analyzeAudioForPrompt`, derive loudness/spectral/width targets, run the mix loop toward them. Cheap to add, high perceived value.
7. **Candidates and regeneration.** For creative parts, have the Composer produce 2–3 candidates with different seeds, auto-score them (in-key ratio, density, range, groove match), render a short preview with `renderInstrumentClip`, and let the user pick or say "again, busier". The seed makes regeneration reproducible.
8. **Honour the instrument's playable range and the device's instruments.** The V3 context already carries `playable_pitch_ranges` per instrument; the Composer validator must use them. The catalog is the same 57 instruments everywhere, so skills can be written against known sounds ("mixroom.* 808 kit", "sfz.* strings").
9. **One-Button Mix profiles as taste presets.** `OneButtonMixProfiles` (Mixroom Producer, Warm & Spacious, Punchy & Energetic) are ready-made style biases; expose them as Goal-mode choices and as defaults in `user_preferences`.
10. **Chunking and caps.** 512 notes per command and the 8-bar composition cap in V3 instructions exist for good reasons (token and latency budgets). Keep per-section briefs at 8–16 bars and chunk inserts; it also keeps the per-phase 30 s target realistic.

## 5. Risks the plan should state more clearly

- **`audio_editor.dart` is ~104k lines and owns the command handlers, undo manager and chat UI.** The new `lib/ai_agent/` will call into it; expect coupling. Plan a thin `EditorCommandFacade` over the existing handlers rather than extracting them.
- **Mobile lifecycle.** iOS/Android suspend the app; V3 handled it with idempotent requests, 202 polling and foreground replay. The WebSocket design needs equivalent care: resume by `run_id`, replay unacknowledged `command.exec` frames with the same UUIDs, and treat a dead socket during a Goal phase as "pause", not "fail".
- **Engine addressing by index.** Engine calls address clips by list index while the model addresses them by `clipId`; V3 maintains the mapping. Reuse it.
- **No labeled eval data today.** The first few weeks must produce one; otherwise provider swaps and prompt edits are blind.
- **Quota ownership split.** Counters live in DynamoDB under `llm_proxy`; if V4 keeps its own counters in Postgres during coexistence, users could get double allowance. Decide: either V4 calls the existing reserve/finalize endpoints, or V4 owns limits and `llm_proxy` is read-only for old clients.
- **Local servers.** Repo convention is loopback-only local bridges; the plan binds the gateway on the LAN for phone testing. Make that explicit and opt-in.

## 6. Changes to apply to PLAN.md (prioritized)

> **Status 2026-11-23:** all Must and Should items below, plus Nice items 14 and 15, were applied to PLAN.md with these decisions from Siyam: keep and wrap the V3 executor; reuse the mixing engine; V4 owns limits in Postgres with a new `ai_goal_runs_daily`; Composer does MIDI and samples. Item 16 (MCP exposure) remains optional/unscheduled.

**Must (affects architecture or effort):**
1. §0 and §12: keep `lib/ai` executor, undo capture, command handlers, context builder, analysis, mixing engine; retire only the planner transport. Rename `lib/ai_agent/` as an evolution that wraps these.
2. §4: adopt the V3 command vocabulary (`row.*`, `clip.*`, `midi.*`, `effect.*`, `mix.apply_goal`, `sample.*`, …) and seed the manifest from `v3_contract_metadata.json` + `v3_capabilities.yaml`; add the missing commands (export/render, set key, set time signature, hosted-plugin effects on desktop, MIDI import).
3. §3.5 Mode 3 mix/master: use `mix.apply_goal` + rule engine + ONNX refinement as the mixing tool; render-and-analyze as the measurement step; keep direct mixer commands for explicit requests.
4. §3.5 Mode 2: execute the batch through a V3-style transaction (prepare all → apply → verify → commit one compound undo) rather than command by command.
5. §3.8: align `CompositionBrief` with `MusicSpecV3`; add the `samples` role; validator uses `playable_pitch_ranges`; renderers emit beats; 512-note chunking.
6. §9 / quotas: reuse `ai_limits` semantics and admin controls; map Mode 1 and 2 = 1 prompt, Goal run = N prompts or a new `ai_goal_runs_daily`; decide counter ownership during coexistence.
7. ADR 0003: explicitly supersede the adaptive planner's non-goals with reasons; cite `MusicSpecV3` as the Composer's lineage.

**Should:**
8. Move docs retrieval to milestone 4 using the user manual; add FAQ seeding from manual sections 21–27.
9. Add `user_preferences` (long-term memory) and the One-Button profiles as presets.
10. Add the improve-existing capabilities (stems, audio→MIDI, key/tempo/role detection) and the reference-track workflow to Goal mode.
11. Seed eval sets from `live_chatbar_prompts.json` and the state-contract fixtures.
12. Pin AWS region ap-northeast-2; note that this introduces the first backend CI; add `.env` hygiene note about existing plain-text keys.
13. Localization: en/ko/ja; carry over "reply in the request's language".

**Nice:**
14. Latency fallback: Quick Action inline in gateway if the queue hop breaks the 1.5 s target.
15. Candidate generation with seeds and preview renders in the Composer.
16. Optional MCP exposure of the manifest later.
