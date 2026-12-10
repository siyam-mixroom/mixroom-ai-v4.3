# Known Platform Issues

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-18
Update trigger: Update this when platform support, SDK requirements, plugin
behavior, audio routing, permissions, file access, or store requirements change.

## Purpose

The macOS native integration build requires the bundled FFmpeg runtime dylibs. Set `MIXROOM_DYLIB_FALLBACK_DIR` to the matching bundled frameworks when the installed Mixroom app does not supply them. [AI refactor verification](ai_agent_refactor/TEST_REPORT.md)

This page records platform differences that can surprise a new developer. Keep
it factual and tied to current code or release requirements.

## iOS

- JUCE library selection in `juce_audio_engine/ios/juce_audio_engine.podspec`
  is automatic through sdk/config-specific linker flags.
- The selected archive still differs for simulator, debug device, and
  Profile/Release device builds.
- App Store Connect requires the iOS 26 SDK for uploads starting 2026-04-28.
- Photo library permission text exists for user-initiated export/save flows in
  `ios/Runner/Info.plist`.
- Full-editor acceptance on iPhone 16 Pro and iPad Pro 11 M4 / iOS 18.6
  simulators stops before project loading with `input_open`. The native probe
  reports one AVAudioSession input channel but no input route and zero active
  JUCE input channels. The native plugin/engine/Podfile are unchanged from the
  pre-comments source; strict validation remains in place. Native comments
  widget suites pass independently and do not establish DAW/audio acceptance.
  The current FFmpeg simulator dependency also requires the existing x86/Rosetta
  route; iOS 26 arm64 simulator support is not established by these checks.
  [Exact diagnostics and boundaries](evidence/pro11_complete_acceptance_20261017/README.md).

## Android

- Android, iOS, and macOS use `ffmpeg_kit_flutter_new_full`.
- Android Play releases must pass 16 KB native library alignment checks.
- Native audio and asset-pack behavior can depend on ABI, NDK, Gradle, and
  packaged sample/instrument assets.
- Test real-device audio routing and recording behavior before shipping native
  audio changes.

## macOS

- Desktop builds can differ for plugin hosting, file dialogs, sandboxing,
  signing, notarization, and export destinations.
- See `docs/DESKTOP_PLUGIN_HOSTING.md` before changing desktop plugin behavior.
- Unattended native integration launches can lack macOS IME focus. The owner
  verification sends tempo input through EditableText's public user-input
  boundary, then uses the real Apply/save actions; it does not change app input
  behavior. Its native callback/meter measurements prove audio processing, with
  audible listening and installed third-party plugins still separate checks.
- The owner verification preserves the current output configuration and uses
  an unavailable test plugin with prepared WAVs. It does not install plugins,
  force rescans or change audio devices, system volume or microphone access.
- Repeated Viewer playback/return reproduced a CoreAudio/callback-lock inversion
  during shutdown. The engine now releases its callback lock before device
  closure; see [Audio engine architecture](audio_engine_architecture.md).
  The native harness waits for actual teardown, and awaits Projects tab
  transitions before clicking cards. Other platforms and device routes still
  require runtime validation before release.
- The retained CocoaPods lockfile differences only update plugin spec checksums.
  Pod versions, media dependencies and JUCE archive selection are unchanged;
  the existing non-SPM plugin warnings remain build baseline findings.
- PRO-11's retained SwiftPM resolution uses PostHog iOS 3.92.0 rather than the
  base commit's 3.71.4. The real macOS journey and restored ordinary debug build
  pass with that resolution; this does not change platform support or establish
  physical-device acceptance. [Live evidence](evidence/pro11_live_acceptance_20261017/README.md).

## Windows

- Treat Windows as a separate build and file-access target. Verify export paths,
  plugin behavior, and bundled native dependencies directly on Windows before
  release.
- The hosted Windows MIDI runner has no usable output endpoint even with both
  audio services running. The codec and full-app process fixtures run there.
  Use a Windows device with an active output for the graph and audition
  checks. [Device evidence](midi-production/IMPLEMENTATION_STATUS.md)

## Cross-Platform Risks

- Audio route changes can behave differently on Bluetooth, wired devices,
  speakers, simulators, emulators, and desktops.
- Export behavior may differ by platform based on native renderer and FFmpeg
  availability.
- Social auth requires platform console configuration and backend deploy
  parameters to match.
- Store disclosures must match actual SDKs, permissions, analytics, crash
  reporting, auth, billing, and AI usage.

## Link-sharing verification scope (2026-10-12)

Share URL forwarding is extended on macOS/iOS/Android, but only the isolated macOS runtime is exercised by this milestone. Mobile runtime and Windows URL registration remain unverified/deferred. Existing macOS SensitiveStorage uses SharedPreferences fallback, so retained share capabilities do not have a Keychain confidentiality guarantee. No audio-device configuration or native plugin compatibility restriction changes.

## Existing folders with unavailable grants (PRO-166)

On Apple platforms, a folder's existence does not establish permission to enumerate
it. Bookmark restoration can fail while the directory still exists. AI context
building skips inaccessible roots, including roots with unreadable descendants;
the saved reference remains available for reselection. Automatic native bookmark
renewal and bookmark formats are unchanged.

## Desktop companion voice availability

The [PRO-128 companion](pro128_daw_pet.md) uses macOS system TTS and the system
output device. An unavailable voice keeps the reply visible and exposes a
voice-unavailable hint. Windows/Linux provide the visual companion with the
voice setting unavailable. Mobile surfaces keep their existing layout.

Whole-song V4 metering is supported in the local macOS debug editor for eligible projects up to two minutes. Playback, recording, unsupported effects or a changing revision can make a render unavailable.
