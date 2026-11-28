# Performance baseline

Measured on the local Mac with the CI Python 3.12 environment, Docker Redis 7 with AOF and a fake DAW. The bridge benchmark sent 35 serial tempo batches per checkout and discarded the first five. Percentiles are in milliseconds. No provider was called.

| Stage | Baseline p50 / p95 | Refactor p50 / p95 |
|---|---:|---:|
| Bridge round trip with Redis and fake DAW | 3.83 / 5.01 | 5.77 / 6.93 |
| Execution inside fake DAW | 0.37 / 0.42 | 0.35 / 0.41 |

Durable receipt writes add latency in this workload. An intermediate polling implementation measured 63.71 / 69.39 ms. The final implementation wakes the worker through a Redis receipt signal written in the same transaction as the receipt.

A separate smoke run used WebSockets, real Postgres, real Redis, the worker runner, a scripted model and the fake DAW. After replacing receipt polling with a durable wakeup, gateway acceptance was 25 ms, queued work waited 4 ms, context took 15 ms, and completion took 124 ms. It produced one verified edit and one undo entry. A new socket recovered the Postgres final reply after the Redis event stream was removed. These are single-run timings.

The gateway queue log, worker duration, context timers, model first-chunk and stream timings, provider usage logs and DAW run-step durations support profiling. First-model-token, provider inference, Flutter native execution, and render p50 and p95 require a representative device and provider workload. No user-facing latency improvement is claimed.
