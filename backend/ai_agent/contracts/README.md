# AI V4 contracts

Single source of truth shared by `backend/ai_agent` (Python) and `lib/ai_agent` (Dart). Generate Dart models from these files; do not hand-copy.

| File | What | Owner |
|---|---|---|
| `command_catalog.json` | The 61 commands the agent may issue: 55 V3 types (strict argument schemas extracted from `backend/llm_proxy/src/common/v3_contract_assets/`) + 6 new ones. Each has `destructive`, `mutating`, `execution` (`transactional` / `staged_job` / `immediate`) and an optional `output` port. **Generated** by `tools/extract_v3_catalog.py`; edit `new_commands.json` or `command_descriptions.json` and re-run. | backend |
| `new_commands.json` | Hand-written definitions of the V4-only commands. | backend |
| `command_descriptions.json` | One-line tool descriptions for the V3 commands (V3 kept this in its system prompt). | backend + DAW |
| `queries.json` | Read-only queries the client answers (`project.snapshot`, `analysis.*`, `library.search`, …) with strict param schemas and the client code that backs each. | DAW |
| `capability_manifest.schema.json` | What the client sends in `hello`: implemented command/query names, instruments (with `playable_pitch_ranges`), effects, hosted plugins (desktop), limits, access. | DAW |
| `ws_frames.schema.json` | Every frame on `/v1/ai/ws`, both directions, discriminated by `type`. Includes the atomic `command.exec_batch` / `command.result` pair, `ask.user` / `user.choice`, `run.status`, resume and staged-job progress. | backend |
| `composition.schema.json` | `CompositionBrief` (Production or primary agent → Composer), `CompositionSpec` (Composer → client renderer, compact notation), `GeneratedMusicBundle` (renderer output). Follows the MusicSpecV3 design. | backend + DAW |
| `song_plan.schema.json` | `SongPlan` and `DiffPlan` shown for approval and consumed by the execution phases. | backend |

Conventions: targets are stable ids (`row_id` int, `clip_id` string, `effect_instance_id`, `group_id`); new resources are referenced through the producing command's `output` port; units are beats; velocities 0..1; all objects are `additionalProperties: false`.

The [delivery extension](../../../docs/engineering/ai_agent_refactor/PROTOCOL_SPECIFICATION.md) documents replay negotiation and session binding.

Validate everything with `python tools/check_contracts.py` (stdlib + `jsonschema`).
