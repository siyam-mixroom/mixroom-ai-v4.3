# Composer V2 test report

The reviewed base is `05af383f`. The clean baseline passed 301 backend tests with 5 skips and 9 subtests on disposable PostgreSQL and Redis. An earlier run without PostgreSQL failed two pre-existing WebSocket recovery fixtures at their local storage dependency. The focused Flutter baseline passed 425 tests with 4 skips before adding the chat-composer suite to the final command.

The final code revision `2c0de262` passed 323 backend tests with 6 opt-in skips and 9 subtests, 506 V3 proxy tests with 547 subtests, and 430 focused Flutter tests with 4 skips. Dart analysis reported no findings in the new metrics file and fixtures. Python type checking reported zero errors and warnings. Lint, contract checks, generated Flutter contract checks, customer docs, knowledge, patterns, AI IP boundary, and docs freshness passed. The disposable database migrated to the existing head.

| Gate | Evidence |
|---|---|
| Complete source and command limits | Deterministic fixtures cover failed, truncated, wrong-clip, mismatched-count and malformed source data. They check 256 versus 257 notes, preserving full note values and refusing a boundary that would cut a held note. |
| Shared context | The production fixture inserts a C to G/B change within one bar, forwards drums to bass and bass/chords to melody, and verifies insertion at the requested project beat. Independent sections still reach six concurrent writes in the fixture. |
| Provider safety | Tests cover multitrack MIDI, channels/programs, meter, tempo, original velocities, missing note-offs, timeout, explicit provider failure and fallback. |
| Music and selection | Tests cover extended/slash chords, secondary dominants, compound meter, seeded timing, candidate alternatives, preservation of source pitches, and improvement through two bounded in-memory evaluations. |
| Native MIDI | The macOS local-provider fixture generated MIDI with the installed MPS runtime and passed native Flutter/JUCE insertion, note timing/duration/velocity readback, Postgres receipt and Undo. A previous launch failed due to a missing transitive Brotli library in the scratch build. A complete local framework fallback resolved it. |
| Audio | Synthetic PCM fixtures verify sample peak, full-scale output, internal silence and stereo coverage. The native fixture exposed an existing shape mismatch with JUCE's nested `audioStats` payload. After the reader was corrected, the fixture verified an audible native master preview with measured PCM coverage, no true-peak claim, and no upload. |
| Mobile | The inherited iOS TLS hostname and Android SDK/emulator prerequisites remain open. Composer V2 mobile execution is unverified. |

Run the deterministic backend and contract checks from `backend/ai_agent` after configuring disposable migrated PostgreSQL and Redis.

```sh
UV_PYTHON=3.12 uv sync --locked --extra dev
UV_PYTHON=3.12 make test-local lint typecheck contracts docs-check knowledge-check patterns-check
```

Run the native case with compatible macOS debug framework dependencies and the local provider settings from the [setup guide](LOCAL_MIDI_LLM_SETUP.md).

```sh
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 AI_AGENT_NATIVE_MIDI_LLM=1 \
  UV_PYTHON=3.12 uv run pytest -q tests/test_ws_storage_integration.py -k 'real_native and midi_llm'
```

The model, project fixture and preview artifacts stay local. The native fixture sends no audio upload.

The standard macOS full-stack case passed in 76.75 s. The MIDI-LLM case with the audio query passed in 86.79 s, including startup and build. The worker took 17.55 s from dequeue through MIDI generation, application, and the measured master query.

## Completion increment

The clean `0497b637` baseline reproduced 323 backend passes, 6 skips and 9 subtests on disposable PostgreSQL and Redis. The first completion milestone passed 331 backend tests, 7 opt-in skips and 9 subtests. The V3 proxy passed 506 tests and 547 subtests, and the focused V3/V4 Flutter sweep passed 427 tests with 4 skips. The new native segmented case passed in 73.85 s and the standard macOS steering, cancellation and receipt-recovery case passed in 82.80 s.

The native segmented fixture initially failed because the V4 adapter had not enabled typed MIDI row references. The corrected fixture verifies both clips, exact row membership, the 64-beat range, 320 notes, the terminal receipt and a single Undo. The gateway kept public MIDI command validation unchanged and accepts the internal reference only for a client that advertises support. [Requirement-by-requirement acceptance](ACCEPTANCE.md)

Final local verification passed 337 backend tests with 8 opt-in or environment-dependent skips and 9 subtests. The optional NumPy run passed 111 focused tests including the audio fixtures. The listening fixture rendered four native pairs and the level-matching tool verified the audition files. The live local MIDI-LLM macOS case passed in 85.44 s and verified the generated notes, native master measurement, durable receipt and Undo. Dart analysis, Python type checking, lint, generated contracts, customer docs, knowledge and patterns checks passed. The isolated database migrated through revision `0009`.
