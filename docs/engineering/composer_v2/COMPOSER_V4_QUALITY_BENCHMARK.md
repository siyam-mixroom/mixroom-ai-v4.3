# Composer V4 quality benchmark

The benchmark runs 50 versioned musical requests through the existing Goal graph, rules Composer, command bridge and fake editor. The corpus includes background, cinematic, electronic, chill and existing-project requests. Forty cases belong to development and ten belong to the held-out split. The held-out split separates evaluation runs and does not conceal prompts from contributors with source access.

Each entry fixes a project fixture, musical geometry, expected duration, edit scope and layout. Layouts define required roles and section functions. The runner verifies the approved plan, actual placed clips, catalog pitch ranges, receipts and Undo. The source-velocity cases compare every pitch and timing field and verify that the intended velocities changed. Additive cases preserve original clips and rows. The runner records selected seeds from the Composer and uses declared seeds for explicit clip operations.

## Run locally

```sh
cd backend/ai_agent
uv sync --locked --extra dev
uv run --locked python -m ai_agent.evals.composer.quality_benchmark --smoke --output "$RESULTS/smoke"
uv run --locked python -m ai_agent.evals.composer.quality_benchmark --output "$RESULTS/full"
uv run --locked python -m ai_agent.evals.composer.quality_benchmark --split held_out --output "$RESULTS/held-out"
```

Use `--compare earlier/quality-report.json` with the same corpus bytes, case set and execution configuration. When evaluating a checkout predating this benchmark, copy only the benchmark modules and corpus into a detached worktree. Run that checkout's unmodified Composer and contracts by setting its backend directory as the working directory and Python import path. Record the harness version and runtime SHA. Timing comparisons describe deterministic execution on the test host. The benchmark does not estimate hosted latency or cost.

An individual case has a 20-second execution limit, 160 tool calls and a zero hosted budget. Rules and the frozen planner are the actual providers exercised. The reports distinguish symbolic checks, acoustic evidence and independent human judgment. Fake-editor production status and receipts establish symbolic and transactional behavior.

## Native evidence and Soft Focus

Supply a local disposable fixture directory with `approved-soft-focus.json`, the reconstructed `baseline-soft-focus/project.json`, the controlled project and the existing `native-render-projects.json` reduced to those two takes. See the [Composer V3 acceptance record](COMPOSER_V3_ACCEPTANCE.md). The first fixture is the reconstructed original. The other is a frozen arranged counterexample using the same palette and duration. The isolated test opens both through the Flutter editor. Use `--dart-define=COMPOSER_SONG_TAKE=pair-01-a` or `pair-01-b` to run a single take in a fresh application process.

```sh
flutter test --no-pub -d macos --dart-define="COMPOSER_SONG_ARTIFACTS=$FIXTURES" \
  integration_test/composer_song_listening_test.dart
cd backend/ai_agent
uv run --locked python -m ai_agent.evals.composer.quality_benchmark \
  --output "$RESULTS/full" --soft-focus "$FIXTURES"
```

The regression checks MIDI-derived sustained harmonic agreement, occupied pitches and the original keyboard-family intent. The source file and audio stay in the fixture directory. The project and audio hashes identify the exact local evidence. The prior four-window preview and the independently reopened full render use different states and render paths. The report preserves that distinction.

For blind listening, run the existing `song_benchmark finish` command on the rendered corpus, then prepare a separate audience folder. Supply the original paired take labels via that workflow's local answer key.

```sh
uv run --locked python -m ai_agent.evals.composer.quality_listening prepare "$FIXTURES" "$RESULTS/listening"
uv run --locked python -m ai_agent.evals.composer.quality_listening summarize \
  "$RESULTS/listening/audience/manifest.json" "$RESULTS/ratings-summary.json" "$LISTENER_SUBMISSION"
```

The rating form supports equal preference. It retains each listener's scores and comments and records disagreement and coverage per pair. Share only the audience folder. The weights are provisional. Three independent listeners per pair are required to complete this listening study.

## Regression verification

Capture Flutter's expanded output from a clean main checkout and the candidate. Compare named failures after both runs have produced terminal summaries.

```sh
flutter test --no-pub --reporter expanded > "$RESULTS/flutter.log" 2>&1
cd backend/ai_agent
uv run --locked python -m ai_agent.evals.composer.flutter_regression \
  "$RESULTS/base-flutter.log" "$RESULTS/flutter.log" "$RESULTS/flutter-comparison.json"
```

The comparison retains test paths and names and normalizes the timestamp-derived invitation labels. Additions fail the comparison. The benchmark can be rolled back by reverting its PR. It changes no on-disk song formats or editor commands. The Goal report adds bounded candidate provenance and preserves the existing selection, approval and apply behavior.

## December 2, 2026 verification

| Gate | Clean `main` at `eb82cf9eefb93036e19fd7f53bef34975f85a9be` | Benchmark branch |
| --- | --- | --- |
| Local benchmark | 50 passed using the same v1 harness and corpus | 50 passed, six-case smoke passed |
| Backend with disposable PostgreSQL and Redis | 479 passed, 19 skipped, nine subtests | 487 passed, 19 skipped, nine subtests |
| V3 proxy | 506 passed, 547 subtests | 506 passed, 547 subtests |
| Repository-wide Flutter | 4,611 passed, 28 skipped, 26 failed | Same counts and the same 26 named failures |
| Python static checks and generated V4 contracts | Existing baseline | Ruff, Pyright and contract verification passed |

The macOS Flutter/JUCE/FastAPI/worker/PostgreSQL/Redis production fixture passed for the two-minute vlog request with deterministic provider responses. It verified all 20 planned placements, four audible 30-second production windows, approval, and Undo. The production windows reached −14.9 LUFS and −1.2 dBTP. Hosted model usage and spend were zero. The deterministic generation latency samples ran on a shared local machine and do not establish a savings claim.

The initial reconstructed Soft Focus export measured −18.7 LUFS and −10.1 dBTP. The controlled export measured −23.2 LUFS and −14.7 dBTP. Both cover 120 seconds with saved solo routing active, so these measurements describe the isolated parts. The reconstructed original reproduced sustained out-of-harmony bass and melody notes, possible part doubling, and a keyboard-to-guitar preset mapping. The controlled arrangement passed those checks. The native fixture rendered both takes, but its final macOS teardown did not return. The controlled output contained three complete concatenated RIFF streams after a fixture rerun reused an existing destination. The final two streams had identical SHA-256 hashes and the last stream was used for the measurement. The fixture now requires fresh destinations. The listening tool rejects saved solo routing. Rerenders of disposable copies with solos cleared measured −17.3 LUFS and −0.5 dBTP for the reconstructed original and −18.6 LUFS and −1.7 dBTP for the controlled arrangement. Both cover 120 seconds. The full-mix listener packet matches both takes at −18.6 LUFS. No independent ratings have been submitted.

The review gates still requiring separate evidence are hosted production behavior under an authorized budget, the complete native corpus and producer listening. These gates are required before the benchmark supports a quality release decision. They do not prevent review of the benchmark infrastructure.
