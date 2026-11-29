# Composer V2 benchmark report

The reproducible corpus contains 48 original briefs across lo-fi, hip-hop, pop, house, rock and R&B. It includes short sketches, accompaniment, chords, bass, drums, long sections, source humanization and accompaniment with a revised harmonic progression. The baseline executed the original renderer and validator with frozen notation from a scripted writer. It did not invoke a hosted model. The comparator uses the same project fixture and request for all eligible providers.

| Provider | Valid | Rejected | Unsupported | Eligible but unrun | Median attempted latency |
|---|---:|---:|---:|---:|---:|
| Legacy Composer with scripted notation | 36 | 0 | 12 | 0 | 1 ms |
| Composer V2 rules | 48 | 0 | 0 | 0 | Under 1 ms |
| Local MIDI-LLM | 5 | 19 | 24 | 0 | 25.469 s |

All 24 eligible local briefs were attempted. The five accepted results were lo-fi bass at 27 notes in 25.72 s, pop bass at 7 notes in 25.53 s, pop drums at 30 notes in 25.77 s, house bass at 14 notes in 25.08 s, and rock bass at 8 notes in 27.61 s. Those results span about 0.27–1.16 accepted notes per second. Rejections included requested-density mismatches, unplayable drum notes, unmapped instruments and malformed durations. This observed success rate supports retaining local inference as an opt-in provider.

The cold CLI smoke produced 41 MIDI notes. It took 34.86 s wall time including startup and 9.66 s in generation. The warm adapter loaded the checkpoint in 15.977 s. Its sampled peak RSS was 9.93 GB before and after the benchmark. macOS reported 43% free system memory in one memory pressure query during the run on a 24 GiB Mac. These are measurements from one host and do not establish capacity for multiple active models.

The fixture prepared 12 blinded MIDI pairs for the baseline and rules comparison, using common GM mappings and tempo. The listener sheet has blank A and B ratings, with a separate answer key. Producer preference scores are unfilled, and native audio for the entire listening corpus remains pending. The scripted comparison covers validity and determinism without estimating the live hosted Composer's musical quality or model latency.

Reproduce in the pinned backend environment with the installed local inference process. The baseline argument accepts a checkout whose tree is the reviewed merge.

```sh
UV_PYTHON=3.12 uv run python -m ai_agent.evals.composer.benchmarks \
  --baseline "$BASELINE_CHECKOUT" --output "$BENCHMARK_JSON" \
  --local-limit 24 --listening-dir "$LISTENING_DIRECTORY"
```

The benchmark uses the fake DAW's instrument IDs, with `COMPOSER_MIDI_LLM_PROGRAMS='{"0":"sfz.vsco_piano","33":"mixroom.sub_bass","drums":"mixroom.drum_kit_acoustic"}'` and a 36-second local timeout. The two observed 12-case runs used `--resume` for the second pass. The keys and example fixture map are separate from the real macOS upright piano catalog.

[Local runtime and mapping](LOCAL_MIDI_LLM_SETUP.md) · [Evaluation method](EVALUATION_SPEC.md)

## Completion increment

The rerun kept the original 48 briefs, all 24 eligible cases, seeds, mapping, timeout and hard validation. It used the existing cached checkpoint on MPS in FP32.

| Provider or comparison | Valid | Rejected | Unsupported | Median attempted latency |
|---|---:|---:|---:|---:|
| Legacy renderer with frozen notation | 36 | 0 | 12 | 1 ms |
| V2 renderer with equivalent frozen notation | 36 | 0 | 12 | 14 ms |
| Genre-aware deterministic rules | 48 | 0 | 0 | 1 ms |
| MIDI-LLM, reviewed run | 5 | 19 | 24 | 25.469 s |
| MIDI-LLM, adapted run | 7 | 17 | 24 | 25.868 s |
| Hybrid with frozen writer and rules | 36 | 0 | 12 | 14 ms |

The two additional local passes were hip-hop drums, which used the available named kick lane, and R&B bass, where a complete prefix fit the window and transposition by one octave preserved pitches relative to each other. The 17 remaining rejections were 10 density failures, 4 unplayable or unmapped drum pitches, 2 malformed durations, and 1 instrument/role mapping failure. A follow-up decoded the raw attacks for both malformed scores and reproduced both exclusions at the strict note-duration parser. They had 128 and 125 raw attacks and neither was adapted. The runtime reported 17.087 s to load and a peak RSS of approximately 8.0 GB in this run. This supports keeping MIDI-LLM opt-in.

The hybrid row uses an injected writer that returns frozen notation and an actual rules candidate. Live hosted preference, latency and failure rates remain unmeasured. The local run, offline comparisons and malformed attack inventory are retained under `~/Desktop/MixRoom/composer-v2-evaluation/` in `adapter-benchmark.json`, `completion-benchmark.json` and `malformed-midi-inventory.json`. The reports contain rejection details, elapsed times, program and channel identity where decoded, raw and adapted note counts, and adaptation decisions.

The optional `--extended-contexts` run adds six offline cases with different instruments, keys, densities and 3/4, 5/4, 6/8, 7/8 and 12/8 meters. It includes a 20-bar section and sparse, polyphonic and repeated patterns. The rules and hybrid comparators passed all six technically. Frozen V2 passed five and the legacy validator passed two. The supplemental run remains separate from the 24-case MIDI-LLM denominator.

The native fixture rendered four pairs at 48 kHz stereo with the same presets, gain staging and beat range within each pair. The examples are a piano motif, rock drums, a three-part house section and an eligible local MIDI-LLM bass part compared with rules. Initial drum exports exceeded 0 dBTP. A verified rerun used a fixed −9 dB row gain for both sides of every pair. The audition copies match −23.0 LUFS and all measured below −3 dBTP. To reproduce the local bass variant, add `--resume --listening-local-case pop:bass` while the authenticated loopback runtime is up. Run the isolated JUCE fixture from the repository root.

```sh
flutter test --no-pub -d macos --timeout 3m \
  --dart-define="COMPOSER_LISTENING_DIR=$LISTENING_DIRECTORY" \
  integration_test/composer_native_listening_test.dart
```

Create loudness-matched playback files from `backend/ai_agent`.

```sh
UV_PYTHON=3.12 uv run --with numpy python -m ai_agent.evals.composer.technical_audio \
  --listening-dir "$LISTENING_DIRECTORY"
```

Play the A and B WAVs in `level-matched/` and enter ratings in a copy of `native-listening-sheet.json` before opening `native-answer-key.json`. The original JUCE files and level-matched playback files have separate measurement reports. The sheet remains unscored.

## Live Music Intelligence increment

The Mac MPS rerun used the same 24 eligible cases, case IDs, seeds, program mappings, FP32 checkpoint and 36-second timeout. It reproduced the same seven accepted briefs and 17 rejection reasons. Six density mismatches exceeded the removal budget and four lacked enough safely removable repeated attacks. No attempted candidate had notes removed. Deterministic tests separately exercise removal of subordinate percussion, repeated pitched attacks and whole repeated voicings. The adapter preserves metre pulses, phrase edges, kick and backbeat, and leaves authored material alone. It stops if repair would remove over 42% of attacks or 30% of summed sounding note duration. The provider remains experimental and disabled by default.

| Measurement over the 24 attempts | Prior adapter | Live-intelligence rerun |
|---|---:|---:|
| Accepted | 7 | 7 |
| Median inference | 25.867 s | 25.671 s |
| Median local adaptation and validation | Uninstrumented | 0.828 ms |
| Maximum local adaptation and validation | Uninstrumented | 6.190 ms |
| Median request time | 25.868 s | 25.672 s |
| Runtime-reported peak RSS | 7.998 GB | 7.998 GB |

The same warm process reported 17.087 s cold load time. These single-host comparisons do not isolate normal timing variation. Raw and adapted diagnostics are retained locally in `live-intelligence/adapted-mps.json` beside the existing benchmark files.

Generate a local scoring page beside the existing WAVs and open `native-listening.html` in a browser. It shows the original briefs, plays the level-matched files and exports only entered ratings and optional comments as JSON. The blank sheet, native WAVs and separate answer key are preserved. No producer ratings have been collected, so there is no preference analysis or ranking change.

```sh
UV_PYTHON=3.12 uv run --locked python -m ai_agent.evals.composer.native_listening "$LISTENING_DIRECTORY"
```
