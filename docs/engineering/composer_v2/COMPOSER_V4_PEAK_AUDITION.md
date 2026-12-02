# Composer V4 bounded peak audition

Use this opt-in local experiment on a verified [whole-song capture](COMPOSER_V4_WHOLE_SONG_AUDIO.md). It trials one or two small uniform gain trims on a disposable PCM copy and evaluates each with the existing true-peak comparator. A trim is recommended when the original exceeds −1 dBTP, the trial meets the ceiling, and integrated loudness remains within one LU. The source revision, resolved settings, unchanged original digest, trial digest and measurements identify the evidence. The output is a recommendation for the rendered file. It provides no editor authorization or transaction receipt.

```sh
cd backend/ai_agent
uv run --locked --extra mix python -m ai_agent.evals.composer.peak_audition \
  "$FIXTURES/$TAKE-evidence" --expected-revision "$EDITOR_REVISION" \
  --tempo "$PROJECT_BPM" --max-candidates 2 --seconds 45 \
  --output "$RESULTS/peak-audition.json"
```

The experiment keeps the original audio unchanged and deletes disposable trial files at exit. It declines soloed captures and stops on stale evidence, missing measurements, cancellation or the time budget. The FFmpeg trial process is time-limited. Metering checks cancellation and deadline after it returns. The workflow uses no model calls.

On the actual 120-second native full-mix capture, a 0.65 dB trim moved the measured peak from −0.5 to −1.2 dBTP and integrated loudness from −17.5 to −18.2 LUFS. This establishes headroom in the disposable waveform. Musical preference and whether the equivalent native editor change produces the same result require separate verification. A future project transaction must render its own isolated native candidate, recheck the live source revision and protected content, and preserve a durable receipt and Undo on commit. Reverting this PR removes the offline experiment.
