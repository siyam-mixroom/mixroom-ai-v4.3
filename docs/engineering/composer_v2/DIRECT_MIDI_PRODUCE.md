# Direct MIDI Produce on macOS

This work starts at the reviewed PR #34 commit `07ec7e4a3f951d92640b99efc32de12037462506`. It keeps the existing V4 approval, revision checks, transactional receipts and editable MIDI clips.

## Creative provider

Local V4 defaults to `direct_midi` for both Compose and Produce. Produce records the provider in the plan before approval and uses that provider for each creative part. A local approval from before provider pinning requires a fresh plan. The dedicated Direct MIDI validation and retry path returns an explicit failed part when a draft cannot be written safely.

Set `COMPOSER_PROVIDER=llm` and restart the local services for the frozen notation comparison. That opt-in baseline preserves its historical selection and rules repair. Exact existing clip operations still use the deterministic MIDI tools. The staging and production defaults and experimental MIDI-LLM selection are unchanged.

The first comparison holds the approved Warm Window Lo-Fi plan and instrument palette constant. The original run is preserved locally. Detailed live generation and native listening results are recorded separately from regression tests.

## Song planning and development

The local Direct MIDI approval pins a versioned workflow, intended use, section geometry, harmonic timelines, instruments, and any selected reference clips. Background intent survives the main agent's handoff to Produce. The planner chooses the palette, register, groove, recurring theme, density and ending within the existing limits of 16 authored parts and 24 sections.

The main section establishes the groove and harmony. The dependency order starts with drums for rhythm-led music and chords for melodic or atmospheric arrangements. Later parts receive note events with pitch, position, duration, velocity, instrument and project offset. Exact copies keep the source note timing. Phrase variation gives Direct MIDI the actual source phrase and preserves its original clip. A resumed part can read a completed dependency back through the verified clip IDs.

Each production job can inspect up to 2,048 note events, with up to 512 per reference. Required dependencies and explicit reference clips take priority. Unavailable or truncated required material blocks that part. The symbolic report records coverage and omissions.

The arrangement evaluator checks the combined MIDI before placement. One optional model critique can revise a supporting part outside the core or a reuse source. The candidate must resolve the observed finding without adding a new one. Accompaniment keeps source rows, project tempo and key, and the global mix intact. Background balancing can trim competing roles by up to 6 dB per pass, using fresh, revision-bound stem measurements. [Goal implementation](../../../backend/ai_agent/ai_agent/graphs/goal/graph.py)

## Listening fixture

The matched matrix runs two independent generations for each of eight prompts. It compares the reviewed notation workflow, the provider-only change, and the Direct MIDI song workflow. The approved form, instrument palette and harmony are fixed across versions. GPT-6 Luna generates the parts through the configured model registry and the harness retains all attempt and usage receipts. The in-memory DAW verifies the approval, arrangements and source-note preservation. Native whole-song and stem renders are measured separately.

Run the generation module from `backend/ai_agent` in each corresponding revision with a local OpenAI configuration and a fresh artifact directory. The arm selects a label. Select the matching provider in the local environment. Use a supported instrument manifest from the macOS client and an authorized spend cap.

```sh
python -m ai_agent.evals.composer.produce_benchmark /path/to/macos-manifest.json /path/to/evidence/arm-a --arm a --revision <revision> --budget-usd <authorized-cap> --takes 2
```

Stage the resulting folders with `python -m ai_agent.evals.composer.produce_listening stage EVIDENCE MANIFEST RENDER_DIR`. Run Flutter from the repository root with `-d macos --dart-define=COMPOSER_SONG_ARTIFACTS=RENDER_DIR --dart-define=COMPOSER_SONG_STEMS=true integration_test/composer_song_listening_test.dart`. The fixture verifies every staged note and instrument before export. Use a fresh render directory for any retry.

For a larger matrix, build `integration_test/composer_song_render_app.dart` using `flutter build macos --debug --target=integration_test/composer_song_render_app.dart`. Run `python -m ai_agent.evals.composer.produce_listening render RENDER_DIR /path/to/Mixroom.app/Contents/MacOS/Mixroom` from the backend. This reuses the executable and gives each take its own macOS process and isolated project. The runner records the exit status and native render log for each take.

With FFmpeg on the path, run `python -m ai_agent.evals.composer.produce_listening publish EVIDENCE LISTENING_DIR --native RENDER_DIR`. Repeat `--native` for multiple successful render directories. The local page provides randomized full songs and stems at matched loudness. Original-level WAVs preserve the dry balance between tracks. The separate files for measurements, version names and missing audio make the comparison reproducible. [Live generation](../../../backend/ai_agent/ai_agent/evals/composer/produce_benchmark.py) · [Native fixture](../../../integration_test/composer_song_listening_test.dart)

## Hosted results

| Workflow | Frozen revision | Arrangements | Authored parts | Model calls | Median elapsed | Estimated cost |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Reviewed notation with its existing rules repair | `07ec7e4a3f951d92640b99efc32de12037462506` | 16/16 | 138 | 148 | 57.1 s | $0.374698 |
| Direct MIDI provider migration | `90840da5108138a2c7b2465a38ad94b5a473364e` | 16/16 | 138 | 172 | 93.0 s | $0.559256 |
| Direct MIDI song context and variation | `5c642554a868fffae0c74f2266a4e089fc561eb9` | 16/16 | 144 | 148 | 76.3 s | $0.557735 |

Source clips and rows matched exactly in all six accompaniment takes. All candidates met the approved arrangement lengths. The dry fixture stops before native mastering, so its terminal status is partial for 46 takes. Both Direct MIDI accompaniment takes completed without a global mix change. The evaluation output bounds detailed part receipts to 12 per song. Provider selection and retry logs accompany the aggregate totals.

The Direct MIDI song workflow invoked the bounded critique twice, both on a potentially redundant pad in a cinematic opening. It kept one draft and accepted one replacement after the symbolic overlap finding cleared. The median Direct MIDI take in both groups had every onset on a sixteenth-note grid. A listener still needs to judge phrasing and musical fit.

In the live provider-only Warm Window pilot, the approved 180-second arrangement produced all 44 clips. All 11 authored parts used Direct MIDI. The opening drum part had 23 closed hats and 11 off-grid attacks, alongside 10 kicks and 8 snares. The original opening used 16 kicks and 16 snares with quarter-note attacks. The opening pattern still repeats across much of the original plan. At the original mixer settings, the notation and Direct MIDI masters respectively measured −18.6 and −23.9 LUFS, with peaks of −1.3 and −5.6 dBTP. The keys measured about 15 LU below the drums in both renders. Estimated hosted pilot cost was $0.048517.

A separate take used the live planner as well as the live part composer. It kept background intent and a 120-second limit, chose a 48-bar form at 96 BPM with an intro, core, answer, open section, return and ending, and verified all 22 required parts. It took 84.9 seconds and 16 model calls at an estimated $0.048181. This run exercises form selection outside the fixed-plan matrix.

The first batch fixture stalled while reopening consecutive editor sessions. The per-process renderer completed the roster and used the same JUCE export. The initial matrix fader calibration used 1.0 for clip gain, which attenuated the rendered audio by roughly 30 dB. The calibrated fixture uses 2.0 for clip and master unity, keeps a common −12 dB row trim, and rerenders the recorded MIDI.

## Regression checks

| Area | Verification | Result |
| --- | --- | --- |
| Provider pinning, context, constraints and durable production | [Goal tests](../../../backend/ai_agent/tests/test_goal_graph.py), [Direct MIDI constraints](../../../backend/ai_agent/tests/test_direct_midi_composer.py), PostgreSQL and Redis storage tests | 521 passed, 28 opt-in skips, 13 subtests passed. The separate storage suite passed 6 cases and skipped the replica and native opt-ins. |
| V3 proxy | Existing backend proxy suite | 506 passed, 547 subtests passed. |
| Flutter V4, V3 and General MIDI | Focused unit and widget suites | 573 passed, 5 skipped. |
| Native General MIDI compatibility | [V4 imported MIDI fixture](../../../integration_test/ai_agent_native_delivery_test.dart) with a local General MIDI bank | Passed. A native instrument, generated V4 part and imported GM performance shared the same project and rendered successfully. |
| Native listening matrix | [Single-project JUCE renderer](../../../integration_test/composer_song_render_app.dart) and [listening publisher](../../../backend/ai_agent/ai_agent/evals/composer/produce_listening.py) | All 48 calibrated full-song renders and 144 stems. All 16 full-song comparisons met a 0.3 LU tolerance and stayed below −1 dBTP. The Theme stem in piano take 1 is available at its original level. |
| Foreground V4 smoke run | [V4 live app fixture](../../../integration_test/direct_midi_produce_live_app.dart) with local FastAPI, worker, PostgreSQL, Redis and OpenAI | Passed. The project remained unchanged before approval. The worker used Direct MIDI for ten creative parts and wrote 15 clips. The 120-second WAV exported successfully. Save/reopen preserved the notes, instruments and clip positions. |
| Contracts and supported runtime | Python lint and types, schema and generated contracts, knowledge, patterns, AI IP boundary, documentation freshness, PostgreSQL migrations | Passed. Pyright reported zero errors and warnings. Alembic advanced both disposable databases to `0009`. |
| Fit for release | Native audio evidence and human listening | Keep the drafts open while listeners compare the arrangements and determine whether the result meets their needs. The development route is the only enabled Direct MIDI Produce path. |

To run the separate foreground V4 smoke fixture, build `integration_test/direct_midi_produce_live_app.dart` with `AI_AGENT_BASE_URL` set to a loopback V4 gateway and the WAV analysis tools on the Mac. Launch its executable with `AI_AGENT_PRODUCE_LIVE_CAPTURE` set to a fresh directory. The gateway and worker use an isolated PostgreSQL database, Redis namespace and explicitly authorized provider budget.

The foreground run used upright piano, TR-808 drums and Bass Mono. It finished with four measured master windows covering 120 seconds. FFmpeg measured the full exported WAV at −28.1 LUFS and −8.9 dBTP. The debug client reported that the project key command was unavailable, and the plan used C major for the generated notes. YAMNet semantic labels were unavailable in this debug build. The matrix, provider pilot, supplemental plan and foreground run used about $1.63 in estimated OpenAI spend.

## Local GM writing and listening acceptance

Compose and Produce remain tools of the V4 agent. Compose writes an editable phrase. Produce adds plan approval, arrangement, mixing and master verification. Both use the configured Direct MIDI writer. Set `COMPOSER_PROVIDER=direct_midi` and `COMPOSER_JOINT_CORE_ENABLED=true` in the local worker to opt new plans into `direct_song_v2`. Existing approved plans retain their recorded workflow.

In the isolated macOS MIDI library, the editor advertises 11 melodic presets and one drum kit after validating the exact reference bank. Their identifiers include the bank digest and program. The melodic note ranges follow the bank's mapped keys. The drum kit exposes the standard percussion range on channel 10. A named stock preset remains available. Generated clips have editable notes and use the import renderer for playback. The release bank manifest remains empty.

Produce can draft two to four pitched core roles together against the actual drums and locked references. Each role still passes the normal instrument, length, note and requested-harmony checks. A failed joint request can fall back to per-part Direct MIDI. A promised variation must change its stated musical dimension. A level-only change cannot satisfy that check. The editor supplies revision-bound clip windows, including notes held into the window. Incomplete required references stop the write.

Whole-song master trials require `COMPOSER_WHOLE_SONG_PEAK_ENABLED=true` and a capable local client. A measured gain correction may move up to 6 dB inside the editor's absolute fader range. Approval and a second render of the committed project are required. Arrangement, true peak and integrated loudness have separate outcomes. Loudness within 1 LU of the goal counts as met. A safe gain improvement can still leave production partial.

The local blind listening set covers an eight-bar piano melody, reference accompaniment and a 120-second vlog. Each case compares the earlier and revised writing with fixed instruments, then compares instruments with identical MIDI. All nine projects rendered in the native macOS editor and produced 24 stems in total. The six comparison pairs matched within 0.1 LU. The vlog includes an optional identical narration overlay. The original-level WAVs expose mix-level differences hidden by matching. The archived 64 BPM vlog independently measured −32.0 integrated LUFS and −12.9 dBTP over its complete two minutes.

Reproduce the comparisons with `python -m ai_agent.evals.composer.song_quality_listening stage --help`, the native `produce_listening render` command above, and `song_quality_listening publish --help`. Keep the reference bank, private MIDI, raw captures and listener decisions local. Musical preference is determined by listening.

The following full-song levels were measured in LUFS before listening normalization.

| Listening case | Earlier writing, stock palette | Revised writing, stock palette | Same revised notes, GM palette |
| --- | ---: | ---: | ---: |
| Eight-bar piano | −52.7 | −53.6 | −59.5 |
| Reference accompaniment | −41.7 | −41.2 | −50.5 |
| Two-minute vlog | −44.8 | −45.1 | −51.3 |

These captures use fixed benchmark faders. In a separate live, approved native run, the editor placed 13 clips with GM electric piano, fingered bass and standard drums, saved the song and reopened the same instrument and note data. Its 120-second WAV measured −40.6 LUFS and −23.5 dBTP. The agent reported the missed −14 LUFS target. Changing banks alone leaves the gain difference audible in the original-level WAVs.

The full native acceptance also reproduced a timer defect. A long composition could consume the master trial's 155-second allowance before the first render. The local workflow now starts that allowance at mastering, limits it by the enclosing production deadline and reserves a final verification render. On repeat, the editor approved a +6 dB trial for a 15-clip, 120-second song. The baseline measured −41.8 LUFS and −25.5 dBTP. Both the isolated candidate and committed result measured −35.8 LUFS and −19.5 dBTP with identical PCM hashes. The persisted production outcome was partial with the −14 LUFS target unmet. The three native runs and the controlled listening generations together recorded an estimated $0.258137 in model usage.

### Eight-section piano and bass regression

The saved 120 BPM, 60-bar C-minor vlog plan required 16 placements. The previous run placed 14. At bars 33–40, the piano variation needed the notes of First Return, which was an exact copy of Opening. The bass depended on that missing piano. The old master check could measure all 120 seconds even though the arrangement had a 16-second hole.

Produce now follows exact copies to their authored notes and presents those notes at the requested section position. A variation keeps its own identity. The joint writer can choose an original piano and bass passage as the core, and receives the names of the sections that reuse each part. In a new plan the main groove can be written independently of a sparse introduction. The GM writing brief distinguishes performance dynamics from playback level.

An incomplete Direct MIDI arrangement stops before mixing. The response names the missing rows and sections. Continuation requires the same verified project revision and evidence that the missing writes were never attempted. The regression in `tests/test_goal_graph.py::test_vlog_contrast_from_copied_piano_can_resume_before_mastering` forces the piano failure, checks that mastering never starts, then restores the two missing clips while preserving the other fourteen.

For a verified background arrangement, the local mixer can apply one common row trim from a current whole-song native measurement. All clips must belong to the arrangement and all sounding rows must have been created by this build. The trim preserves relative levels, fits a single command batch, respects fader limits and leaves at least 6 dB for mastering in the measurement. The existing isolated master trial and its approval still follow. Imported projects and references do not qualify for the common boost.

Two live Direct MIDI replays of the archived plan each placed 16 of 16 parts, with a joint piano and bass core. Estimated model usage for the two replays was $0.046686. The native macOS renderer reopened the final take and verified all 16 GM schedules. The following controlled exports use identical notes, the same verified SF3 bank and a dry signal path. Each export includes the full 120-second master and both stems.

| Native render of the final take | Integrated LUFS | True peak (dBTP) | LUFS from 64–80 seconds |
| --- | ---: | ---: | ---: |
| Unity row and master faders | −38.5 | −20.1 | −38.2 |
| Both rows raised 6 dB | −32.5 | −14.1 | −32.2 |
| Raised rows and a 6 dB master trial | −26.5 | −8.1 | −26.2 |

FFmpeg measured the exported PCM with `ebur128=peak=true`. The final WAV has SHA-256 `d567c2438673c7ce83eae624a81c3f7cc975162f4338c77575fd4d24a64fd150`. The −14 LUFS target remains unmet on this take. The native renders verify the audio at the stated fader settings. The backend integration tests exercise automatic command selection, approval and continuation separately. Listening preference remains a human judgment.
