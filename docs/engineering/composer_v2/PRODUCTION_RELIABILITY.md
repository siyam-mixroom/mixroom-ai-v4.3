# V4 production reliability

The comparison starts at `06ba4b2c62e574eb2d8e7b9a60e675ec69cb22f2` on `siyam/composer-v2`. The manual projects and their runtime records were left in place. All subsequent edits and renders used disposable projects.

## Incident evidence

| Run | Durable evidence | Finding |
|---|---|---|
| `e9f5f770`, model budget | Worker terminal phase `limit`, 18 successful editor receipts, 18 recorded OpenAI GPT-6 Luna calls. The ledger records 104,014 input tokens, 17,690 output tokens and 63,415 cached inputs. The app's price table calculated $0.027079. | The original guard checked settled usage between calls, so the build had spent 121,704 tokens when the primary agent stopped. Calls 1, 3, 4 and 18 alone supplied 72,328 input tokens. Call 2 looks like planning and calls 5–17 like Composer work based on their position and prompt sizes. The historical callback recorded every call as `agent`, so those role assignments cannot be proved from the ledger. |
| `8baf2876`, Quiet Current | 17 OpenAI calls, 213,698 input and 11,129 output tokens, including 177,898 cached inputs. The app recorded $0.021847. The run took about 145 seconds including the approval wait. Five of six unique parts were generated. Eighteen edits had durable receipts. | The approved 12 + 16 + 16 + 16 bars totalled 60 bars but required copying 12-bar source parts into 16-bar sections. Further sections referenced intermediate copies without a verified reusable origin. The low-density arpeggio candidate had eight events per bar against the six-per-bar cap. |
| `8baf2876`, mixing failure | All-row `mud_cut` EQ succeeded and moved the project to `b5af05ed674b2d96be762b2cdf3c4b030e638b5fb39c366b8b6c2c0d28f63862`. The next batch requested row 1, `balance down`, intensity `0.3`, profile `producer_safe`. Its failure left that revision intact. | The editor returned `prepare_failed` with `v3_mix_audio_missing`. The V3 materializer used `hasAudio` for individual rows while the V4 project advertised mixing support. The first mix receipt proved a change elsewhere in the project. It did not establish MIDI row eligibility. |

The sanitized local evidence is in `~/Desktop/MixRoom/composer-v2-evaluation/production-reliability/incident-evidence.txt`. It contains per-call ledger records, approved section geometry and command receipts. The historical runs have no Langfuse trace or per-section prompt accounting.

## Implementation and acceptance

| Gate | Source and evidence | Scope |
|---|---|---|
| Feasible approval and exact placement | `graphs/goal/plan.py` rejects incomplete, overlapping and excessive plans, validates row and instrument availability, reconciles length and proves earlier harmony-compatible reuse. The plan includes duration tolerance and estimated placement work. `test_goal_plan.py`, `test_goal_graph.py` and the native `two_minutes` fixture exercise the executable approval. | Clip and batch counts depend on the generated note geometry and any advertised editor limits. The plan estimates these before approval and execution enforces the actual limits. |
| Generated versus placed material | `composer/graph.py` reserves a deterministic repair attempt within the existing hard validation and deadline. `graphs/goal/graph.py` reports validated candidates separately from receipt-backed timeline placement. The native fixture recreates the rejected arpeggio and checks the selected Rules candidate. | Every role listed in the approved plan is required for this increment. An unrecoverable part leaves a partial production. The current fixture verifies symbolic correctness and audible output. Producer ratings remain a separate gate. |
| Native MIDI mixing | The V4 transaction defers `mix.apply_goal` until `audio_editor.dart` can determine signal eligibility and run a bounded JUCE render. `RowState.hasMixSignal` preserves the distinction from imported media. The learned magnitude model uses its existing imported-audio features. Native-derived signals use deterministic producer-safe materialization. | Measurement is bounded to eight rows per query or mix scope. A scope that needs additional measurements stops before mutation. A playable instrument can be mixed using local PCM without an FFmpeg meter. The native `mix_scopes` fixture verifies rollback and stable editor state for muted and silent targets. A physically missing installed instrument asset still needs native fault injection. |
| Mastering evidence | `graphs/goal/graph.py` checks revision and window bounds, measures up to four contiguous windows for a two-minute production, and remeasures after a gain adjustment. Longer productions use explicitly bounded windows. The measured path checks the highest observed dBTP. Short, eligible one-row projects can use the existing isolated trim selection. | Older clients can produce a limited preview with estimated loudness and sample peak. No whole-song integrated LUFS is derived from the per-window measurements. Effect tails beyond the planned arrangement are outside the reported duration. |
| Completion and continuation | `graphs/agent/graph.py` uses verified production status for new songs with waveform evidence and for unsuccessful approved songs. A consumed approval is cleared. `test_goal_graph.py` proves continuation adds missing pads only, with stable existing clip IDs and rejection of a stale revision. | The continuation requires the same approved goal checkpoint and verified active revision. Unknown edits, unsupported earlier checkpoints and later user edits require reconciliation before further mutation. |
| Reservation and telemetry | `llm/registry.py`, `llm/usage.py` and `context/builder.py` attribute calls by their actual role, estimate prospective input and tool-schema size, reserve bounded output, reconcile reported usage and compact older paired tool messages. The rate-limited LangChain test proves a concurrent Composer call is refused before invocation and accounted under the Composer role. | Reservation is an estimate. Provider tokenization, retries and any usage omitted by a provider limit the precision. Historical reasoning counts and invoice totals are unavailable. |
| Capability and rollout | The local waveform evaluator requires a debug macOS build, explicit Python/FFmpeg paths and a loopback V4 gateway. The device advertises `analysis.peak_trial` only when the evaluator can be enabled. | Live-provider acceptance, mobile lifecycle and release waveform support remain separate gates. MIDI-LLM remains experimental at 7/24. |

## Model and time comparisons

| Case | Input / output tokens | Calls | Latency | Cost |
|---|---|---|---|---|
| Manual budget incident | 104,014 / 17,690 | 18 OpenAI | Per-call times in local ledger | $0.027079 app estimate |
| Manual Quiet Current | 213,698 / 11,129 | 17 OpenAI | About 145 s with approval | $0.021847 app estimate |
| Corrected macOS acceptance | Hosted usage unavailable | Scripted primary agent and planner, five accepted Composer responses and two rejected arpeggio responses, followed by deterministic arpeggio repair. Zero hosted calls. | See the final verification record in the [test report](TEST_REPORT.md). | $0.00 provider spend for scripted verification |

With the same test device manifest, the approval tool list serialized to 5,178 bytes for seven tools versus 63,803 bytes for all 77. An eight-read synthetic note history fell from 15,072 to 5,712 estimated tokens after prompt compaction. These measurements isolate prompt construction.

The local manual worker uses the existing OpenAI configuration and 300,000-token override. The shared default stays 100,000 tokens. A real provider A/B benchmark is needed to measure token savings, latency or cost at that default. A successful scripted run establishes the production and editor behavior only.

## Reproduction

From `backend/ai_agent`, migrate a disposable local PostgreSQL database ending in `_test`, set `DATABASE_URL` and `DATABASE_URL_SYNC` to it and use a disposable local `REDIS_URL`. Use Python 3.12 with the backend dependencies, Flutter with macOS debug support, its complete macOS framework dependencies and FFmpeg. Leave provider keys empty.

```sh
UV_PYTHON=3.12 uv run alembic upgrade head
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_WAVEFORM_PYTHON="$PWD/.venv/bin/python" \
  AI_AGENT_WAVEFORM_FFMPEG="$(command -v ffmpeg)" \
  UV_PYTHON=3.12 uv run pytest -vv -rP tests/test_ws_storage_integration.py \
  -k 'real_native and (two_minutes or standard or waveform or peak or mix_scopes)'
```

The fixture starts with an empty project and sends `make a 2minit long bg music for my youtube video` through Flutter chat. It approves Quiet Current in the editor and follows the normal WebSocket, gateway, worker, Planner, Composer and transactional editor path. The plan corrects the original to four 15-bar sections at 120 BPM in 4/4. The success check requires 20 verified section-role placements, 24 unique physical clips, segmented piano copies in all four sections, 240 beats and four audible 30-second windows. It checks the stored terminal message and durable receipts before verifying native Undo restores the starting clip list.

## Vlog arpeggio rollback

In run `e477c71d`, the editor rolled back the six-command composition batch because the Tubular Bells arpeggio contained MIDI notes 81 and 82. The instrument's bundled SFZ maps MIDI 60–79. The worker's stored V4 capability manifest had 30 instruments and no pitch ranges. The cold V4 connection had taken its instrument metadata from a V3 context whose sample-library cache had never been populated.

V4 now reads the playable ranges through the same editor lookup that verifies generated notes and sends them in the initial capability manifest. The lookup reads instrument definitions without indexing the user's sample library. Composer can voice the arpeggio to the actual range before submitting edits. The editor retains the final check against the destination instrument's settings. The capability format, project storage and V3 planner path retain their existing contracts.

The `vlog_pitch_range` macOS fixture sends the reported prompt through a cold V4 session. Its scripted F-major arpeggio produces both offending pitches when rendered without an instrument range. The fixture checks that the gateway receives MIDI 60–79 for Tubular Bells and that the editor writes only pitches in that range.
