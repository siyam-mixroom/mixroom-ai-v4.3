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

## Music Intelligence verification

The clean `b987565c` baseline reproduced 337 backend passes, 8 skips and 9 subtests on disposable PostgreSQL and Redis. The Flutter JSON reporters established the difference between the historical 430 and 427 counts. The shared test IDs and skips match. `git diff 0497b637 b987565c -- test` found no added, removed or renamed test files. The two invocations are reproducible with Flutter's JSON reporter.

```sh
flutter test --no-pub --reporter json test/ai_agent_*_test.dart test/ai_v3_*_test.dart
flutter test --no-pub --reporter json test/ai_agent_*_test.dart test/ai_v3_*_test.dart \
  test/ai_chat_draft_while_thinking_contract_test.dart
```

The shorter command on `b987565c` yielded 427 passes and 4 skips. The expanded command on `0497b637` and the unchanged completed tests on the V1 worktree yielded 430 existing passes and 4 skips. These three IDs come from `test/ai_chat_draft_while_thinking_contract_test.dart`.

- `thinking keeps the reused chat composer editable and focusable`
- `thinking exposes Stop and only V4 can send a follow-up`
- `finishing or stopping a request does not erase a typed draft`

The historical summary logs do not preserve their full command lines. The recreated invocations produce both reported counts and account for the exact three IDs. The V1 sweep passed 431 focused Flutter tests with 4 skips, adding only the verified waveform identity test. All existing IDs and their statuses match the expanded baseline.

The V1 backend suite passed 369 tests with 10 skips and 9 subtests. The V3 proxy passed 506 tests and 547 subtests. Python type checking reported zero errors and warnings. Ruff, contract schemas and generated Flutter identifiers, docs freshness, AI IP boundary, customer docs, knowledge and patterns checks passed. The disposable database migrated to head `0009`.

Use Flutter 3.47.4, macOS with Xcode and CocoaPods, a disposable migrated PostgreSQL and Redis, and FFmpeg with `ebur128` and true-peak support. The Python path should point to the locked backend virtual environment with the package installed. The test sets the loopback gateway and passes the two local executable paths to Flutter. The debug app needs compatible bundled FFmpeg runtime libraries, supplied with `MIXROOM_DYLIB_FALLBACK_DIR` when the checkout lacks them.

```sh
cd backend/ai_agent
UV_PYTHON=3.12 uv sync --locked --extra dev
UV_PYTHON=3.12 uv run --locked alembic upgrade head
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_WAVEFORM_PYTHON="$PWD/.venv/bin/python" AI_AGENT_WAVEFORM_FFMPEG="$(command -v ffmpeg)" \
  UV_PYTHON=3.12 uv run --locked pytest -q tests/test_ws_storage_integration.py \
  -k 'real_native and (waveform or peak)'
UV_PYTHON=3.12 uv run --locked --with numpy pytest -q tests/test_composer_technical_audio.py tests/test_live_waveform.py
```

The `waveform` case runs the primary agent with scripted tool choices and uses actual native JUCE WAVs for master, clip and row measurements. It verifies EBU R128 values, sample geometry, artifact hash, run, query, revision and range. The `peak` case calibrates an original tone with a built-in EQ and uses the same agent to compare candidates, commit one fader trim and verify the durable receipt and active gain. The fixed demuxer is covered with an exact periodic PCM fixture. FFmpeg's format autoprobe had mistaken the native PCM for MPEG-TS on this host. Cancellation, steering, incompatible evidence and stale revisions have deterministic selection coverage. A running bounded native export may complete after a cancelled request. Its result cannot authorize a later write. Temporary artifacts are deleted on return. Later render requests prune process-termination leftovers older than ten minutes.

The macOS peak isolation fixture verified the saved audio-state fields and live revision before commit, plus track data, transport and native EQ identity and parameters after commit and Undo. The 48 kHz stereo fixture measured −0.4 dBTP at −0.6 LUFS, then −1.2 dBTP at −1.4 LUFS after the trim. Candidate and final hashes matched. The case also rendered and rejected a trim on a silent row, verified identical baseline and rejected-candidate hashes, checked artifact cleanup and confirmed there was no edit for an already-safe result. The full fixture took 102.37 s including build and startup, with 5.514 s in the worker for the accepted refinement, its renders and durable receipt. The desktop `segmented` regression passed in 83.28 s. The `standard` fixture passed in 97.28 s with active steering, cancellation, permission changes and receipt recovery. The optional NumPy waveform suite passed all 16 tests.

The final `waveform` fixture passed in 90.50 s including build and startup. The work from agent dequeue through piano placement and all three waveform scopes took 7.074 s. Raw benchmark diagnostics, final test logs and the paired Flutter JSON reporters are retained in `~/Desktop/MixRoom/composer-v2-evaluation/live-intelligence/`.

The V4 debug meter is verified only on macOS. The inherited iOS simulator gate requires the pinned FFmpeg x86_64-compatible build and CocoaPods fetching the ONNX Runtime archive with valid TLS. Android SDK platforms 35 and 36, platform-tools, NDK `28.2.13676358`, an API 29+ emulator and host port forwarding are needed for the Android lifecycle fixture. See the [platform gate instructions](../ai_agent_refactor/TEST_REPORT.md). No real semantic inference or producer ratings are present. [Semantic checkpoint review](LICENSE_AND_PROVENANCE.md) · [Benchmark and listening results](BENCHMARK_REPORT.md)

## V4 production reliability

The [production reliability report](PRODUCTION_RELIABILITY.md) records the comparison against `06ba4b2c`, fixture commands and scoped verification.

The reviewed baseline `06ba4b2c` passed 369 backend tests with 10 skips and 9 subtests. The reliability checkout passed 375 backend tests with 12 opt-in skips and 9 subtests. The V3 proxy passed 506 tests and 547 subtests. The focused Flutter run passed 489 tests with 4 skips, including the 58 existing assistant action flow tests. Full Flutter on the baseline and reliability checkout each had 4,596 passes, 28 skips and the same 26 failing tests. The comparison matched relative file paths and test names. Python type checking reported zero errors and zero warnings. Ruff, contract schemas and generated Flutter contract checks, the AI IP boundary, knowledge, patterns and docs freshness checks passed.

A fresh disposable PostgreSQL database migrated to `0009`, the current head. The optional `alembic check` reported the same pre-existing differences on both trees. LangGraph creates its own checkpoint tables and migrations own the four HNSW indexes that Alembic's ORM comparison flags. This increment carries no migration.

The measured native production run `36452458` completed its worker segment in 145.454 seconds. JUCE rendered the four contiguous windows below as stereo 48 kHz PCM. A 3.4 dB level adjustment followed the initial full-window measurement. The four post-adjustment windows each met the −1.0 dBTP ceiling. The app persisted the completion message. The fixture verified all 20 required section parts, 24 physical MIDI clips, durable receipts, correct duration and Undo back to an empty arrangement.

| Window in quarter-note beats | Duration | Integrated loudness | True peak | WAV hash prefix |
|---|---:|---:|---:|---|
| 0–60 | 30 s | −14.4 LUFS | −1.8 dBTP | `084f96e5272a` |
| 60–120 | 30 s | −14.4 LUFS | −1.5 dBTP | `ed1027ac5f2d` |
| 120–180 | 30 s | −14.2 LUFS | −1.1 dBTP | `6e902be4c74e` |
| 180–240 | 30 s | −14.4 LUFS | −1.5 dBTP | `ed1027ac5f2d` |

The native `standard` and `peak` cases passed in the same matrix, including active steering during approved production, stale and duplicate approval, worker receipt recovery, permission revocation, cancellation rollback and the restricted peak trial. The scripted master fault tests prove that an export exception, missing waveform or wrong-revision waveform preserves the arrangement and reports partial completion. The missing instrument map fixture stops before approval or mutation.


A repeat run with the original typo in the user message and no structured duration argument also verified 120 seconds, all 20 parts and the same measured maximum of −1.1 dBTP. Its worker segment took 100.884 seconds. PostgreSQL recorded the actual macOS editor manifest advertising the waveform capability, and the fixture bound all window evidence to the active project revision.

The standalone signed macOS debug app was built with a loopback `AI_AGENT_BASE_URL` and explicit `AI_AGENT_WAVEFORM_PYTHON` and `AI_AGENT_WAVEFORM_FFMPEG` paths. The app launched and initialized JUCE and FFmpeg. The local gateway passed PostgreSQL and Redis readiness and an authenticated V4 handshake. The local worker loaded the existing OpenAI configuration with `AGENT_TOKEN_BUDGET=300000`. The handshake did not invoke a model.

The native `waveform` regression passed with verified master, clip and row evidence. The native `mix_scopes` regression passed with an imported tone and playable MIDI. It verified row, group and master edits, muted and silent refusals, durable rollback receipts and complete Undo. This fixture ran without the optional waveform evaluator and used native PCM to establish mix eligibility. An unavailable installed instrument asset remains a separate native fault-injection case.

## Vlog arpeggio regression

The macOS `vlog_pitch_range` case passed through a cold V4 session, approval, composition, arrangement, mix, measured mastering and Undo. The gateway received MIDI 60–79 for Tubular Bells. The native editor committed the arpeggio's 60 notes in that range and completed the 120-second scripted arrangement. The regression also confirms that rendering the same scripted notation without the range produces MIDI 81 and 82. No hosted model call was made.

The backend suite passed 375 tests with 13 opt-in skips. The focused Flutter suite passed 489 tests with 4 skips. Python type checking and contract generation checks passed. The rebuilt standalone app was opened against the existing local V4 backend.

## Music Intelligence V2

The reviewed starting point is `71d09b4049d29f608d9724b178c0cd1d3202f044`. Its existing macOS `two_minutes` and `vlog_pitch_range` fixtures both passed. Each verified 120 seconds, 20 required and verified section parts, 24 clips and four audible contiguous native windows. The vlog fixture checked all 60 tubular-bell notes against the advertised 60–79 range.

The fault-injection test `test_stopped_segmented_part_cannot_be_duplicated_by_continuation` commits the first physical segment and interrupts the next command for composition and section copying. The continuation attempt issues zero batches in each case. The production completion test checks whether the primary agent resumes after a verified build that includes additional requested work.

The native `phrase_refinement` case scripted the model's tool selection. Flutter, native JUCE with the original upright piano and built-in EQ, FastAPI, WebSocket delivery, worker, PostgreSQL and Redis were real. The original two-bar melody has one exact adjacent repeat. The accepted candidate reduced that count to zero by extending the final note from 0.5 to 1.0 beats. The fixture checks the candidate and baseline share one revision, the final render has a new revision, and the candidate and final WAV hashes match. It checks settled disk and editor state before the write, the durable approval and exactly one edit receipt, the unrelated audio source, EQ parameters, transport, and one-step Undo.

Each render is four seconds of 48 kHz stereo. All three measured −31.0 LUFS integrated and −19.1 dBTP. The level-matched new listening pair measured −23.0 LUFS in both takes. The original four listening pairs were retained. There are no human ratings. The existing `peak` fixture also passed with its calibration, rejection, accepted trim, saved state and Undo assertions.

The first MIDI test exposed a client confirmation that could outlast the issued command. The final workflow uses the existing durable graph approval before issuing the command. The next run proved edit and Undo in Flutter and found an assertion reading duration from the wrong waveform field. The harness now checks frame count divided by sample rate.

With the local waveform prerequisites above, run this fixture from `backend/ai_agent`. Set `AI_AGENT_NATIVE_MIDI_CAPTURE` only when retaining WAVs in a new empty local directory for the listening corpus.

```sh
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_WAVEFORM_PYTHON="$PWD/.venv/bin/python" \
  AI_AGENT_WAVEFORM_FFMPEG="$(command -v ffmpeg)" \
  UV_PYTHON=3.12 uv run --locked pytest -q tests/test_ws_storage_integration.py \
  -k 'real_native and (phrase_refinement or peak)'
```

Copy the existing listening corpus into a separate working directory and add the verified pair. The browser layer loads only the ten level-matched WAVs and the blank score form.

```sh
uv run --locked python -m ai_agent.evals.composer.native_listening \
  "$COPIED_CORPUS" --phrase-capture "$AI_AGENT_NATIVE_MIDI_CAPTURE"
```

Share the HTML and level-matched WAV files together, keeping raw renders, evidence files and answer keys private. Local reports and the blind-only bundle are under `~/Desktop/MixRoom/composer-v2-evaluation/music-intelligence-v2/`.

The live OpenAI runner skips by default. The authorized runner and comparison procedure are in the [implementation and experiment record](MUSIC_INTELLIGENCE_V2.md). Hosted usage, semantic inference, release builds and iOS/Android remain unverified.

The local backend suite passed 398 tests, with 15 opt-in or platform skips and 9 subtests. V3 proxy passed 506 tests and 547 subtests. The focused Flutter suite passed 489 tests with 4 skips. Ruff, Python type checking, generated contracts, customer docs, knowledge, patterns and AI IP boundary checks passed. Type checking reported zero errors and warnings. The disposable migration reached `0009 (head)`.

The repository-wide Flutter run had 4,596 passes, 28 skips and the same 26 failures as the archived production-reliability run. The comparison matched relative test path, name and outcome after normalizing the time-derived Invitation Destination fixture labels. It found zero added, removed or changed outcomes.

The final standalone macOS phrase case passed in 78.20 seconds with the durable approval assertion and sampled-instrument asset check. The opt-in OpenAI case skipped. A rerun alongside the full Flutter suite saved the verified edit and Undo but stalled during fixture teardown. The serial run completed teardown successfully.
