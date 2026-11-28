# Unified agent architecture

```mermaid
flowchart LR
    Chat[Flutter chat] <-->|WebSocket v1| Gateway[FastAPI gateway]
    Gateway --> Pg[(Postgres runs, quota and final replies)]
    Gateway <--> Redis[(Redis job and delivery streams)]
    Redis <--> Worker[Worker lease]
    Worker --> Agent[Primary LangGraph agent]
    Agent --> Checkpoints[(LangGraph checkpoints)]
    Agent --> Docs[Approved help and on-demand queries]
    Agent --> Production[Bounded production workflow]
    Agent --> Composer[Composer and pattern retrieval]
    Production --> Composer
    Production --> Mix[Producer-trained mix resolver]
    Agent --> Bridge[DAW bridge]
    Production --> Bridge
    Bridge --> Redis
    Chat --> Journal[Local batch journal]
    Journal --> Executor[Flutter prepare, apply, verify and undo]
    Executor --> JUCE[JUCE audio engine]
```

The graph in `graphs/agent/graph.py` decides whether to answer, ask, inspect, plan, or act. It starts with an essential project snapshot and retrieves detail through manifest-filtered read tools. The same graph evaluates receipts and decides how to continue after a production result. The production workflow keeps its plan checkpoint and uses the existing composition, arrangement, mix and master algorithms. The workflow can report partial completion with prior receipts.

`plan_update` accepts a bounded objective, acceptance criteria and dependency graph through a revision check. A plan is stored in the conversation checkpoint and emitted as task progress. The primary agent can revise the plan and use targeted MIDI, mix and analysis tools after a build. Project revision is checked at the DAW transaction boundary, with exact revision binding for production approvals.

The catalog consumed by V4 is `contracts/command_catalog.json`. Its generator reuses the V3 argument schemas and combines them with V4 command and description sources. Flutter keeps its shipped execution contract and capability allowlist. Additions pass through the [developer guide](DEVELOPER_GUIDE.md).

See [communication architecture](COMMUNICATION_ARCHITECTURE.md) for delivery and [ADR 0004](../adr/0004-unified-agent-runtime.md) for rationale.
