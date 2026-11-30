# Music Intelligence V2

The sections through Listening and further work record V2.0, which started at reviewed `71d09b4049d29f608d9724b178c0cd1d3202f044` on `siyam/composer-v2`. The [V2.1 section](#v21-existing-midi-refinement) describes the current workflow. The primary agent remains responsible for requests, tool choices, approvals and responses.

## Bounded phrase refinement

The agent can call `evaluate_midi` for a clip, selected material, track, section or arrangement. The evaluator identifies exact adjacent-bar repetition by pitch, attack and duration. It reports likely places to inspect for narrow monophonic contour, octave jumps and close sustained low voicings. The new observations identify the clip, row, timeline beats, measured coverage and a possible edit. They are musical heuristics. The existing cross-track reports cover sampled harmony, register overlap and bass/kick relationships where source notes are available.

When the user requests variation, `refine_midi` can compare a single candidate for the final repeated phrase in a monophonic clip. It changes one note release and preserves pitches, onsets, velocities and clip length. It requires one complete audible built-in instrument clip of 6–128 notes at beat zero, up to 30 seconds, with the transport stopped. It refuses incompatible assets, third-party processors, incomplete render evidence and unsupported candidate notes. The negotiated capability is available with the existing macOS local debug waveform meter.

The editor renders the full mix over the target clip's duration with the same native instrument, routing, built-in processing and gain. The candidate changes the target's notes only in the isolated JUCE export snapshot. The backend requires matching revision, clip and PCM geometry, a distinct audible candidate, at most 1 LU of loudness difference and no worsening beyond the applicable peak ceiling. Reduced exact repetition demonstrates a change relevant to this request. Listening preference remains a separate measurement.

The existing durable Apply or Cancel prompt binds the selected candidate to the capture revision. The shared command executor rechecks editing access and revision and commits a single undoable edit. The worker verifies the note fields and rerenders the resulting revision. A committed edit with unavailable readback has a receipt and an explicit verification gap. Steering, cancellation, exhausted budget, changed revision and unavailable evidence prevent a new write under the stale request. The workflow allocates one candidate and one cycle per user turn.

Harmony and accompaniment generation remain available through the existing `compose` operation. `produce` retains the arrangement shortcut. An ordinary successful, waveform-verified build can finish deterministically. For a request with additional evaluation or refinement, the same agent retains control and receives the verified production outcome. A partially written logical part is ineligible for replay unless it is safe to place the provably absent work.

## Authorized hosted acceptance

The native harness includes a single-case OpenAI runner through the actual configured registry, worker, checkpointer, gateway and disposable Flutter/JUCE project. It validates OpenAI provider references and configured pricing for the relevant roles. Each invocation requires a separate opt-in, an explicit per-run estimated-cost cap from greater than zero to USD 1, and a fresh output filename. It uses an empty local document store to avoid paid embedding lookups. The cap uses the application's model cost estimates and token reservation.

Use the [native test prerequisites](TEST_REPORT.md), a loopback `_test` database, loopback Redis, and an authorized OpenAI key already set in the environment or local backend `.env`. Use a new fixture for each case and hold the model registry, source revision, audio tools and authorized per-run cap constant across the two budgets. The development comparison uses 300,000 tokens per run and the standard comparison uses 100,000.

```sh
cd backend/ai_agent
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_NATIVE_HOSTED_OPENAI=1 \
  AI_AGENT_NATIVE_HOSTED_MAX_USD="${AUTHORIZED_CASE_CAP:?Set the separately authorized per-run cap}" \
  AI_AGENT_NATIVE_HOSTED_CASE=vlog AI_AGENT_TOKEN_BUDGET=100000 \
  AI_AGENT_NATIVE_HOSTED_REPORT="${REPORT_DIR:?Set the absolute report directory}/vlog-100000.json" \
  uv run --locked pytest -q tests/test_ws_storage_integration.py -k 'real_native and hosted_acceptance'
```

Use cases `vlog`, `cinematic`, `house` and `preserve`. The runner records durable run status, production placement duration, required and verified parts, measured audio coverage, model calls, input and output tokens, latency and estimated cost. Unavailable measurements remain empty. For `preserve` the fixture separately checks that the original melody attacks and unrelated track survive. The authorized runs and matched-budget analysis are pending.

## Semantic experiment

The [checkpoint review](LICENSE_AND_PROVENANCE.md) records the exact LAION-CLAP revision, checksum, declared licenses and provenance limitations. Keep the experimental dependency set in a separate arm64 environment. Once authorized, download only the pinned checkpoint, verify its checksum and confirm a weight-only loading path before inference. Measure CPU cold load and warm inference, peak RSS and macOS memory pressure on a single bounded excerpt with the MIDI-LLM process stopped. Repeat on MPS only if the versioned dependencies support the required operations. Record exact runtime versions and any fallback.

Use original controlled examples with paired labels for genre, mood, instrumentation and energy. Include positive descriptors, plausible alternatives and deliberately incompatible controls. Feed revision-bound evidence from `measure_wav` through the existing `SemanticEvaluator` interface and store the raw cosine similarities with their checkpoint and render binding. Technical audio and listener preference are separate outcomes. Memory, latency and descriptor separation remain unmeasured, so semantic inference stays disabled.

## Listening and further work

The native MIDI fixture can retain the baseline, isolated candidate and applied render in an empty disposable directory. The existing scoring page imports one additional blinded, level-matched multitrack pair into a local copy of the four existing pairs. Only the separate answer key discloses the sides. Reproduction and verified measures are in the [test report](TEST_REPORT.md).

Follow-up candidates include groove and accent adjustment, chord inversion and voice leading, register separation, bassline variation, drum fills, section variation and bounded density changes. Each needs a specific acceptance metric and isolated comparison before a DAW edit. Additional work includes contextual phrase boundaries and cross-track spacing diagnosis, more representative compositions in the listening corpus, human ratings before changing rankings, and mobile and release-build verification. The existing experimental MIDI-LLM benchmark remains 7/24.

## V2.1 existing-MIDI refinement

V2.1 uses the existing primary agent and transactional command path. The `refine_midi` request requires the clip, objective and permitted dimensions. Phrase and anchor ranges are in project quarter-note beats. The tool reads complete clip-local MIDI and maps eligible notes into the selected range. Read-only references are limited to four clips and 128 notes per clip. A note crossing either selection boundary makes the selection ineligible. The tool never truncates a sounding note at that boundary.

| Objective | Candidate measurement and limits | Preserved or refused |
|---|---|---|
| Phrase rhythm or accents | Compare adjacent whole-bar repeats. Test an interior pickup displaced by 0.125–0.1875 beats or two opposing accent changes of up to 0.08 each. Accent contrast must change by at least 0.06. When the user permits both dimensions, prefer the rhythmic objective. | Keep pitches, count, durations, anchors and locked notes. Preserve out-of-range notes. Intentional repetition, an already differentiated accent profile, overlapping pitched lines and ambiguous boundaries may leave the original selected. |
| Bass and kick | Use only explicitly mapped kick pitches from complete references. Move selected eligible attacks between 0.035 and 0.125 beats onto nearby kicks or test a bounded accent at an existing aligned attack. | Keep bass pitches, count, durations, locked/on-grid anchors, and all reference notes. Refuse a locked groove, overlapping pitched lines or unavailable kick mapping. |
| Chord voicing | Recognize two or more successive, non-overlapping simultaneous triads. Compare one-voice octave alternatives using lower-register spacing or semitone motion from adjacent triads. Require at least two units of improvement under the selected metric. | Preserve pitch classes and multiplicity, harmonic rhythm, duration, velocities and locked outside voices. Enforce the instrument range and the 24-semitone span limit. Refuse uncertain, overlapping or same-pitch stacks. |

The edit bound is four changed notes, at most one quarter of the complete clip and at most half of the selected notes, with a one-note minimum allowance. Known locks are expressed as project-beat anchors and zero-based indices in canonical time/pitch order. An original and up to three alternatives share one capture. Ties favor fewer changed notes and then source order. A failed render consumes an attempt and can shorten the search. No accepted improvement keeps the original. The active search is capped at 85 seconds and reserves 40 seconds for applying and verifying, including one final render. There are at most five production renders in one attempt. The repeatability controls run only in native tests.

The editor hashes the clip snapshot delivered to JUCE and the editor's row, group and master routing, effects and resolved automation. Mutable audio sources are streamed and hashed on every capture, with duplicate paths read once inside a capture. The installed instrument bundle is cached within the process. The capture rejects incomplete assets and bounds mutable source reads to 256 MiB. Persistence and account identifiers scope the evidence, while the candidate/audio fingerprints use stable clip identity and omit generated MIDI-note IDs. Both a source fingerprint and a virtual candidate fingerprint travel with the approved mutation. The editor recomputes them at the transaction boundary.

JUCE processes the project from beat zero, retains original automation clocks, discards the prefix up to the comparison window and records its bounded 0.75-second tail. The audible comparison includes up to one quarter note of context before the editable range. The timeline end must be within 25.9 seconds of project start, below the 30-second total including native startup. Supported clips have untransformed source timing and pitch. The local debug editor uses the original instrument, mix routing and deterministic processing. The initial effect profile accepts native EQ 3-Band and Gain. Third-party instrument processors and other effects stay outside this comparison path.

Underlying proof binds stereo layout, sample rate, frame count, window, renderer configuration and the SHA-256 of decoded PCM. The WAV hash separately identifies the file presented for audition. A candidate passes technical selection only with measured audible output, no more than 1 LU change and a true peak no higher than the greater of −1 dBTP or the measured baseline peak. This is a ceiling. Musical criteria are heuristic and separate from these audio checks.

Local A/B controls play the raw original and selected candidate. Preview grants are scoped to the account, project and run, and expire after three minutes. The editor keeps the selected grant until the transaction runs. Restarted editors expire grants from the previous process. Exact approved notes and preview identity travel with a single normal transaction and one Undo. The worker reports a successful write as `verified_applied`, `applied_verification_unavailable`, or `applied_verification_mismatch` after readback and PCM comparison. A timeout preserves the original command receipt and ends the turn with an explicit verification gap. Verification can be retried read-only against the committed revision. An uncertain write uses the existing `unknown_outcome` wire code and has to reconcile through the journal and receipts before any attempt to write again. A mismatched result stops additional edits and leaves Undo under the user's control.

### V2.1 hosted smoke procedure

An authorized run uses a disposable macOS project, the configured OpenAI model and a local waveform meter, with the prerequisites listed in the test report. The reports distinguish terminal completion, the reason the run stopped and task fulfillment. Vlog and cinematic require the requested duration, verified placements for all approved parts and complete audible coverage in the contiguous master windows. House checks meaningful bass and drum MIDI within verified section placements, with scoped audibility where measured. Preserve checks actual accent changes, preserved pitch, onset and duration, approval, the command receipt, exact final PCM and Undo. A justified no-change is recorded separately from successful improvement.

Set explicitly authorized per-case and overall estimated USD caps and an absolute report directory before launching. Keep the registry and executable versions identical across the eight cases. The following compares the four requests at both ceilings without automatically retrying a failed case. Eight times the per-case cap is the maximum configured estimate for this batch. Paid usage, billed amounts, ratings and production reliability are separate outcomes.

```sh
cd backend/ai_agent
export AUTHORIZED_CASE_CAP AUTHORIZED_OVERALL_CAP REPORT_DIR
.venv/bin/python - <<'PY'
import os
from decimal import Decimal
from pathlib import Path

case = Decimal(os.environ["AUTHORIZED_CASE_CAP"])
overall = Decimal(os.environ["AUTHORIZED_OVERALL_CAP"])
assert case.is_finite() and overall.is_finite()
assert 0 < case <= 1 and 8 * case <= overall
directory = Path(os.environ["REPORT_DIR"])
assert directory.is_absolute()
directory.mkdir(parents=True, exist_ok=True)
print(f"Maximum configured batch estimate: USD {8 * case}")
PY
```

Only after that check succeeds, run the matrix with the authorized credentials, fixture dependencies and caps.

```sh
for budget in 100000 300000; do
  for fixture in vlog cinematic house preserve; do
    AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
      AI_AGENT_NATIVE_HOSTED_OPENAI=1 AI_AGENT_NATIVE_HOSTED_MAX_USD="$AUTHORIZED_CASE_CAP" \
      AI_AGENT_NATIVE_HOSTED_CASE="$fixture" AI_AGENT_TOKEN_BUDGET="$budget" \
      AI_AGENT_NATIVE_HOSTED_REPORT="$REPORT_DIR/$fixture-$budget.json" \
      uv run --locked pytest -q tests/test_ws_storage_integration.py -k 'real_native and hosted_acceptance' \
      || printf '%s\n' "Review $fixture-$budget.json before interpreting the comparison"
  done
done
```

Results from eight individual requests would be exploratory. If the same monetary or time limit stops both budgets, the experiment cannot attribute the result to the token ceiling. Paid runs require separate authorization and remain pending.
