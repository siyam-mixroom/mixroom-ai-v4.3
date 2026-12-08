# Direct MIDI Compose on macOS

Direct MIDI is a local V4 Compose provider. It starts from the integrated macOS MIDI head `6aa9a683` (PR #33), which contains the Composer changes on development `main` through `a37d9ac9`. The harmonic repair from PR #15 was merged into the runtime-budget topic branch after that topic was merged to `main`. It is a separate Produce change.

## Generation and placement

1. The unified V4 agent calls Compose with a musical role and target. The Composer model receives the current user request, the agent’s part brief, project tempo, key, scale, meter, playable instrument pitches, target duration, available harmony and reference notes.
2. `direct_midi.py` asks the configured Composer model for a short musical plan and an array of exact pitch, onset, duration and velocity values. The baseline asks for notation that is expanded by the existing renderer. Direct MIDI uses the shared `Candidate`, `MidiTrack` and `MidiNote` models.
3. The backend checks timing, note counts, ranges, the target instrument and explicit pitch restrictions. The existing symbolic evaluator reports stylistic findings. Direct MIDI keeps the model’s note values. It retries a rejected draft once when the deadline and available model budget allow. A failed draft returns no edit commands.
4. The graph emits `midi.create_clip` or `midi.replace_notes` through the existing revision-checked transaction. It segments new clips at safe boundaries when necessary. Rewrites require complete source notes within the negotiated replacement limit. The editor handles the resulting editable notes, Undo, Redo and JUCE playback.

Set `COMPOSER_PROVIDER=direct_midi` in a local V4 backend and restart the gateway and worker. A local request can also explicitly name the direct MIDI or notation provider. `llm` is the default configuration. Produce resolves its existing provider when Direct MIDI is selected for Compose. The specialized MIDI-LLM and explicit deterministic operations keep their existing paths.

## Live comparison

The matrix ran two takes for each of ten requests using the same `openai:gpt-6-luna` configuration. It used an original reference melody for the rewrite and complementary-part cases. The Jingle Bells case generated a new arrangement of the public-domain chorus in three lanes. The private MIDI stays outside the generation matrix.

| Measure | Notation | Direct MIDI |
| --- | ---: | ---: |
| Valid takes | 20/20 | 20/20 |
| Model calls | 24 | 24 |
| Input tokens | 35,035 | 34,201 |
| Output tokens, including reasoning | 45,990 | 80,518 |
| Median generation time per take | 9.10 s | 11.40 s |

The registry estimated $0.137860 for the 48 calls represented in the final comparison. The first native render exposed a violin preset profile that advertised MIDI 87–88 above the sampler's actual range. The affected arms were both regenerated at MIDI 55–86. The original matrix and the four correction calls together cost an estimated $0.147639. The raw reports retain both runs.

The corrected pitches exposed a second issue because JUCE looked up the violin samples using a literal space and Flutter stored the directory with `%20`. The macOS lookup now tries the escaped asset key after the existing candidates. The render keeps the original preset and the corrected model notes in both arms.

The note-count, timing and velocity observations are symbolic measurements. Direct MIDI placed all onsets on the sixteenth-note grid in 15 of 20 takes. The notation renderer produced off-grid attacks in all 20 takes. Both notation rewrites retained the exact original pitch order. Direct MIDI retained it exactly in one rewrite and used it as a subsequence within a more ornamented second rewrite.

The first Direct MIDI piano take began with the following notes at 80 BPM in A minor. The actual candidate records preserve full note arrays, provider attempts, validation results, latency and model usage.

| Pitch | Onset (beats) | Duration (beats) | Velocity |
| ---: | ---: | ---: | ---: |
| 69 | 0 | 0.75 | 0.58 |
| 72 | 0.75 | 0.50 | 0.54 |
| 76 | 1.50 | 1.00 | 0.65 |
| 74 | 2.75 | 0.50 | 0.57 |

## Reproduce on a Mac

Run the generation command from `backend/ai_agent` using the locally configured Composer credential. Choose a fresh output directory. The budget flag authorizes the estimated maximum for the hosted calls in this run.

```sh
COMPOSER_REQUEST_TIMEOUT=150 uv run --locked python -m ai_agent.evals.composer.direct_midi_benchmark \
  "$DIRECT_MIDI_OUTPUT" --takes 2 --budget-usd 0.65
```

Run the native listening fixture from the repository root for each take directory. It uses the same instruments, project tempo, row gain and export settings for both providers. Use the Mac JUCE and FFmpeg frameworks for this checkout.

```sh
flutter test -d macos --no-pub integration_test/composer_native_listening_test.dart \
  --dart-define="COMPOSER_LISTENING_DIR=$DIRECT_MIDI_OUTPUT/take-1" \
  --dart-define=COMPOSER_LISTENING_KEEP_PROJECTS=true
```

From `backend/ai_agent`, measure the WAVs and create the blind scoring page. Repeat the Mac and Python commands for `take-2`.

```sh
uv run --locked python -m ai_agent.evals.composer.technical_audio --listening-dir "$DIRECT_MIDI_OUTPUT/take-1"
uv run --locked python -m ai_agent.evals.composer.native_listening "$DIRECT_MIDI_OUTPUT/take-1"
```

To exercise the local running backend through the native editor, select Direct MIDI and use its actual loopback port. This opt-in check invokes the configured model, writes one editable piano clip, renders it, and exercises Undo and Redo.

```sh
flutter test -d macos --no-pub integration_test/ai_agent_native_delivery_test.dart \
  --name 'local V4 Compose writes editable Direct MIDI through JUCE' \
  --dart-define=AI_AGENT_DIRECT_MIDI_LIVE=true \
  --dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:18106/v1/ai/ws
```

In the local Test app, open the assistant and ask it to compose an eight-bar emotional piano melody. For a second test, ask for a four-bar lo-fi drum groove with ghost notes and a turnaround. For a context test, select a disposable MIDI clip and ask for a complementary part on a new track while preserving the selected clip.

## Regression evidence

- The live V4 Mac editor submitted an actual user prompt through FastAPI, the worker, PostgreSQL and an isolated Redis stream. The successful `midi.create_clip` receipt matched all eight editor note events and the resulting revision. JUCE rendered the Upright Piano audibly. Undo removed the clip and Redo restored its exact notes.
- The full backend suite passed 512 tests and 13 subtests with 28 opt-in skips. The V3 proxy passed 506 tests and 547 subtests. Ruff, Python type checking, contracts, generated client definitions, docs, knowledge, patterns, the AI IP boundary and migration to `0009` passed.

## Limits and release decision

Compose targets one role at a time, up to 32 bars and 512 generated events with tighter negotiated edit limits. Reference context is bounded. Expressive timing and preservation of a source melody remain model behavior. Pin an exact pitch restriction in the tool brief when it is required, and verify critical musical intent with a listening review. User-selected note data included in a live Compose request goes to the configured Composer model.

Human preference ratings are open. The production default remains the notation provider.
