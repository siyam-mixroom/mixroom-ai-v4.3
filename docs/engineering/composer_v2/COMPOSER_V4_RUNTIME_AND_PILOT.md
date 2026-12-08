# Composer V4 runtime and hosted pilot

Whole-song comparison opens its phase budget after arrangement verification and mixing. The phase is capped by the active user-turn deadline and the existing configured refinement window. Before a candidate starts, its budget and a separate final-render allowance must fit. The allowance uses the current render round trip plus headroom and respects the configured per-render cap. The plan to commit also reserves time for the fenced batch receipt. After approval, admission is checked again against the remaining active turn. The native editor reports graph export, FFmpeg metering and input-capture timings, and the gateway measures round trips. Each comparison still renders fresh inputs under the existing source and candidate fingerprint checks.

A mastering timeout leaves the verified arrangement available. The production response identifies the incomplete whole-master verification. Native render cancellation and artifact deletion continue to use the existing local watcher. Disable `COMPOSER_WHOLE_SONG_PEAK_ENABLED` or the client `AI_AGENT_WHOLE_SONG_PEAK` build flag to roll back the experimental path. Use Undo for a committed edit.

## Integration order

The observed GitHub state at the start of this increment was `main` at `6c29e386` with #9 merged. #11 was merged into #10 at `52ce1721` and #10 was merged into #8 at `d2b45328`. The remaining draft sequence is #6 into `main`, #7 into #6's branch, and #8 into #7's branch. Local merge-tree checks for #6 against current `main`, #7 against #6, and #8 against #7 are clean. Follow-up runtime work targets #8's current branch. No deploy is part of this increment.

## Hosted pilot

Use the existing hosted scenario with the same local provider registry, token limit, sample rate and instrument catalog for both arms. The `v3` arm uses the V3 generation configuration in the V4 gateway. The `v4_whole_song` arm enables the native whole-master path. Use fresh projects and report destinations. The accompaniment case uses an existing piano melody and requires source preservation and Undo in addition to durable command receipts. The paired arms capture native pre-Undo full mixes.

After separate spending authorization, from `backend/ai_agent` with the local PostgreSQL, Redis, macOS Flutter and waveform prerequisites in [the native refinement record](COMPOSER_V4_NATIVE_REFINEMENT.md), load the authorized OpenAI key into the test process and run:

```sh
export AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_HOSTED_OPENAI=1
export AGENT_TOKEN_BUDGET=300000
export AI_AGENT_NATIVE_HOSTED_MAX_USD=0.15
umask 077
PILOT=$(mktemp -d)
for case_id in vlog cinematic house lofi accompany; do
  for arm in v3 v4_whole_song; do
    AI_AGENT_NATIVE_HOSTED_CASE="$case_id" AI_AGENT_NATIVE_HOSTED_ARM="$arm" \
      AI_AGENT_NATIVE_HOSTED_REPORT="$PILOT/$case_id-$arm.json" \
      uv run --locked --extra dev pytest -s -q \
      'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[hosted_acceptance]'
  done
  uv run --locked --extra mix python -m ai_agent.evals.composer.quality_listening prepare-hosted \
    "$PILOT/$case_id-v3.json" "$PILOT/$case_id-v4_whole_song.json" "$PILOT/$case_id-blind"
done
```

Ten runs at a local admission limit of $0.15 each imply a $1.50 pilot target. This is estimated from the repository's usage accounting and is a soft stop between model calls. Provider billing and a request already in flight can exceed these estimates. Stop before scheduling another paid run if the approved aggregate budget would be exceeded. If an arm fails, retain the report and inspect its failure reason before any paid retry. The listening step requires two comparable completed mixes. Keep the A/B key private and use the existing independent reviewer forms. The packet starts with zero ratings.

The hosted pilot is prepared and has no live provider results. Headroom-only improvements count as technical results. Evidence of musical improvement requires a relevant musical metric and listening results reported independently.
