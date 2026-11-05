# PRO-128: Desktop AI companion

Owner: Engineering  
Last reviewed: 2026-11-05

The desktop audio editor shows one white axolotl with Mixroom-blue gills.
Project Settings has an AI companion toggle and, on macOS, an opt-in Read replies
aloud toggle. Character selection is intentionally outside this feature.

`DawPetController` observes the existing project-chat flow. The bubble shows the
current prompt while thinking, applying changes during execution, and the
delivered assistant reply after presentation finishes. Clarification and pending
confirmation show Waiting for you. Failed, canceled, stale and superseded flows
keep distinct outcomes; an execution failure cannot become a successful pet
completion. Reply text comes from new visible assistant messages, including V3
verified completion, rather than the pipeline's preliminary reply.

The companion can be dragged; clicking it opens project chat. Placement keeps it
inside the editor viewport, clear of the top toolbar, bottom dock, chat history
and top popups. It falls back to the pet alone when a bubble cannot fit, and
hides if even that would overlap. Sample/piano/pitch editors, add panels,
onboarding, producer capture and loading surfaces temporarily hide the pet.
The execution barrier also disables pet input. Decorative animation repaints
only its own boundary and respects reduced motion and TickerMode.

The additive project setting is `ui.aiCompanion`, with `enabled` (default true)
and `readRepliesAloud` (default false). Older projects use these defaults.
Transient request state and drag position are local to the open editor.

macOS uses `mixroom/daw_pet_speech` and AVSpeechSynthesizer in MainFlutterWindow.
The system voice follows the app's UI locale and the system audio output.
Speech completes through native delegate callbacks and can be stopped/replayed
from the bubble. A new request, hiding the pet, disabling speech, starting
recording, backgrounding the app or disposing the editor stops current speech.
Replies received while recording or in the background are kept in chat without
queued speech. Missing voices/native hosts leave the delivered reply usable.
The bubble exposes a voice-unavailable hint after a failed read. Markdown/code
formatting and link destinations are removed from spoken text.

The feature uses existing Flutter drawing and Apple frameworks. Existing
planner/provider policy, command contracts, confirmation, atomic execution,
rollback, JUCE routing, signing, entitlements and release procedures still apply.
Windows/Linux keep the visual companion; voice reading is currently macOS-only.
Mobile screens have no companion UI or speech bridge.

## Verification

Run the focused companion and existing chat regression suite:

```sh
flutter test --no-pub test/daw_pet_controller_test.dart test/daw_pet_placement_test.dart test/daw_pet_companion_test.dart test/editor_chat_ui_test.dart test/desktop_chat_bar_layout_test.dart test/ai_chat_draft_while_thinking_contract_test.dart test/audio_editor_regression_policy_test.dart
flutter build macos --debug --no-pub
```

Set `DAW_PET_PREVIEW_DIR` to an existing writable directory for a PNG captured
from the actual companion widget, including its bundled fonts. Ordinary test
runs generate no preview files. Tests cover lifecycle/speech races, cancellation,
failure, preference restoration, recording/background suppression, popup
avoidance, drag behavior, pointer pass-through and large text.

Manual desktop acceptance should exercise a real AI reply and system voice,
Stop/new-request interruptions, a missing system voice, and popup/resize behavior
in the running DAW. Unit/widget tests and compilation do not establish audible
output or end-to-end server execution.
