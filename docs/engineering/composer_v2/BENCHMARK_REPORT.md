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
