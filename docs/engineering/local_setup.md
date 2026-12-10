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

The xcframework is ignored by Git. After pulling changes to the canonical JUCE
audio-processors module, rebuild its local iOS archives and exported graph
header together:

```bash
zsh tools/ios/rebuild_juce_vendor_libraries.sh
```

The helper verifies the graph shutdown hook in every rebuilt archive before
copying its public header into the device and simulator slices. An error such
as `No member named 'releaseRenderingSequencesAfterStop'` means the local
xcframework still predates that source change; updating only the header would
leave the build with a missing symbol at link time.

## General MIDI Platform Fixtures

Android builds use Java 17 and SDK 36. The pinned `better_player` namespace is
set from its own legacy manifest. The Windows x64 app uses a checksummed ONNX
Runtime 1.22.0 archive and includes the vendor notices. Set an explicit system
SDK path if your Windows build already provides that dependency.

Copy the approved iOS JUCE framework into the checkout before rebuilding it
with the repository script. If the standard CocoaPods source is unavailable,
prepare the exact ONNX Runtime C and Objective-C pods from the pinned Microsoft
artifacts. The minimal audio fixture supports a native Apple Silicon simulator.
The full app currently needs a Rosetta simulator for its FFmpeg plugin.

```sh
python3 tool/test/prepare_midi_ios_onnxruntime.py /tmp/mixroom-ort-pods \
  --downloads /tmp/mixroom-ort-downloads
MIXROOM_IOS_ONNXRUNTIME_PODS=/tmp/mixroom-ort-pods \
  tool/test/run_midi_native_codec_fixture.sh ios '<simulator-id>' graph
```

Device requirements and repeatable test commands are in the
[General MIDI acceptance record](midi-production/IMPLEMENTATION_STATUS.md).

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

## Comments backend foundation (2026-10-16)

Cloud comments use `PROJECT_COMMENTS_TABLE` and the independent
`CLOUD_PROJECT_COMMENTS_ENABLED` switch, enabled in ordinary builds and the deployed
backend as of 2026-10-18. Earlier milestone notes below describe their original
test configuration. Unit tests need the existing
backend Python setup; infrastructure checks need PyYAML. Run real create/read
checks in a fresh interpreter with real boto3 and a loopback-only
`CLOUD_UPLOAD_DYNAMODB_ENDPOINT`. The fixture uses unique disposable tables,
synthetic identities and local credentials; it requires no cloud resources or
audio engine. Authenticated link tests supply a fixture signing key. Commands
and supported scope are in the [backend README](../../backend/app_api/README.md#project-comments-backend-createread-foundation-pro-11).

The [focused create/read review](evidence/pro11_backend_review_20261016/README.md)
uses the same setup and can export timeline/MIDI/tombstone fixtures with
`PRO11_COMMENT_EDGE_CONTRACT_OUTPUT`. Its Dart acceptance script uses the existing
package configuration; no new runtime dependency or setup change is required.

For replies/resolve/reopen, run `test_project_comments_dynamodb` and
`test_project_comment_threads_dynamodb` together in that fresh real-SDK process.
Set `PRO11_COMMENT_THREAD_CONTRACT_OUTPUT` to an existing temporary directory to
export portable open/resolved/reopened/deleted-parent fixtures. The [acceptance
commands](evidence/pro11_replies_resolve_20261016/README.md) use the same SDKs and
loopback-only DynamoDB Local; no additional dependency is needed.

For edit/delete, also run `test_project_comment_changes_dynamodb` in that same
fresh SDK process. Set `PRO11_COMMENT_CHANGE_CONTRACT_OUTPUT` to an existing
temporary directory to export actual edited/deleted portable snapshots. The
[acceptance record](evidence/pro11_edit_delete_20261016/README.md) includes the
unchanged Dart model validator, ACL races and full-cap deletion cases. Keep the
existing feature gate off; no local/remote runtime dependency was added.

For historical imports, add `test_project_comment_imports_dynamodb` to that same
real-SDK run. `PRO11_COMMENT_IMPORT_CONTRACT_OUTPUT` exports fresh open/resolved/
placeholder/deleted fixtures to an existing temporary directory. The [acceptance
record](evidence/pro11_imports_20261016/README.md) includes the unchanged Dart model
validator and current-owner/ACL race checks. No additional service, dependency,
credential or feature activation is required.

For the PRO-11 lifecycle increment, run `test_project_comment_maintenance` with
the normal backend units and `test_project_comment_lifecycle_dynamodb` alongside
the four comments integration modules in a separate real-SDK process. Use the
same loopback-only DynamoDB Local setup; the new suite adds no dependency.
See [commands and results](evidence/pro11_lifecycle_20261016/README.md). The existing
maintenance entry point's isolated table binding is supplied by SAM, independently
of the public comments feature flag.

The lifecycle review uses the same SDK and isolated database setup, on loopback
port 49361 for its recorded run. Its regression harness verifies actual DynamoDB
byte-limited purge pages and preserves interrupted work across scheduled runs.
See [review commands](evidence/pro11_lifecycle_review_20261016/README.md).

### PRO-11 client read setup — 2026-10-16

The comments reader adds no dependencies or local services to ordinary app setup.
Leave `CLOUD_PROJECT_COMMENTS_ENABLED` unset normally: its default is now true,
matching the compatible deployed comments API with `project_binding`. Native acceptance
uses an isolated loopback HTTP fixture and test-only service injection; production
still requires HTTPS. See [reproduction](evidence/pro11_cloud_read_20261016/README.md).

PRO-11 outgoing root increment (2026-10-16): no package dependency was added.
`tool/test/project_comments_native_bridge.py` is a test-only loopback HTTP bridge
using existing synthetic account fixtures and real handlers on DynamoDB Local.
Run it in the real-SDK integration interpreter, never against AWS or as a deployed
server. Normal app setup now includes comments without a special build define.


PRO-11 moderation acceptance (2026-10-17) reuses the existing real-SDK
DynamoDB/loopback bridge. `PRO11_MODERATION_ONLY=true` selects a contained native
publication → historical moderation → offline retry journey. Run unit-test SDK
stubs and real backend integration modules in separate interpreters. No new
runtime dependency or service. Its original default-off milestone configuration
is superseded by the ordinary enabled build. See
[commands and fixture limits](evidence/pro11_moderation_20261017/README.md).


PRO-11 assistance acceptance (2026-10-17) uses the existing real-boto3
and DynamoDB Local setup. Start `tool/test/comment_assistance_bridge.py` in a
fresh interpreter (separate from app-api/unit SDK stubs), with loopback DynamoDB
on port 49363 and bridge on 49366. Run the Dart integration test with
`PRO11_ASSISTANCE_URL=http://127.0.0.1:49366`; it opts out without the fixture.
The fixture creates/deletes temporary usage/collaboration tables and supplies
synthetic auth/provider boundaries. No provider key, deployment or native UI
build is needed. Stop both owned fixtures afterward.
[Exact commands](evidence/pro11_assistance_foundation_20261017/README.md).


PRO-11 assistance UI acceptance (2026-10-17): use the existing loopback assistance
bridge (49366) and DynamoDB Local (49363), then run
`integration_test/project_comment_assistance_macos_test.dart` with
`PRO11_ASSISTANCE_URL=http://127.0.0.1:49366`. The harness injects the service, uses
an isolated library and synthetic audio/account, and blocks other network access.
See [exact commands](evidence/pro11_assistance_ui_20261017/README.md). Stop the
bridge before DynamoDB and restore the ordinary debug build afterward.


PRO-11 private saved suggestions (2026-10-17): The saved-suggestion native journey uses the existing loopback handler (49366) and DynamoDB Local (49363). Its second invocation passes PRO11_ASSISTANCE_RESTORE_ROOT from the first run’s retained synthetic fixture, opens the same files in a separate native app process and permits no AI HTTP requests. The harness accepts only its named temporary-root directory. Restore the ordinary debug build and stop the bridge before DynamoDB afterward.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): The isolated comment assistance bridge also serves the production V3 REST adapter/handler with the same temporary DynamoDB accounting and deterministic OpenAI fixture. Native acceptance uses a matching synthetic ID/access-token identity; its explicit second-action stem failure verifies private rollback without loading a separation model.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

## PRO-11 completion fixtures

The optional native comments completion journey uses owned loopback handlers for
assistance/V3 and capture, temporary DynamoDB Local usage tables, synthetic account
profiles and conditional in-memory object storage. It sends no project/account data
to deployed services. See [recorded commands and cleanup](evidence/pro11_translation_profiles_ingestion_20261017/README.md); restore the ordinary debug build afterward.

## PRO-128 desktop companion

The [axolotl companion](pro128_daw_pet.md) uses existing Flutter drawing and the
macOS AVFoundation framework. Existing SDK, dependency and local setup commands
still apply; rebuilding the macOS host includes its optional system TTS bridge.

### V4 assistant

Use the [AI agent local setup](../../backend/ai_agent/README.md) for the gateway, worker, disposable Postgres and persistent Redis. Run backend checks with Python 3.12 and the locked development dependencies.


The disposable native MIDI codec harness uses the installed Flutter SDK and the repository's JUCE plugin. The Android harness requires JDK 17 and an Android API 29 or newer target. The iOS harness uses the same pinned CocoaPods dependencies as the plugin. [MIDI verification](midi-production/IMPLEMENTATION_STATUS.md)

A debug macOS editor connected to the loopback V4 gateway meters whole-song JUCE exports with the FFmpeg runtime bundled with Mixroom. The local backend enables this capability by default. Set `COMPOSER_WHOLE_SONG_PEAK_ENABLED=false` to disable it on the backend.
