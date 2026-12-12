# Evaluate Mixroom V4 on macOS

Run this from the Mixroom worktree whose regular editor you want to evaluate. It uses a separate Flutter test executable and temporary projects. The regular app may stay open. Give the test window time to become visible. If your Mac automatically minimizes it, restore the test window in the Dock.

## Run the suite

Install this checkout's backend test and Flutter dependencies, have Xcode, Swift, FFmpeg and Docker available, and prepare the macOS debug runtime as described in the project. The runner expects the local Docker images `pgvector/pgvector:pg16` and `redis:7-alpine`. It accepts the path of the reference development SoundFont with `--bank`. If the native bundle needs additional runtime libraries, set `MIXROOM_DYLIB_FALLBACK_DIR` to the Frameworks directory of a working local development build.

The default command runs the deterministic backend, grader controls, native delivery, cancellation and restart tests. It makes zero hosted model requests.

```sh
backend/ai_agent/.venv/bin/python tool/v4_acceptance/run.py
```

For a fresh live evaluation, use a new output directory. This command adds three independent runs each for an emotional piano melody, a 120-second vlog arrangement and an in-place 905-hit drum revision. It also tests accompaniment in a mixed project, an unrelated WAV question in the same conversation, an isolated bass gain change and a missing saxophone. The live model receives fresh requests. PostgreSQL, Redis and the gateway use disposable loopback endpoints. The runner indexes the approved help corpus locally with lexical retrieval. Pass `--help-index empty` to reproduce the missing-document control.

```sh
backend/ai_agent/.venv/bin/python tool/v4_acceptance/run.py --live --budget-usd 10 --env-file backend/ai_agent/.env
```

Use `--only drums --takes 1` with `--live` to run a single drum trial. The cap applies to one invocation. For repeat campaigns under a shared allowance, deduct all prior costs and outstanding reservations. A nonzero exit signals an unmet gate. The command prints the evidence directory before running.

## Inspect the results

Open `REPORT.md` for the per-trial pass criteria and `listening.html` for native 48 kHz audio, excerpts and links to the original WAV files. The players use level-matched copies within each prompt. Compare originals separately to judge usable mix levels. For vlog music, listen to the middle under a short spoken passage at your normal narration level. Check whether the arrangement masks words or competes with the voice.

Each completed trial stores its prompt, project snapshots, serialized tracks, responses, actual model tool calls, editor command receipts and usage data. The selected drum trial also retains its source WAV and post-Undo state when an edit is made. Failed or partial trials keep their available evidence. `budget.json` uses provider-reported usage when available and reserves a conservative amount for requests with uncertain billing. The worker has only a random local proxy token. The provider credential is read from the local environment file by the campaign and scoped to the forwarding gateway.

To regrade an existing campaign and rebuild the listening page without another model call, run the following command with the evidence directory.

```sh
PYTHONPATH=backend/ai_agent backend/ai_agent/.venv/bin/python tool/v4_acceptance/evidence.py build/v4-acceptance/YOUR_RUN
```

A passed edit means the stated observable checks succeeded. Musical expression, the relationship between phrases, and how well the arrangement fits a specific vlog need a listener's judgment. The score sheet leaves room for those decisions.

For the regular macOS comparison the editor advertises the normal local GM capabilities. The whole-song and waveform trial flags use their regular build defaults. It records the assistant's stated verification scope and independently measures every exported WAV. When an approved production plan gives a loudness target, the report compares integrated loudness with a 1 LU tolerance and checks the true-peak ceiling separately.
