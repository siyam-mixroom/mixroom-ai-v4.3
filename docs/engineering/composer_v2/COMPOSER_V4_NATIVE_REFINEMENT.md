# Composer V4 native closed-loop refinement

The unified V4 agent can audition a small master fader trim on a disposable JUCE graph. The production Goal graph can use the same comparison after arrangement verification, and the assistant can run it on an existing song. Enable the backend with `COMPOSER_WHOLE_SONG_PEAK_ENABLED=true` and the debug macOS client with `--dart-define=AI_AGENT_WHOLE_SONG_PEAK=true`. Both default off. The client also requires a loopback gateway and the explicitly supplied local Python and FFmpeg metering tools.

## Scope and transaction

- Original and candidate use the same cloned JUCE graph, sources, sample rate, stereo layout and render bounds. The experimental profile is 48 kHz stereo PCM16 with dithering disabled and a maximum song timeline of 120 seconds. FFmpeg measures the rendered signals. JUCE renders every candidate.
- The candidate changes only the scalar master fader. The source revision and protected fingerprint cover the other settings, routing, clips, MIDI and resolved local assets. The editor declines active playback, solos, unsupported effect or instrument state, and master gain automation. It deletes disposable render files on success and failure.
- The server requires a true peak at or below −1 dBTP, an integrated loudness change within one LU and an audible PCM change. It evaluates one or two trims within 0.9 dB. The candidate count, per-render limit and selection limit are configured by `COMPOSER_WHOLE_SONG_PEAK_CANDIDATES`, `COMPOSER_WHOLE_SONG_RENDER_SECONDS` and `COMPOSER_WHOLE_SONG_REFINEMENT_SECONDS`. There is one refinement pass per request. Existing turn, production, token and cost limits still apply.
- Approval uses the existing operation ledger. The editor rechecks the exact candidate, access, revision and input fingerprints inside the shared transaction before writing. A successful transaction supplies a fader readback and one Undo entry. The server requires a post-commit JUCE render matching the approved candidate PCM, protected fingerprint and fader value before reporting verification.
- An absent or inferior candidate leaves the arrangement in place. An edit with a durable receipt and an unavailable final render is reported as saved with verification unavailable. The user can Undo the transaction after review.

## Native evidence

The first complete macOS Flutter/JUCE/FastAPI/worker/PostgreSQL/Redis run used a disposable 120-second full-mix copy of Soft Focus with 15 MIDI clips. The same host, sources and render settings applied to all three takes. The test compared original and candidate before approval, then read the committed project and checked the final native render and Undo. This exercise used a scripted agent and had zero hosted usage.

| Take | Frames | Integrated loudness | True peak |
| --- | ---: | ---: | ---: |
| Original | 5,760,000 | −17.5 LUFS | −0.5 dBTP |
| Native candidate | 5,760,000 | −18.1 LUFS | −1.1 dBTP |
| Committed and rendered | 5,760,000 | −18.1 LUFS | −1.1 dBTP |

Candidate and committed PCM hashes matched. The protected fingerprint matched the original, candidate and committed render. Undo restored the original state digest, clips, rows, groups and Undo depth. The reconnect run stored durable receipt `ce83e31f-169c-52b0-8fa3-2717b4cf1948` with a −0.60 dB fader readback. It dropped the first receipt at the socket, replayed the same transaction without another edit, and rejected a later approval after the editor revision changed. The original PCM SHA-256 was `18ba9ba7fc24ffc82cf0ade4c58f88cea2c08b4b038fad88e2e4088ea3db8500`. The candidate and committed PCM SHA-256 was `4ddd791fa6fbf266e975008c939851b54d7c2a806bfbf901d30f77ea6931ed5f`.

The named Flutter failure comparison remains the release regression check. The bundle uses the updated native fixture teardown from the [whole-song audio increment](COMPOSER_V4_WHOLE_SONG_AUDIO.md). Cloud-save test reliability is tracked separately in [draft #9](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/9).

## Reproduce

Run the test suite against a disposable, migrated loopback PostgreSQL database whose name ends in `_test` and local Redis. Use a macOS debug build with bundled JUCE instruments. Set the local Python and FFmpeg executable paths. The Python executable must import this checkout's `ai_agent` package in isolated mode. Set `MIXROOM_DYLIB_FALLBACK_DIR` if the macOS FFmpeg runtime bundle needs to be sourced from an existing local build.

```sh
cd backend/ai_agent
export AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1
export AI_AGENT_WAVEFORM_PYTHON="$WAVEFORM_PYTHON" AI_AGENT_WAVEFORM_FFMPEG="$FFMPEG"
export AI_AGENT_WHOLE_SONG_FIXTURE="$DISPOSABLE_FULL_MIX_PROJECT"
export AI_AGENT_WHOLE_SONG_REPLAY=1
uv run --locked --extra dev pytest -s -q \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_peak]' \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_production]'
```

Use a full-mix project with a measured excess between −1.0 and −0.2 dBTP and a restorable editor state for the first fixture. The test creates its own copy. The second fixture creates a 120-second arrangement with a conservative initial master fader to exercise the production path's no-change decision.

## Hosted comparison harness

With separately authorized provider spend, the existing `hosted_acceptance` fixture accepts `AI_AGENT_NATIVE_HOSTED_ARM=v3` or `v4_whole_song` for the same vlog, cinematic or house request. Use one fresh report path for each run, the existing explicit `AI_AGENT_NATIVE_HOSTED_MAX_USD` cap, the same provider registry and the same token limit. The V3 arm runs the existing production configuration with the experimental native master analysis disabled. The V4 arm enables it. These arms isolate this increment on one checkout.

The report records successful structured planner and Composer responses, each draft's hash and repair status, production candidate provenance, provider usage and duration, durable approvals and receipts, and native audio. The editor saves additional full-mix evidence for both arms. Keep these working files private. For completed arms with equivalent native timelines, create the blind listening packet locally.

```sh
uv run --locked --extra mix python -m ai_agent.evals.composer.quality_listening prepare-hosted   "$V3_REPORT" "$V4_REPORT" "$PRIVATE_PACKET"
```

The packet verifies the captured master fingerprints, matches playback levels and keeps the A/B mapping separate from the audience folder. It begins with zero listener ratings. The local test uses synthetic audio to verify matching and hash rejection. The actual hosted comparison remains pending budget authorization.

## Remaining acceptance

Release enablement requires the remaining native production scenarios, a broader suite of localized musical strategies with protected-content criteria, and a controlled hosted V3/V4 comparison. Independent listeners must judge the level-matched mixes before any musical-quality claim. Audio, MIDI and hosted model artifacts stay local. AI-assisted MIDI import and reference composition are a separate milestone.

Disable either flag to remove the experimental path. The branch adds no database migration and leaves the default V3 and V4 behavior in place. Use the normal editor Undo command to reverse a committed trim, or revert this stacked branch to remove the native experimental profile.
