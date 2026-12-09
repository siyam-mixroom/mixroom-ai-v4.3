# Chat dictation

Tap the microphone in the editor chat, dictate, then tap the square on the right to stop. The dots follow your microphone level. The × on the left discards the take. Review the draft and press Send when ready. On macOS the default shortcut is **hold ⌘⇧M** with the chat field focused. On Windows use **hold Ctrl+Shift+M**. Release the key to transcribe. Change the binding in the existing desktop shortcut settings. Escape or the cancel control discards the take. On first use, accept the transcription disclosure and the OS microphone prompt. After a system permission dialog, start a fresh take if the operating system moved the app out of the foreground.

The transcript replaces the selection captured in the draft when it is still current. If the user types, moves the caret or is composing with an IME, the editor offers **Insert at cursor**. One undo removes the insertion. Sending the draft uses the normal V3 or V4 chat path, including existing V4 follow-up handling. Approval cards keep their own controls. Dictation never triggers a chat send, an approval or a project edit.

Hover over the usage ring to see daily and weekly prompt counts. Click it to open usage details. The arc shows the smaller remaining percentage of the two limits. An infinity symbol indicates unlimited prompts.

## Enable in a development build

1. Start the V4 FastAPI gateway with its normal authentication, Redis and database configuration. Set `DICTATION_ENABLED=true` and supply `OPENAI_API_KEY` to the gateway process. A worker is needed for V4 chat, while dictation itself runs in the gateway.
2. Build Flutter with one platform flag and an explicit dictation origin. The flags are `AI_DICTATION_MACOS`, `AI_DICTATION_WINDOWS`, `AI_DICTATION_IOS` and `AI_DICTATION_ANDROID`. All default to false. Set `AI_DICTATION_BASE_URL` to an HTTPS origin that serves the route below. A debug desktop build also accepts HTTP on loopback and can mint a local development token. Use an authenticated HTTPS endpoint when testing on a phone.
3. Select chat routing separately. Leave `AI_AGENT_BASE_URL` empty for V3, or set it to the V4 WebSocket URL. For example, with a local gateway listening on port 8000:

```sh
flutter run -d macos \
  --dart-define=AI_DICTATION_MACOS=true \
  --dart-define=AI_DICTATION_BASE_URL=http://127.0.0.1:8000 \
  --dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:8000/v1/ai/ws
```

## Request and storage

The client records up to 90 seconds of mono 16 kHz PCM16 in memory. On Finish, it sends a canonical WAV to `POST /v1/ai/dictation/transcriptions` with a bearer token, a per-take UUID in `Idempotency-Key` and `Content-Type: audio/wav`. Success returns `{"text":"…"}` with `Cache-Control: no-store`. The app closes the request on cancellation and ignores stale replies. Cancellation after the gateway has dispatched a request can still incur a transcription charge.

The gateway validates the actual bytes and duration, rejects malformed or digitally silent takes, and bounds ingress to 3,000,000 bytes and 20 seconds. It reserves the take in Redis before contacting OpenAI. Each account has a 12-take/60-second limit and a 900-second/24-hour audio budget. Reservations expire after 24 hours and cover failed or ambiguous dispatches. Use persistent Redis for these limits. The provider request times out after 40 seconds. The client refreshes authentication once after a definite 401 and never automatically retries an ambiguous upload.

Mixroom stores neither raw audio nor the returned transcript in this endpoint, Redis, application analytics or project media. The endpoint logs duration, latency and result status. OpenAI processes the recording under the gateway account's data controls. Once a user sends or saves the draft, ordinary chat handling applies.

## Acceptance

| Check | Evidence |
| --- | --- |
| Native macOS editor, V3 and V4 routing | Each route passed the foreground integration fixture. It exercised consent, cancel, recording, Finish, keyboard release, editable text and explicit sending boundaries with synthetic PCM and loopback responses. |
| Boundaries and draft recovery | Flutter tests cover 90-second capture, upload cancellation, token refresh, account/conversation changes, selection changes, Unicode, silence, microphone errors and single-step undo. |
| Backend | Tests exercise real HTTP request parsing and Redis Lua admission with a Redis test double, concurrent duplicate requests, both quota limits, unsupported input, provider errors and the upstream multipart contract. A separate smoke check used the actual local gateway and Redis to reject digital silence after authentication. |
| Live speech quality | Pending human checks with an actual microphone, including English, Korean, mixed-language music vocabulary and a noisy room. |
| Transport and device routes | Project recording takes priority. Unverified routes ask before pausing playback. The optional `AI_DICTATION_VERIFIED_WIRED_PLAYBACK` build flag permits concurrent capture only for a desktop wired output and a known non-Bluetooth input. Leave it off until the target hardware has passed listening and route-change checks. |
| Windows, Android, iOS | Client paths are implemented behind platform flags. Physical acceptance is open on all three platforms. A signed iPhone build, Android device and Windows workstation are required for their respective sign-offs. |

Reproduce the foreground fixture from the repository root on a configured macOS development machine. It creates a temporary project and replaces the microphone and hosted transcription service. The local port must be free. Supply the existing macOS FFmpeg fallback directory if required by the repository's native build.

```sh
flutter test -d macos integration_test/chat_dictation_macos_test.dart \
  --dart-define=AI_DICTATION_MACOS=true \
  --dart-define=AI_DICTATION_BASE_URL=http://127.0.0.1:49389
```

Run the same command with `--dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:49389/v1/ai/ws` for V4 routing.

For physical acceptance, dictate “Add a warm piano at 90 BPM” and “킥과 bass를 조금 줄여 줘”. Check what was recognized, edit it, undo the insertion and press Send yourself. Repeat while playback is running, after denying microphone access, with a device unplug, and with an interruption or app switch. Start a project take during dictation and confirm its audio and transport remain usable. Change the draft or switch conversations before the response arrives. Confirm the result can only enter the intended draft. Enable each platform only after these checks.
