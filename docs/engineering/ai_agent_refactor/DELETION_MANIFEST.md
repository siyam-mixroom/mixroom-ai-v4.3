# Deletion manifest

| File and symbols | Purpose | References and reachability | Replacement and compatibility | Risk and verification |
|---|---|---|---|---|
| `lib/ai/_old_action_executor_service.dart`, `ActionExecutorService` and its private JUCE mixer helpers | Execute early generic mixer actions directly by row and plugin name. | Repository-wide tracked text search for the filename and class found only the defining file. Dart import, export, package asset, route, platform and test path review found no loader. | The active prepared transaction path in the editor and `ai_v3_transaction.dart` owns execution. Released V3 HTTP transport and app binaries retain their behavior. | Low. Pinned Dart analysis and V3 transaction and planner suites cover the current paths. |
| `backend/ai_agent/ai_agent/graphs/dispatch.py`, `skeleton` | Milestone placeholder that echoed a project snapshot for unregistered modes. | Search found only the fallback call and milestone documentation. The gateway schema accepts `auto`, queues the agent, and registers that handler before execution. | Unsupported queued job modes now fail explicitly. The V3 HTTP APIs and registered production test adapters continue to work. | Low for the configured runtime. The agent registration and gateway tests cover the live path. |

The runtime also removed its Pub/Sub reply listener and callback-level `BudgetExceeded` exception. Critical receipt waits and graph-level budget checks replace these internal paths. The budget and receipt regression tests exercise those replacements.

Superseded architecture prose was labelled historical. Checkpoints, contract assets, compatibility handlers, Composer patterns and producer training assets remain in the repository.

The worker now loads the existing Postgres session and capability records. The unused `session_meta` Redis cache and its read and write helpers were removed. The gateway created that cache solely for the worker. Existing cache keys expire under their original TTL. The real-storage integration tests exercise worker startup and receipt recovery with the database records.
