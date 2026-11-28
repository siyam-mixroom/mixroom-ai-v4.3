# 0004 Unified AI agent and recoverable DAW delivery

- Status — implemented locally, rollout pending
- Date — 2026-11-28
- Owner — AI Engineering
Supersedes the per-mode orchestration and delivery design in [ADR 0003](0003-ai-v4-agent-architecture.md).

## Decision

One LangGraph agent owns the conversation, tool selection, planning, user questions, verification and final response. Use `auto` on the wire. The existing Composer and producer workflow remain bounded music services. Their results return to the same agent for inspection, refinement or a partial-completion report.

Project facts come from Flutter and JUCE. The backend starts with a compact context and retrieves detailed evidence through manifest-filtered queries. LangGraph checkpoints hold the working plan and approval interruptions. The server limits rounds, actions and measured usage and stops repeated failures. Flutter independently checks access, command contracts, expected revision and verified transaction results.

Critical WebSocket operations use persistent Redis request and receipt records and ordered delivery. Postgres holds request identity, checkpoint data, terminal responses and quota accounting. The editor uses a local write-ahead journal to avoid duplicate mutations. An interrupted transaction with unknown outcome requires reconciliation against the project.

## Consequences

The existing V3 HTTP contracts and Flutter transaction components remain supported. V4 adds a replay extension to WebSocket version 1 and requires a coordinated gateway and worker rollout. Keeping LangGraph preserves approval checkpoints and avoids a second orchestrator. Redis and Postgres already exist in the stack and supply delivery and state ownership.

Future music services should accept bounded structured requests and return evidence through a tool. Use [the developer guide](../ai_agent_refactor/DEVELOPER_GUIDE.md) and repeat [the local checks](../ai_agent_refactor/TEST_REPORT.md).

Revisit when command schema ownership, the transaction boundary, provider cost controls or the resume protocol changes.
