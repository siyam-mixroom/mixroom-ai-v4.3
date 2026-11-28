# Legacy inventory

| Classification | Components | Evidence or retirement condition |
|---|---|---|
| ACTIVE | Primary agent graph, WebSocket gateway, worker, DAW bridge, Flutter session and editor handoff | `AI_AGENT_BASE_URL` enables the editor session, `auto` queues `jobs:agent`, and the worker registers the primary agent. |
| ACTIVE | Goal graph, production plans, mixing and sweeper | `produce` and `produce_decide` invoke the bounded workflow. The worker calls the sweeper and tests exercise production phases. |
| SHARED | V3 context, contracts, preparer, resources, mix materializer, executor and transactions | The editor's V4 adapter constructs a V3 plan and runs the existing prepared bundle and driver. |
| SHARED | Composer, pattern data, production MIDI validation, mix resolver, JUCE queries | Both targeted composition and production call these paths. Docker packages the reused proxy resolver. |
| COMPATIBILITY | V3 planner, cloud LLM service, chat pipeline and clarification UI | The editor uses V3 when V4 is disabled. Several UI and transaction helpers are also used by V4. Retire planning only after the V4 rollout and released-client gate. |
| COMPATIBILITY | Proxy v3 route and both frozen contract versions | SAM routes and client protocol versions remain active. V4 catalog generation extracts argument schemas from these assets. |
| COMPATIBILITY | Provider-shaped legacy proxy response route | SAM retains the deployed, gated route. Verify supported client population and operational dependencies before retirement. |
| ACTIVE | Proxy mixing, comment assistance and producer training | App, admin, and Docker mix-resolution wiring remain in use. |
| DEAD | Early `ActionExecutorService` and unregistered-job `skeleton` | See [deletion manifest](DELETION_MANIFEST.md). |
| DEPRECATED | Historical per-mode architecture descriptions and compatibility graph wrappers | Runtime uses the agent stream. Goal graph adapters still cover production checkpoints and standalone deterministic tests. |
| UNCERTAIN | Remaining overlapping proxy code, prompt literals, training scripts and admin helpers | Deployment and installed-client reachability is incomplete. Retain pending direct evidence. |
