# Unified agent architecture

```mermaid
flowchart LR
    Chat[Flutter chat] <-->|WebSocket v1| Gateway[FastAPI gateway]
    Gateway --> Pg[(Postgres runs, plan revisions, steering, approvals and receipts)]
    Gateway <--> Redis[(Redis job and delivery streams)]
    Redis <--> Worker[Worker lease]
    Worker --> Agent[Primary LangGraph agent]
    Agent --> Checkpoints[(LangGraph checkpoints)]
    Checkpoints --> Pg
    Agent --> Comparison[Bounded project and preview comparisons]
    Agent --> Docs[Approved help and on-demand queries]
    Agent --> Production[Bounded production workflow]
    Agent --> Composer[Composer and pattern retrieval]
    Production --> Composer
    Production --> Mix[Producer-trained mix resolver]
    Agent --> Bridge[DAW bridge]
    Production --> Bridge
    Bridge --> Redis
    Chat --> Journal[Local request, batch and completion journal]
    Chat --> Delivery[Flutter command and query dispatcher]
    Delivery --> Journal
    Delivery --> Executor[Flutter prepare, apply, verify and undo]
    Executor --> JUCE[JUCE audio engine]
```

The graph in `graphs/agent/graph.py` decides whether to answer, ask, inspect, plan, or act. It starts with an essential project snapshot and retrieves detail through manifest-filtered read tools. The same graph evaluates receipts and decides how to continue after a production result. The production workflow keeps its plan checkpoint and uses the existing composition, arrangement, mix and master algorithms. The workflow can report partial completion with prior receipts.

`plan_update` accepts a bounded objective, acceptance criteria and dependency graph through a revision check. The plan is stored in the graph checkpoint and the latest revision can be replayed from the run record. The same agent sees new steering instructions between tools or transactions. It can use targeted MIDI, mix and analysis tools after a build, and compare selected project changes and measured preview output. Project revision is checked at the DAW transaction boundary, with exact revision binding for production approvals.

V4 owns `contracts/command_catalog.json`, `query_catalog.json` and `ws_frames.schema.json`. Python reads the catalogs and wire schema directly. CI checks that the Flutter identifiers and adapter flags generated from them are current. Flutter sends only the capabilities its app implements. The compatibility adapter still uses the shared prepared editor transaction. [Developer guide](DEVELOPER_GUIDE.md)

See [communication architecture](COMMUNICATION_ARCHITECTURE.md) for delivery and [ADR 0004](../adr/0004-unified-agent-runtime.md) for rationale.
