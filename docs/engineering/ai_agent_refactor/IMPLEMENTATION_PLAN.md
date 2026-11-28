# Implementation plan

Baseline commit `c8584a968`. Local branch `siyam/pro-000-unified-agent-reliability`. Scope is the existing checkout and disposable local fixtures.

1. Trace editor, gateway, worker, LangGraph, DAW bridge, and legacy entry points. Capture deterministic checks on the CI Python and pinned Flutter versions.
2. Keep the existing primary graph and production algorithms. Require a user choice for the exact plan revision. Return production results to the agent, with pending, completed, partial, cancelled and failed outcomes.
3. Add checkpointed working plans, configurable model and operation limits, project-scoped history, and repetition and failure guards.
4. Bind retry identities in Postgres. Give critical operations ordered Redis records and first-receipt semantics. Fence workers, serialize cancellation and completion, and retain final responses in Postgres.
5. Reconnect the Flutter session with fresh credentials, resume by cursor, and journal every batch before execution. Keep the transactional executor and native bridge as the mutation boundary.
6. Retire the isolated unused executor after proving reachability and running regression checks.
7. Complete migration, contract, fault and local performance checks. Keep supported V3 planner paths, the command catalog generator, Composer patterns, mix resolution and user project shapes.

The next deployment increment needs a compatible gateway and worker rollout, observed Redis persistence and failover, device fault tests, provider cost validation, and producer listening. Gates and remaining coverage are in [TEST_REPORT.md](TEST_REPORT.md) and [MIGRATION_AND_ROLLBACK.md](MIGRATION_AND_ROLLBACK.md).
