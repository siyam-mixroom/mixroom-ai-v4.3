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

## Music Intelligence V2.1

V2.1 starts at reviewed `13dc72ed16e501708ea00ea92b858059760a80dd`. The first evidence repair ran the original macOS fixture through exact decoded PCM and render-state matching at `704eb98e`. The expanded fixtures use a scripted primary agent with actual Flutter, JUCE, gateway, PostgreSQL, Redis, receipts and Undo. Phrase, chord and stale-approval fixtures passed against the candidate-search implementation at `542203ce`. Bass initially refused with `missing_reliable_kick_mapping` and passed all four variants after `9c355626` advertised instrument kick labels. The peak regression also passed at `9c355626`. The legacy `phrase_refinement` fixture passed in 79.60 s with the value-based accent assertion included in `4b32ba34`. The reruns share macOS arm64 27.2.1, Xcode 27.2, Flutter 3.47.4, Dart 3.13.3, Python 3.12.16 and FFmpeg 9.0.2.

Run native tests serially, separately from the Flutter unit suite. Use macOS debug, matching JUCE and FFmpeg frameworks, an absolute Python and FFmpeg path, a loopback disposable `_test` PostgreSQL database at migration head and loopback Redis. Use fresh artifact paths. Existing generated CocoaPods version stamps are machine-specific.

```sh
cd backend/ai_agent
uv run --locked alembic upgrade head
mkdir -p "$CAPTURE_DIR"
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_NATIVE_MIDI_PILOT=1 AI_AGENT_NATIVE_MIDI_CAPTURE="$CAPTURE_DIR" \
  AI_AGENT_WAVEFORM_PYTHON="$PWD/.venv/bin/python" \
  AI_AGENT_WAVEFORM_FFMPEG="$(command -v ffmpeg)" \
  uv run --locked pytest -vv -rP tests/test_ws_storage_integration.py \
  -k 'real_native and (midi_phrase_v21 or midi_bass_v21 or midi_chord_v21 or midi_stale_v21)'
```

Normalization, crossfade, replacement at the same asset path with the original modification time, and an unavailable preview each produced a durable `stale_state` receipt without a write. Decline issued no command. The native editor kept the intervening edit or the unchanged source and its prior Undo depth. The Flutter preview unit test also uses an injected clock and a fresh preview store to cover expiry and process restart.

### Native examples

These are the predeclared first examples in each family. Starts in the MIDI column are clip-local beats. The ranges use project quarter-note beats in the 120 BPM fixture. Each case selected an alternative, kept the reference tracks, preserved the preapproval project, rendered the unchanged original twice and verified exact selected MIDI and candidate PCM after Apply. One Undo restored all source notes, unrelated clips and the original Undo depth. The actual hashes and approval/command receipts remain in the private `final-captures` directory.

| Request | Before → approved → observed MIDI | Editable / render range | Original → approved and observed LUFS / dBTP | Original → approved and observed PCM SHA-256 prefix |
|---|---|---|---|---|
| Develop the repeated melody with accents, keeping pitches and attacks | Velocities at beats 5 and 6 changed from `.55/.55` to `.47/.63`. The applied values were `.47/.63`. | `[8,12]` / `[7,13.5]` | −31.5 / −19.0 → −31.2 / −18.0 | `5ed8033def71` → `d41789c1a8ed` |
| Move selected bass attacks toward the kick and preserve the pitches and kick | Pitches 45 and 40 moved from `6.0625/7.0625` to `6/7`. Those onsets were observed after Apply. | `[4,12]` / `[3,13.5]` | −21.7 / −9.1 → −21.7 / −7.1 | `86e7b3d26d68` → `403ba804a057` |
| Open up crowded low chords with an octave voicing and locked bass | Pitch 43 moved to 55 at beat 0. Applied pitches were `40, 47, 55`, each two beats at velocity `.65`. | `[4,12]` / `[3,13.5]` | −25.6 / −9.3 → −26.2 / −10.0 | `0872ca431494` → `59002b5d018f` |

| Family | Approval question ID | Applied batch ID | `verification.json` SHA-256 |
|---|---|---|---|
| Phrase | `a6e69e64-fb28-52e8-90b2-a137fa7e1bb8` | `812dea89-0707-5fec-8559-9073c760be17` | `954f3a566e1f9e79c4d5c6031816141c5d52637a8971b273c43e39bb35e9b823` |
| Bass | `77b34fcb-2bc7-5c19-b334-458334319348` | `fcf6297f-2b0b-5375-a1b5-55a1569a2216` | `23316ed17484f1491319f86e8a2f3384a0dba7a5683079b18f49a3b1a1485367` |
| Chords | `eeb6225e-c255-57ba-b879-607735398ed3` | `85037658-da0c-5228-a484-9e6ab4b13020` | `392417de210bac372b422806832578bc16c7607b7812d93f2f909bbb76a7cc5c` |

### Listening pilot

The packager takes all four predeclared excerpts per operator in a seeded shuffled order. It assembled 12 blinded pairs, 24 raw WAVs and 24 level-matched WAVs. Native approval, candidate/committed PCM and render-state equality, and Undo restoration were required for each excerpt. Raw and level-matched playback use the same A/B mapping. The local output is `~/Desktop/MixRoom/composer-v2-evaluation/music-intelligence-v2-1/listening-pilot`. Keep the answer key and production receipts in the private parent directory. The `blind` subdirectory contains the playback page, WAVs and CSV/JSON rating schema.

```sh
uv run --locked python -m ai_agent.evals.composer.refinement_listening prepare "$CAPTURE_DIR" "$PILOT_DIR"
uv run --locked python -m ai_agent.evals.composer.refinement_listening summarize "$PILOT_DIR/answer-key.json" "$RATINGS_JSON"
```

The blind excerpt manifest has SHA-256 `87abeda99adf4349fba86a5c1bfa0a07fa7c108fd7139413a0d739bbf983c501`. Validation parsed the page JavaScript and confirmed 12 forms and all 48 WAV files. Each listener submits at most one judgment per excerpt across playback modes. Collect at least three independent listeners before summarizing preference. There are zero human ratings. A completed three-listener pilot would provide 36 judgments on 12 excerpts. Reserve unseen examples for broader quality evaluation if these clips inform tuning.

### Offline regression and external gates

| Check | Observed result |
|---|---|
| `cd backend/ai_agent` then `AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=0 uv run --locked pytest -q` | 423 passed, 19 skipped and 9 subtests passed on disposable loopback PostgreSQL and Redis. The native and hosted gates use separate invocations. The backend run included `4b32ba34` and the listening packager. |
| `python -m pytest -q backend/llm_proxy/tests` from the repository root using the backend venv | 506 passed and 547 subtests passed with dummy AWS credentials and disabled metadata access. |
| `flutter test --no-pub --reporter json test/ai_agent_*_test.dart test/ai_v3_*_test.dart test/ai_chat_draft_while_thinking_contract_test.dart test/assistant_action_flow_test.dart` | 492 passed and 4 skipped. |
| `flutter test --no-pub --reporter json` | 4,599 passed, 28 skipped, 17 assertion failures and 9 errors. Compared by relative file path, normalized test name and outcome against the archived V2.0 run and the `06ba4b2c` production-reliability baseline, the run added three passes and changed none of the 26 failing identities or outcomes. The comparison normalized the time-derived Invitation Destination fixture labels. |
| `make lint typecheck contracts docs-check knowledge-check patterns-check` | Ruff passed. Python type checking found 0 errors and 0 warnings. Contract schemas, generated Flutter bindings, manuals, knowledge and pattern checks passed. |
| `alembic upgrade head` and `alembic current` | A fresh disposable database ran migrations through `0009 (head)`. |
| `dart tool/check_ai_ip_boundary.dart` and `dart tool/check_docs_freshness.dart --base 06ba4b2c` | Flutter AI IP boundary and documentation freshness passed. |

The JSON reporters, comparison output and native logs are under the local `music-intelligence-v2-1` artifact directory. Native scenario outcomes were verified serially across the listed commits. Earlier failed fixture runs remain in the logs.

| Hosted OpenAI case | 100,000 tokens | 300,000 tokens |
|---|---|---|
| Vlog, cinematic, house and preserve | Pending for all four | Pending for all four |

No provider spend was incurred by these checks. The [V2.1 hosted procedure](MUSIC_INTELLIGENCE_V2.md#v21-hosted-smoke-procedure) gives the eight commands and requires authorized per-run and overall estimated caps. Release, mobile and real semantic evaluation retain their independent gates.

## Music Intelligence V2.1.1 closure

Reviewed branch source `cb2005a7d07697f151143e8734198d9d0d7de697` matched the remote. The runtime changes are in `ee0a9f508ff867990d88580c3556e328d3872ec8`, with listening import validation from `0455225f`. The initial native attempt exposed a mismatch with how default SFZ parameters are populated during load and a fixture assumption about the project's assigned row ID. The gate compares against the catalog defaults and the fixture looks up the actual backing row. The successful serial rerun began with the working implementation on `cb2005a7`. The final grant routing check was in place for the chord and closure builds. The processor assertion in the closure build is recorded in `aa0ce5d1`. All cases used disposable projects with no provider traffic. The older repository-wide Flutter failures are tracked separately from this work.

The environment used arm64 macOS 27.2.1 (`26B131`), Xcode 27.2 (`27B52`), Flutter 3.47.4, Dart 3.13.3, Python 3.12.16, FFmpeg 9.0.2, loopback PostgreSQL 16.16 and Redis 7.4.12. The local evaluation directory is `~/Desktop/MixRoom/composer-v2-evaluation/music-intelligence-v2-1-closure`.

### Offline execution

| Check | Result |
|---|---|
| `AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=0 uv run --locked pytest -q -rs` from `backend/ai_agent` | 459 passed and 9 subtests passed. The 19 skips cover 16 native scenarios, optional NumPy, hosted provider smoke and an optional Redis replica. |
| Backend venv `python -m pytest -q backend/llm_proxy/tests` from the repository root | 506 passed and 547 subtests passed with dummy AWS credentials and metadata access disabled. |
| `flutter test --no-pub --reporter json test/ai_agent_*_test.dart test/ai_v3_*_test.dart test/ai_chat_draft_while_thinking_contract_test.dart test/assistant_action_flow_test.dart` | 492 passed and 4 skipped. All test identities and outcomes match `cb2005a7`. |
| `flutter test --no-pub --reporter json` | 4,599 passed, 28 skipped, 17 assertion failures and 9 errors in 239.31 seconds. All identities and outcomes match the recorded `cb2005a7` baseline after normalizing time-dependent Invitation Destination labels. There were no new failures or missing tests. |
| `make lint typecheck contracts docs-check knowledge-check patterns-check` | Python type checking found 0 errors and 0 warnings. Ruff, schemas, generated Dart identifiers, knowledge and documentation checks passed. |
| `alembic upgrade head` and `alembic current` | Fresh disposable PostgreSQL migrated to `0009 (head)`. |
| `dart tool/check_ai_ip_boundary.dart` and documentation freshness against `cb2005a7` | Both checks passed. The regression artifact index excludes the transient CocoaPods version stamp. |

### Native reproduction

Run native cases separately from the broader Flutter tests. Supply a loopback disposable `_test` database, loopback Redis, absolute waveform executables, and the arm64 JUCE and FFmpeg frameworks. This run set `MIXROOM_DYLIB_FALLBACK_DIR` to the existing build's `Mixroom.app/Contents/Frameworks` in the sibling worktree. Use a new capture directory. Leave provider keys unset or blank for this script.

```sh
cd backend/ai_agent
mkdir -p "$CAPTURE_DIR"
OPENAI_API_KEY= ANTHROPIC_API_KEY= GOOGLE_API_KEY= \
  AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 AI_AGENT_NATIVE_HOSTED_OPENAI=0 \
  AI_AGENT_NATIVE_MIDI_PILOT=1 AI_AGENT_NATIVE_MIDI_CAPTURE="$CAPTURE_DIR" \
  AI_AGENT_NATIVE_LOG="$LOG_DIR/native-{scenario}.log" \
  AI_AGENT_WAVEFORM_PYTHON="$PWD/.venv/bin/python" \
  AI_AGENT_WAVEFORM_FFMPEG="$(command -v ffmpeg)" \
  uv run --locked pytest -vv -rP tests/test_ws_storage_integration.py \
  -k 'real_native and (peak or midi_phrase_v21 or midi_bass_v21 or midi_chord_v21 or midi_stale_v21)'
```

The suite uses scripted tool requests through the actual Flutter editor, gateway, worker, Redis, PostgreSQL and JUCE. The comparison examples require repeatable baseline PCM, the exact approved candidate notes and PCM after Apply, one persisted command batch and one Undo. The offline tests separately verify unavailable baseline and first-candidate failures, a partial search with a usable candidate, technical rejection, stale state, cancellation and exhausted budget. The hosted house predicate rejects absent, failed, silent, stale and out-of-window row measurements even when bass and drum placements exist.

### Native examples and artifact index

All three families passed four variants each. The first variant in each family is shown below. MIDI onsets are clip-local. The common windows, complete before/candidate/final/Undo notes, approval and command receipts, decoded PCM and artifact hashes are indexed in `artifact-index.json` under the evaluation directory. `native-captures-recheck` holds the original measurements, note snapshots and waveform files.

| Family | Native before → approved → observed edit | Baseline → approved = final PCM prefix | Approval and durable batch ID |
|---|---|---|---|
| Phrase fallback | The full-beat notes at 5 and 6 could not be delayed without overlap. Velocities `.55/.55` became `.47/.63` with pitches, starts and durations preserved. The committed velocities matched exactly. | `5907c8a320f5b034` → `e84b7eb03db04f6c` | `11906faa-ac9f-5b1e-9d43-d72e2e956aa0` / `59bd90fd-f4af-5514-8e97-fde0d8a2b9c3` |
| Bass and kick | The target starts at project beat 4.1. Two attacks at clip beats `6/7` moved to `5.9/6.9`, bringing them to project beats `10/11`. The kick clip remained unchanged and the committed attacks matched exactly. | `a5f4cfe876b83f2a` → `8a251bb82adc9213` | `a7a1a693-1e75-5fc1-92b6-459ed3aa14af` / `7d4c3bcc-3e39-57ff-911f-cd96a85d71e7` |
| Chord voicing | MIDI pitch `43` moved to `55` at beat 0, with the lowest pitch, note onset, length and velocity preserved. The applied voicing matched the approved triad. | `0872ca4314942927` → `59002b5d018f5934` | `7f22ef7e-f9d5-5a5f-a845-9d5159bca4a4` / `a7f38bad-8e29-5a18-ab17-7250a3beb48c` |

The backing row first produced WAV prefix `e106bcad1e7b6fd0`, then `b65915a9c701bc51` after replacement at the same path with the same length and modification time. Restoring the bytes reproduced the original WAV. Editing the resolved row gain curve produced `2b935197377d60d4` under the same editor revision. The same native project had active EQ 3-Band and Gain with saved `volume=.57`. Its `row-evidence.json` records the measured artifacts and processor settings.

The serial pytest command passed all five scenarios in 566.73 seconds. After a valid approval, the race fixture paused after the source and artifact checks, discarded the grant, then resumed. Batch `18821321-e206-584e-b117-eae0bfe9931b` recorded `stale_state` and zero command receipts. There was no new Undo entry. The other stale refusals covered normalization, crossfade, same-path replacement and ordinary lost preview. A decline issued no command. The fixture injected a candidate measurement failure and recorded `comparison_unavailable` after two attempts. A silent target over unchanged backing used three renders including the baseline and kept the original. The 28-second target returned `context_and_tail_exceed_native_budget` before a render. Each decision and its receipts are in `midi_stale_v21/verification.json`.

### Listening and hosted gates

The versioned blind pilot was regenerated from all twelve current comparisons. The public corpus ID is `fa8abaffaf414f79df3e4174c18b0e52bd2cf23f4c96a2693ece50d5be092506`. JavaScript syntax and every manifest SHA-256 were checked against the 24 raw and 24 level-matched WAVs. The new answer key is private and the V2.1 pilot remains at its original path. `no-human-ratings.json` reports zero judgments, all twelve excerpts missing, and `pilot_complete=false`. Collection requires three independent submissions per excerpt. Judgments that cannot be scored may still leave insufficient preference evidence. Unseen material remains a separate quality gate.

The original eight OpenAI budget runs and the focused bass/kick and chord-voicing probes are prepared and pending. Both configured token ceilings were confirmed directly in the backend settings without invoking a model. The proposed estimated caps are USD 4 for the original eight runs and USD 1 for the two focused runs, at USD 0.50 each. No paid calls or human ratings were collected. [Authorized commands and prerequisites](MUSIC_INTELLIGENCE_V2.md#v21-hosted-smoke-procedure)

## Composer V3

Set `AI_AGENT_NATIVE_SONG_BLUEPRINT=1` with the existing macOS storage fixture and select `-k vlog_pitch_range` to reproduce the native production row.

The [Composer V3 acceptance record](COMPOSER_V3_ACCEPTANCE.md) documents the Soft Focus investigation, preserved source and outstanding listening gates.

| Check | Result |
|---|---|
| Native V4 production | Code `a6264af8` ran the scripted 120-second vlog through Flutter/JUCE, FastAPI, worker, PostgreSQL and Redis. The four-window path measured −1.2 dBTP at the highest window peak and −14.9 LUFS in the loudest window. The fixture verified 20 of 20 required parts in 24 clips, drum kick references and reused chord context, every durable batch receipt, and restoration via the editor’s Undo stack. The main melody selected the rules alternative after one scripted writer attempt. The resumed worker took 132.4 seconds on this run and recorded zero hosted spend. |
| Paired JUCE export | All 14 disposable projects loaded and exported. The two Soft Focus and two warm vlog takes each ran 120 seconds. The other takes covered lo-fi, piano with string-like synth, house, ambient and accompaniment of the same existing melody. Every pair used the same tempo, geometry and presets. |
| Blind playback | All seven full arrangements and excerpt pairs matched at 0.1 LUFS display precision. All 28 matched files were at or below −2.5 dBTP. The score form is blank. The answer key and measurements are local to the evaluation. |
| Controlled symbolic check | In the structured Soft Focus replay, 100% of measured bass and pluck duration used chord tones. Keys and pad shared no exact sounding pitches in the half-beat grid. These observations measure the frozen test take and do not establish listener preference. |
| Backend and storage | 479 passed, 19 skipped and 9 subtests passed. The separate disposable Redis replica promotion passed. Alembic upgraded to `0009 (head)`. The skipped matrix includes the other native cases, hosted provider smoke and optional NumPy. |
| V3 compatibility and focused Flutter | V3 proxy 506 passed and 547 subtests passed. Focused Flutter 434 passed and 4 skipped. AI IP boundary, schema and generated contract checks, documentation, knowledge and patterns checks passed. Pyright reported zero errors or warnings. |
| Repository-wide Flutter | PR implementation and its exact merge base `d0304ec4` each had 4,599 passes, 28 skips and the same 26 failing test names and paths. Time-derived invitation fixture labels were normalized before comparison. |
| Existing 48-brief validation | 48 of 48 rules cases valid. Frozen legacy notation remained 36 valid and 12 unsupported. MIDI-LLM stayed opt-in, with 24 eligible cases unrun on this revision. |

Implementation and test references

- [Blueprint and ordered phrases](../../../backend/ai_agent/ai_agent/composer/blueprint.py), [renderer](../../../backend/ai_agent/ai_agent/composer/render.py), and [phrase and harmony regressions](../../../backend/ai_agent/tests/test_composer_song.py).
- [Bounded section comparisons](../../../backend/ai_agent/ai_agent/composer/section_evaluation.py), [production staging](../../../backend/ai_agent/ai_agent/graphs/goal/graph.py), and [native production and durable receipts](../../../backend/ai_agent/tests/test_ws_storage_integration.py).
- [Measured role balance](../../../backend/ai_agent/ai_agent/graphs/goal/mix.py) and [refinement no-change and unsupported regression](../../../backend/ai_agent/tests/test_agent_graph.py).
- [Listening fixture generator](../../../backend/ai_agent/ai_agent/evals/composer/song_benchmark.py) and [native project export](../../../integration_test/composer_song_listening_test.dart).


## Composer V4 native closed-loop refinement

The [native refinement record](COMPOSER_V4_NATIVE_REFINEMENT.md) collects the two-minute JUCE comparison, committed PCM, durable fader readback, reconnect and stale-approval results, Undo, and remaining release gates. It also contains the fixture commands and keeps scripted production, local acoustic measurements, hosted evaluation and independent listening distinct.
