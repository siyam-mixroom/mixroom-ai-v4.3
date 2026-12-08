# Direct MIDI Compose on macOS

Direct MIDI is a local V4 Compose provider. PR #34 integrated reviewed Composer head `aa2d1168cd31f5c3c21c32bd9fcfbd7d17b7b4ea` with the final macOS MIDI and V4 compatibility head from PR #33, `514523ca0c3bcc2be64aec1a8f8db60902383d5f`. The two verified branches meet in merge commit `807189427b8d5b1eb3883fd7711f173bb52eecc2`.

## Generation and placement

1. The unified V4 agent calls Compose with a musical role and target. The Composer model receives the current user request, the agent’s part brief, project tempo, key, scale, meter, playable instrument pitches, target duration, available harmony and reference notes.
2. `direct_midi.py` asks the configured Composer model for a short musical plan and an array of exact pitch, onset, duration and velocity values. The baseline asks for notation that is expanded by the existing renderer. Direct MIDI uses the shared `Candidate`, `MidiTrack` and `MidiNote` models.
3. The backend checks timing, note counts, ranges, the target instrument and explicit pitch restrictions. The existing symbolic evaluator reports stylistic findings. Direct MIDI keeps the model’s note values. It retries a rejected draft once when the deadline and available model budget allow. A failed draft returns no edit commands.
4. The graph emits `midi.create_clip` or `midi.replace_notes` through the existing revision-checked transaction. It segments new clips at safe boundaries when necessary. Rewrites require complete source notes within the negotiated replacement limit. The editor handles the resulting editable notes, Undo, Redo and JUCE playback.

Set `COMPOSER_PROVIDER=direct_midi` in a local V4 backend and restart the gateway and worker. A local request can also explicitly name the direct MIDI or notation provider. `llm` is the default configuration. Produce resolves its existing provider when Direct MIDI is selected for Compose. The specialized MIDI-LLM and explicit deterministic operations keep their existing paths.

For an exact-pitch rewrite, pass `constraints.preserve_pitch_sequence` with the clip ID. It preserves the chronological MIDI pitch sequence and note count while permitting changes to timing, duration and velocity. For an exact progression, pass the chord symbols and durations through `harmony` with `constraints.exact_harmony`. The checker verifies every sounding note across chord boundaries. Chord and pad parts must sound all specified chord tones in each span. This verifies pitch-class membership and coverage. A particular inversion, register, or voicing still needs separate verification. Unsupported requests with either structured constraint fail before the transaction. [Constraint regression cases](../../../backend/ai_agent/tests/test_direct_midi_composer.py)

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

The integrated native fixture loaded all 40 saved takes into editable projects and verified every pitch, onset, duration, velocity, preset and tempo before export. It used 48 kHz stereo PCM, the same −9 dB row gain, and master and group processing bypassed. Linear gain matched each of the 20 blind pairs to the same loudness at the meter's reported precision. The highest measured true peak was −5.5 dBTP in the source renders and −1.5 dBTP in the audition files. The labels are randomized within each pair. The local listening pages switch A/B at the current position and export optional scores. The auditions remain unscored.

Direct MIDI used only sixteenth-note grid onsets in 15 of 20 takes. The saved generation commands already contain those onsets. Direct MIDI passes onsets through the writing and placement path, and the native fixtures verified the same values after project load. The five exceptions were both lo-fi drum takes, both ambient pad takes and one rewrite. Their plans called for late backbeats, rolled chords, or phrasing changes. The notation renderer produced off-grid onsets in 20 of 20 takes. Onset placement and note length and velocity are separate measurements. No timing changes were applied to the saved takes.

Both notation rewrites retained the original nine-note pitch sequence. One Direct MIDI rewrite also retained it. The other added five connectors under the earlier request to keep the recognizable pitches and order. Its historical take is kept in the comparison, and it fails the new exact-sequence check. All four complementary takes kept the reference events. The original briefs supplied keys and musical direction. The exact chord-progression check is verified separately with known chord spans, an invalid held note crossing a change and an incomplete chord.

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
  "$DIRECT_MIDI_OUTPUT" --takes 2 --budget-usd "$AUTHORIZED_COMPOSER_BUDGET_USD"
```

Run the native listening fixture from the repository root for each take directory. It uses the same instruments, project tempo, row gain and export settings for both providers. Use the Mac JUCE and FFmpeg frameworks for this checkout.

```sh
flutter test -d macos --no-pub integration_test/composer_native_listening_test.dart \
  --dart-define="COMPOSER_LISTENING_DIR=$DIRECT_MIDI_OUTPUT/take-1" \
  --dart-define=COMPOSER_LISTENING_KEEP_PROJECTS=true
```

From `backend/ai_agent`, measure the WAVs and create the blind scoring page. Repeat the Mac and Python commands for `take-2`. Open each `native-listening.html` locally. The separate `native-answer-key.json` maps A and B to the providers.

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

- The integrated native editor submitted a Compose prompt through FastAPI, the worker, PostgreSQL and Redis with a loopback replay of a prior model response. Its `composer.compose_applied` event reported `providers=['direct_midi']` and one verified receipt. The captured editor note events matched all eight replayed notes. JUCE exported the Upright Piano at 48 kHz stereo for four seconds. Undo removed the clip and Redo restored the same events. The paid generation represented in the matrix and the earlier hosted smoke run predate this integration.
- Five macOS V4 compatibility cases covered receipt replay, ordinary MIDI beside General MIDI, archive-preserving edits, refusal of a mixed mutation batch, and a complementary part on a new row. The native reference fixture settles the imported clip topology before staging the reference and checks its selection before submitting the turn.
- The integrated backend suite passed 520 tests and 13 subtests with 25 opt-in skips. The V3 proxy passed 506 tests and 547 subtests. The focused Flutter V4, V3 and MIDI suite passed 573 tests with five skips. The MIDI arming source assertion now matches the same assignment across line breaks. The previous assertion failure reproduced at PR #33's exact head.
- Ruff, Python type checking, the client contract generation check, docs and knowledge checks, curated pattern checks, the Flutter AI IP boundary and PostgreSQL migration to `0009` passed.

## Limits and release decision

Compose targets one role at a time, up to 32 bars and 512 generated events with tighter negotiated edit limits. Reference context is bounded. Expressive timing and free-text musical intent depend on the model. Use the structured constraints for the specific requirements verified above. User-selected note data included in a live Compose request goes to the configured Composer model.

Human preference ratings are open. The production default remains the notation provider.
