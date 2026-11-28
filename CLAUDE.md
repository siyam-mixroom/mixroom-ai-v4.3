# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Mixroom is an AI-assisted music production app (DAW): a Flutter client for iOS, Android, macOS and Windows, a native JUCE audio engine, and Python AWS SAM backends. `docs/README.md` is the source of truth for the stack and vendors; `docs/engineering/README.md` is the onboarding path. Consult the matching engineering doc when you need context on an area.

## Default workflow: optimize for speed

- Do not run test suites, integration tests, the docs freshness check, or the AI IP boundary check unless the user asks. The commands below are reference for when they do.
- Do not update docs under `docs/` as part of a code change unless the user asks.
- The default verification after editing Dart is `dart analyze <changed files>`. Skip it for trivial edits.
- When the user asks for tests, run only the files relevant to the change, not the full suite, unless they ask for the full suite.

## Commands

Use Flutter 3.47.4 with its bundled Dart 3.13.3 (pinned in `pubspec.yaml` and the Windows CI workflow). Do not install Dart separately.

```bash
flutter pub get
dart analyze
flutter test                                   # all unit/widget tests in test/
flutter test test/ai_v3_planner_service_test.dart          # one file
flutter test test/ai_v3_planner_service_test.dart --plain-name "substring of test name"
./script/build_and_run.sh [--logs|--debug|--verify]        # debug macOS build + launch
flutter run -d macos                           # or -d <device-id>
```

Integration tests live in `integration_test/` and need a real device or desktop target. Many are macOS-specific (`*_macos_test.dart`) and gated by env vars described in `docs/engineering/testing_debugging_playbook.md`.

```bash
flutter test integration_test/projects_flow_test.dart -d macos
./tool/run_integration_suite.sh <ios|android> <device-id>
```

Backend tests use `unittest` and run from the repo root:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_sharing.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/llm_proxy/tests
python -m unittest discover -s tool/test -p cloud_rollout_contract_test.py   # infra contract, needs PyYAML
```

`backend/app_api/tests/integration` needs DynamoDB Local via `CLOUD_UPLOAD_DYNAMODB_ENDPOINT`. Cloudflare workers: `npm test` and `npm run validate` inside `cloudflare/cloud-project-downloads-worker/`. Admin site tests are `node --test` files in `admin_site/tests/`.

Release gates (run only when asked or when cutting a release):

```bash
dart run tool/check_docs_freshness.dart --base origin/main   # or --staged
dart run tool/check_ai_ip_boundary.dart --static
```

After pulling JUCE audio-processors changes, rebuild the local iOS archives with `zsh tools/ios/rebuild_juce_vendor_libraries.sh`. The xcframework is gitignored. Release packaging (signed DMG, Sparkle, store builds) is in `docs/engineering/build_release_process.md`; never ship a raw `flutter build macos` output.

## Architecture

**Flutter client (`lib/`).** State uses `provider`. The convention: UI state lives near the screen, workflow state lives in `lib/helpers/` services, persistent shape lives in `lib/models/`, and low-latency audio state lives in the engine. The main surfaces are Projects (`screens/projects.dart`, `helpers/project_manager.dart`, `helpers/cloud_project_service.dart`), the Audio Editor (`screens/audio_editor.dart`, `screens/audio_timeline_pro.dart`), and Auth (`screens/auth_gate.dart`, `helpers/auth_service.dart`). Localization is hand-written Dart under `lib/l10n/` (English and Korean), not ARB/gen-l10n.

**Native audio engine (`juce_audio_engine/`).** A Flutter plugin wrapping JUCE. It owns transport, routing, recording, rendering, export, plugin hosting and MIDI. Dart talks to it through the method channel `juce_audio_engine` and event channel `juce_audio_engine/events` (`juce_audio_engine/lib/juce_audio_engine.dart`). Treat the bridge as a versioned API: keep payloads backward compatible and document changes in `docs/engineering/flutter_native_bridge.md`.

**AI and V3 compatibility.** V4 is enabled with `AI_AGENT_BASE_URL`. One LangGraph agent uses tools over the gateway and worker, then observes verified receipts. Flutter uses `lib/ai_agent/` for the session and reuses the deterministic executor in `lib/ai/`. Composer and production return tool results to the primary agent. See `docs/engineering/adr/0004-unified-agent-runtime.md`. For V3 clients, the split between client and backend is a hard IP boundary, enforced by `tool/check_ai_ip_boundary.dart` against source and release artifacts. The backend owns prompts, tool schemas, model and provider policy, and provider calls. Flutter only builds deterministic project facts (`ai/project_state_builder.dart`), sends them to `/v1/llm/v3/responses`, then validates and executes the returned plan. Never add prompts, planning semantics, model names or provider credentials to Flutter. Execution prepares the full plan, rechecks a state digest, runs one atomic transaction, verifies readback, and only then posts the completion receipt to chat. Context versions `mixroom_v3_context_v1` and `v2` coexist because released clients must keep working; backend support has to ship before the matching app release. See `docs/engineering/adr/`, `ai_v3_capability_matrix.md` and `ai_v3_adaptive_planner.md`.

**Backends (AWS SAM, Lambda, API Gateway, DynamoDB, SSM).** `backend/app_api` covers users, auth, entitlements, billing (App Store, Play and Paddle), collaboration and cloud project sharing, comments, admin APIs and webhooks. Its contract is in `openapi.yaml`, handlers in `src/handlers/`, and shared logic in `src/common/`. Modern app auth goes through App API endpoints; Cognito remains only for employee auth and legacy paths. `backend/llm_proxy` is the AI proxy. `admin_site/` is the employee UI and must call admin APIs rather than duplicate backend logic.

**Cloud projects and sharing.** Opening a shared project requires a `DawProjectAccessContext` from authenticated opening, validated by `DawProjectAccessPolicy` before the editor loads or audio starts. Project JSON supplies cache identity, never permission, and a shared open without a valid context fails closed. Server authorization is authoritative, so client feature flags never grant access. Private downloads stream through `cloudflare/cloud-project-downloads-worker/`, which calls the App API authorization handler on every request. Details are in `docs/engineering/project_file_model.md` and `app_architecture.md`.

## Conventions

- `docs/engineering/docs_manifest.json` maps code paths to the docs that describe them. Use it to find the right doc when the user asks for doc updates.
- Work is tracked in Linear (team key `PRO`). Branches follow Linear's `andrew/pro-123-short-slug` format, and PR titles use `PRO-123: Imperative summary`. Release commits are just the version (for example `v1.4.3`); the version lives in `pubspec.yaml` as `x.y.z+build`.
- Audio, recording, permissions, billing and export behavior need manual platform QA. Mention it briefly when a change touches those areas.
