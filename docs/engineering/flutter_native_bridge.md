# Flutter/Native Bridge

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-16
Update trigger: Update this when method-channel names, payloads, event payloads,
platform implementations, or native social/auth bridge behavior changes.

## Purpose

The bridge is the contract between Flutter and platform code. Treat it like an
API. Changes need backward-compatible payloads where possible, explicit failure
behavior, and tests or manual QA on every supported platform.

## Audio Engine Channels

The main audio plugin declares:

- Method channel: `juce_audio_engine`
- Event channel: `juce_audio_engine/events`

Primary Dart entry point:

- `juce_audio_engine/lib/juce_audio_engine.dart`

The Mac debug `exportMix` caller may supply `analysisDurationSeconds` for an exact PCM window and `isolatedRowGainId` with `isolatedRowGainUi` for a fader override in the export snapshot. An unsupported or incomplete isolated snapshot returns an empty result. Mobile callers use the existing export settings. [Audio engine architecture](audio_engine_architecture.md)

Platform-level wrapper:

- `juce_audio_engine/lib/juce_audio_engine_method_channel.dart`

The iOS plugin podspec preserves the prebuilt JUCE archives and links the
correct archive through sdk/config-specific `OTHER_LDFLAGS`.

PRO-117 native verification corrected device shutdown lock ordering inside
`JuceEngine::shutdownEngine`: release the callback lock before closing CoreAudio,
then reacquire the existing graph guards for cleanup. `shutdownEngine` channel
names, arguments, results and platform dispatch remain unchanged. The native
Projects journeys now await and record actual shutdown after returning from
the DAW; see [Audio engine architecture](audio_engine_architecture.md).

The Standard MIDI decoder returns optional starting mixer values on parts with an unambiguous source channel. Flutter consumes this metadata during the ordinary import transaction. The optional performance decode returns a versioned event stream. On macOS debug builds the General MIDI preview and bank-release commands share a serialized preparation queue. [Standard MIDI files](standard_midi_files.md) On macOS the real-time schedule method is compiled in build configurations used by internal testing. Flutter resolves a verified local file for the request. The legacy preview renderer remains available in debug builds. The macOS audition path accepts a verified bundled bank in a rollout build. Timeline processors continue to receive an immutable native schedule.

The opted-in native loader accepts General MIDI schedule bytes, a verified bank
path and its content key through the existing cancellable MIDI load. Admission
returns a boolean. The ordinary note and instrument fields provide recovery.
Android routes the prepared processor through JNI. Windows completes worker
loads through the Flutter host window and forwards preview notes to JUCE.

The macOS bundled SFZ resolver tries the percent-encoded Flutter asset path when a literal path with spaces is absent. This covers the pizzicato violin samples used in the Composer listening fixture through the existing instrument-loading channel. [Direct MIDI listening acceptance](composer_v2/DIRECT_MIDI_COMPOSER.md)

On Apple platforms, pause and seek complete on the JUCE message thread before
the bridge replies. A following Play command starts from that acknowledged
transport state. The device graph fixture verifies paused seeks and advancing
playback across rapid command sequences.

## iOS playback reconciliation (PRO-167)

The existing V2 intent transition accepts `reconcilePlayback`. This output-only
transition may activate an interrupted session or initially unobservable route;
success still requires the resulting route and fresh callback proof. Only a
successful current-generation reconciliation clears the coordinator's logical
interruption flag. Background notifications synchronously prevent queued reopen
work. Media-services lost/reset events use the existing route event owner.

`validatePlaybackV2` is an iOS health check on the same native lifecycle queue.
It verifies the current generation, output-only channels, device/graph/session
clock agreement, and callback progress within two seconds. Dart does not abandon
native mutation work through a shorter timeout. Other platforms retain their
existing playback-validation bridge. Successful readiness is cached only for
the matching recovery episode/generation; failed validation invalidates it.

## Transport Loop Region

Method: `setLoopRegion`

Payload:

- `enabled` (`bool`)
- `startSeconds` (`double`)
- `endSeconds` (`double`)

The native engine wraps playing transport inside that region on the audio
thread. Flutter must not pause, seek, and restart to wrap. A disabled or
empty region turns wrap off. While recording, Flutter sends `enabled: false`
so a take can still stop at the loop end.

## Native App Channels

App-level native integration starts in:

- iOS: `ios/Runner/AppDelegate.swift`
- Android: `android/app/src/main/kotlin/com/moss/mossapp/MainActivity.kt`

Use these for platform features that belong to the app shell rather than the
audio plugin.

## Social Sign-In Bridge

Client entry points:

- `lib/helpers/native_social_sign_in.dart`
- `lib/config/native_social_auth_config.dart`
- `lib/helpers/auth_service.dart`

Backend entry points:

- `backend/app_api/src/handlers/api_auth.py`
- `backend/app_api/src/common/social_auth.py`
- `backend/app_api/src/common/native_auth.py`

The native layer obtains provider tokens or platform identity payloads. The app
API validates them and returns Mixroom app auth state. Do not trust provider
payloads solely because they came from a platform SDK.

## Contract Rules

- Keep channel names stable.
- Use maps with explicit keys for non-trivial payloads.
- Treat missing keys and unknown enum values as recoverable errors where
  possible.
- Log enough context to debug failures, but never log tokens, secrets, full
  credentials, or private user content.
- Add a compatibility note when changing payloads that released app versions may
  still send.

## Change Checklist

When changing a bridge method:

1. Update the Dart method signature and native implementation together.
2. Document the payload shape here if it is not obvious from a single function.
3. Test the affected platform directly.
4. Run `dart analyze` and relevant Flutter tests.
5. Update [Known platform issues](known_platform_issues.md) if behavior differs
   by platform.


## Identifier-only cloud project URLs

The existing `mixroom/open_file` channel also forwards
`mixroom://projects/{group_id}/members/{project_id}` on macOS, iOS and Android.
Native code recognizes the project shape; Dart validates exact scheme/host/path,
identifiers and absence of credentials/query/fragment before classifying it.
Cold URLs use `getInitialMixroomUrl`; warm URLs use `openMixroomUrl`. Native
forwarding carries no bearer, transfer token or permission. Typed education links,
social authentication and ordinary file/audio ingress remain supported. macOS
channel behavior is exercised in the isolated native email journey. iOS/Android
runtime URL delivery and Windows registration remain separate verification/work.

## Hosted-editor shutdown on shared access loss

The `juce_audio_engine` method `closeHostedPluginEditors` takes no arguments and
returns no payload. Dart forwards it through the shared iOS/macOS Objective-C
bridge to `JuceEngine::closeHostedPluginEditors`, which calls the existing hosted
window close path. It does not rebuild the graph, save a project or change device
configuration. The DAW invokes it with existing recording/MIDI quiescence before
waiting for reduced-access registry persistence, and retains recovery-required
state if shutdown fails. Playback hydration APIs remain available. The bridge is
compiled/exercised on macOS; installed-plugin and mobile/Windows runtime
verification remain explicit activation gates.

Share destinations extend the existing URL forwarding allowlist on macOS, iOS and
Android with `mixroom://share/{token}`. Dart classifies bounded versioned tokens
before education routing. Method-channel names and audio payloads are unchanged.
Native verification delivers Apple events to its owned PID through an owned file,
keeping share capabilities out of subprocess arguments and diagnostic output.

## Device-only sharing bridge review (2026-10-13)

No method-channel names, URL payloads or platform forwarding contracts change in
this increment. Typed project/share destinations remain ahead of education parsing.
The pending-destination file-write queue releases completed futures while preserving
serialized writes/errors, so a later UI session can retain its target. New deterministic
project IDs are handled only by isolated fixture transport routing; production
transport continues enforcing configured HTTPS origins and authenticated resolution.

## Shared-family increment (2026-10-13)

Project URL forwarding now also accepts the typed group target `mixroom://projects/{group}`. The existing identifier-only method channel and exact-member, education, social and file callbacks are preserved. Group targets pass through pending authentication and current backend resolution; the native channel establishes no permission. Windows URL registration remains unfinished.

The local MIDI refinement export sets `analysisWithProjectHistory` on the existing JUCE export channel. The Apple bridge runs the isolated graph from project origin and writes only the requested window. The native limit covers startup, discarded timeline prefix and retained frames. Other export calls keep their current timeline handling. [Native comparison contract](composer_v2/MUSIC_INTELLIGENCE_V2.md#v21-existing-midi-refinement)

V2.1.1 `analysis.rows` accepts an optional common range in project quarter-note beats. The editor renders each requested row on its own over at most 30 seconds. The bridge accepts scoped waveform claims only for the requested row and range, tied to the current state revision. An estimate can still be displayed when measured evidence is unavailable. [Native and hosted gates](composer_v2/TEST_REPORT.md)
