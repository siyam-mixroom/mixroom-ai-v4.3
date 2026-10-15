# Local Setup

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-16
Update trigger: Update this when supported platforms, required SDK versions,
native library selection, media dependencies, or backend local setup changes.

## Purpose

This page gets a new developer from a clean machine to a running Mixroom build.
The app is a Flutter client with native audio integration, platform-specific
media dependencies, and optional backend services.

The cloud rollout contract check uses PyYAML in the existing SAM/OpenAPI tooling
environment; it adds no app/runtime dependency. The actual deployed-backend upgrade
probe uses the existing isolated DynamoDB Local and Python SDK setup. See the
[compatibility preflight](cloud_project_compatibility.md) for commands/evidence.

## Required Tools

- Flutter 3.47.4, which includes Dart 3.13.3. Do not install or upgrade Dart
  separately from Flutter.
- Xcode for iOS and macOS builds
- Android Studio, Android SDK, and Android NDK for Android builds
- CocoaPods for iOS plugin integration
- AWS CLI and SAM CLI for backend work
- Python for backend test and deploy scripts

## First Run

From the repo root:

```bash
flutter pub get
```

Normal app builds include cloud sharing. Run `flutter run -d macos`, or select
an available iOS/Android target with `flutter run -d <device-id>`, without sharing
feature defines. Sign in normally; account permissions and cloud capacity still
apply. The checked-in public production profile is optional and matches the code
defaults. For isolated/staging work, override the API, gateway and allowed upload
origins together; never put credentials in build defines. See the current
[build configuration](build_release_process.md#default-sharing-builds-current).

The app uses `ffmpeg_kit_flutter_new_full` for Android, iOS, and macOS.
For Android Play releases, verify the final APK/AAB passes 16 KB native
library alignment checks before submission.

## iOS Native Audio Library Selection

`juce_audio_engine/ios/juce_audio_engine.podspec` automatically selects the
prebuilt JUCE archive through sdk/config-specific `OTHER_LDFLAGS`.

- Debug on a real device: `ios-arm64/libJuceModules_debug3.a`
- Profile/Release on a real device: `ios-arm64/libJuceModules.a`
- Simulator: `ios-arm64_x86_64-simulator/libJuceModules_sim.a`

## Common App Commands

The optional native owner-cloud verification uses the same Flutter/Dart SDK,
Node 24 LTS, an explicit backend Python environment and DynamoDB Local. The
[testing playbook](testing_debugging_playbook.md#native-macos-owner-verification)
provides the isolated runner. The 2026-10-09 macOS rehearsal used Xcode 26.6 on
macOS 26.5.1. Existing Podfile lock changes contain plugin spec checksum updates;
pod versions and JUCE archive selection are unchanged. No dependency upgrade is
required for this harness.

The gated sharing UI uses that same isolated runner with
`DAW_SHARING_UI_NATIVE_VERIFICATION=true`; no additional SDK, package, account,
or service installation is required. Its backend/Worker endpoints are local
test fixtures, and all production sharing/download entry flags remain disabled.
The retained iOS/macOS lockfile differences are checksum-only; this increment
does not change pod versions or JUCE archive selection.

Analyze:

```bash
dart analyze
```

Run Flutter tests:

```bash
flutter test
```

Run the integration suite:

```bash
./tool/run_integration_suite.sh
```

## Backend Setup Pointers

The main backend docs live outside this section:

- `backend/app_api/README.md`
- `backend/llm_proxy/README.md`
- `docs/BETA_AWS_OPENAI_SETUP_CHECKLIST.md`
- `docs/BETA_EXTERNAL_SETUP_CHECKLIST.md`

Use those docs when working on auth, billing, entitlements, admin APIs, AI
proxy behavior, or deployment.

Local V3 backend work uses the existing LLM proxy stack and test environment.
Run its Python test suite before any deployment. The context-only contract is
gated by `AI_V3_SERVER_CONTRACT_ENABLED`; the temporary released-client path is
gated separately by `AI_V3_LEGACY_CLIENT_CONTRACT_ENABLED`. Model, reasoning,
prompt, tool, cache, storage, and provider credentials are backend settings and
must not be added to Flutter configuration.

## Link-sharing verification scope (2026-10-12)

Link-sharing verification uses the existing macOS/Node24/DynamoDB Local harness with `DAW_LINK_SHARING_NATIVE_VERIFICATION=true`. Configure the dedicated share-signing SSM parameter and public API/stage explicitly in controlled fixtures; production flags remain off. No plugin installation, device changes or live provider setup is performed by the harness.
