# 0004 Unified AI agent and recoverable DAW delivery

- Status — implemented locally, rollout pending
- Date — 2026-11-28
- Owner — AI Engineering

Supersedes the per-mode orchestration and delivery design in [ADR 0003](0003-ai-v4-agent-architecture.md).

## Decision

One LangGraph agent owns the conversation, tool selection, planning, user questions, verification and final response. Use `auto` on the wire. The existing Composer and producer workflow remain bounded music services. Their results return to the same agent for inspection, refinement or a partial-completion report.

Project facts come from Flutter and JUCE. The backend starts with a compact context and retrieves detailed evidence through manifest-filtered queries. LangGraph checkpoints hold the working plan and approval interruptions. The server limits rounds, actions and measured usage and stops repeated failures. Flutter independently checks access, command contracts, expected revision and verified transaction results.

Critical WebSocket operations use Redis for ordered delivery. Postgres stores issued edits, first verified receipts, exact approvals, task plan revisions and bounded steering alongside request identity, checkpoints, terminal responses and quota. The editor journals edits before execution and retains final replies until a saved project transcript contains the same ID and text. A replacement worker can continue from a checkpoint whose run, receipts and DAW digest agree. Other interruptions require reconciliation against the project.

The editor binds **Import as AI reference** to the submitted draft locally. Its turn journal retains that restriction across reconnect and application restart. Before dispatch, the client checks that the entire batch creates MIDI on new instrument tracks. A segmented part can refer to a MIDI row created earlier in the same transaction. A batch targeting existing material receives a refusal before any editor action. A batch delayed in the journal stays tied to the turn that received it, so a cancellation or a new turn ends that batch’s authority. An independent subsequent request uses its own permissions.

The canonical V4 catalog and query and WebSocket schemas generate Flutter wire identifiers and capabilities. Released V3 assets retain their own versioning. Flutter's V4 adapter bridges to the shared prepared-action executor.

The optional `analysis.peak_trial` capability is registered in the gateway catalog before a Mac debug client advertises it. Older clients still negotiate the existing command and query set. The primary agent sees `refine_true_peak` only when the client advertises that read query and mutable fader capability. It cannot call the raw trial query. The meter stays on the editor machine and the agent receives evidence through the existing V4 query response. [Composer evaluation](../composer_v2/EVALUATION_SPEC.md)

## Consequences

The existing V3 HTTP contracts and Flutter transaction components remain supported. V4 adds a replay extension to WebSocket version 1 and requires a coordinated gateway and worker rollout. Keeping LangGraph preserves approval checkpoints and avoids a second orchestrator. Redis and Postgres already exist in the stack and supply delivery and state ownership.

Future music services should accept bounded structured requests and return evidence through a tool. Use [the developer guide](../ai_agent_refactor/DEVELOPER_GUIDE.md) and repeat [the local checks](../ai_agent_refactor/TEST_REPORT.md).

Composer V2 uses the existing Compose and Produce tools. It selects in-memory MIDI candidates before the verified transaction and supplies symbolic findings with the resulting tool receipt. Its experimental local runtime does not own sessions or DAW state. [Composer V2 architecture](../composer_v2/COMPOSER_V2_ARCHITECTURE.md)

Direct Compose uses an internal row reference for segmented MIDI when the editor advertises support. It places every segment in one prepared transaction. Produce retains the physical clip IDs and offsets from verified placements and checks the revision again before any additional batch. The primary agent can also measure existing MIDI through the read-only `evaluate_midi` tool. [Composer acceptance record](../composer_v2/ACCEPTANCE.md)

Local V4 Compose and Produce default to Direct MIDI. Produce pins the provider at plan approval. Explicit pitch-sequence and chord-tone constraints are checked before the existing editor transaction. The worker logs the provider and receipt count after the editor verifies a local Compose edit. [Direct MIDI Produce](../composer_v2/DIRECT_MIDI_PRODUCE.md)

Revisit when command schema ownership, the transaction boundary, provider cost controls or the resume protocol changes.

## Verified production continuation

An approved production records its verified project revision and remaining section roles in the goal checkpoint. A later user turn may continue missing work after the worker reconciles that revision and current access. The original approval is consumed. Native evidence and terminal reporting are covered by the [production reliability report](../composer_v2/PRODUCTION_RELIABILITY.md).

A capable Mac debug client can also advertise `analysis.midi_trial`. The primary agent can use `refine_midi` to compare a revision-bound phrase variation before opening the existing durable MIDI replacement approval. The shared executor rechecks the project revision and records a single transaction. Post-commit render evidence is tied to the resulting revision. [Music Intelligence V2](../composer_v2/MUSIC_INTELLIGENCE_V2.md)

V2.1 MIDI approval uses `ask.user` with the existing `pick_candidate` mode. Its option references are local, opaque audition grants. The durable mutation frame includes the expected source and selected render fingerprints, common window and chosen preview reference. The editor completes asynchronous validation and then checks the exact grant synchronously immediately before the undoable write. The worker distinguishes failed comparison, a completed no-change comparison, and committed PCM equivalence. [Refinement contract and limits](../composer_v2/MUSIC_INTELLIGENCE_V2.md)

Local Direct MIDI Produce pins its workflow and shared musical parameters in the approved plan. Dependent parts receive bounded, verified candidate or committed MIDI. Missing required context stops the dependent part. Additive accompaniment keeps existing clips and global settings intact. [Direct MIDI Produce and acceptance](../composer_v2/DIRECT_MIDI_PRODUCE.md)

For large device catalogs the agent can retrieve exact instrument IDs with `find_instrument`. Command validation still checks the complete device manifest. A verified in-place hat edit returns the number of changed hats, added fill attacks and preserved kick/snare hits in the same batch receipt.
