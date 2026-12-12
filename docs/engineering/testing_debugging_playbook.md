# Testing And Debugging Playbook

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-18
Update trigger: Update this when test commands, QA flows, diagnostics, logging,
crash reporting, integration tests, or release gates change.

## Purpose

This page tells a developer which checks to run and where to look when a change
breaks app behavior.

The V4 native waveform and peak fixtures use the macOS debug editor, local FFmpeg and an isolated Python interpreter. Commands and required storage are in the [Composer test report](composer_v2/TEST_REPORT.md#music-intelligence-verification).

Normal app builds now include sharing without feature defines. The native runner
restores those normal defaults; use `OWNER_NATIVE_RESTORE_DEFINES` only for an
intentional alternate protected restore profile. Run
`flutter test test/cloud_project_default_config_test.dart` without sharing defines
to catch missing default entries or production routing. The optional production
JSON profile must match these defaults. Explicit disable/service-injection tests
still verify protected caches and recovery; do not remove backend kill switches.
See [normal build configuration](build_release_process.md#default-sharing-builds-current).

Cloud rollout infrastructure checks run from the repository root with the existing
SAM/OpenAPI Python environment (PyYAML):
`python -m unittest discover -s tool/test -p cloud_rollout_contract_test.py`.
The sanitized deployed baseline guards route bindings and resource/table identities.
The [2026-10-13 backend preflight](evidence/pro117_backend_readiness_20261013/checks.json)
records 123 affected backend, four infrastructure and five actual DynamoDB checks.
Its deployed-source upgrade probe uses synthetic records and loopback storage;
this is backend compatibility evidence, not released-client execution. Reuse
unchanged native/Auto evidence while no production scheduling code changes.

Use the native MIDI interchange fixture to verify a multipart file with exact glockenspiel and pizzicato patches and unambiguous starting mix. Verify both project export and saved lane values after undo and redo. The isolated macOS performance fixture also exercises source timing after a project BPM change and reads back the edited clip export with its source controls. [Standard MIDI verification](standard_midi_files.md#verification-and-rollback) The bank provider tests exercise checksum and size rejection, concurrent installs, offline reads and recovery from interrupted streams. The project-safety tests cover competing MIDI revisions, permission revocation before commit, interrupted primary replacement, compatible bundle import and undo payload bounds. Use the isolated General MIDI launcher for editor checks and the codec harness for mobile targets when an application dependency blocks the full app.

Set `MIXROOM_MIDI_EXPORT_EVIDENCE` to a disposable directory when running `test/midi_performance_export_test.dart`, then pass the directory to `tool/test/verify_edited_midi_export.py`.

The General MIDI runtime fixture exercises the native Flutter-to-JUCE load, audition and export path with a pinned local bank. See [runtime checks and launch instructions](midi-production/IMPLEMENTATION_STATUS.md).

Use the `graph` variant of `tool/test/run_midi_native_codec_fixture.sh` on a
target with audio output. It verifies playback, loop, seek, audition release and
actual PCM in the exported WAV. The codec variant verifies file interchange.
For Mac timing, run the isolated full-app workload and retain the peak
callback, device xrun and source-edit timing data. [Reproduction commands](midi-production/IMPLEMENTATION_STATUS.md#reproduction)

## Fast Local Checks

Composer coverage includes the `segmented` macOS case in
`integration_test/ai_agent_full_stack_test.dart`. It uses the local gateway,
worker, PostgreSQL and Redis to verify same-row MIDI segments and atomic Undo.
The separate native listening fixture builds disposable projects and exports
blinded WAV pairs for producer review. [Composer test report](composer_v2/TEST_REPORT.md)

For Direct MIDI acceptance, rerender the saved takes on the integrated macOS app, verify note events after project load, and match each pair's playback levels. Run the separate native V4 delivery fixture against the loopback gateway and worker. It checks applied editable notes, JUCE PCM, Undo and Redo. The local `composer.compose_applied` worker event identifies the provider after a verified receipt. [Direct MIDI steps and results](composer_v2/DIRECT_MIDI_COMPOSER.md)

For the [comment-control corrections](evidence/pro11_comment_controls_20261018/README.md),
run `test/project_comments_ui_test.dart` for username/fallback, header spacing,
reply-send contrast, resolve/reopen and localized layout checks. The isolated
`integration_test/project_comments_macos_test.dart` journey now captures the typed
reply and resolved card in the actual editor before reopening the thread.
The [subsequent UX review](evidence/pro11_ux_independent_20261018/README.md) adds
long-discussion regressions: posting reveals the saved reply and switching resets
the message-list scroll to the chosen root. Header spacing is checked without an
artificial action-row gap. Rendered waveform checks await the decoded local asset
before capture; tests remain headless while a user tests the ordinary Mac app.
The cloud-read native journey additionally checks the Viewer panel above comments
at 1100/1387/1728 px, existing access/copy menu entries, visibility toggling and
cached reopening after a read failure. Its local snapshot fixture disables comment
writes intentionally; normal Viewer commenting permissions are unchanged.

For the [physical Android corrections](evidence/pro11_android_comment_controls_20261018/README.md),
run the comments UI/controller/cloud-posting, translation UI and popup-material
tests. The new Send regressions inject non-collapsed English/Korean composition
into both composers; keyboard shortcuts must retain the composition guard.
Pin checks compare avatar centers before and after posting for short timeline
and full-lane stems. Keep fixture filesystem writes inside `runAsync` and avoid
advancing the debounce timer while its I/O is paused. On device, use the actual
Samsung keyboard and verify one posted entity, a cleared composer and synced
status; inspect the frosted list over the real timeline. Install signed test
builds alongside differently signed release apps, never uninstall user data.

The [full-row mobile follow-up](evidence/pro11_mobile_audit_20261018/README.md)
also runs `audio_timeline_interactions_test.dart`: time-only comments must have
the same row-height stem as clip comments on Android, iOS and macOS. Stable
selected/resting centers alone are insufficient. On the phone, compare the
avatar with actual row bounds and inspect the white stem near the top and middle.

The [2026-10-18 independent-audit fixes](evidence/pro11_audit_fixes_20261018/README.md)
add regressions for protected legacy clip identity, first-publication identity
handoff (including current/stale prepared audio), mixed available/unavailable
historical import, Comment-mode music shortcuts and phone-list outside dismissal.
Run the comments anchor/import/replacement/UI suites with publication, bundle,
copy/restore and timeline regressions. The native local journey checks actual
desktop shortcuts; the cloud-read journey accepts
`PRO11_LEGACY_CLIP_IDENTITIES=true` with a fresh
`PRO11_COMMENT_CONTRACT_OUTPUT` snapshot from the DynamoDB integration suite.
Its service intentionally disables mutations to retain that fixture's read-only
contract. Ordinary app defaults and the deployed comments backend remain enabled.
`PRO11_FINAL_ACCEPTANCE_VISUALS=true` runs the existing phone-layout journey in
the macOS harness; it is not a substitute for physical mobile acceptance.

Run analysis:

```bash
dart analyze
```

Run unit/widget tests:

```bash
flutter test
```

For the PRO-11 local comments foundation, run the model and real-filesystem
tests alongside the existing music-persistence regressions:

```bash
flutter test --no-pub test/project_comments_test.dart test/project_comments_store_test.dart test/audio_project_persistence_test.dart
```

These checks cover portable/device separation, Unicode and capacity validation,
both anchor types and original context, reopening, concurrent updates, interrupted
commits, explicit recovery, future-schema preservation and untouched music files.
They do not establish editor UI, cloud authorization/sync or bundle integration
acceptance. The 2026-10-15 foundation run passed all 25 tests using the configured
Flutter 3.47.4 / Dart 3.13.3 SDK; targeted static analysis found no issues.
The subsequent recovery review added a temp-restoration regression test and
passed all 26 tests after ensuring restoration rebuilds the recovery copy.

The local editor increment adds `project_comments_controller_test.dart`,
`project_comment_anchor_resolver_test.dart`, `project_comments_portability_test.dart`
and `project_comments_ui_test.dart`, plus two connected timeline gesture/pin
regressions. The focused model/storage/controller/anchor/bundle/component run passed
49 tests; overlap selection and historical-avatar fallback bring the focused
total to 51. The existing editor/timeline/copy/compatibility regression run passed 357 tests.
Component screenshots exercise the phone thread/list, dark landscape rows and
large Korean text. These are rendered components, not native device screenshots.

`integration_test/project_comments_macos_test.dart` uses the real native editor
and JUCE engine with a temporary isolated project library, signed-out auth and
network calls rejected. It checks the settings toggle, last Comment tool,
posting/replying, moving a clip without changing original context, resolve/reopen,
closing/reopening, and restoring the normal composer. Set `PRO11_VISUAL_EVIDENCE`
to a temporary directory to capture full-editor PNGs. Run with local API/LLM URLs
and analytics/telemetry disabled, as documented in the implementation evidence.
Phone/tablet OS keyboard behavior and shared-role/cloud synchronization still
require their later acceptance runs.

The [comments alignment audit](evidence/pro11_ui_alignment_audit_20261015/README.md)
retains direct Figma/current image comparisons. Its affected run covers
`project_comments_ui_test`, `audio_timeline_interactions_test`,
`editor_chat_ui_test`, `editor_popup_ui_test`, `editor_toolbar_ui_test`,
`editor_panel_ui_test`, `editor_bottom_ui_test` and
`audio_editor_regression_policy_test` (336 passed). Layout assertions cover the
compact reference text, landscape insets, Korean/Japanese at 2x text, card edges
and simulated keyboard insets. The timeline case also verifies a reply remains
visible with one short track and that clip pins follow vertical scrolling.
Set `PRO11_VISUAL_AUDIT=true` for the isolated native test's six-discussion,
reply, tool-menu and author/edit-popup captures. These add no cloud requests.

Run integration suite:

```bash
./tool/run_integration_suite.sh
```

Run docs freshness before commit or PR:

```bash
dart run tool/check_docs_freshness.dart --staged
dart run tool/check_docs_freshness.dart --base origin/main
```

## Verification cadence

Plan increments around complete, bounded user flows so an expensive native run
verifies a useful connected result. Keep fast policy, transaction, persistence,
and widget checks close to implementation; do not postpone them until the entire
increment is built.

Before the final run, record the changed boundaries and select their affected
regressions. Settle the code and visual states, then run the connected native
journey and affected existing journeys. Rerun the complete baseline at major
integration milestones, before release, or when shared-boundary changes leave
the affected scope uncertain. Retain prior passing evidence with its source and
configuration hashes; document what was reused and why it still applies.

Always retain relevant permission, revision-conflict, quota, recovery, and
data-loss coverage. A change in test scope must not substitute a mock or a
skipped integration for required real-transaction or native evidence. Changes
to scheduling or lifecycle behavior require the native Auto-save timer journey;
unrelated changes can reuse its unchanged evidence alongside focused checks.

The October 12 Editor-sharing verification spent 47 minutes in eleven native
journeys before builds, including 21 minutes in the Auto-save journey, and ran
twelve build/restore pairs. The next runner optimization should batch selected
native scenarios under one verification build and restore the disabled build
once. This batching is not implemented yet. Independent backend/Worker checks
can run alongside the native flow with isolated fixtures; native UI journeys
must remain sequential on the shared desktop.

## Backend Tests

Backend tests live under:

- `backend/app_api/tests/`
- `backend/llm_proxy/tests/`

Use targeted tests while iterating and the wider suite before deploy. Start with
tests matching the handler or common module you changed.

For cloud group permissions and safe publication, run
`test_cloud_project_permissions.py` and `test_cloud_project_upload_sessions.py`
together with `test_collaboration_repository.py` and `test_api_collaboration.py`:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_permissions.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_upload_sessions.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_collaboration_repository.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_api_collaboration.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_quota.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_maintenance.py'
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_downloads.py'
```

The unit suites exercise permissions, preparation/grant races, independent
upload sessions, duplicate completion, lost responses, revision conflicts,
abort/expiry, source/group deletion, object/configuration failures, and late
legacy mutations racing attachment. They cover old personal/workspace upload
formats and bodyless completion, including an upload begun before deployment.
Organization purge tests cover stale workspace candidates, scope/association
changes during deletion, legacy cleanup, and failed authoritative scope reads.
Provider fakes enforce signed MD5 validation and conditional copies with opaque
ETags; these do not substitute for deployed object-store checks.

Quota tests cover one owner ledger shared by legacy mutations and internal
sessions: growth reservations, duplicate/lost responses, same-size/shrinking
saves after a downgrade, new legacy slots, deletion/scope changes, contention,
expiry during a retry, and authoritative reconciliation racing writes/sessions.
Maintenance tests cover conditional expiry/conflicts, the 24-hour grace period,
winning/historical object protection, S3 versions, R2 cleanup, partial failures,
configuration/read failures, pagination and late orphan sweeps.

Run the integration suites in fresh Python processes with the real backend
dependencies installed; the ordinary unit support module intentionally stubs
boto3. Start the official [DynamoDB Local distribution](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.html)
from its extracted directory:

```bash
java -Djava.library.path=./DynamoDBLocal_lib -jar DynamoDBLocal.jar -inMemory -sharedDb -port 8917
```

From the repository root, run:

```bash
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 python3 -m unittest discover -s backend/app_api/tests/integration -p 'test_cloud_upload_dynamodb.py'
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 python3 -m unittest discover -s backend/app_api/tests/integration -p 'test_cloud_download_dynamodb.py'
PYTHONDONTWRITEBYTECODE=1 RUN_CLOUD_UPLOAD_SDK_TESTS=1 python3 -m unittest discover -s backend/app_api/tests/integration -p 'test_cloud_upload_storage.py'
```

The DynamoDB suite uses temporary tables, dummy credentials and a required
loopback endpoint. It checks actual transaction serialization/conditions,
simultaneous saves and duplicate completion, deletion/access/expiry races, and
legacy CAS writes, simultaneous quota/slot admission, mixed upload protocols,
reconciliation races, atomic reservation release, and the maintenance cursor.
The SDK suite checks real presigned `Content-MD5` headers, S3/R2 copy arguments,
and paginated cleanup/version deletion, plus conditional GET/HEAD signing,
normalized Range headers and S3 version IDs, with all object requests stubbed. Neither makes AWS
or R2 writes. Both suites skip unless explicitly enabled.

Download tests cover preparing Owner and active Owner/Editor/Viewer/no-access
fixtures, Free-recipient reads without quota checks, native session validation,
transactional receipt discovery/contention, revoked/deleted/malformed records,
token expiry/tampering/wrong account, old receipt rejection, changed storage
routing, pinned older revisions and single-range/conditional/HEAD semantics.
R2 reads also reject a credential-resolved endpoint that differs from captured
routing before generating a URL; the authorization function has a dedicated
read-only R2 secret configuration instead of access to the upload writer key.

Use Node 24 LTS with the pinned Worker lockfile in a temporary toolchain. From
`cloudflare/cloud-project-downloads-worker`, run:

```bash
npm ci --ignore-scripts
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 DOWNLOAD_TEST_PYTHON=/absolute/path/to/venv/bin/python npm test
npm run validate
```

The local Workers runtime verifies a 256 MiB bounded-memory stream and the
internal upload → real DynamoDB publication → manifest → GET/HEAD → full
checksum journey, then newer publication/pinned resume and revoked access.
Other Worker tests check every-request authorization, credential/URL isolation,
redirect/timeouts, malformed/upstream metadata, ignored ranges, short/long and
interrupted streams, disabled configuration and legacy installer GET/HEAD.
The journey skips without the explicit loopback endpoint. Dry-run build
validation does not deploy. See the [Worker README](../../cloudflare/cloud-project-downloads-worker/README.md)
for fixture and deployment boundaries.

Validate infrastructure with `sam validate --template-file backend/app_api/template.yaml --lint`.
The cloud-maintenance schedule defaults to disabled; local tests do not deploy
or activate it. Before preparing ledgers, ensure all deployed project writers
advance the owner fence. Before rollback, pause sessions and call the internal
`invalidate_cloud_project_owner_quota(owner_user_id)` operation for affected
owners. Reconcile again after restoring all accounting-aware writers.

Deployed DynamoDB/IAM/storage/gateway checks, remaining group-member quota flows,
client download/cache integration, DAW View mode, and old/new
released-app compatibility remain required before enabling sharing. The full
backend suite currently has a baseline failure in
`test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout` (404 rather
than 200), reproduced before the shared-project changes; report it separately.

Local download-increment verification on 2026-10-08: 185 focused cloud tests,
20 DynamoDB Local tests, two S3/R2 SDK adapter tests, 17 Worker tests (no journey
skip), and 416 AI proxy tests pass. App API passes 599/600 with only the known
Toss failure. SAM lint, Worker dry-run build, docs freshness and whitespace
checks pass. Runtime tests verify fixed-length GET/HEAD, a truncated connection
and the 256 MiB stream; 5 GB metadata/ranges use no large allocation. These
results do not establish live provider/IAM or released-app compatibility.

For authenticated V3 routing changes, cover the dedicated V3 endpoint, its
server kill switch, the unchanged V1 endpoint, client token refresh, and the
client build switch before running the wider Flutter V3 suite.

For V3 AI-IP boundary changes, run the source and release-artifact scanner:

```bash
dart run tool/check_ai_ip_boundary.dart --static
dart run tool/check_ai_ip_boundary.dart --artifact <release-file-or-directory>
```

Scan complete Android archives, Apple app bundles, and the Windows Release
directory. A V3 or cross-AI finding blocks distribution; update the backend
boundary instead of adding an unexplained allowlist exception.

For V3 execution-policy changes, verify the canonical policy table covers every
command, clear plans return `execute_now`, no success message appears before
readback, and synthetic future `confirm` commands retain Apply/Cancel. Run the
V3 unit suites plus focused macOS atomic commit, rollback, and slow local-action
integration cases. The combined macOS runner can occasionally disconnect; when
it does, rerun the interrupted case in isolation and report the harness failure
separately.

## Useful Debug Entry Points

- Analytics: `docs/ANALYTICS.md`
- Remote operations: `docs/REMOTE_OPERATIONS.md`
- Auth QA: `docs/BETA_AUTH_QA_CHECKLIST.md`
- Integration tests: `docs/INTEGRATION_TESTS.md`
- AI chat cookbook: `lib/ai/README_CHATBAR_COOKBOOK.md`
- Audio export analyzer: `tool/audio_export_analyze.dart`
- Local AI debug config: `tool/local_ai_debug.example.json`

## Verified owner downloads and rollback

Run the owner consumer and related regressions with the required Flutter/Dart
toolchain. These include the existing focused app coverage:

```bash
flutter test test/authenticated_cloud_download_test.dart test/verified_cloud_project_cache_test.dart test/cloud_project_service_test.dart test/cloud_open_resolver_test.dart test/project_cloud_freshness_test.dart test/projects_cloud_open_contract_test.dart test/projects_cloud_multiselect_test.dart test/project_compatibility_service_test.dart test/project_bundle_update_in_place_test.dart test/project_bundle_smoke_test.dart test/project_family_group_test.dart test/project_family_link_test.dart test/frozen_mix_editor_contract_test.dart test/auth_service_test.dart test/audio_project_persistence_test.dart test/project_version_store_test.dart test/project_undo_history_store_test.dart test/cloud_project_sync_activity_test.dart test/audio_export_plan_test.dart
```

Coverage includes owner eligibility/gating, malformed manifests, refresh/session
replacement/logout, redirects, corruption/truncation/excess bytes, oversized
manifests, interrupted streams, inactivity/disposal cancellation and a 256 MiB
64 KiB-chunk transfer. Cache checks cover first/repeated/concurrent opens, clean
updates, dirty-work preservation and changes during transfer, exact tuple/legacy
association upgrade, rollback/recovery, cleanup failures, save provenance and
copy stripping. Compatibility checks retain canonical plugins and current WAVs
and block plugin-less opening with stale or missing renders. The Projects widget
test enters the gated path for an owner even though legacy writes are blocked;
its badge explains paused cloud updates rather than implying read-only DAW.

Start DynamoDB Local and install the pinned Worker dev tooling as above. Run
the real Dart/Worker/DynamoDB owner journey from the repository root:

```bash
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 DOWNLOAD_TEST_PYTHON=/absolute/path/to/venv/bin/python DOWNLOAD_TEST_NODE=/absolute/path/to/node-24 flutter test test/owner_cloud_download_journey_test.dart
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 RUN_CLOUD_UPLOAD_SDK_TESTS=1 python3 -m unittest discover -s backend/app_api/tests/integration
flutter build macos --debug --no-pub
```

The app harness uses valid .mixroom/plugin/WAV fixtures, the internal publisher,
actual DynamoDB transactions and the real Miniflare/workerd runtime. Controlled
HTTPS-to-loopback routing is test-only. It publishes between manifest and GET,
checks pinned file MD5/revision, imports/opens with the real Dart resolver, updates
one cache, disables/restores/re-enables the backend, and then denies a revoked
session. No production fixture control or transport bypass is present.
It skips without the explicit endpoint; a skipped journey is not passing evidence.

The two rollback DynamoDB tests retain pending reservations/completed receipts
through invalidation and compatible repository restoration, legacy mutations,
reconciliation and re-enable. The [rollback runbook](cloud_project_rollback.md)
records the source version/hash tested from a fresh extracted archive. Before
deployment, retain/rehearse built artifacts and record complete configuration.

Owner-increment local results (2026-10-09): 191 related app tests plus the real
owner journey pass; all 185 focused backend tests, 22 DynamoDB Local and two SDK
adapter checks, 17 Worker checks and 416 AI proxy tests pass. The wider retained
App API source suite passes 602/603; the existing Toss renewal checkout failure
returns 404 instead of 200. macOS debug build, SAM lint and Worker dry-run build
pass. Dart analysis has no new errors/warnings; existing editor warnings and
Projects async-context lint findings remain outside this increment. Tests use
Flutter 3.47.4/Dart 3.13.3 and temporary Node 24 LTS tooling.

No deployment/activation was performed. SDK object responses are stubbed; live
provider/IAM and released-app compatibility remain separate gates. The native
owner verification below checks the desktop UI and actual JUCE output.

### Native macOS owner verification

Use Node 24 LTS, Flutter 3.47.4/Dart 3.13.3, the backend test virtual environment,
and DynamoDB Local. Install the existing pinned Worker development dependencies
first. From the repository root:

```bash
OWNER_NATIVE_FLUTTER=/absolute/path/to/flutter/bin/flutter \
DOWNLOAD_TEST_PYTHON=/absolute/path/to/venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/absolute/path/to/dynamodb-local \
/absolute/path/to/node-24 tool/run_owner_cloud_native_verification.mjs
```

The runner starts its own in-memory DynamoDB Local, backend fixture and real
Workers runtime on loopback. It passes a private temporary configuration file
to `integration_test/owner_cloud_download_macos_test.dart`; bearer tokens never
appear in command arguments or reports. Preparation remains owner-only. The
test uses the production downloader, importer, cache, Projects navigation,
AudioEditor and native JUCE without an audio mock. Listing/auth/storage fixtures
are controlled; this does not exercise public login or live object storage.

The library, support/temp directories and preferences are isolated. Each
independent case receives a different project root so outgoing asynchronous
work cannot affect the next case. The harness waits for Projects to refresh its
cached library and for a fresh, enabled cloud row before opening after a root
switch. It does not clear production caches or retry failed clicks. Analytics,
snapshot telemetry and remote APIs
are disabled. Current output-device settings are retained; no microphone,
plugin installation or forced rescan is requested. Keyboard entry uses EditableText's
public user-input boundary because unattended macOS launches may lack IME focus;
the actual tempo field, validation, Apply action and save path still execute.

Coverage includes native transport/callback/meter activity, repeated opens and
local tempo saving; publication pinning; updates at the Free local-project
limit; Original/Frozen-family preservation; all four conflict choices;
intervening local edits; logout/session-replacement/disposal cancellation;
missing-plugin WAV playback and canonical plugin-state preservation; stale or
missing render rejection; server disable/compatible restore/re-enable; client
disable without cached entitlements; and revoked-session denial with no storage
fetch or legacy fallback. Clean-update bundles derive their canonical schema
from a real native save. Minimal older-format bundles also undergo an initial
import/edit/reopen check; their first save can change serialization and must not
be treated as an unchanged current-format project.

The printed evidence directory retains PNG screenshots, a sanitized report,
verified bundle sizes/checksums/revisions, native playback measurements,
toolchain information and logs. The runner removes its private configuration,
project files and owned process groups (including surviving descendants after
failure), and rebuilds the ordinary disabled
`lib/main.dart` debug artifact without launching or installing it. Both the
native journey and restored build must return zero. A skipped native test is
not evidence. Audible listening, an installed third-party plugin, live
provider/IAM, other platforms and released-app compatibility remain explicit
unverified gates.

Native verification results (2026-10-09): the complete native journey passes,
alongside all 192 existing app checks, 185 focused backend tests, 22 DynamoDB
Local checks, two S3/R2 SDK checks and 17 Worker checks. Required integrations
executed with no skips. The final report contains 18 verified bundle downloads
and 37 UI screenshots. Original playback advances 1.428 seconds with 137 native
callbacks and peak 0.01999 at 44.1 kHz; compatible-render playback advances
1.370 seconds with 128 callbacks and nonzero peak 0.03998. The cache stays at one
grouped association, including the clean update at ten local projects.

Both native and ordinary disabled debug builds exit successfully. New test
files analyze cleanly; the unchanged runtime files retain 49 existing warnings
and 143 lint findings with no errors. Documentation and whitespace checks pass.
The previously reproduced Toss failure remains separate; the wider backend
suite and infrastructure were not rerun because no production backend change
was needed. Only test fixtures, the harness/runner and engineering docs changed.
The final local evidence is in
`/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_n5NWL4/`;
`checks.json` summarizes results, `report.json` retains measured identities and
checksums, and `runner-result.json` records native/restored-build exit codes.

## Central DAW read-only verification

Viewer entry is disabled by default. The editor takes a trusted authorization
context; the test prepares a local bundle and injects the context through that
production editor interface. It does not broaden the Owner downloader or wire
recipient Projects navigation. Authorization is obtained from the existing
active-group/direct-grant fixtures and actual DynamoDB/Worker boundary.

The mutation/write inventory is grouped by the boundary that owns enforcement:

| Boundary | Guard and behavioral evidence |
| --- | --- |
| Entry and session | `DawProjectAccessPolicy` validates exact account/group/member/revision before loading/native startup. Policy tests cover Local/Owner/Editor/Viewer, malformed/missing/mismatched context, default-disabled entry, disposal and irreversible session replacement. |
| Undo and history | `EditorUndoManager.canMutate` guards execute, execute-without-add, compound capture, add, undo/redo and record/step jumps before compatibility queues. Tests assert unchanged stacks, no captured actions and no deferred replay. Source history additionally requires Owner capability. |
| Track/clip/automation/settings | Editor mutation methods and native callbacks recheck the policy; timeline gestures, gains/pan, imports/drop, row/clip edits, instruments and tempo/key/settings retain guarded callbacks behind disabled controls. Timeline/Piano/Pitch suites and native mutation attempts assert unchanged canonical state/native parameters. Selection, pan, zoom and seek remain usable. |
| Effects and presets | Row/Master panels accept the same edit predicate; callbacks for bypass, removal, insertion, ordering, parameters, presets and native windows are guarded. Viewer chain/parameter inspection has no sliders or interactive plugin windows. Widget tests cover external track/master parameters and a small-height scrolling case; the native built-in EQ is inspected. |
| Recording/MIDI | Record/start/prewarm/microphone and live MIDI arming/forwarding are denied. Existing recording-generation and MIDI coordinator coverage remains; native record/key attempts leave the model and engine editable state unchanged. Saved-graph hydration and playback automation are intentionally allowed. |
| Saves/recovery/history | DAW persistence, JSON updates/rename, undo records and version snapshots use the same policy before preparation and immediately before writes under the existing project lock. Tests invalidate while waiting for that lock and inspect source artifacts; recovery reads do not repair the source. |
| Autosave/background/exit | The autosave coordinator suppresses intentional denial and clears dirty state. Startup/background/exit paths cannot flush Viewer content. Native waits through autosave, returns/reopens and compares recursive source inventory, SHA-256 and modification times, including assets/recovery/undo/version records. |
| Compatibility/assets | Preparation, promotion, normalization, generation and cleanup entry points are guarded. Playback reconstruction uses memory or operation-owned temporary output. Native current-render playback succeeds; stale/missing renders remain blocked. Copy tests preserve canonical plugin state and Original/Frozen family files. |
| AI/chat/telemetry | Project-changing AI and persisted chat are denied; Viewer recording/MIDI/content capture and upload telemetry remain disabled. Native AI submission cannot change content or queue an action. Transient AI explanation is deferred. |
| Listening overlay | Row/group solo/mute/collapse overlay never enters canonical state, undo, copy or bundle JSON. Native meters prove mute/solo changes playback and reopening clears the overlay. Audio export may reflect listening state. |
| Independent copy | Source-exclusive copy verifies compatibility/fingerprint, enforces normal limits, strips access/cloud/family/history and rechecks session before destination commit. Tests cover cancellation/failure/limits/metadata; native canonical and rendered copies edit to 126 BPM and reopen/play. Original family/history stays unchanged. |
| Export | Viewer audio rendering and independent bundle export read source without preparation or stamping. Bundle output uses an operation-owned temporary directory and strips associations/history. Native exports complete with unchanged source files; export/copy suites cover metadata and limits. |

Run the same isolated macOS runner for both roles, sequentially:

```sh
# Set explicit existing toolchain paths; no production endpoint or credentials.
export OWNER_NATIVE_FLUTTER=/path/to/flutter/bin/flutter
export DOWNLOAD_TEST_PYTHON=/path/to/test-venv/bin/python
export OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local

DAW_VIEWER_NATIVE_VERIFICATION=true /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
/path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
```

Each independent scenario has its own test-owned library. The runner captures
synthetic fixture bearer values privately in an operation-owned mode-0600 file,
never arguments or evidence. It activates only the exact native executable in
its own Flutter process group, reacquiring foreground if macOS deactivates it;
this avoids stalled frame/screenshot futures without mocking audio or hiding
exceptions. Screenshot capture has a bounded timeout. No installed app, audio
device, sample rate, system volume or microphone permission is changed. Both
native exit and ordinary disabled debug-build restoration must succeed.

Evidence includes toolchains, PNG UI states, native transport/callback/output
measurements, source before/after inventories, copy IDs, cache counts and
revision/checksum comparisons. The entry flag is also tested off with an
established Viewer policy: disabling entry cannot make it editable. Server
delivery disable/restore leaves retained sources usable and protected. Session
loss cannot commit a late copy. The full Owner journey must pass independently.

Audible listening, installed third-party plugins, live provider/IAM, other
platforms and released-app compatibility remain unverified activation gates.
The existing Toss billing failure is unrelated to this app increment. Viewer
activation additionally requires a rollback app artifact that enforces this
policy; an unrestricted older editor is not a supported Viewer rollback.

### Read-only foundation results (2026-10-09)

All 595 focused/affected app checks pass, including the previous 192 and the
real Dart/Worker/DynamoDB owner delivery journey. All 185 focused backend
checks, 22 DynamoDB Local checks, two S3/R2 SDK checks and 17 Worker checks pass.
Required integrations execute with no skips. Worker dry-run build, macOS debug
build/restoration, documentation freshness (including untracked new files) and
whitespace checks pass. New helpers and behavioral/native tests analyze without
findings. Affected runtime analysis reports no errors, with 97 warnings and
194 lint findings; diagnostic messages in the prior covered baseline are
unchanged. The previously reproduced Toss billing checkout failure remains
separate; no production backend changed, so the wider backend suite and SAM
validation were not rerun for this app increment.

The complete Owner journey passes with 37 screenshots: original playback
advances 1.358 seconds with 127 callbacks/peak 0.01999; missing-plugin render
playback advances 1.312 seconds with 123 callbacks/peak 0.03998, at 44.1 kHz.
Owner evidence:
`/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_0s0enN/`.

The complete Viewer journey passes with 22 screenshots. Original playback
advances 1.370 seconds with 129 callbacks/peak 0.02001; missing-plugin render
playback advances 1.347 seconds with 126 callbacks/peak 0.03998. Listening mute
reduces native output below 0.0001; solo restores signal. Recursive source
comparison covers 12 existing entries, including real checkpoint recovery,
undo history and version snapshots: every inventory entry, content hash and
modification time matches. The Source/Frozen family is retained. Canonical and
rendered independent copies have fresh identity, no cloud/family/history
associations, persist 126 BPM on reopen and produce native output. Each
independent fixture library retains exactly one grouped source association.

Viewer evidence:
`/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_WTyGKx/`.
`checks.json` summarizes regressions and limits; `report.json` retains playback,
copy/cache identities and scenario outcomes; `viewer-source-before.json` and
`viewer-source-after.json` retain recursive comparisons; `runner-result.json`
records successful native and ordinary disabled-build exits. Toolchains are
Flutter 3.47.4/Dart 3.13.3, Node 24.21.0, Python 3.14.6, Java 21.0.10,
DynamoDB Local 1.25.1, macOS 26.5.1 and Xcode 26.6. Pinned Worker development
tools are Wrangler 4.148.0 and Miniflare 5.20261006.0-alpha.

Focused repeat commands (alongside the existing owner-delivery commands above):

```sh
flutter test --no-pub test/daw_project_access_test.dart test/daw_project_copy_test.dart test/daw_viewer_effect_inspection_test.dart test/audio_timeline_interactions_test.dart test/piano_roll_editor_test.dart test/pitch_blob_editor_test.dart
flutter test --no-pub test/editor_undo_capture_test.dart test/effect_instance_undo_action_test.dart test/effect_visual_activity_test.dart test/effect_parameter_exposure_test.dart test/effect_parameter_refinement_test.dart test/row_mute_undo_action_test.dart test/row_create_undo_action_test.dart test/midi_clip_arming_test.dart test/midi_recording_generation_test.dart test/midi_preview_note_coordinator_test.dart test/desktop_midi_key_state_test.dart test/midi_loop_recording_test.dart test/project_state_builder_effect_scope_test.dart test/editor_piano_ui_test.dart
```

The native checks reproduce three repaired feature defects: a direct clip-pitch
callback bypassed permission; outgoing Viewer disposal shut down a newly opened
copy's engine; and a short read-only effect panel overflowed. The mutation
guard, copy engine handoff and bounded scrolling inspection fix these at their
existing boundaries. No editor exception is suppressed and no native audio is
mocked to obtain a pass.

## PRO-167 audio and AI suspension verification

[The before/after comparison](pro167_audio_recovery_comparison.md) records the
pinned baseline, production-source probes, assertions, and machine-readable
evidence. Run `tool/test_pro167_audio_recovery_comparison.py` for coordinator and
Dart health-check reproductions, `tool/test_pro167_ios_playback.py` for the
Foundation-hosted iOS startup/readiness probes, and
`tool/test_audio_recovery_project.py` for the native project-retention fixture.
These use simulated devices; they do not prove physical output audibility.

Client regression coverage includes missing/reordered interruption events,
overlapping route applies, retry exhaustion followed by recovery, Play/Pause
authority, retained AI responses, and suspension between mutation and receipt.
Backend tests cover opt-in replay and released-client behavior without the
header. Existing route, capture, monitoring, graph, and transaction checks remain
required. [The analysis](pro167_audio_lock_screen_analysis.md) records successful
focused checks, known full-suite failures, build results, and physical acceptance
still outstanding. Keep those limits separate from automated pass counts.

## Audio Debugging

When debugging audio, identify which layer failed:

1. Flutter UI state and command construction.
2. Dart plugin API call.
3. Native method-channel handling.
4. Native engine operation.
5. File output, event reporting, or playback route.

Keep real-time audio constraints in mind. A freeze may come from a blocking
operation on the native audio path, not from Flutter UI code.

## Auth Debugging

Auth failures usually involve one of:

- platform SDK payload creation
- app API token validation
- secure token storage
- backend environment variables or secrets
- social-provider console configuration
- stale app version using an older payload contract

Check client logs, app API logs, and the matching backend auth tests.

## Release Debugging

Release-only failures often come from:

- unexpected iOS JUCE archive selection in the podspec linker settings
- wrong FFmpeg variant
- missing store/provider console setup
- signing, entitlement, or permission mismatch
- backend deploy mismatch with the app build
- release build optimizer removing or changing native assets


## PRO-117 worktree after main UI integration (2026-10-09)

Continue shared-cloud work in the primary project folder, now on
`pro-117-shared-cloud-projects`, based on main `da697314`. The secondary
`.worktrees/pro-117-shared-cloud-projects` checkout retains `f8088c94` in detached
HEAD as a verification snapshot. Use `git diff origin/main HEAD --stat` and
`git merge-base --is-ancestor origin/main HEAD` to inspect scope and main ancestry.
Unrelated artifacts and generated podspec checksum changes remain in the primary
working tree and must stay outside cloud commits. All 91 cloud files matched the
secured commit after switching; the 63 remaining files were verified unchanged.

The transfer preserves all 91 selected cloud files and excludes unrelated UI
artifacts/signing material/generated podspec checksums. The app regression command
above was expanded with `desktop_panel_viewport_test.dart`,
`editor_left_panel_ui_test.dart`, `audio_editor_regression_policy_test.dart`,
`ai_chat_draft_while_thinking_contract_test.dart` and
`editor_startup_failure_contract_test.dart`: 661 checks pass. Backend (185), actual
DynamoDB Local (22), SDK adapters (2), Worker (17), Worker dry-run build, docs and
whitespace checks also pass. Logs are `/private/tmp/pro117-{app,backend-cloud,
backend-legacy,ddb-sdk,worker,worker-build,analysis,docs}.log`.

The initial fresh native run failed during dependency extraction with `ENOSPC`
before app launch. This environment blocker was resolved on 2026-10-10; the new
native results below supersede that pending rerun. The known wider-backend Toss
failure was not reclassified or repaired by separation or cleanup.

### Safe cleanup and native rerun (2026-10-10)

Only ignored, disposable `build`, `.dart_tool`, Worker `node_modules` and
`.wrangler` caches in the inactive detached PRO-117 verification checkout were
removed. About 412 MiB was reclaimed. Source files, the primary build cache,
installed SDK/app, accounts, projects and unrelated artifacts were preserved.
Temporary toolchains that had disappeared were restored locally: Flutter 3.47.4
at official tag `9584c6713b`, Dart 3.13.3, Node 24.21.0, DynamoDB Local 1.25.1 and
Python 3.14.6. App dependency resolution used the existing lockfile/offline cache;
no production dependency or feature flag changed.

Both complete native journeys pass from the active primary checkout at `065e8273`.
Owner: 37 screenshots, 18 verified transfers, Original playback 1.382 seconds,
130 native callbacks and peak 0.01999; missing-plugin rendered playback 1.370
seconds, 129 callbacks and peak 0.03998. Viewer: 22 screenshots, Original playback
1.405 seconds, 133 callbacks and peak 0.02001; rendered playback 1.358 seconds,
128 callbacks and peak 0.03998. All use the unchanged 44.1 kHz output configuration.
Viewer mute peak is approximately 8.54e-13. Its 12 recursive source entries,
including recovery/undo/version data, have identical inventory, content, size and
modification times. Independent canonical/rendered copies remain editable;
the canonical copy retains 126 BPM. Both runners report native exit 0 and ordinary
disabled debug-build restoration exit 0, with isolated services cleaned up.

Retained evidence:

- Owner: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_z01LnH/`
- Viewer: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_RSjlgx/`
- Sanitized cleanup/results: `/private/tmp/mixroom_pro117_cleanup_ubt1y257/verification-summary.json`
- Runner logs: `/private/tmp/pro117-native-owner-20261010.log` and `/private/tmp/pro117-native-viewer-20261010.log`

Repeat with the existing native runner commands above from the primary checkout,
using the task-local toolchain paths and then `DAW_VIEWER_NATIVE_VERIFICATION=true`.
These are local fixtures with real JUCE playback, not live provider/IAM,
audible-listening, installed third-party plugin, other-platform or released-app
compatibility evidence. The 661 app/185 backend/24 database-and-SDK/17 Worker
separation regression results above were not rerun by this cleanup-only increment.

## Verified direct-Viewer delivery and protected reopening

The opt-in recipient mode extends the existing isolated macOS runner. It publishes
through the real internal Owner protocol, grants Viewer access in test fixtures,
uses listing derived from actual records and opens through production Projects,
downloader/importer/cache resolver and JUCE. It never injects a Viewer context for
this journey. Both production entry gates remain disabled. Controlled account,
listing and HTTPS-to-loopback transport seams remain exclusively in tests.

```sh
export OWNER_NATIVE_FLUTTER=/path/to/flutter/bin/flutter
export DOWNLOAD_TEST_PYTHON=/path/to/venv/bin/python
export OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local
DAW_RECIPIENT_NATIVE_VERIFICATION=true /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
DAW_VIEWER_NATIVE_VERIFICATION=true /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
/path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
```

Run native modes sequentially: each restores the ordinary disabled debug build.
The recipient mode covers Free-account opening, pinned publication during transfer,
On Device reopening without duplicate identity, clean in-place update, actual
native transport/callback/signal measurements, seeking/listening/effect inspection,
denied editing/recording/history/undo, autosave/background/back, DAW/library exports,
library Save a copy and independently editable canonical/rendered copies at 126
BPM. Missing/stale renders retain blocked opening. It also covers revocation,
server disable/compatible restore/re-enable, absent entitlement/listing cache,
both client entry gates disabled, account-change cancellation, screen disposal,
and session invalidation. Temporary-file checks cover operation-owned download
folders; unrelated local-copy autosync export scratch is not mistaken for a partial
download. No native exception or audio failure is suppressed.

Source comparisons include recursive inventory, bytes and modification times.
`recipient-source-before.json` pairs with `recipient-source-listening-after.json`;
`recipient-updated-source-before.json` pairs with `recipient-source-after.json`.
Verified cache replacement is an expected separate change. The original read-only
foundation additionally verifies retained recovery/undo/version files and family
links. Report JSON/screenshots include synthetic identities, pinned integrity,
cache counts, independent-copy tempo and measured playback. Credentials remain
in the runner-owned temporary configuration, never evidence or command arguments.

Additional focused behavior and actual delivery commands:

```sh
flutter test --no-pub test/shared_cloud_cache_test.dart test/authenticated_cloud_download_test.dart test/projects_cloud_multiselect_test.dart test/daw_project_access_test.dart
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8928 DOWNLOAD_TEST_PYTHON=/path/to/venv/bin/python DOWNLOAD_TEST_NODE=/path/to/node24/bin/node flutter test --no-pub test/viewer_cloud_download_journey_test.dart test/owner_cloud_download_journey_test.dart
```

The registry tests exercise exact old/new marker recovery, lost post-commit
bookkeeping, unresolvable records/files retained, corrupt/missing/version-mismatched
records, account/local-ID binding, concurrent opens, updates at the local limit,
intervening local work, six-second refresh cancellation, disabled entry and
successful local removal. An exact copy of the pre-increment flat library reader
from `5f63eeb0` executes against populated managed caches, Owner projects and copies.

The local delivery regression set now has 690 checks (the previous 661 plus 29
new cases). Both real Dart/Worker/DynamoDB journeys execute. Backend verification
passes the 185 existing cloud checks plus two object-adapter unit checks; all
22 actual DynamoDB Local, two SDK adapter and 17 Worker checks execute with no
skips. Worker dry-run validation passes. Affected runtime analysis has zero errors;
its 49 warnings and 144 infos match the pre-increment source by diagnostic/message
(193 each, zero added/removed). New helpers/tests have no findings. The known Toss
checkout billing failure remains separate; no production backend changed, so this
app increment does not require rerunning the wider backend suite/SAM validation.

Live providers/IAM, audible listening, installed third-party plugins, other
platforms, released-app compatibility, real invitation/discovery and public sharing
activation remain unverified gates. Local native output proves processing only.

### Recipient increment completion evidence (2026-10-10)

All 690 app checks and required backend/DynamoDB/SDK/Worker checks pass locally.
Both existing native foundations pass again: Owner 37 screenshots/18 verified
transfers; Viewer 22 screenshots with all 12 retained source entries identical.
The complete recipient journey passes with 24 screenshots and seven verified
transfers, including the production Projects access-context path and library
copy/export. Original playback advances 1.3932 seconds with 134 callbacks and
peak 0.02001; rendered playback advances 1.3932 seconds with 130 callbacks and
peak 0.03998. Output configuration remains 44.1 kHz. Canonical/rendered copies
retain 126 BPM. Source inventory/content/modification-time pairs match before
and after both listening phases; verified replacement is tracked separately.
All three runners return native exit 0 and ordinary-build exit 0, clean up their
owned services and restore the disabled debug artifact.

Retained sanitized evidence:

- Completion checks, protected source archives/hashes and regression file list: `/private/tmp/pro117-viewer-evidence-s05033ck/`.
- Recipient: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_vFq6LE/`.
- Owner regression: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_gwKj1o/`.
- Viewer foundation regression: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_cZJ2F9/`.

Toolchains: Flutter 3.47.4/Dart 3.13.3, Node 24.21.0, Python 3.14.6,
DynamoDB Local 1.25.1, Java 21, macOS 26.5.1, Xcode 26.6 and the existing pinned
Wrangler/Miniflare versions. Main remains `da697314`; PRO-117 contains it. No
installed SDK/app, account, user project, device configuration or unrelated
working-tree change was replaced. Source artifacts are local evidence, not a
packaged production rollback release. The known Toss billing baseline and
unchanged analysis findings remain separate from these passing feature checks.

## Gated Viewer invitation and discovery checks

The recipient modes now enable `OWNER_DOWNLOAD_REAL_INVITATIONS=true` only in
the local fixture. They create actual account/profile/username-claim/session
records, publish through the internal Owner protocol, call the production Viewer
invitation handler and discover the project through its authenticated shared
listing. No group activation, grant or DAW context is manually seeded for this
connected journey. Projects service injection consumes that listing; HTTPS
loopback transport, storage and rate-limit fixtures remain exclusively in tests.
Owner and the isolated DAW-policy foundation modes retain their original setup.

Run the focused additions and all real transaction/SDK suites in separate Python
processes (unit support intentionally stubs boto3):

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_sharing.py
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8934 CLOUD_SHARING_ROLLBACK_ARCHIVE=/path/to/protected-backend.tar.gz RUN_CLOUD_UPLOAD_SDK_TESTS=1 python3 -m unittest discover -s backend/app_api/tests/integration
```

The rollback archive is required for the new actual integration suite, must have
SHA-256 `3f070e0d65039ded86f00cb89f71d186b589ca5d167710a2cafd8b02ccf922c8`,
and contains the previously protected backend. The test extracts it privately,
loads it in a separate process and checks retained populated records before
returning to the new code. It makes no provider calls. All tables/processes are
operation-owned; integration skips do not establish completion.

The 32 behavior tests cover normalization, verified/current identities,
username-only recipients, ambiguity/bounds/index failures, immutable retries,
already-Viewer no-ops, Editor conflicts, prior preparing activity, publication,
deletion/session/identifier races, uncertain outcomes, bounded contention,
rate limiting, current listing authorization and account-bound cursor validation.
The 15 new actual DynamoDB checks exercise cross-table conditions, concurrent
activation/invites, lost committed responses, reserved uploads racing activation,
email-event atomicity, real index pagination and the archived rollback boundary.
Email intents are pending or skipped; no delivery occurs.

Rerun the 690-check, 47-file app regression set and both real Dart journeys with the explicit
loopback/toolchain environment above, then all three native modes sequentially.
Recipient native setup verifies an identical invitation retry, one authorized
listing row and pending email intent before downloading. It also disables sharing
and delivery together against retained caches, restores them and checks playback,
protected reopening, updates, editable copies and later session denial. An older
authorized discovery descriptor can be retained in the test UI after revocation
to prove that stale listing data cannot authorize a download.

Validate SAM with `sam validate --lint --template backend/app_api/template.yaml`.
Validate OpenAPI with a temporary pinned `PyYAML==6.0.3` /
`openapi-spec-validator==0.7.2` environment. The two new routes validate. Full
OpenAPI validation currently reports eight pre-existing missing `responses`
declarations on billing/mobile, restore/portal and provider webhooks; comparison
against `HEAD` yields zero added errors. Keep this separate from feature failures.
Worker tests and `npm run validate` use Node 24 LTS and the existing pinned tools;
dry-run validation deploys nothing. Affected Dart test/native harness analysis
has no findings. Existing runtime analysis findings and Toss billing failure are
reported separately, with the retained logs and source/build hashes.

Native integration needs an unlocked desktop throughout execution. A locked
macOS session suspends Flutter UI frames; repeated activation alone cannot
resume them. Do not weaken playback tests or change device/system settings to
obtain a pass. Unlock and rerun/finish the complete journey, retain any interrupted
attempt as incomplete evidence, and restore the ordinary disabled build.

The interrupted 2026-10-10 run reproduced Flutter returning process exit zero
without completing its report. The host runner now independently requires
`report.completed == true` and records both the process exit and accepted native
result. Missing, invalid or incomplete evidence fails the runner, while the
disabled-build restoration and owned-resource cleanup still execute. Run its two
negative checks with the same Python/DynamoDB/Node environment:

```sh
/path/to/node24/bin/node --test tool/test/native_verification_runner_test.mjs
```

These checks use a synthetic CLI that exits zero with incomplete/missing reports.
They test host orchestration only and establish no native playback or build pass.

### Invitation increment completion evidence

Sanitized checks, logs, protected backend source/hashes and the interrupted Owner
report are at `/private/tmp/pro117-invitation-evidence-2tjjty0w/`. Automated results:
690 app, 217 cloud backend plus two object-adapter units, 37 actual DynamoDB Local,
two S3/R2 SDK, 17 Worker and two negative host-runner checks pass. App API passes
634/635 with only the known Toss baseline; all 416 AI proxy checks pass. New
OpenAPI routes, SAM lint, Worker dry-run, affected analysis, docs and whitespace
checks pass, with the eight unchanged full-OpenAPI declaration errors above.
The protected 263 app runtime source files are byte-for-byte unchanged, so the
prior 193 runtime analysis findings remain unchanged; affected test analysis is
clean. The restored ordinary disabled macOS executable SHA-256 is
`874353446e4011164e9eb475a9819707482f6a538e4d910e3a21d94d00fac230`.

The interrupted native attempt retained 30 completed scenario screenshots and
actual playback measurements, but not the complete Owner journey. It is **not**
a passing native result. The desktop was locked; only the test-owned process
group was stopped, then the real ordinary disabled debug build restored with
exit zero. Local services were cleaned up. Subsequent complete native runs all
pass with `native_report_completed=true`, native exit zero and ordinary-build
exit zero. The two new real-data assertions were corrected: invitation retries
compare decoded JSON, and the owner banner uses the existing username-preferred
label. No production app change was needed. Temporary `caffeinate -d -i -u`
assertions were scoped to each runner; no system/device preferences changed.

Retained complete native evidence:

- Invited recipient: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_gsOQCI/` (24 screenshots, seven verified transfers).
- Owner: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_896PBq/` (37 screenshots, 18 verified transfers).
- Viewer foundation: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_otV4kt/` (22 screenshots, 12 source/history entries unchanged).

The recipient's actual invitation receipt reports granted/pending email intent,
an identical committed retry and one shared-listing row, with no manual grant or
activation. Original playback advances 1.4048 seconds, 135 callbacks, peak 0.02001;
missing-plugin rendered playback advances 1.3700 seconds, 128 callbacks, peak
0.03998. Both use the existing 44.1 kHz output. Both recursive recipient source
comparison pairs match, as does the Viewer source/history comparison. Canonical
and rendered independent copies reopen editable at 126 BPM without associations.
Controlled disable/restore/re-enable, revocation, session/disposal cancellation,
cache updates and pinned-publication scenarios pass. Required local completion
is established. Live providers/IAM, audible listening, installed third-party
plugins, other platforms, released-app compatibility and public activation remain
gates. No deployment, sharing UI or real email delivery occurred.

## Gated invitation UI and Shared with Me verification

The exact app regression set is now checked in as
`tool/shared_cloud_app_test_files.txt`: 49 files, 741 checks (690 existing plus
25 API-consumer and 26 UI checks). With the existing local DynamoDB/Worker/Dart
journey environment configured, run:

```sh
xargs /path/to/flutter/bin/flutter test --no-pub < tool/shared_cloud_app_test_files.txt
/path/to/flutter/bin/flutter test --no-pub \
  test/macos_hosted_plugin_window_lifecycle_contract_test.dart \
  test/macos_bluetooth_v2_recording_contract_test.dart \
  test/ios_audio_session_policy_contract_test.dart \
  test/ios_bluetooth_hfp_duplex_probe_contract_test.dart
```

The second command covers 64 existing native lifecycle contracts. The new API/UI
checks cover strict descriptors/receipts, all feature gates, Free accounts,
authentication refresh, redirects, safe structured failures/Retry-After,
uncertain same-ID retries, changed input, panel reopening and dismissal,
duplicate submission, account isolation, stale readiness, empty-page pagination,
deduplication and retained rows after page failure, search, navigation and narrow
layouts. Recipient grants/listings are never substituted in the production
consumer. Widget fixtures control HTTP responses; the native journey uses the
real invitation/listing handlers and actual stored publication descriptors.
Recorded `already_has_access` receipts also use the stale-outcome wording on
reopening; they cannot imply that revoked access is currently present.
An expired/invalid pagination cursor retains the loaded rows, and Retry requests
a fresh first page instead of repeatedly sending the expired cursor.

Capture the supported phone/tablet/desktop invitation and discovery portions
with real Pretendard/Material fonts using an operation-owned output directory:

```sh
CLOUD_SHARING_UI_SCREENSHOTS=/private/tmp/sharing-layout-review \
  /path/to/flutter/bin/flutter test --no-pub test/cloud_project_sharing_ui_test.dart
```

The 390×844, 820×1180 and 1180×800 checks verify input/send/View/close bounds and
Shared with Me visibility/reachability. Compare them to Figma Share node
`858:29892` (supported invitation row `858:30720`) and the shared library/menu
references. The complete Figma Share/Manage Access and final navigation remain
unfinished; do not represent this slice as the complete design.

Run the fourth real native mode, then rerun all three foundation modes on an
unlocked macOS desktop. Keep `OWNER_NATIVE_FLUTTER`, `DOWNLOAD_TEST_PYTHON` and
`OWNER_NATIVE_DYNAMODB_HOME` explicitly configured as above:

```sh
DAW_SHARING_UI_NATIVE_VERIFICATION=true \
  /usr/bin/caffeinate -d -i -u /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
DAW_SHARING_UI_NATIVE_VERIFICATION=false DAW_RECIPIENT_NATIVE_VERIFICATION=false DAW_VIEWER_NATIVE_VERIFICATION=false \
  /usr/bin/caffeinate -d -i -u /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
DAW_SHARING_UI_NATIVE_VERIFICATION=false DAW_RECIPIENT_NATIVE_VERIFICATION=false DAW_VIEWER_NATIVE_VERIFICATION=true \
  /usr/bin/caffeinate -d -i -u /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
DAW_SHARING_UI_NATIVE_VERIFICATION=false DAW_RECIPIENT_NATIVE_VERIFICATION=true DAW_VIEWER_NATIVE_VERIFICATION=false \
  /usr/bin/caffeinate -d -i -u /path/to/node24/bin/node tool/run_owner_cloud_native_verification.mjs
```

The sharing mode publishes through the internal Owner protocol, submits the
actual Owner panel using `inviteViewer`, switches to the recipient, and loads
Shared with Me using `listSharedProjects`. It seeds no grant/active group and
injects no Viewer context. Its verified opening proves JUCE playback, protected
On Device reopening, Shared-menu copy/export, pinned publication, clean update
without cache revision stamping, missing-plugin rendered playback/copy, stale
render blocking, revocation, server disable/compatible restore, account change
and cancellation. Compare recursive content, inventory and modification times;
verified replacement is recorded separately from unchanged listening/export.
Require `report.completed=true`, native exit zero and ordinary-build exit zero.
The runner restores all three app entry flags to false without installing or
launching that ordinary artifact, then cleans only its own resources.
Its in-memory DynamoDB process disables telemetry and runs beneath the owned
temporary directory, keeping its metadata outside the user's working tree.

Repeated playback/return reproduced a real CoreAudio shutdown lock inversion.
The retained stack sample shows the main thread closing the device under the
callback lock while CoreAudio waits for that lock. The narrow engine fix releases
it before device closure, retaining graph/lifecycle protection. The native
journeys now await shutdown after UI return and record its completion latency.
A separate interrupted attempt clicked while the Projects PageView was moving;
the harness now awaits the actual tab position before clicking. Both incomplete
attempts are retained as failures, not passing playback evidence. A new widget
dismissal test required letting the real manifest parser finish outside its fake
clock; that correction changes only test readiness.

The automated evidence, initial/failed native attempts and layout screenshots
are retained at `/private/tmp/pro117-sharing-ui-evidence-i87gmlom/`. The final
`checks.json` records complete native report locations, source/build hashes,
playback measurements and source comparisons. Runtime analysis has 406 findings
under full `lib` scope, exactly matching the retained pre-increment baseline;
affected test/harness analysis is clean. This full-scope count differs from the
earlier narrower 193-finding report. The wider App API still has only the known
Toss checkout failure (`404` vs `200`); OpenAPI still has the eight baseline
billing/webhook declaration errors. No production backend code changes occur.
Live providers/IAM, audible listening, installed third-party plugins, other
platforms, released-app compatibility, deployment and public activation remain
separate coverage gates.

### Sharing UI completion evidence (2026-10-10)

Final automated results: 741 app, 219 focused backend, 37 actual DynamoDB Local,
two S3/R2 SDK, 17 Worker, two negative host-runner and 64 native lifecycle checks
pass. Required integrations execute with no skips. The wider App API remains
634/635 with only the known Toss failure. SAM lint, Worker dry-run, new OpenAPI
routes, docs and whitespace checks pass; full OpenAPI keeps its eight baseline
errors. Runtime analysis remains 406/406 with zero added or removed findings.

Complete native reports, each with accepted native exit zero and ordinary disabled
build exit zero:

- Invitation UI: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_Be2YCw/` — 28 screenshots, seven verified transfers, first playback 1.3932 seconds/132 callbacks/peak 0.02001.
- Owner: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_tdtQ96/` — 37 screenshots, 18 verified transfers.
- Viewer foundation: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_ggpdmu/` — 22 screenshots, source/history comparison unchanged.
- Invited recipient: `/private/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_mEY8nP/` — 24 screenshots, seven verified transfers.

Both recipient source-comparison pairs in each recipient/UI run match, including
modification times; the Viewer comparison also matches. Each playback proof has
transport advancement above 250 ms, increased actual callbacks and nonzero JUCE
output. Canonical/rendered copies reopen at 126 BPM without associations.
The final ordinary disabled executable SHA-256 is
`a39938f6a23b36db684be197c19ed466ceb2d7af99cdb942d4ebf7f642f9c65f`.
The final evidence directory contains `checks.json`, `sharing-ui-report.md`,
sanitized screenshots/logs and protected app/native source archives. Backend
source/configuration matches the pre-increment baseline; no backend fix or
deployment occurred. Retained incomplete attempts do not count as passing checks.

## Owner people list and safe Viewer removal verification

The exact regression manifest is `tool/shared_cloud_app_test_files.txt` (50 files,
769 checks: the existing 741 plus 28 access/removal consumer, lifecycle and layout
checks). Run it with the existing explicit Python/Node/DynamoDB loopback environment;
retain all 64 native lifecycle checks separately. New behavioral coverage includes
Owner-only authoritative people snapshots, missing profiles, Editor display,
version-bound confirmation/retry, storage-readiness independence, narrow layouts,
uncertain close/reopen and late results after dismissal/session replacement.

Backend additions have 22 focused behavior/handler checks and 11 actual DynamoDB
Local checks. Use the same isolated database and both retained rollback archives:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_access_management.py
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8938 CLOUD_SHARING_ROLLBACK_ARCHIVE=/path/to/earlier-protected-backend.tar.gz CLOUD_ACCESS_ROLLBACK_ARCHIVE=/path/to/invitation-protected-backend.tar.gz RUN_CLOUD_UPLOAD_SDK_TESTS=1 python3 -m unittest discover -s backend/app_api/tests/integration
```

`CLOUD_ACCESS_ROLLBACK_ARCHIVE` must hash to
`702a497f8bd49f794b3d00925594881bd8c233b280613a69e78d3d74995bf0d7`.
The earlier sharing archive retains the hash documented above. Tests use retained
populated tables through the previous protected backend in a separate process,
then restore current code and verify revocation and harmless old receipts after
re-invitation. They never deploy or delete user data. The real group index uses
KEYS_ONLY and already populated grant attributes; discovery is reauthorized
transactionally. Removal uses conditional updates to preserve unrelated fields,
including fields changed concurrently. Check exact one transition/event, source
and quota invariance, access-version races and uncertain committed outcomes.

Run all 241 focused cloud backend checks, 48 actual DynamoDB Local checks, two
S3/R2 SDK checks and 17 Worker checks with no required skips, plus both host-runner
checks. The actual invitation UI native mode now also loads people, confirms
removal through the production service, verifies empty Shared discovery and
manifest/GET/HEAD/resume denial without object retrieval, opens the cache read-only
and copy editable, re-invites through UI and retries the old invitation/removal.
No manual grant, activation, revocation or injected Viewer context establishes
that scenario. Only historical foundation journeys retain their existing test
controls. All four native modes run sequentially and require completed reports
and successful ordinary disabled-build restoration.

Use the existing native command with
`DAW_SHARING_UI_NATIVE_VERIFICATION=true`. Tokens are passed through the owned
configuration file and kept out of command arguments/evidence. Old transfer tokens
stay only in test memory for denied content checks. Save sanitized people,
confirmation/removal and recipient screenshots, exact source comparisons, copy
identity/126 BPM, measured callback/output/transport evidence and retained-grant
retry outcomes. UI comparison uses the supported Figma People in this Project
rows; no unsupported Edit/link/request controls are displayed.

Rerun wider backend suites, SAM lint, new-route OpenAPI validation against the
existing eight-error baseline, affected analysis, docs and whitespace checks.
Report Toss and pre-existing runtime analysis separately. Live provider/IAM,
packaged rollback, released apps, audible listening, installed plugins and other
platforms remain explicit activation gates. The next bounded work is an
authenticated invitation destination and Postmark sending, not a general inbox.

Local completion is established for this bounded increment. All 769 app checks,
241 focused cloud backend checks, 48 actual DynamoDB Local checks, two S3/R2 SDK
checks, 17 Worker checks, two host-runner checks and 64 native lifecycle checks
pass with no required integration skips. All four native reports complete and
restore the ordinary disabled build with exit zero. The final UI run has 33
screenshots and seven verified transfers. Its first playback advances
1.4164 seconds with 134 callbacks and peak 0.02001
at the existing 44.1 kHz output. Viewer source/history (12 entries) and
both recipient content/inventory/mtime comparisons remain exact. Copies reopen
editable at 126 BPM; removal, denied manifest/GET/HEAD/resume, cached protection,
re-invitation and harmless old operation retries pass through the production UI/API.

The wider App API suite passes 656/657, with only the known Toss 404-vs-200 billing
failure; all 416 proxy checks pass. New OpenAPI routes, SAM lint, Worker dry-run,
affected new-file analysis, docs and whitespace checks pass. Runtime analysis
retains all 406 baseline findings with none added. The reproduced fallback-font
confirmation overflow was fixed with wrapping buttons and rerun successfully.
Conditional grant updates preserve unrelated concurrent metadata. Backend/app
baseline comparisons confirm changes are limited to this slice; native runtime
sources remain byte-for-byte unchanged.

Sanitized reports, checks, screenshots, source archives/hashes and repeatable
commands are retained at `/private/tmp/pro117-access-evidence-nilhdvs4/`
(`checks.json`, `access-management-report.md`). Sharing remains disabled by
default. No deployment, public activation or email delivery occurs. Live
provider/IAM, packaged/released-app rollback, audible listening, installed
third-party plugins and other platforms remain explicit gates.


## Invitation destination and Postmark delivery verification

The exact focused app manifest adds `project_invitation_destination_test.dart`
and the existing sharing-UI suite now exercises second-link cancellation, denied
Retry/Switch account/Cancel and disposal. Use the retained temporary Flutter 3.47.4,
Node 24.21.0 and Python toolchains (or equivalent pinned tools) with a test-owned
DynamoDB Local endpoint. Required integration environment must be set; skipped
integration tests are not passing evidence:

```sh
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8939 DOWNLOAD_TEST_PYTHON=/path/to/python DOWNLOAD_TEST_NODE=/path/to/node xargs /path/to/flutter test --no-pub --reporter expanded < tool/shared_cloud_app_test_files.txt
PYTHONDONTWRITEBYTECODE=1 /path/to/python -m unittest discover -s backend/app_api/tests -p test_cloud_project_destinations.py
PYTHONDONTWRITEBYTECODE=1 /path/to/python -m unittest discover -s backend/app_api/tests -p test_cloud_project_email.py
PYTHONDONTWRITEBYTECODE=1 CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8939 CLOUD_SHARING_ROLLBACK_ARCHIVE=/path/to/viewer-protected-backend.tar.gz CLOUD_ACCESS_ROLLBACK_ARCHIVE=/path/to/invitation-protected-backend.tar.gz CLOUD_EMAIL_ROLLBACK_ARCHIVE=/path/to/access-protected-backend.tar.gz RUN_CLOUD_UPLOAD_SDK_TESTS=1 /path/to/python -m unittest discover -s backend/app_api/tests/integration
```

The first two rollback archives retain their previously recorded hashes. The
email rollback archive must be the protected access-management source with SHA-256
`8ae9629e1b06c5b46579b62b7c204f0fd255106f32b1c8d416edf9854b90a433`.
Actual transactions cover claims/races, lost responses, supersession/destination
changes, lease expiry, ten-send pagination and repeated sweeps, plus previous
protected-backend restore over retained pending/accepted/skipped records.
Unit checks cover EN/KO escaping, metadata/tracking, provider classifications,
malformed success receipts, failure/backoff/exhaustion, database/config failures
and the deliberately accepted uncertain-provider duplicate case. Accepted
bookkeeping retries do not send twice within one invocation.

Extend the existing native runner rather than introducing another framework:

```sh
DAW_INVITATION_EMAIL_NATIVE_VERIFICATION=true OWNER_NATIVE_FLUTTER=/path/to/flutter DOWNLOAD_TEST_PYTHON=/path/to/python OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local /path/to/node tool/run_owner_cloud_native_verification.mjs
```

This mode enables the controlled sharing UI fixture and local Postmark-compatible
HTTP fixture. It uses actual Owner UI invitation/removal, production delivery
against real local records, the generated HTTPS landing, native macOS URL channel,
AuthGate sign-in return, exact production resolution and verified import/DAW access.
No manually activated group, seeded grant, injected Viewer access or mocked audio
is used for this journey. Native `open -a` targets only the runner-owned debug
bundle; it changes no global URL registration or installed app. Credentials stay
in operation-owned configuration files, excluded from screenshots/email artifacts.

A complete report must show cold/warm destinations, >=250 ms transport advance,
increased JUCE callbacks/nonzero output, one cache identity, protected reopening,
editable 126 BPM copies, unchanged source content/inventory/mtimes while listening
and exporting, removal-email generation and denial through the original link.
Retain disable/restore/re-invitation and late-session cancellation outcomes.
The runner restores the ordinary disabled app build, including the invitation-link
switch. Also rerun all four existing modes: ordinary Owner, DAW_VIEWER,
DAW_RECIPIENT and DAW_SHARING_UI native verification, plus the 64 native lifecycle
contracts and signed-in-shell/auth/link suites.

Sanitized evidence for this increment is retained at
`/private/tmp/pro117-email-evidence-apw9e54f/`. Incomplete attempts are retained
for diagnosis and do not count as successful reports. Local provider fixtures
prove integration and retry behavior, not live Postmark acceptance/inbox delivery.
Mobile runtime URLs, Windows registration, audible listening, installed third-party
plugins, live IAM and released-app compatibility remain explicit gates. The
known Toss billing, baseline analysis and eight OpenAPI findings are reported
separately; new findings/failures remain blockers.


Local completion is established for the bounded destination/email increment.
All **794 app checks, 276 focused backend checks, 60 actual DynamoDB Local checks,
2 S3/R2 SDK checks, 17 Worker checks, 2 host-runner checks, 64 native lifecycle
checks and 3 additional authentication UI checks** pass. Required integrations
execute with zero skips. All five native reports complete and restore the
ordinary disabled build with exit zero: Owner, Viewer foundation, recipient,
sharing UI and generated-email destination.

The final email report has 39 screenshots and eight verified transfers. Its
first playback advances 0.5689 seconds, adds 60 JUCE callbacks and measures peak
0.02001 at the unchanged 44.1 kHz output. Cold/warm native URLs, AuthGate return,
repeated-link deduplication, protected reopening/update, independent 126 BPM copies,
removal email, denied old destination, re-invitation/old retries, disable/restore
and session cancellation pass. Source content/inventory/modification-time comparisons
remain exact during listening, copy and export. Verified replacements are separate
expected changes.

The wider App API suite passes 691/692 with only the already-reproduced Toss
404-vs-200 billing failure; all 416 proxy checks pass. Runtime analysis retains
all 406 baseline findings with none added. Eight OpenAPI findings remain unchanged;
the two new routes validate. SAM lint, Swift syntax, documentation and whitespace
checks pass. The existing Python 3.14 test toolchain is recorded; new backend modules
also parse with Python 3.12 syntax, matching the configured Lambda runtime.

Verification reproduced and fixed the idle warm-link scheduling, busy sign-in
return, listener-cleared preference write ordering and single-recipient delivery
boundaries. Malformed provider receipts remain uncertain. A native measurement
failure (232 ms from a fixed UI pump count) is retained; the harness now waits for
actual JUCE measurements within three seconds without lowering assertions. Earlier
incomplete runs are diagnostic evidence, not passes.

Sanitized evidence is at `/private/tmp/pro117-email-evidence-apw9e54f/`
(`invitation-email-report.md`, `checks.json`, source archives/diffs and hashes).
The runtime comparison preserves 318 unchanged pre-increment files, confines the
15 changed runtime/configuration files to this slice, and adds four runtime files.
The previous protected JUCE sources are byte-for-byte unchanged. The rollback
runbook records the current protected source hashes and actual prior-backend
restoration over retained pending/accepted/skipped events and committed grants/
publications. No deployment, real user email or public activation occurs.

Live Postmark acceptance/inbox delivery, mobile runtime links, Windows registration,
audible listening, installed third-party plugins, live IAM and released-app/
packaged rollback remain explicit gates. Email acceptance is not inbox delivery;
a rare duplicate after uncertain provider acceptance is still possible and tested.

## Owner preparation/publication app verification

Run focused app files in `tool/shared_cloud_app_test_files.txt` with the existing
local Flutter toolchain. For repeatability, use `--concurrency=1` and execute
`owner_cloud_download_journey_test.dart` and `viewer_cloud_download_journey_test.dart`
separately with `CLOUD_UPLOAD_DYNAMODB_ENDPOINT`, `DOWNLOAD_TEST_PYTHON` and
`DOWNLOAD_TEST_NODE`. Both real Dart/Worker/DynamoDB checks must execute; skips
or stalled processes do not establish a pass. The new publication tests exercise
durable intents, immutable bytes, edits/title/assets during transfer, unknown
completion, local acknowledgement failure, cancellation, flags and copy stripping.

Actual Owner HTTP transaction checks are in
`backend/app_api/tests/integration/test_cloud_owner_upload_dynamodb.py`. Set
`CLOUD_PUBLICATION_ROLLBACK_ARCHIVE` to the preceding protected backend archive
recorded in the rollback runbook, together with the existing sharing/access/email
rollback archives and `RUN_CLOUD_UPLOAD_SDK_TESTS=1`. This tests cross-table
account/session conditions, ledger readiness at preparation, same-base concurrency
and restoration over pending/completed sessions. Use the temporary toolchain;
these are local fixtures and cannot establish live storage/IAM correctness.

Run the sixth native journey using the existing host runner:

```sh
DAW_OWNER_PUBLICATION_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/path/to/flutter \
DOWNLOAD_TEST_PYTHON=/path/to/venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local \
node tool/run_owner_cloud_native_verification.mjs
```

It starts with an existing personal cloud Original and explicitly ready accounting,
then uses actual Prepare/PUT/complete, invitation and recipient discovery UI. It
checks manual/Auto exit saves, JUCE transport/callback/nonzero-output measurements,
updates of the same recipient cache and independently editable copies. Test-only
transport controls exercise edits during PUT, lost completion plus unavailable
status, recreation of Projects/coordinator and stale second working bases. The
happy path uses no fixture preparation/publication calls or manual grants/contexts.
Every run requires a completed report and ordinary disabled-build restoration.
Re-run the preceding Owner, Viewer, recipient, sharing and invitation-email modes
with their existing flags; fixture controls remain exclusively in test code.

Preserve incomplete native runs as diagnostic evidence. A surfaced widget test
stall was reproduced in the existing bulk-delete case: the added provenance read
bypassed the existing synchronous test-library IO seam. The read now follows that
same seam under the write lock, retaining normal asynchronous production IO.
Copy checks additionally ensure inherited source recovery/undo cannot restore
cloud identity and a canonical copy never relabels stale renders as current.

Record final suite counts, toolchain/source hashes, native report locations,
checksums/revisions, exact source inventories/modification times and screenshots
in sanitized evidence. Keep bearer files private and operation-owned. No installed
app, account, library, audio device, hardware sample rate or system volume is changed.
Live providers/IAM, audible listening, installed third-party plugins, released app
compatibility, other platforms and deployment remain explicit separate gates.

Final Owner publication evidence (2026-10-11) is in
`/private/tmp/pro117-publication-evidence-yr_57upr/owner-publication-report.md`
and `checks.json`. All six native journeys complete and restore the disabled
build. The focused results are 816 app, 288 backend, 66 actual DynamoDB Local,
two SDK, 17 Worker, two runner, 64 native lifecycle and three authentication UI
checks; no required integration is skipped. The wider backend results are
703/704 App API (known Toss failure only) and 416 proxy passes. Analysis has
406 unchanged baseline findings and no new publication-boundary findings;
OpenAPI retains eight baseline findings and validates all four new routes.
SAM, Worker build, documentation and whitespace checks pass. Earlier native
attempts with routing or harness timing failures are retained as diagnostics,
not passing evidence.

## Critical cloud correction checks (2026-10-11)

The storage race regressions run stale bundle, JSON and admin object writes after
a newer real DynamoDB transaction wins. Assert the bytes served by the published
pointer as well as its revision. Cover duplicate bodyless completions, reused
legacy PUT URLs and lost successful transaction responses; never delete an
uncertain candidate. Existing personal/workspace and pre-deployment pending
uploads remain covered. S3 legacy reads must use a recorded version; R2 must omit
unsupported version parameters.

Invitation tests cover explicit inactive/deleted accounts with still-active
profiles/claims, username/email lookup and deactivation during commit. No grant,
activation or email event may commit. Missing lifecycle fields on legacy active
accounts remain eligible. Durable invitation retries keep their recorded result
and do not restore revoked access.

Run the existing native host command with
`DAW_RETAINED_VIEWER_DISABLED_NATIVE_VERIFICATION=true` to compile Viewer entry
off and verify a retained managed cache through real Projects and JUCE. Setup
uses production verified import and a real invitation; the actual opening uses
disabled delivery/sharing, retained provenance and no injected Viewer context.
Require completed `report.json`, zero runner/restoration exits, nonzero playback,
exact source inventory/content/mtime equality, exports and an independently
editable 126 BPM copy. Feature gates still block new recipient delivery.

Evidence and repeat commands are under
`/private/tmp/pro117-correction-evidence-i0ya6y0q/`. Preserve earlier evidence and
known Toss/analysis/OpenAPI findings separately. This local pass does not replace
live provider/IAM, released-app, packaged rollback or other-platform gates.

Correction suite results: 814 unit/widget app checks plus both real Dart delivery
journeys (816 total); 294 focused backend; 71 actual DynamoDB Local plus two SDK;
17 Worker; two runner; 64 native lifecycle; three authentication UI; six
corrected-archive restoration checks. The wider App API result is 709/710 with
the known Toss checkout failure only; 416 proxy checks pass. Required local
integrations execute without skips. SAM and Worker dry build pass; affected native
analysis is clean, selected runtime analysis has 193 unchanged findings, and
OpenAPI has eight unchanged baseline findings with no upload-route errors.

`checks.json` and `correction-report.txt` in the correction evidence directory
record fresh Owner, recipient, app publication and disabled-cache native evidence,
playback measurements, screenshots, protected source hashes and the restored
ordinary disabled debug executable. An app publication attempt that stopped
advancing after updated Viewer playback is retained separately as incomplete,
including an idle-main-thread sample. It does not count as a completed native
journey; no production code or assertion is weakened to obtain a complete report.

Keep macOS unlocked throughout native UI verification and check display/frame
delivery if progress stops. macOS reported a locked screen during investigation
of the interrupted attempt; the fresh unchanged run completed while that state
was still reported, so lock state alone does not establish the original stall's
cause. Do not interpret an idle process or partial playback report as completion.
Preserve incomplete evidence, rerun the affected mode and restore the disabled
build afterward. Do not change the user's screen-lock settings.

All four fresh correction journeys completed: disabled-cache evidence
`mixroom_owner_native_evidence_pzEOD1`, Owner `mixroom_owner_native_evidence_1sedRc`,
recipient `mixroom_owner_native_evidence_PhEBW4` and app publication
`mixroom_owner_native_evidence_zkieFb`, under the toolchain temporary directory
recorded in `checks.json`. Their native/report/restoration exits are all zero.
The restored disabled executable SHA-256 is
`82e4fd58507fff2f3c4ce358dd7792c2981768951b243c09ede3ef18fe65a90d`.

## Second shared-cloud audit checks (2026-10-11)

Evidence: `/private/tmp/pro117-second-audit-1k3mjail/`. The new regressions exercise
actual R2 SDK endpoint overrides at initialization, before completion, after copy
and during cleanup. Rejection must precede writable URL issuance/publication or
deletion; closure must release reservations once. Restoring routing permits a
fresh candidate and durable completion. SDK tests still execute both providers.

App tests reproduce switching accounts with an uncertain preparation, absent
listing rows and disabled entry flags. Assert unchanged source bytes/base,
retained journal, no legacy upload and no new current-account operation. Also
verify deletion does not discard recovery provenance and normal legacy deletion
still detaches successfully. Give real filesystem futures execution time in
widget tests; pumping only the fake clock does not complete filesystem I/O.

Final distinct app count is 819: the full run passes 816 unit/widget checks plus
both real delivery journeys, and the subsequent focused 38-check publication/
library run passes one additional deletion-provenance regression. Other final
counts and complete native evidence are in `checks.json`. Historical rollback
fixtures retain their original artifact hashes; the separate current-source
rehearsal rebinds only the two pinned expected archive identities in temporary
test copies. Its original historical tests and state assertions remain unchanged.

The final native publication runner report is
`mixroom_owner_native_evidence_F1qLyB` in the host temporary directory. Require its
completed report and zero native/restoration exits. Toolchain versions, playback
measurements, screenshots, source comparisons and current protected archives are
retained with the audit report. Entry switches and schedules remain off by default.

## Backend Editor publication checks

This increment is backend-only and disabled by default. Run the additional
behavior suite before actual transaction/delivery checks:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_editor_uploads.py'
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8941 \
CLOUD_EDITOR_ROLLBACK_ARCHIVE=/path/to/protected-editor-backend.tar.gz \
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/app_api/tests/integration -p 'test_cloud_editor_upload_dynamodb.py'
RUN_CLOUD_UPLOAD_SDK_TESTS=1 python3 -m unittest discover -s backend/app_api/tests/integration -p 'test_cloud_upload_storage.py'
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8941 \
DOWNLOAD_TEST_PYTHON=/path/to/python DOWNLOAD_TEST_NODE=/path/to/node-lts \
flutter test --no-pub --concurrency=1 test/owner_cloud_download_journey_test.dart test/viewer_cloud_download_journey_test.dart
```

Both Dart journeys run Owner- and Editor-published variants through production
handlers, actual DynamoDB Local, the local Workers runtime and the existing
verified downloader/importer. Test-only controls establish a direct Editor grant;
no production Editor UI/entry or native Editor editing is claimed. The tests prove
Owner/Viewer integrity, revision pinning, cache update, plugin-render preservation
and continued reads after Editor revocation. SDK checks exercise Editor copies,
conditional reads and retained winning-object cleanup for both providers.

Actual transaction tests cover Owner/Editor and two-Editor same-base races, quota
admission, session/account invalidation, exact-grant CAS, abort/expiry, authoritative
retry outcomes, three-attempt contention and restoration of an Editor-aware
protected source artifact. Use an isolated loopback database and fixture accounts;
required integrations must execute without skips. Disable DynamoDB Local telemetry
and keep tokens in test-owned configuration, outside logs/command arguments.

Use DynamoDB Local `-inMemory -sharedDb -disableTelemetry` in a test-owned working
directory. Full integration discovery also requires the existing sharing, access,
email and Owner-publication historical rollback archives. The historical suites
retain their pinned identities; do not replace or delete them. The new Editor
replay needs its separate compatible archive. Local fixture controls may create
direct Editor grants; they do not activate Editor app eligibility.

Retain all existing app/backend/Worker/native journeys and record complete native
reports plus restoration of the ordinary disabled build. Report known Toss,
analysis and OpenAPI findings separately. Local fixtures do not certify live
storage/IAM, released clients, audible listening or an Editor app journey.

Local verification evidence: `/private/tmp/pro117-editor-publication-p_mr_lib/`.
Final counts: 821 app checks (817 unit/widget plus four real delivery cases),
316 focused backend, 87 actual DynamoDB Local, two SDK, 17 Worker, two runner,
64 native lifecycle and three authentication UI checks. All six native modes
have completed playback/source-preservation reports. Six existing retained-record
rehearsals pass against the Editor-aware artifact, alongside the dedicated Editor
replay in the transaction suite. Required integrations execute without skips.
Wider App API retains only the Toss failure (731/732); proxy is 416/416. Runtime
analysis and OpenAPI retain 193 and eight baseline findings respectively; changed
test analysis is clean. See `checks.json` and the report for source hashes, native
measurements/screenshots, disabled-build restoration and repeatable runners.

The final Owner rerun is `mixroom_owner_native_evidence_nltCSa` and final app publication
rerun is `mixroom_owner_native_evidence_YUitVI` beneath the host temporary directory recorded
in `checks.json`. Both require completed reports and zero native/process/ordinary
build exits. The publication rerun follows the final Owner identity correction
and proves normal preparation, invitation, Viewer playback/update, Auto saves,
lost responses, stale-base preservation and disable/restore recovery. Its two
playback measurements advance at least 250 ms with positive native callbacks
and nonzero output. Ordinary disabled debug executable SHA-256:
`9d67e96c5d43e8feda00ccfd0be4317bb6b69e683108c25798cd1eb729907ab3`. Full native report paths and toolchain versions remain
in the evidence manifest; no Editor app/native editing is claimed.

## Editor verified opening and local drafts

Run `test/editor_cloud_draft_test.dart` for recipient policy/binding, local saves,
role/provenance separation, draft version choices, asset/title changes, private
recovery and disabled-entry protection. Run `test/editor_cloud_download_journey_test.dart`
with the existing DOWNLOAD_TEST_NODE/PYTHON and CLOUD_UPLOAD_DYNAMODB_ENDPOINT
settings for actual resolution, DynamoDB authorization, Worker streaming, pinned
import, local draft preservation, downgrade, revocation and zero app uploads.
The full app list remains `tool/shared_cloud_app_test_files.txt`.

Opt in to the existing isolated macOS runner with
`DAW_EDITOR_OPENING_NATIVE_VERIFICATION=true`, plus explicit OWNER_NATIVE_FLUTTER,
DOWNLOAD_TEST_PYTHON and OWNER_NATIVE_DYNAMODB_HOME paths. This controlled fixture
publishes through the production Owner handler, establishes a direct Editor grant,
and enters through the real project URL channel. It does not inject DAW permission
or authorize Editor app uploads. Required evidence includes >=250 ms transport,
increased native callbacks/nonzero output, 120→126 BPM/undo/redo/save/reopen,
unchanged cloud publications/receipts/quota, dirty version choices, permission loss,
private invalidation recovery, independent copy, exports and plugin compatibility.
The runner restores an ordinary disabled macOS build and requires a completed
report independent of the Flutter exit code. Keep all six earlier journeys.

Existing Owner-only backend artifacts cannot read Editor publications; older
Viewer-only app registry readers cannot restore Editor caches. Record the tested
Editor-aware artifacts/hashes and perform server-first disable before compatible
restoration. Keep grants/publications/receipts, pending imports, drafts and recovery
snapshots. No local fixture proves live IAM/provider behavior, released clients,
other platforms, audible listening or installed third-party plugins.


Full-capacity recovery additionally requires the actual **Recover instead of cache**
confirmation: one selected recipient cache becomes an independent editable draft
without adding a slot or changing cloud access. Test interruption before/after each
move, mismatched outcomes, cancellation/account changes and failed post-commit
bookkeeping. The original private snapshots remain available. A committed copy
wins; cleanup failure must not report unchanged content or delete the winner.

The committed-import undo regression must execute: recovering a new verified
publication clears the previous device undo/recovery baseline before exposing it;
an uncommitted candidate retains the old draft history. Authoritative 403/404 and
malformed/redirect authorization cannot masquerade as an offline availability
failure. Real socket/timeout failures allow only explicit On Device retained access.


Final Editor-opening evidence is `/private/tmp/pro117-editor-opening-p_uilo_t/`.
Repeat the baseline through `run-app.py`, `run-backend.py` and `run-native.py` in
that directory, using their pinned local toolchain paths, or use the following
focused entry points with equivalent explicitly configured toolchains:

```bash
flutter test --no-pub --concurrency=1 test/editor_cloud_draft_test.dart test/shared_cloud_cache_test.dart
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8941 \
DOWNLOAD_TEST_PYTHON=/path/to/python DOWNLOAD_TEST_NODE=/path/to/node-lts \
flutter test --no-pub --concurrency=1 test/owner_cloud_download_journey_test.dart test/viewer_cloud_download_journey_test.dart test/editor_cloud_download_journey_test.dart
DAW_EDITOR_OPENING_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/path/to/flutter DOWNLOAD_TEST_PYTHON=/path/to/python \
OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local \
node tool/run_owner_cloud_native_verification.mjs
```

The final app result is 870 (865 unit/widget plus five actual delivery cases).
Backend is 318 focused, 88 actual DynamoDB and two SDK cases; Worker/runner are
17/two, native lifecycle/authentication UI are 64/three. Six retained-record
backend replays and 85 cache/draft/library checks against an independently extracted
protected app source pass. All seven unique native modes have completed reports;
the Editor mode additionally repeats the final undo/recovery/name-control fixes.
Its final report is `mixroom_owner_native_evidence_AjdM6A` beneath the host temp
root recorded in `checks.json`, with 37 recorded steps and 557 ms positive native
playback, plus downgraded/compatible-rendered playback. Full device-limit recovery
keeps ten physical projects and opens the independent 130 BPM draft. Exact source
comparisons, unchanged cloud records and denied upload assertions execute in the
harness; its fixture never authorizes Editor app uploads.

Wider App API is 733/734 with the known Toss failure; proxy passes 416. Analysis
retains the exact 193-finding baseline multiset, and OpenAPI retains eight baseline
findings. SAM, Worker dry-run, documentation and whitespace checks pass. Protected
source/package hashes and ordinary disabled-build restoration are recorded in the
rollback runbook and final evidence manifest. Native microphone invalidation is
not exercised: unfinished takes are preserved as assets and can require manually
importing the recovered WAV. Live providers/IAM, audible listening, installed
third-party plugins, mobile/Windows runtime and released-app compatibility remain
unverified gates. No deployment or real user email occurs.

Corrupt recipient recovery must also leave unrelated ordinary library projects
visible and usable, with a safe warning; the managed opening resolver still rejects
that registry. This is covered by the Projects multiselect/library regression.

Resolution/transfer denial must persist independently of import: repeat a denied
exact destination with an existing Editor cache, revoke after verified transfer,
and downgrade before a corrupt bundle import. Then disable delivery and reopen
explicitly On Device; all remain read-only without advancing the imported base.
Recover a retained pending import after denial and confirm its old role cannot
resurface. The final native Editor rerun includes destination denial immediately
followed by disabled delivery and protected local reopening.

## Manual Editor publication verification (2026-10-11)

Use the same real delivery fixture and native runner; no additional harness or
production bypass is introduced. The evidence root is
`/private/tmp/pro117-editor-manual-0_49lobq/`. Its pinned `run-app.py`,
`run-backend.py` and `run-native.py` repeat the complete baselines.

```bash
flutter test --no-pub --concurrency=1 test/editor_cloud_publication_test.dart test/owner_cloud_publication_test.dart test/daw_project_access_test.dart
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8947 \
DOWNLOAD_TEST_PYTHON=/path/to/python DOWNLOAD_TEST_NODE=/path/to/node-lts \
flutter test --no-pub --concurrency=1 test/editor_cloud_download_journey_test.dart
DAW_EDITOR_PUBLICATION_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/path/to/flutter DOWNLOAD_TEST_PYTHON=/path/to/python \
OWNER_NATIVE_DYNAMODB_HOME=/path/to/dynamodb-local \
node tool/run_owner_cloud_native_verification.mjs
CLOUD_PUBLICATION_VISUAL_ARTIFACTS=/path/to/owned/artifacts \
flutter test --no-pub test/shared_project_access_banner_test.dart
```

Manual Editor tests cover Owner/uploader identity, exact managed binding, immutable
bytes, edits/assets during transfer, consecutive accepted bases, lost responses,
disabled winning-receipt recovery, acknowledgement interruption, private history,
permission loss even when recovery fails, closed-session refresh, a later publication
observed while acknowledging an earlier winning snapshot, stale queued
saves, pre-preparation cancellation and account replacement/recovery. The actual
Dart/Worker/DynamoDB case publishes through the Editor handler and verifies that
Owner/Viewer receive its pinned content. Existing actual transactions cover
same-base Owner/Editor contention and Owner-charged quota.

Native acceptance uses the real project URL, authorization, download, importer,
DAW and **Save to cloud** control with a controlled direct Editor grant. It verifies
120→126 BPM, consecutive saves, 132 BPM edits during upload, normal Back after
durable packaging, server disable/restore, uncertain completion/restart, conflict
Cancel/Open latest, downgrade, independent editable copy and measured JUCE output.
Open latest must retain private recovery and prove that outgoing route disposal
cannot stop the replacement engine. Recursive hashes/inventory/modification times
prove downgraded playback/copy source protection separately from expected verified
replacement. Retain all seven earlier native journeys and completed reports.

Visual artifacts include ten status states with actions at 320/768/1280 pixels
(60 images), reviewed contact sheets and actual macOS DAW screenshots. The phone
and tablet evidence renders the production access banner and representative menus;
it is layout coverage, not mobile DAW/runtime validation. The applicable Figma
direction preserves the glass Owner/role banner and compact copy/export outside
the project; Save to cloud is in the DAW access/status menu.

The protected app source replay must execute against the independently extracted
publication-acknowledgement-aware archive, using the existing pinned dependency
graph with the `mixroom` package root redirected to the extraction. Run cache,
draft, library, publication, policy and Owner suites there; preserve populated
pending/completed acknowledgements and disabled recovery. Archive contents and
restored disabled debug-bundle contents are individually SHA-256 verified.

Exact final results and protected artifacts are recorded below and in the rollback
runbook. Local evidence excludes live providers/IAM, audible listening, installed
third-party plugins, other platforms, mobile runtime and released-client
compatibility. No deployment or real email sending occurs.


Local completion evidence: `/private/tmp/pro117-editor-manual-0_49lobq/checks.json`.
The final result is **899 app checks** (893 unit/widget plus six actual
Dart/Worker/DynamoDB delivery cases), 318 focused backend checks, 88 actual DynamoDB
checks, two S3/R2 SDK checks, 17 Worker checks, two runner checks, 64 native lifecycle
checks and three authentication UI checks. All required local integrations execute
without skips. Six retained-record backend replays and 145 checks against the
independently extracted publication-aware app source pass. Wider App API is
733/734 with only the already-known Toss checkout failure; proxy is 416/416.
Analysis preserves the exact 193-finding multiset and OpenAPI the eight baseline
findings, with no additions. SAM, Worker dry-run, documentation and whitespace
checks pass.

All eight unique native journeys have completed reports and successful ordinary
disabled-build restoration. The final manual-publication repeat records
27 steps: 120→126 BPM publication, prepared saves after Back,
server disable/restore/recovery, interrupted acknowledgement and winning-receipt
recovery, consecutive saves, 132 BPM edits retained during a 126 BPM upload,
verified Owner/Viewer delivery, uncertain completion/restart, conflict
Cancel/Open latest, Viewer downgrade and an independent 126 BPM editable copy.
Positive JUCE output and callbacks accompany at least 533 ms
transport advancement in every measured playback case. The same Editor cache ID
is retained. Owner/Viewer download revision 12 has matching bundle size/MD5;
newer Editor work remains dirty. Recursive SHA-256 inventory and modification
comparisons retain all 8 source entries across
downgraded listening/copy. Raw before/after inventories and completed reports are
in `sanitized-native/`, with `editor-source-comparison.json` recording equality.

Actual macOS screens and 60 rendered banner/action images at 320/768/1280 pixels
were visually reviewed. Screenshot review found and corrected a recovery notice
that overlapped the access banner and incorrectly described publication
bookkeeping failure as a session change. The persistent recovery failure now wraps
inside the banner, exposes Retry draft recovery and clears after acknowledgement;
all six final recovery layouts and the native recovery-required/recovered screens
were checked. Phone/tablet coverage renders the production banner and representative
menus; it does not prove full mobile DAW or runtime behavior.

Earlier failed/incomplete attempts are retained separately and are not counted as
passes. A session interruption orphaned isolated test processes; they were cleaned
up only after ownership verification, and all affected journeys reran completely.
An initial acknowledgement fault injection was correctly rejected by normal
association protection. The final fixture simulates external corruption through a
test-owned file write under the existing lock, without weakening production guards.
The final native report is `/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_Pyz4uj`. Source/debug hashes and supported
rollback floors are in the rollback runbook and evidence manifest. No deployment,
real user email, installed-app replacement or user-library modification occurs.
Live provider/IAM, audible listening, installed third-party plugins, other-platform
runtime, signed-release rollback and released-client compatibility remain gates.

## Editor Auto verification

For the isolated immediate-exit regression, set
`DAW_EDITOR_EXIT_PUBLICATION_NATIVE_VERIFICATION=true` on the existing runner.
This selects the existing Editor Auto fixture and exercises dirty Back before the
quiet interval, durable preparation with a held PUT, one receipt, stable-cache
reopening, Owner/Viewer verified delivery and JUCE playback. It does not replace
the full timer mode or establish its debounce/backoff coverage. See
[2026-10-14 correction evidence](evidence/pro117_client_corrections_20261014/checks.json)
for executed versus reused evidence, incomplete diagnostics and restoration of
the authorized real-account build. Confirm disk headroom before native builds;
never remove user libraries or protected artifacts to make space.

Evidence root: `/private/tmp/pro117-editor-auto-w6evaevo` (locally complete).
The scheduling tests use a controlled clock for debounce, coalescing, retry
backoff and terminal pauses. They exercise the production uploader separately
for trusted-baseline no-ops, asset-only changes and retained closed intents.
The real Dart/Worker/DynamoDB Editor delivery fixture includes an automatic
publication and unchanged-checkpoint case. No test-only bypass enters production.

Native command (isolated test-owned accounts/library/services; current device):
```sh
DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/private/tmp/mixroom-flutter-3.47.4/bin/flutter \
DOWNLOAD_TEST_PYTHON=/private/tmp/mixroom-sharing-review/permissions-venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/private/tmp/mixroom-sharing-review/dynamodb-local \
/private/tmp/mixroom-sharing-review/node-v24.21.0-darwin-arm64/bin/node \
tool/run_owner_cloud_native_verification.mjs
```

The native Auto journey uses real 60-second waits, actual DAW mode/actions,
production publication/authorization, immutable transfers and JUCE playback.
It must cover clean startup/Back/reopening, dirty Back before the quiet interval
(one initialization, accepted receipt and same-cache reopening), Manual suppression, debounce, edits
during transfer and one follow-up, Owner/Viewer delivery, disable/explicit Retry,
prepared completion after Back, restart receipt recovery, nonmodal conflict
resolution, permission loss and an independent editable copy. Failed or incomplete
reports are retained and never counted as playback or completion evidence.

Render the production access banner and mode menu at 320/768/1280 pixels:
```sh
CLOUD_PUBLICATION_VISUAL_ARTIFACTS=/private/tmp/pro117-editor-auto-w6evaevo/visuals \
/private/tmp/mixroom-flutter-3.47.4/bin/flutter test --no-pub \
test/shared_project_access_banner_test.dart
```
Inspect actual native screenshots as well as these rendered components. This
layout coverage does not establish full mobile DAW/runtime behavior. Native output
measurements do not establish audible listening, installed third-party plugins,
live providers/IAM or released-client compatibility. Ordinary disabled macOS
build restoration is required after every native run.


Local completion evidence (2026-10-12): 937 app checks (930 unit/widget and seven
actual Dart/Worker/DynamoDB delivery cases), 318 focused backend checks, 88 actual
DynamoDB Local checks, two S3/R2 SDK checks, all 17 Worker checks without skips,
two runner checks, 64 native lifecycle checks and three authentication UI checks
pass. All nine native journeys produce completed reports and restore the ordinary
disabled macOS build. The independently extracted preceding protected app source
passes 145 cases; six retained-record backend replays pass. Wider App API is
733/734 with only the known Toss same-plan checkout failure; proxy is 416/416.
Analysis retains the exact 193-finding baseline; OpenAPI retains its eight findings.
The final native/visual test edits have no analysis findings. SAM, Worker dry-run,
documentation and whitespace checks pass.

The 44-step Auto native report is `/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_TtWUl0`. Real 60-second waits prove
clean startup/Back/reopening, Manual suppression, playback and desktop
inactive/resumed lifecycle deferral,
automatic publication and one follow-up. A failed PUT retries the same operation
after approximately two minutes. The accepted 132 BPM revision is downloaded by
Owner and Viewer; that report records at least 522 ms advancement with native
callbacks and positive output in each playback case. Prepared completion after Back, lost-response
receipt recovery, nonmodal conflict resolution and permission downgrade pass.
The source inventory, bytes and modification times remain identical through
downgraded listening and independent copying; the copy's 126 BPM edit persists.
Actual desktop screenshots and 108 production banner/action renders at
320/768/1280 pixels were reviewed. Rendered phone/tablet components do not prove
the full mobile DAW or mobile runtime.

Earlier incomplete runs remain outside the pass count. Besides the reproduced
clean-startup defect, test-only corrections used valid desktop lifecycle
transitions and allowed 30 minutes for the real-time Auto scenario; other native
journeys retain their 20-minute deadline. An initially skipped Worker journey was
rerun with isolated DynamoDB Local and passed with no skips. No production
permission/integrity check or native audio assertion was weakened.

Repeatable commands, sanitized reports/screenshots, source comparisons, exact
counts and artifact manifests are under `/private/tmp/pro117-editor-auto-w6evaevo`.
No deployment, real user email, installed-app replacement or user-library change
occurs. Live providers/IAM, audible listening, installed third-party plugins,
other-platform runtime, signed-release rollback and released-client compatibility
remain explicit activation gates.

The evidence runner `run-native-complete.py` invokes each isolated native mode
sequentially and fails on any incomplete report or unsuccessful disabled-build
restoration. `run-worker-complete.py` creates its own DynamoDB Local process and
executes all Worker checks, then closes only that process. The final evidence
manifest rejects missing journeys, skipped Worker cases, source-hash mismatches,
failed native shutdown/restoration, and unequal protected-source inventories.

## Native permission refresh verification

Use the existing isolated macOS runner with
`DAW_ACCESS_REFRESH_NATIVE_VERIFICATION=true`. It publishes through the real
Owner protocol, establishes a controlled direct Editor grant, opens through the
native URL/production download/import path and changes that grant through local
backend controls. Foreground and Refresh access use real manifest authorization,
not injected permission results or DAW contexts. Test-only hooks pause a PUT or
completed response; they do not bypass production checks.

Required evidence includes transport/callback/output measurements, unchanged
source inventory/bytes/modification times after reduction, private draft and
independent-copy contents, monotonic Viewer/none retention, cancelled pending
upload closure and a committed receipt recovered after cancellation. Registry
failure/Retry and session replacement must retain the working draft. A newer
manifest revision must not advance the loaded base. Review actual desktop shots
and production banner/menu renders at 320/768/1280 pixels. Component renders do
not prove mobile runtime or the complete mobile DAW.

Use the existing full app/backend/DynamoDB/SDK/Worker baseline and all previous
native journeys. Keep failed/incomplete runs outside pass counts. Preserve known
Toss, analysis and OpenAPI findings separately. Restore the ordinary disabled
macOS build after every native run. No installed app, account, user project,
audio device, hardware rate or system volume is changed.

Access-loss preservation also captures live native hosted instrument and row/group/master effect state into private recovery only. Editor compatibility WAV rendering uses an operation-owned sibling staging directory and checks the policy again under the existing project-write lock before committing assets/metadata. Revoked continuations cannot publish late source renders. Missing-plugin listening projections retain packaged canonical state.

Back/audio shutdown wait for the complete access-reduction operation, including
registry retention and private preservation. An in-flight copy/export continuation
rechecks this recovery state before navigation. Successful Retry clears the draft
recovery warning only after the retained snapshot is established; publication
acknowledgement recovery remains a separate save status.

Native capture, held-note/live-input disarming and hosted-editor shutdown start
before registry waiting. The same coalesced shutdown is reused by private
preservation; an unfinished detached take survives a failed shutdown and Retry.
A shutdown failure still attempts restrictive registry retention and keeps the
window frozen with recovery required. The actual held-registry native case arms
Basic Synth, confirms input acceptance, downgrades, then requires native input
rejection before releasing the registry lock.

Local completion evidence (2026-10-12): **976 app checks** (968 unit/widget and
eight real Dart/Worker/DynamoDB delivery cases), **318 focused backend checks**,
**88 actual DynamoDB Local checks**, **two S3/R2 SDK checks**, **17 Worker checks**
without skips, two runner checks, 64 native lifecycle checks and three authentication
UI checks pass. All ten native journeys (the nine preceding journeys plus refresh)
produce completed reports and successful ordinary disabled-build restoration.
The final refresh journey is rerun after the desktop recovery-status and native
quiescence-order corrections. The real live-input target rejects notes before
blocked registry retention is released; affected native Editor journeys are rerun.
Its playback cases advance at least 522 ms, increase native callbacks
and produce nonzero output. Foreground downgrade, explicit revocation, no live
upgrade, unchanged loaded base, recovery failure/Retry, private native effect state,
active-upload closure, committed-receipt recovery, Back waiting for registry
retention, session replacement and editable independent copying pass.

The preceding protected source passes 145 cases and reads three actual newly
retained Viewer/none/pending-acknowledgement records; the current extracted source
passes 206 cases. Six retained-record backend replays pass. Wider App API is
733/734 with only the known Toss same-plan checkout failure; proxy is 416/416.
Analysis retains exactly 193 findings and OpenAPI retains its eight findings,
with no additions or removals. SAM, Worker dry-run, documentation and whitespace
checks pass. No required integration is counted from a skip or incomplete report.

Evidence and repeatable commands: `/private/tmp/pro117-access-refresh-n442qnir/`
(`checks.json`, `native-completed-evidence.json`, `sanitized-native/`,
`visual-review.json`, `correction-cases.md`, `run-app-final.py`,
`run-native-complete.py`, `run-refresh-final.py`, `run-auto-awake.py` and
`run-validation.py`).
Actual desktop screenshots and 156 production banner/menu renders at
320/768/1280 pixels were inspected, including 48 new refresh/recovery captures.
Exact source inventory, file bytes and modification times are compared after
settled reduction; expected winning-receipt provenance changes are recorded
separately. Failed attempts remain excluded from completion evidence. The final Auto rerun
requires an unlocked desktop: a locked-screen run timed out waiting for a UI frame
and was excluded. The retry uses a test-owned temporary idle-sleep assertion,
released at exit; no system settings or audio configuration are changed.

Production entry switches remain false and nothing is deployed. Native output
measurements do not establish audible listening or installed third-party plugin
validation. Live providers/IAM, full mobile/Windows runtime, released-client and
signed-release rollback compatibility remain explicit release gates.

## Editor sharing verification

Use the existing isolated runner with
`DAW_EDITOR_SHARING_NATIVE_VERIFICATION=true` and explicit
`OWNER_NATIVE_FLUTTER`, `DOWNLOAD_TEST_PYTHON`, `OWNER_NATIVE_DYNAMODB_HOME` paths.
Run with a temporary `caffeinate -diu -t 1800` assertion; release it with the owned
runner. Keep the desktop awake/unlocked and lid open. The runner restores the
ordinary disabled macOS build and removes only its own services/library.

The journey prepares/publishes through Owner UI, invites Viewer and Editor through
the role selector, discovers via the real opted-in Shared list, publishes an
Editor draft and verifies Owner/Viewer delivery. It removes Editor through Owner
UI, denies subsequent manifest/content/resume access, preserves a protected draft,
edits an independent copy, and checks historical retries after re-invitation.
Live removal while Editor is open uses the production Owner API consumer and real
authorization; no seeded grant or injected DAW context is permitted in this journey.

`test_cloud_editor_sharing_dynamodb.py` exercises actual authenticated transactions,
role-bound retries, mode-bound cursors, pending reservation closure, retained Editor
publications and the Editor-sharing protected backend archive. Set
`CLOUD_EDITOR_SHARING_ROLLBACK_ARCHIVE` to the recorded verified archive.
The normal backend integration runner still requires DynamoDB Local and SDK flags.

App tests cover role-correct receipts, gated opt-in, exact same-ID retries, Editor
removal without Editor entry, and dirty cards at 320/768/1280 widths. Set
`CLOUD_SHARING_UI_SCREENSHOTS` for panel/card/dropdown captures including overlays.
Evidence, repeatable scripts and exact results live in
`/private/tmp/pro117-editor-sharing-zymlur8u/`; incomplete reports do not count.

Local completion evidence (2026-10-12): **993 app checks** (984 unit/widget and
nine actual Dart/Worker/DynamoDB delivery cases), **334 focused backend checks**,
**97 actual DynamoDB Local checks**, **two SDK checks**, **18 Worker checks**,
**two runner checks**, **64 native lifecycle checks**, and **three authentication
UI checks** pass. All **11 native journeys** complete, including the new real
Editor invitation/discovery/publication/removal journey. The final Editor-sharing
run captures the finished panel/card assets and compares actual recursive source
contents, inventories and modification times. No seeded grant, injected permission
context or mocked native audio is used for that new journey.

Protected source replays pass 145 preceding Auto, 206 preceding refresh, three
retained-reduction and 302 current-reader cases. Seven retained backend artifact
replays pass; the new floor reads Editor invitations/removals and preserves accepted
email records and re-invited grants. The wider backend passes 749/750, with only the
known Toss billing failure. Proxy passes 416 checks. Analysis stays at 193 existing
findings; OpenAPI retains exactly eight existing findings. Infrastructure, Worker
build, documentation and whitespace checks pass. Required integrations execute;
failed construction/fixture/pre-fix attempts are excluded from completion counts.

Evidence and repeatable commands: `/private/tmp/pro117-editor-sharing-zymlur8u/`
(`checks.json`, `run-app-final.py`, `run-backend-host.py`, `run-native-all.py`,
`run-editor-sharing-final.py`, artifact replays and sanitized native/UI reports).
No production deployment or real-user email occurs. Ordinary disabled macOS debug
build restoration passes. Live providers/IAM/Postmark, audible listening, installed
third-party plugins, other-platform runtime and released-client/signed-artifact
compatibility remain separate activation gates.

Fixture teardown regression: Miniflare's immediate signal-exit hook bypassed the
fixture's asynchronous disposal and left its Python child behind. The local fixture
now stops its owned child before runtime disposal and guards every process exit.
The new real child-lifecycle check and all nine Dart delivery journeys pass;
pre-existing unrelated fixtures are preserved. This affects test support only.

## Complete direct-access management verification

Local completion (2026-10-12): **1,020 unique app checks** comprise 984 retained
unit/widget cases, 27 final direct-access cases, and nine actual Dart/Worker/
DynamoDB delivery cases. The broad run executed the original ten new cases;
the final 27-case module replaces that subset in the count. The 96 affected
sharing/access regressions also passed after the final UI changes and are
already included in the retained baseline. Do not add overlapping runs together.

**354 focused backend checks, 109 actual DynamoDB Local checks, two S3/R2 SDK
checks, 18 Worker checks, two runner checks, 64 native lifecycle checks and three
authentication UI checks pass.** Required integrations execute without skips.
The wider App API suite passes 769/770; its sole failure remains
`test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`.
Affected analysis retains the same 193 findings with no additions/removals;
OpenAPI retains the exact eight inherited findings. SAM lint, the final disabled
macOS debug build, documentation and whitespace checks pass.

The expanded direct-access journey completes **41 recorded native steps** through
actual preparation/invitation, Viewer request, decline/re-request, approval,
verified Editor reopening, 126 BPM publication, Owner/Viewer delivery, role
changes, removal/re-invitation, private copies and pending-upload downgrade.
Seven playback observations advance 534–557 ms, add 57–60 JUCE callbacks and
produce a peak near 0.0200. A 146 BPM pending draft survives privately while its
publication is denied and its reservation released; the committed cloud remains
revision 6. Cache identity remains stable. Recursive bytes, inventories and
modification times match exactly before/after the protected copy scenarios.
The native Flutter test takes 3:08, excluding compilation and restoration.
Failed/pre-fix harness attempts are retained separately and do not count.

Execute the combined native cycle with the existing runner:

```bash
DAW_DIRECT_ACCESS_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/private/tmp/mixroom-flutter-3.47.4/bin/flutter \
DOWNLOAD_TEST_PYTHON=/private/tmp/mixroom-sharing-review/permissions-venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/private/tmp/mixroom-sharing-review/dynamodb-local \
FLUTTER_SUPPRESS_ANALYTICS=true \
/usr/bin/caffeinate -diu -t 1800 \
/private/tmp/mixroom-sharing-review/node-v24.21.0-darwin-arm64/bin/node \
tool/run_owner_cloud_native_verification.mjs
```

Other native verification switches must be false. Keep the desktop awake/unlocked;
the runner releases its own assertions/services and restores the disabled build.
Tokens live only in the operation-owned fixture configuration, never arguments.
No seeded grant, injected DAW authorization/context or mocked audio is used.

Repeatable isolated host scripts and complete results are in
`/private/tmp/pro117-direct-access-ziwQxi/`: `run-backend-host.py`,
`run-app-host.py`, `run-worker.py`, `run-native.py`, `run-analysis.py`,
`run-final-build.py`, `checks.json`, sanitized native reports, visual review and
English/Korean email-copy captures. Their temporary toolchain paths are explicit.
`test_cloud_direct_access_dynamodb.py` contains the actual concurrency and
retained-record artifact rehearsal; set `CLOUD_DIRECT_ACCESS_ROLLBACK_ARCHIVE`
to the protected archive recorded in the rollback runbook. Normal integration
runs also require `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` and `RUN_CLOUD_UPLOAD_SDK_TESTS=1`.

Inspect production panel/menu renders at 320/768/1280 pixels and actual desktop
captures: request ready/pending/approved/declined/closed/unavailable, review,
confirmation, success, role menus, conflicts and protected downgrade. All 33
new layout captures were reviewed. Mobile layout coverage does not establish
mobile runtime coverage. Email captures use a mock provider and sanitized fixture
identities; actual provider acceptance/inbox delivery remains unverified.

Reused evidence is explicitly separate: the preceding 11 completed native
journeys, unchanged full Auto timer journey, protected app-reader replays and
416 proxy checks are retained from `/private/tmp/pro117-editor-sharing-zymlur8u/`.
The changed sharing journey is replaced by this expanded cycle. Core downloader,
managed-cache, private recovery, permission refresh, publication and Auto helpers
match their preceding protected source hashes; the increment changes UI/API
integration, not their scheduling/persistence implementation. If those cores
change, rerun their affected journeys rather than reusing this evidence.

Everything remains disabled by default. No deployment or real-user email occurs.
Live provider/IAM/Postmark, audible listening, installed third-party plugins,
other-platform runtime and released-client/signed-artifact compatibility remain
separate activation gates.

## Link-sharing milestone verification (2026-10-12, locally complete)

Evidence root: `/private/tmp/pro117-link-sharing-y_da2kqa/`. Its initial source
hashes preserve the dirty-tree baseline. Do not count failed/stalled runs or skips
as passing evidence. The new link cases exercise stable identity, conflicts,
secret failure, request provenance, current permission precedence, streaming and
account-isolated capability retention. Real DynamoDB checks validate integral
Decimal generations as read by the SDK; unit dictionaries alone are insufficient.

Repeat the isolated native milestone with Node 24 and the existing runner:

```sh
DAW_LINK_SHARING_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/private/tmp/mixroom-flutter-3.47.4/bin/flutter \
DOWNLOAD_TEST_PYTHON=/private/tmp/mixroom-sharing-review/permissions-venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/private/tmp/mixroom-sharing-review/dynamodb-local \
node tool/run_owner_cloud_native_verification.mjs
```

Other native scenario flags must be false. Use an awake, unlocked desktop and a
test-owned keep-awake assertion. The runner creates isolated databases/accounts,
Worker, libraries/preferences/bundles and private configuration, and restores the
ordinary disabled app build after the run. Native URL Apple events read an owned
handoff file; raw share capabilities stay out of command arguments. Reports and
screenshots must exclude tokens/URLs. Source inventories compare hashes and
modification times; accepted import/provenance changes are explicit exceptions.

The new app suite is `test/cloud_project_link_sharing_test.dart`; the backend link
suite is `test_cloud_project_links.py`, actual transactions are
`tests/integration/test_cloud_link_sharing_dynamodb.py`. Protected replay requires
`CLOUD_LINK_SHARING_ROLLBACK_ARCHIVE` and its recorded SHA256; required integrations
must execute. The wider App API still has the previously reproduced Toss checkout
failure; eight OpenAPI findings and 193 analysis findings remain inherited unless
final comparisons establish a change.

Native and visual completion pass locally. Local fixtures do not establish live
provider/IAM/Postmark inbox delivery, audible listening, installed third-party
plugin validation, mobile/Windows runtime or released-client behavior.

Executed evidence is `/private/tmp/pro117-link-sharing-y_da2kqa/checks.json`:

| Check | Executed outcome |
| --- | --- |
| App | 1,041 unique passing checks: 1,011 retained unit/widget + 21 final link + nine real Dart/Worker/DynamoDB delivery cases. Initial 1,029 and final 75 targeted results overlap; do not add them again. |
| Backend | 378 focused passing; 121 actual DynamoDB Local + two S3/R2 SDK passing, no skips. Final 12 link transactions additionally exercise the reset-readiness and stable-key restore checks. |
| Worker | 20 passing, no skips, including real request/outbox/Postmark-compatible HTTP delivery. The independent archived Worker repeats all 20. |
| App protected reader | 147 passing against the independently archived runtime: caches, restrictive reductions, pending imports/publication acknowledgement, journals, typed URLs and capabilities. |
| Host boundaries | Two runner, 64 native lifecycle and three authentication UI checks pass. |
| Native | One complete 36-step expanded journey; four JUCE observations, 0.546–0.557s advancement, 58–59 callbacks and peak approximately 0.0200 at the unchanged 44,100Hz output. |
| Wider App API | 793/794; only `test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout` fails as before. |
| Static/build | Exact inherited analysis 193 and OpenAPI eight; no additions. SAM validation, Worker dry-run build, docs and whitespace pass. Disabled macOS debug build restored. |

The native cycle proves actual signed-out URL/authentication return, link-only
Viewer opening, no implicit Shared grant, safe exports and an editable 124 BPM
copy; decline/re-request/default-View approval and same-cache reuse; link-Viewer
Edit approval, 126 BPM publication and Owner/Viewer delivery; reset, direct-grant
survival, Anyone fallback after removal, disable/access refresh, private 128 BPM
draft preservation and an editable 130 BPM copy. The full Owner Auto interval
proves clean startup does not publish and a real gain gesture produces one
publication after the existing debounce. Verified replacement and provenance
acknowledgement are recorded as expected changes. `sanitized-native/link-sharing/`
contains the completed report, source comparison and screenshots.

The connected local provider report is `link-delivery-report.json`: four accepted
messages, duplicate pending request reuse, no repeat sends of accepted events,
private-title omission on decline and default View approval. Eight English/Korean
copy variants are in `sanitized-email-copy/`; destinations and capability tokens
are excluded. Fifty-four production renders cover Share | Export, link settings,
mode menus, reset/disable, configuration/dependency errors, pending/outcomes and
View/Edit approval at 320/768/1280/1360px. The isolated link controls use the same
Material parent as the actual Share panel; pre-correction captures do not count.
Mobile layouts are reviewed; mobile runtime is unverified.

Repeat the checks using the evidence runner scripts `run-app-host.py`,
`run-backend-host.py`, `run-link-dynamodb.py`, `run-worker.py`,
`run-protected-app-replay.py` and `run-protected-worker-replay.py`. Tool paths are
recorded in each script. The standalone app command is `flutter test --no-pub
--concurrency=1 test/cloud_project_link_sharing_test.dart`; set
`CLOUD_LINK_UI_SCREENSHOTS` to a test-owned directory for font-loaded captures.

Reuse the preceding completed native journeys and 416 proxy checks only within
their recorded scopes. `reused-source-hashes.json` confirms nine complete app
boundaries, nine Editor scheduling/refresh/publication method regions and all 83
tracked proxy files are unchanged. New authorization/capability paths are covered
by current unit, actual-transaction, delivery and native results. Owner Auto was
rerun because the DAW Share integration affects its scheduling boundary. Failed
fixture/setup/reproduction runs are diagnostics, never passing evidence.

## Device-only sharing and final navigation verification

Fast boundaries cover explicit first creation, absent source/group guards, one
slot/full-byte reservation, entitlement downgrade, conditional closure, expired
pending reconciliation and immutable-copy races. Tests are
`backend/app_api/tests/test_cloud_project_creation.py` and
`backend/app_api/tests/integration/test_cloud_creation_dynamodb.py`. Required
extracted rollback replay sets `CLOUD_CREATION_ROLLBACK_ARCHIVE` to a creation-aware
archive. Configure `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` and `RUN_CLOUD_UPLOAD_SDK_TESTS=1`;
skips are not passing integration evidence.

App tests extend `test/owner_cloud_publication_test.dart` and
`test/cloud_project_sharing_ui_test.dart`, with history behavior in
`test/project_recent_history_test.dart`. They cover retained creation journals,
status-only recovery, acknowledgement, edits during upload, account/binding guards,
no automatic publication, legacy navigation, corruption, narrow layouts and Recent
identity/recency. Run the affected suite with `flutter test --no-pub --concurrency=1`.
Set `CLOUD_SHARING_UI_SCREENSHOTS` to a test-owned output directory for production
font-loaded renders.

For the consolidated native milestone set
`DAW_DEVICE_SHARING_NATIVE_VERIFICATION=true` and invoke
`node tool/run_owner_cloud_native_verification.mjs`, using the temporary Node LTS,
Flutter and DynamoDB paths documented by the runner. It implies the existing sharing,
Editor/link/publication fixture capabilities and enables final navigation only in
the isolated build. Keep the Mac awake/unlocked/lid open and use a test-owned
`caffeinate -diu` assertion, releasing it afterward. Keep audio hardware unchanged.
No cloud source/group exists before the actual Prepare action, and no grants are
seeded. The existing family-card tap expands Original/Frozen rows; the harness must
wait and click Original, rather than treating expansion as editor navigation.

The journey verifies production first publication and lost-response recovery,
DAW Share, Recent/Browse/My Cloud, link-only and directly invited recipients,
Editor publication/delivery, in-place updates, independent copies, family retention,
Owner Auto timing and disable/restore/re-enable. Only completed reports with native
transport/callback/output, checksum/revision/quota/cache evidence and recursive
source comparisons count. Required backend checks run alongside sequential native
UI execution. The runner restores the ordinary disabled debug build in success
and failure cleanup. Local processing measurements do not prove audible listening,
third-party plugin installation, live IAM/Postmark, released clients or other-platform
runtime. Current execution/evidence is in
`/private/tmp/pro117-device-sharing-ndav3jv2`; final executed/reused counts, hashes and completed reports are in `checks.json`.


Final device-sharing execution: 1,061 unit/widget plus nine real Dart delivery
checks (1,070 unique); 392 focused backend; 134 actual DynamoDB Local plus two SDK;
20 Worker; two runner; 64 native lifecycle; three authentication UI. Additional
43 sharing UI and 27 family tests pass with overlap, and the independently extracted
app passes 179 retained-record checks. The wider backend passes 807/808 with only
the known Toss renewal failure. Analysis is 192 versus the inherited 193 (no new
findings); OpenAPI retains exactly eight inherited findings. SAM, Worker dry-run,
documentation and whitespace checks pass. Ordinary disabled macOS build restoration
exits zero, and all production entry switches remain off.

The completed native run has 18 steps/screenshots, six verified transfers and four
JUCE observations (0.534–0.557s advancement, 56–59 callbacks, nonzero peak near 0.0200
at unchanged 44,100Hz). It also exports real `.mixroom` and WAV output without changing
the recipient source and preserves a 130 BPM independent copy. `sanitized-native/
device-sharing/` contains exact recursive hashes/mtime/inventory comparisons.
Production renders cover 320/768/1280px Recent/Browse/Shared controls and explicit
preparation. Narrow tab reachability and rounded clipping are separately verified.

Diagnostic reruns corrected family-expansion waits and the fixture's seeded-ID
allowlist. The final offline case reproduced a production grouping defect: bundled
Owner family identity could hide a managed cache inside the device's Owner family.
`projectFamilyId` now excludes managed caches; Original/Frozen local behavior and
recipient standalone reopening pass. An inherited source-contract assertion was
updated to distinguish the required permission warning from ordinary empty-history
behavior. Failed diagnostic runs are not counted as passing evidence.

Seven unchanged app boundaries, nine AST-compared Editor method regions and all
83 tracked proxy files match prior protected evidence. Reuse prior native/proxy
checks only within those recorded scopes; current publication, cache, navigation,
family and Owner Auto checks execute here. Evidence scripts include
`run-app-host.py`, `run-backend-host.py`, `run-worker.py`, `run-native.py`,
`run-protected-app-replay.py`, `run-analysis.py` and `validate-docs.py`.

## Shared-family verification

Use the existing isolated runner with
`DAW_FAMILY_SHARING_NATIVE_VERIFICATION=true` and the pinned Flutter/Node/Python
toolchains. This selects whole-family preparation, per-member authenticated
downloads, Editor Frozen creation/rename/manual and full Auto intervals, and Owner
member/group deletion. It starts its own DynamoDB/backend/Worker fixtures and
restores the ordinary disabled macOS build in cleanup. Keep the desktop awake
and unlocked; a test-owned `caffeinate -diu` assertion is released afterward.
Never change audio hardware, mock JUCE or seed grants in the native journey.

```sh
DAW_FAMILY_SHARING_NATIVE_VERIFICATION=true node tool/run_owner_cloud_native_verification.mjs
flutter test --no-pub test/cloud_project_family_preparation_test.dart
flutter test --no-pub test/editor_cloud_download_journey_test.dart
```

The real Dart family case uses production candidate creation, publication, Worker
verification, registry import and surviving-member resolution. It compares the
Editor source before/after candidate creation and delivers the accepted Frozen
revision to Owner/Viewer. Backend family cases run against actual transactions,
including sibling/same-target contention, preparation gating, deletion accounting,
uncertain responses, session loss and independently extracted rollback code.
Required integrations must execute; skipped tests are not passing evidence.

Native reports must complete, measure at least 250ms transport advancement,
increased callbacks and nonzero output, and compare recursive source inventory,
bytes and mtimes. Cloud replacement/provenance acknowledgement is recorded as an
expected change separately. Inspect desktop screenshots and phone/tablet renders
of member rows, partial preparation, rename, deletion and error states. Evidence
is in `/private/tmp/pro117-family-sharing-vy1smrdv`; failed harness attempts are
retained as diagnostics and excluded from completion counts. Local fixtures do
not prove audible listening, installed third-party plugins, live providers/IAM/
Postmark, other-platform runtime or released-client compatibility.

Final local evidence (2026-10-13): **1,093 unique app checks** (1,082 unit/widget
and 11 real Dart/Worker/DynamoDB cases), **406 focused backend**, **158 actual
DynamoDB Local**, **two SDK**, **21 Worker**, **two runner**, **64 native lifecycle**
and **three authentication UI** checks pass without integration skips. The
independently extracted protected app passes 188 retained-record checks plus two
group/member denial checks (190 distinct checks). Targeted UI/progress and denial
suites overlap the broad baseline and are not added twice. Wider App API is
821/822; the sole failure is the unchanged Toss same-plan renewal checkout test.
Affected analysis retains exactly 192 inherited findings, and OpenAPI retains
the same eight inherited findings. SAM, Worker dry-run, docs and whitespace pass.

The completed native report has 25 steps/screenshots, five verified downloads and
seven JUCE observations: 0.534–0.569s transport advancement, 58–61 added callbacks,
nonzero output near 0.0200 at unchanged 44,100Hz. Both full Auto intervals execute.
Recursive Viewer listening/export and retained-draft copy comparisons match exact
contents, inventory and mtimes. Group deletion is asserted against every retained
Editor member; a member-only denial preserves sibling access. The independent
132 BPM copy reopens editable. The ordinary disabled build restores with exit zero.

The sanitized report is `sanitized-native/family-sharing/report.json` beneath the
evidence root; `checks.json`, `native-summary.json`, `final-source-hashes.json` and
`reused-source-hashes.json` record counts, scopes and hashes. Current production
renders cover 320/768/1280px, including retained member progress/Retry. Existing
Figma glass/card/menu assets are reused. Failed and superseded diagnostic runs are
excluded from completion evidence. The final fixes include kind forwarding,
plugin-free candidate handling, Frozen invitation receipt scope, staged Owner
asset baselines and group-wide retained deletion. No exception suppression or
mock native audio is used. Unchanged proxy evidence reuses 83 matching files/416
checks; only seven unchanged Editor method regions qualify for reuse. Current
access-reduction, family, import, publication and lifecycle behavior is tested here.

## Sharing corrections and released-client checks (2026-10-13)

Use the focused correction command and reconstruction command in
[compatibility evidence](cloud_project_compatibility.md). Execute affected
policy/search/URL/persistence/freshness/refresh/banner tests, actual legacy DynamoDB
transactions and real delivery cases. Record source reconstruction separately from
released-binary execution; unavailable artifacts/routing/devices are explicit gates.

The short native correction mode uses real Frozen publication/authorization,
permission reduction around a winning receipt, private work, playback and independent
copy/reopen. It does not repeat unchanged Auto timers. Require a completed report
and successful disabled-build restoration, visually inspect the captured desktop
state and phone/tablet production renders, and retain failures as diagnostics.
All exact counts, checksums, commands and reused-source comparisons are in
`/private/tmp/pro117-corrections-tpq06pct/checks.json`. No unrelated UI exercises.

## Branch UI audit (2026-10-13)

The [complete UI review](evidence/pro117_ui_complete_20261013/review.json) is the
current surface inventory and source/configuration evidence. The older 193-check,
350-render review remains historical. Run the affected sharing, access, link,
Projects/family, banner and read-only effects suites; capture optional production
renders using their operation-owned environment paths. Verify ordinary and 160%
text, keyboard-safe scrolling, all roles, errors, confirmations and recovery.
Managed On Device cards must show Shared Cloud and downloaded-device information;
only Recent may derive recipient opening time from local history. Listing and
card labels never establish DAW access or acknowledge a publication.

Use the existing isolated runner: `DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=true`
for the full affected sharing UI journey; `DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION=true`
adds process restart and committed recovery. Synthetic gestures reserve pointer
IDs distinct from the native mouse's pointer 0. Do not suppress Flutter assertions
or attach an accessibility inspector during integration tests; inspect captured
screenshots after completion. Diagnostic/incomplete runs are excluded from passes.
The runner restores the ordinary disabled build and releases its own keep-awake.

Scope analysis retains 192 inherited findings with no additions. Backend/protocol,
accounting and Auto scheduling are unchanged by these UI corrections; reuse their
matching evidence. Render coverage does not establish mobile runtime, released-client,
installed-plugin, live-provider or audible-listening validation. Keep switches off.

## Frozen recovery and exact family-link reopening — 2026-10-13

Run `test/cloud_owner_upload_status_test.dart`, `test/cloud_project_family_preparation_test.dart` and `test/cloud_project_link_sharing_test.dart` first. They cover safe Frozen receipt round trips, incomplete committed-receipt repair, no second upload, pending Retry with current write gates, current Viewer import, unavailable/inconsistent status retention and exact sibling capabilities. The focused backend uses `test_cloud_project_*.py`; actual Local execution adds the family exact-member/protected-reader replay. Set `CLOUD_FROZEN_RECOVERY_ROLLBACK_ARCHIVE` to the corrected archived backend; keep existing version-pinned rollback archives unchanged.

Use `DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION=true` with the existing explicit runner toolchains for one focused journey. It includes a real process restart and Owner/Editor Frozen acknowledgement failures, actual Retry, current Viewer authorization, link-only Frozen listening, device removal/Recent, restriction/reset and direct precedence. Completed reports and >=250 ms / callback / nonzero-output measurements are required. Save full source inventories, hashes and mtimes. Retry must not save/render the source; normal source work remains open if dirty.

[Correction evidence](evidence/pro117_frozen_recovery_20261013/checks.json) records 361 affected app checks plus one pending-Retry regression, three responsive renders, 342 focused backend, 67 actual DynamoDB and two SDK checks, and 200 protected-source replays (overlap). Wider backend: 824/825, with the known Toss billing failure. Analysis retains 192 findings; OpenAPI eight, no additions. Reuse unchanged Auto/native/proxy evidence. Failed or incomplete diagnostics are never counted as completed native journeys. The ordinary disabled artifact is restored, with no deployment or real sending.

## Glass action consistency review (2026-10-14)

For cloud UI presentation changes, run the six affected suites listed in
[UI consistency evidence](evidence/pro117_ui_consistency_20261014/review.json).
Use operation-owned `CLOUD_UI_REVIEW_ARTIFACTS`,
`CLOUD_DIRECT_ACCESS_UI_SCREENSHOTS`, `CLOUD_LINK_UI_SCREENSHOTS`,
`CLOUD_ACCESS_UI_SCREENSHOTS`, `CLOUD_SHARING_UI_SCREENSHOTS` and
`CLOUD_PUBLICATION_VISUAL_ARTIFACTS` directories to capture production widgets.
Inspect normal and 160% text, constrained landscape height and keyboard insets;
composite transparent PNGs on the app background before making contact sheets.
Verify glass action hierarchy, white labels/spinners, neutral Cancel, destructive
red, readable noninteractive Pending/approved states and confirmation visibility.

The long People and Requests regressions select an early row from 25 candidates
and require the confirmation to become visible without manually scrolling it into
view. They verify selecting a decision makes no API mutation. Cloud deletion
checks assert red glass confirmation and cancellation without DELETE. Existing
session/cancellation/retry tests remain in the affected suites. Reuse matching
unchanged audio/backend evidence; no unrelated tempo input or full Auto timer
exercise is needed for button styling. Record actual macOS inspection separately
from widget renders and leave the current real-account app at Projects.

## Focused Share readiness check — 2026-10-14

`DAW_EDITOR_TIMER_NATIVE_VERIFICATION=true` narrows the existing macOS runner to
clean startup, one real Editor Auto interval, accepted Owner/Viewer
delivery and unchanged Owner Share opening. It does not repeat unrelated dialogs
or the full failure/Auto matrix. All elapsed-time, JUCE, revision and no-extra-upload assertions remain active. Require a completed
report and successful restoration. Incomplete runs are failures, including
accessibility assertions and frame stalls. Do not attach accessibility automation
during the run. Keep the desktop foreground/awake; if foregrounding fails, obtain
manual assistance rather than drive project controls concurrently.

`OWNER_NATIVE_RESTORE_DEFINES` optionally selects a private existing configuration
file for the ordinary `lib/main.dart` restoration. Omission preserves the disabled
build default. Keep the file outside repository evidence. No real account secrets
belong in reports. The runner's two synthetic-CLI failure checks remain required
after changes to completion/restoration handling.

[Share readiness evidence](evidence/pro117_share_readiness_20261014/review.json)
separates completed checks, invalid native attempts, provider acceptance and inbox
verification. Live email testing must name an approved inbox. Review retained
events before activating general delivery; never repoint historical event
destinations. The controlled adapter test changes no grant or pending event and
does not establish the invitation-outbox/authenticated-opening journey.


The readiness correction's fast regression set is Owner publication, Editor
publication, Editor Auto scheduling, Editor drafts, DAW access, Viewer effects
inspection and editor startup guards (190 checks total). Simulated time tests
scheduling without waiting through full intervals. Transport regressions use the
real downloader cancellation path after a completed receipt. The timer mode
skips the redundant second clean reopening interval and injects a post-commit
manifest availability failure. Current incomplete native attempts are retained
as failures; do not blindly rerun or count their partial reports as completion.


## Completed focused save/reopen check — 2026-10-14

The existing `DAW_EDITOR_TIMER_NATIVE_VERIFICATION=true` mode now includes an
optional missing-render MIDI fixture. Require the saved filename through actual
DAW loading, a clean registry baseline after On Device reopening, unchanged cache
identity/base, and no extra upload on clean Back. It retains the one real Auto
interval, post-commit authorization failure, Owner/Viewer delivery and unchanged
Owner Share checks. `waitFor` bounds individual native frame waits at 20 seconds
with the scenario reason; no test assertion is disabled. Do not attach a UI
inspector concurrently. The complete current run took 2:44 plus one build/restore
cycle. [Results](evidence/pro117_save_reopen_20261014/checks.json).

The 53-check draft suite runs quickly before native execution. The previous 190
affected checks are reused only with matching production source hashes (52
overlap, one new test). Keep counts distinct. Missing/completed reports and
process status must agree; preserve previous failed evidence. A prior shutdown
abort does not prove a save defect and does not justify rewriting unrelated
ONNX shutdown code.


## Automatic project-email acceptance — 2026-10-14

The focused native acceptance completed and the normal real-account debug build
was restored. The existing dedicated project-email Lambda delivery flag is now
true and `mixroom-cloud-project-email-prod` is enabled with `rate(1 minute)`;
source/SAM defaults remain false. No new email package was deployed in this pass.
Deployed package SHA-256: `2Wx47QoCHeb2vs9LxGGyxVcMCt4uoAi78j/fyqx8uBU=`.
Reserved concurrency is one; the existing exact EventBridge target/invocation
permission and narrow event/cursor-write role were checked.

Real scheduled cycles completed bounded sweeps with zero errors/throttling. Three
still-valid backlog events were accepted, two superseded events skipped, and old
accepted data remained unchanged. The controlled approval was accepted as
MessageID `489c91d1-3109-4933-bd7f-06261e0a7f0c` and observed in the approved work
inbox with the correct authenticated group destination. Provider tag searches
show one submission for each accepted event. The remaining request-to-Owner
check passed at 19:52 KST: the second synthetic account authenticated normally,
resolved the existing Restricted link and requested access. The scheduled sender
recorded MessageID `fbb6740c-f808-46bc-bed8-220fb2c28b91` on attempt one, and the
correct request email arrived in the approved work inbox. The actual Owner Review
Requests panel showed that pending request. The app session remained unchanged;
no sender was manually invoked. All nine event types also passed the production
scheduled-handler path with actual DynamoDB and the HTTP provider fixture. These
fixture results are not live inbox evidence for every event type or locale.

To roll back sending, disable the existing EventBridge rule **first**, then set
`CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED=false` on the dedicated Lambda. Preserve
all other environment values and use the current Lambda RevisionId. Retain grants,
requests, events, leases, accepted MessageIDs and receipts. Do not delete backlog,
reset accepted records or revive terminal failures. Future infrastructure changes
must explicitly preserve the selected runtime activation. Rare duplicate messages
remain possible after uncertain external acceptance.

See [executed and reused evidence](evidence/pro117_focused_acceptance_20261014/checks.json).
Mobile runtime, exact released-client compatibility and peer review remain separate.


## Focused A01–A18/R01 correction verification — 2026-10-14

Run affected publication/cache/draft/family/library/policy/UI tests, then actual
family/Owner/Editor DynamoDB transactions and real Dart/Worker delivery. Retained
rollback tests require explicit compatible backend archives; a skip is not passing
evidence. Use `CLOUD_SHARING_UI_SCREENSHOTS` for production library/recovery renders.
Wait for filesystem loading and settled dialog animations rather than advancing
only a fake frame clock or capturing a transition.

`DAW_AUDIT_CORRECTIONS_NATIVE_VERIFICATION=true` selects the consolidated isolated
runner journey. Configure `OWNER_NATIVE_FLUTTER`, `DOWNLOAD_TEST_PYTHON` and
`OWNER_NATIVE_DYNAMODB_HOME`; `OWNER_NATIVE_RESTORE_DEFINES` points to an operation-
owned private configuration for restoring the normal real-account build. Never
print its contents. The journey uses real transactions, authorization, downloads,
JUCE audio and a real process restart. A complete native report, >=250ms advancement,
increased callbacks/nonzero output, source comparisons and successful restoration
are required. Failed attempts remain diagnostic evidence only.

Run `node --test tool/test/native_verification_runner_test.mjs` with the DynamoDB
and Python environment above for incomplete/missing report, exception and handled-
signal cleanup checks. These fake-CLI runner tests prove cleanup behavior, not native
audio. Reuse unchanged full Auto timer, SDK/Worker and unrelated native evidence
only with matching source/configuration scope. Record all execution and known
inherited findings separately in the correction evidence.


Final correction execution: 406 affected unit/widget cases plus 11 actual delivery
cases; 346 focused backend, 68 real transaction, 213 protected-reader replay, four
runner cleanup and eight infrastructure cases. Native acceptance completes with
25 post-restart steps and real audio; normal real-account restoration exits zero.
Earlier incomplete attempts and fixture/tool setup failures are retained outside
the repository and excluded from completion counts. Inherited findings remain
Toss 1/835, analysis 193 and OpenAPI eight; no additions. See the final audit and
sanitized evidence for exact scope, hashes, source comparisons and reuse.

### Sharing localization checks (2026-10-14)

Run `flutter test --no-pub test/cloud_project_localization_test.dart
 test/locale_rebuild_test.dart test/cloud_project_sharing_ui_test.dart
 test/shared_project_access_banner_test.dart test/shared_project_notice_layout_test.dart
 test/project_opening_notice_test.dart test/daw_viewer_effect_inspection_test.dart`
(on one shell line). The focused run passes 111 checks. Resource checks enforce
all supported locales and placeholder parity; tests cover locale rebuilds,
localized navigation/source menus, dynamic messages and untouched user names.

`CLOUD_UI_REVIEW_ARTIFACTS=/tmp/cloud-l10n flutter test --no-pub
 test/cloud_project_ui_layout_test.dart` exercises 12 language/viewport cases
(en/ko/ja; 320×568, 640×360, 768×1024, 1280×800; text scale 1.6).
`CLOUD_UI_REVIEW_LOCALE=ja` optionally restricts captures to four Japanese cases.
On macOS this capture mode uses the installed Japanese fallback face in the
isolated widget engine: ordinary widget tests do not load platform CJK fallback.
This is layout evidence, not mobile runtime or actual-app Japanese-font evidence.

With owned DynamoDB Local running, set `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` and run
`python -m unittest discover -s backend/app_api/tests/integration
 -p test_cloud_email_schedule_dynamodb.py -v`. Its 36 cases run every event variant
through the production scheduled handler and loopback provider in all three
languages, including accepted-event replay, disable, retry and suppression.
No real emails are sent. The focused `test_cloud_project_*.py` suite passes 348
checks. Localization evidence is in
`docs/engineering/evidence/pro117_localization_20261014/`.

## Corrected runtime deployment checks — 2026-10-15

Test the exact extracted Lambda candidate, not only repository source. This pass
ran 348 focused tests; the wider 837-case App API run had 836 passes and the known
Toss same-plan legacy-renewal 404 failure. Actual DynamoDB Local coverage passed
80 distinct cases across family/link/Owner-upload/scheduled-email suites (79 in
the aggregate, then the one rollback case rerun with its missing archive variable).
Two old-source bridge cases, four actual previous-live retained-record replays and
ten infrastructure/profile checks passed. These counts overlap previous suites;
do not add them into an invented unique regression total.

The candidate transformed template and deployed baseline each emit the same four
inherited W2001 unused-parameter warnings, with no new validation findings. Existing
OpenAPI/analysis findings are unchanged; this pass changed no Dart runtime or Auto
scheduling. Reuse scoped native/Worker/SDK evidence instead of unrelated UI reruns.

Build the real-account app with the checked-in profile documented in
[build/release](build_release_process.md#explicit-sharing-enabled-build-profile-2026-10-15).
Run the small profile checks with
`python3 -m unittest discover -s tool/test -p cloud_rollout_contract_test.py -v`.
For extracted-package tests use that extraction's `backend/app_api/tests` directory;
real transaction suites require a disposable DynamoDB Local endpoint and matching
protected rollback archives. Repeatable commands and artifact hashes are in
[October 15 deployment evidence](evidence/pro117_gap_closure_20261015/README.md).

Post-deploy checks: six code hashes/ACTIVE status, actual narrow IAM/key configuration,
13 public/no-auth HTTP checks and five scheduled invocations with zero errors or
throttles. They fetch no project object, create no account/grant/event, and do not
substitute operator sends for scheduled email verification. A fresh localized live
inbox message or authenticated live link journey was not claimed by this pass.

## Sharing safety correction scope — 2026-10-15

Use the [focused evidence and suite list](evidence/pro117_sharing_safety_review_20261015/README.md) for replacement-intent recovery, Owner acknowledgement after Back, account-switch listing cancellation, unsupported destinations and Frozen labels. Run sequential app checks when shared fixture timing is unstable; keep failures and rerun whole affected suites without loosening assertions. This pass changes Owner preparation/exit, so native Auto/exit evidence must be refreshed after installing the corrected build. Existing unrelated native/proxy evidence is reused only for unchanged boundaries.

## Workflow acceptance and native isolation — 2026-10-15

Use the [28-workflow matrix](evidence/pro117_workflow_audit_20261015/workflow-matrix.md) to distinguish source/behavioral, actual transaction, native and physical-device evidence. The accepted Owner native run uses current family-card selectors, bounded root mounts and the existing process-specific foreground activation; it keeps the original frame policy. Do not run accessibility inspection concurrently: an OS-created semantics handle can invalidate Flutter cleanup. Inspect the saved screenshots afterward. Never suppress the cleanup invariant or count a completed report with a failing process as a pass. Missing exact rollback artifacts remain reported gaps, not silent skips.

Workflow-audit UI follow-up W02: Recent retains loading until its first authoritative history read, with account-change/error handling; regression and affected Projects suites are recorded in the current workflow evidence. This changes no stored format or publication/lifecycle behavior. Fresh affected analysis retains 193 inherited findings and adds none. The current normal Mac build includes this follow-up; the iPad has not been updated in this pass.

## iPad sandbox relocation follow-up — 2026-10-15

When validating iOS updates, retain populated Recent/cache/upload/private-recovery records across installation. Verify changed sandbox UUIDs preserve exact relative binding and restrictive access; traversal/mismatched identity still fails closed. The current focused command runs project_library_paths_test, project_recent_history_test, shared_cloud_cache_test, editor_cloud_draft_test, owner_cloud_publication_test, editor_cloud_publication_test and cloud_project_family_preparation_test (194 passed).

For simulator updates, also reject paths from another simulator device/user and
physical/simulator crossing. The [latest focused acceptance](evidence/pro117_acceptance_closeout_20261015/README.md)
records 33 app checks, a fresh connected Mac journey and actual iPhone Share/keyboard
inspection. Its simulator audio failure is a blocker, not successful mobile DAW proof.

## Projects header layout regression — 2026-10-15

At phone widths, assert all navigation labels are visible and hit-testable in every selected state without calling ensureVisible first. Route tests that scroll tabs into view do not establish simultaneous visibility. Cover localization, enlarged text and search line height using production widget renders; separately record simulator/physical execution. [Current header evidence](evidence/pro117_mobile_header_20261015/README.md).


## Share entry correction (2026-10-15)

For a published Owner group, Share must open without another Upload latest changes
prompt, including when the device content differs, a save is pending, or the
project-write lock is held. Assert no upload is initiated by that entry. The DAW
shows the Share loading surface before exact authenticated resolution; cancel,
Back, session replacement and disabled entry must prevent late continuation.

For an unprepared project, choose Share once. It starts existing first/family
preparation, then enters invitations on the same dialog after verified local
acknowledgement. Failure shows Retry and keeps durable evidence. Do not expect or
click an initial Prepare button in native sharing journeys. Arm failure controls
before choosing Share; Retry still uses the existing preparation action.

Affected fast checks: `flutter test test/cloud_project_sharing_ui_test.dart
test/owner_cloud_publication_test.dart test/cloud_project_family_preparation_test.dart
test/cloud_project_localization_test.dart`. Updated native journeys use ordinary
Sync Now/Auto for later saves instead of treating Share as an upload command.
Native execution remains separate from widget layout captures and harness analysis.


## Sharing QA screenshot corrections (2026-10-15)

Use affected suites for preparation/publication, Viewer FX, library pagination,
compatibility and localization. Viewer row FX must report height in read-only
mode; desktop/tablet selection delegates to the existing parent inspector, while
inline layouts remain scrollable and neither path opens native plugin editors or
mutates parameters. Verify late async work remains protected by existing policy.

Pagination cases include final navigation at phone/tablet/desktop widths, delayed
responses, sparse pages, duplicate cursors, availability failure and a simulated
20-second timeout. Preserve loaded groups and the current cursor for Retry. A
storage card must not contain pagination controls. Glass clipping/bands require
actual reproduction; normal clipping at a scrolled viewport edge is not evidence
of a wrong tile height. Layout captures do not establish native GPU correctness.

The exact deployed missing-member-kind guard can be reproduced without production
writes by substituting the approved downloaded session implementation in the
existing legacy-Original public-boundary test. That expected 403 reproduction is
separate from passing corrected-branch tests. Six real DynamoDB Local cases cover
legacy preparation, receipts while disabled, session revocation, same-base races
and accounting invalidation. Do not deploy or count live success from local tests.

The later [focused closeout](evidence/pro117_qa_closeout_20261015/README.md) records
the completed native run and separately executed minimal deployment/live checks.
For `DAW_QA_CORRECTIONS_NATIVE_VERIFICATION`, enable the fixture's existing
exact-destination/link configuration as well as the app entry gates. Treat a
visible unavailable response as a failed check immediately. Wait for asynchronous
FX parameters to appear rather than relying on a fixed sleep. Retain failed
attempts separately; require completed native and successful restoration reports.

### One-member cloud-card regression (2026-10-16)

The focused family/library UI run covers one-card Original/Frozen presentation,
Owner ordinary-local presence, unchanged accepted-baseline semantics, recipient
roles, inherited parent identity, menu conflict protection and deletion confirmation.
Run the four suites listed in [card evidence](evidence/pro117_family_card_20261016/README.md).
156 distinct checks pass including 16 new regressions; subset reruns overlap.
Renders are not fresh native runtime evidence. The enlarged-text regression also checks intact English navigation words through
the existing accessible fallback; normal-size/CJK navigation remains covered.

## Browse default — 2026-10-16

Browse-default checks assert the selected tab and PageView start at Browse /
On Device across 320/768/1280 widths with cloud on/off. Explicit Recent selection,
swiping, Shared with Me, legacy/demo-only behavior, pending/corrupt history and
recipient states remain covered: 34 focused checks pass, including six new cases.
See [startup evidence](evidence/pro117_browse_default_20261016/README.md).


## Comments backend create/read foundation — 2026-10-16

Run `backend/app_api/tests/test_project_comments.py` for the bounded operation and
handler contract. In a fresh real-boto3 interpreter, run
`backend/app_api/tests/integration/test_project_comments_dynamodb.py` against a
loopback `CLOUD_UPLOAD_DYNAMODB_ENDPOINT`. Cases cover all three access scopes,
View posting, canonical identity, deterministic concurrent HEAD/retry races,
lost acknowledgements, access/session/expiry/link changes, complete snapshot
pages, unique message IDs, privacy, capacity and immutable factual context.
Keep snapshots and permissions separate from source-write authority.

Run `tool/test/project_comments_backend_contract_test.py` with the existing
rollout contracts and SAM lint. The fixture's actual HTTP snapshot also parses
through the unchanged Dart portable model. The affected existing Editor/link/
direct-access/download DynamoDB suites pass, including protected replays. Full
backend unit discovery retains one existing billing checkout failure, reproduced
in a pre-comments source copy; do not mark that full run green or change billing
in this increment. See [commands and results](evidence/pro11_backend_create_read_20261016/README.md).
No app/UI/native runtime is changed or claimed by this backend-only run.

The [focused create/read review](evidence/pro11_backend_review_20261016/README.md)
adds matching anchor/context and language rejection checks, portable tombstone
projection checks and actual byte-limited DynamoDB pagination. The comment unit
suite now has 15 passing cases and the real-DynamoDB suite has 28. An unchanged
Dart model accepts the returned timeline/MIDI/tombstone fixtures and rejects
the reproduced pre-fix shapes. Full backend discovery has 865 passes and the
same existing billing failure; the affected 37 sharing/download and 19
infrastructure cases pass.

The [replies/resolve acceptance](evidence/pro11_replies_resolve_20261016/README.md)
runs both comments DynamoDB modules: 47 passing cases, including 19 new thread
cases. The focused unit suite has 17 passes; 19 infrastructure contracts and 37
affected sharing/download DynamoDB cases pass. Full backend discovery has 867
passes and the same known billing failure. Tests cover reversed UUID/client-time
ordering, byte/message capacity, duplicate/lost acknowledgements, competing
resolvers, reply/status races, both-member authorization, link reset and current
workspace/account/session/source conditions. Actual paginated reply snapshots
parse through the unchanged Dart model. No app/UI/native runtime is claimed.

The [follow-up thread review](evidence/pro11_replies_review_20261016/README.md)
adds two boundary regressions: Editor-to-Viewer downgrade during a transaction
and a resolve/reopen cycle during an in-flight reply. Both pass without changing
production code. The comments DynamoDB total is now 49 (28 foundation + 21 thread
cases); 17 unit, 19 infrastructure and 37 affected sharing/download cases also
pass, along with fresh portable Dart fixtures. The prior full-backend result is
recorded separately; this scoped review does not claim a new full-suite run.

## Concise sharing progress — 2026-10-16

Normal preparation/publication progress is a short localized title, indeterminate
bar, project-name subtext and Cancel. Internal phase changes must not add text or
change dialog height. Errors retain actionable copy, Retry and retained-publication
guidance; no uploading/recovery logic changes. The focused check covers en/ko/ja
at phone/tablet/desktop widths, enlarged text, prepared saves and source preservation.
See [verification](evidence/pro117_sharing_progress_20261016/README.md).

## Sample-folder AI reliability (PRO-166)

Use the repository-compatible Flutter SDK described in Local Setup. Focused checks:

```bash
flutter test --no-pub test/ai_library_scanner_test.dart test/sample_browser_roots_test.dart test/desktop_editor_prefs_test.dart test/ai_file_metadata_test.dart test/ai_v3_library_index_test.dart test/ai_v3_context_test.dart test/ai_v3_planner_service_test.dart test/assistant_action_flow_test.dart test/ai_v3_sample_replace_action_test.dart test/sample_browser_panel_reliability_test.dart test/sample_browser_drag_drop_test.dart
flutter test --no-pub -d macos integration_test/ai_library_reliability_test.dart
flutter test --no-pub -d <ios-simulator-id> integration_test/ai_library_reliability_test.dart
```

The native fixture isolates preferences/projects/directories and injects a fake
planner. It checks actual editor dispatch, healthy sample insertion/undo, source
loss before execution, complete/incomplete caching, same-path invalidation during
a scan, root removal during default preparation or renewal, path replacement,
shared-grant retention on removal, overlapping renewals, failed renewal, late responses
after account replacement/disposal, folder edits during pending startup restoration,
and persistence across editor reopening. It first checks real native
invalid-bookmark rejection; renewal responses are then
mocked deterministically. It does not establish real Files-provider picker grants.
On desktop it also uses the production scanner without an override: a temporary
folder still exists but OS enumeration fails after `chmod 000`. A healthy-sample
request must reach the planner and insert its clip. Repeat with an unreadable
descendant, exclude that entire root, then restore permissions and discover its
samples on the next request. Cleanup always restores permissions. Readable empty
libraries must remain cacheable and allow chat.

For device acceptance, add an external sample folder, relaunch with unavailable
access, submit chat and a healthy-sample request, then reselect the same folder
through the existing picker. Verify its samples return without duplicate roots
and survive relaunch. Removing access after context construction must retain safe
action failure/rollback. On desktop, also use an existing root and an unreadable
descendant with temporary permission denial, restoring permissions in cleanup.

The existing `client_context_ready` diagnostic includes
`library_unavailable_root_count`. Counts contain no paths, filenames or bookmark
tokens; a nonzero count must still allow `pipeline_dispatch`.

Validation on 2026-10-16: all 145 focused tests and the macOS editor scenario
passed. The same native fixture was also run with the original scanner copied
unchanged from `04d19c3` behind a return-type adapter. The existing unreadable root
caused `PathAccessException` during context preparation, zero planner calls, and
failure at the AI-dispatch assertion. Restoring the fixed scanner made the same
fixture pass, including healthy-sample insertion, unreadable descendants and
permission recovery. This comparison isolates the filesystem scanner boundary.
The final audit also reproduced a delayed startup restoration resurrecting a
removed root and dropping a newly added root. Merging only still-current
path/token references fixes that race; the macOS regression passes with concurrent
removal, addition and grant renewal. The isolated test account marks onboarding
seen so this regression runs without the first-run tutorial.
Real-device acceptance also passed on an iPad mini (5th generation), iPadOS 26.5.
Separate test apps isolated preferences/projects and exposed a generated sample
folder through Files. With an invalid saved bookmark and transient grants revoked
by a process restart, OS enumeration failed while AI dispatch and healthy-sample
insertion/undo succeeded; diagnostics reported one unavailable root. Reselecting
the same folder renewed its native grant, restored samples without a duplicate,
and survived both editor reopening and a fresh app process without the picker.
Access, scanning and preferences were real; the planner was a fake transport.
Only fixture setup changed during acceptance: activate access before testing
readability, and refresh the internal control sample's path when iOS relocates
the test app's data container on reinstall. The external folder stayed intact.
Both isolated test apps were removed afterward.

The iOS 18.6 simulator still returns native audio `input_open` before project
loading, including with microphone permission configured. Keep that startup
failure separate from the passing physical-device folder acceptance.

## Comment edit/delete acceptance — 2026-10-16

Run all three real-SDK DynamoDB suites: `test_project_comments_dynamodb`,
`test_project_comment_threads_dynamodb` and `test_project_comment_changes_dynamodb`.
The 76 cases include 27 edit/delete cases covering verified authors vs historical
attribution, active workspace moderation, Viewer/link access, grant/link/role
revocation at commit, actual Frozen-member access, competing edits, independent
edits/replies, last-message deletion vs new replies, paginated empty detection,
thread-version conflicts, lost responses, old receipts, profile redaction and
deletion at the byte/entity caps. Fresh synthetic edited/deleted snapshots parse
through the unchanged Dart model. No UI/native run is implied by backend checks.

Focused unit and infrastructure suites have 19 passes each; 37 existing affected
sharing/download DynamoDB cases, including protected replays, also pass. Full
backend discovery has 870 cases: 869 pass and the previously reproduced billing
checkout test still fails. Keep that failure distinct from comments acceptance.
Commands, logs, fixture JSON, source hashes and scoped checks are in
[the acceptance record](evidence/pro11_edit_delete_20261016/README.md).

The [edit/delete follow-up review](evidence/pro11_edit_delete_review_20261016/README.md)
adds two transaction regressions without changing production: edit vs delete of
the same message in both commit orders, and receipt recovery when a message is
deleted just after its body was read while the parent remains live. Current
versions/tombstones prevail, with no stale text or lost update. All 78 comments
DynamoDB cases (28 foundation + 21 thread + 29 change cases), 37 affected sharing
cases, 19 focused units and 19 infrastructure contracts pass, as do fresh portable
snapshots. Full backend discovery was not repeated because production is unchanged;
the prior acceptance records its 870-case result and existing billing failure.

## Historical comment imports — 2026-10-16

Run `test_project_comment_imports_dynamodb` with the three existing comments suites
in a fresh real-SDK process. All 99 comments cases pass: 28 foundation, 21 thread,
29 edit/delete and 21 import cases. The import cases cover actual project owners
vs Viewer/Editor/link/workspace moderation, ownership/session/account/membership
changes at commit, source/Frozen-member binding, historical resolved and deleted
states, duplicate/lost delivery, ID collisions and tombstones, capacity, cursor
invalidation, preserved Unicode/facts/attribution and normal verified replies.

Focused units have 22 passes; infrastructure/rollout contracts have 20. The 37
affected sharing/download DynamoDB cases, including protected rollback readers,
also pass. Full backend discovery has 873 cases: 872 pass and the same previously
reproduced billing checkout failure remains. Actual imported open/resolved/
placeholder/deleted snapshots parse through the unchanged Dart model. Commands,
source/artifact hashes and limitations are in [acceptance](evidence/pro11_imports_20261016/README.md).

The [historical import follow-up review](evidence/pro11_import_review_20261016/README.md)
adds two regressions without production changes: a server deletion (explicit thread
or final-message deletion) winning at imported-reply commit leaves no partial reply,
and a committed import with a lost response recovers after ownership changes when
current read access remains, while new imports are denied. All 101 comments cases
(23 import cases), 37 sharing/download cases, 22 focused units and 20 infrastructure
contracts pass, as do fresh portable snapshots. The full backend run was not
repeated; the prior acceptance retains its 873-case result and known billing failure.

### PRO-11 parent/account cleanup acceptance — 2026-10-16

`test_project_comment_lifecycle_dynamodb` exercises permanent personal deletion,
actual family/last-member deletion and organization purge, team uploader account
removal, grant/membership changes, retained archival, parent/account races,
terminal-head retries, bounded purge continuation, legacy source metadata,
interrupted cleanup and scan checkpoint overlap. Run it with the four prior
comments integration modules in a fresh real-SDK interpreter against loopback
DynamoDB Local. `test_project_comment_maintenance` checks the shared scheduled
entry point, disabled API flag and upload-maintenance failure isolation.
The infrastructure suite verifies the added narrow maintenance permissions.
Commands, protected sharing archives and final results are recorded in
[lifecycle acceptance](evidence/pro11_lifecycle_20261016/README.md). This backend
increment changes no UI and makes no new Figma/native acceptance claim.

PRO-11 lifecycle follow-up: three regressions first fail against the accepted
helper, then pass after focused corrections. A large valid discussion exercises
real DynamoDB byte-limited cleanup pages and continuation; actual private deletion
after abandoned sharing preparation still cleans up; a rebound pending project
is preserved without blocking other projects. One earlier preparation test is
corrected because an unbound unpublished placeholder is not a surviving family.
The real published Original/Frozen deletion case remains. See
[review evidence](evidence/pro11_lifecycle_review_20261016/README.md).

### PRO-11 cloud read acceptance — 2026-10-16

Run `test/project_comments_cloud_read_test.dart` with the existing comments,
timeline and cloud-opening regression suites. Cases cover binding scopes,
pagination/restarts, malformed/incomplete responses, stale/corrupt cache,
Original/Frozen view isolation, account cancellation and read-only actions.
`integration_test/project_comments_cloud_read_macos_test.dart` runs the real macOS
editor/JUCE with an isolated HTTP server serving a synthetic snapshot exported
from the real backend/DynamoDB Local tests. It checks read display, Viewer tool,
reopen-only refresh, cached fallback, unchanged music/sidecar bytes and account
clearing. This is not a deployed multi-account/cloud end-to-end test. Commands,
results and screenshots: [acceptance](evidence/pro11_cloud_read_20261016/README.md).

PRO-11 outgoing root acceptance (2026-10-16): run
`test/project_comments_cloud_post_test.dart` with existing read/local/timeline/cloud
opening regressions. The focused cases cover durable-before-HTTP creation, lost
and malformed receipts, offline draft/queue reopening, personal/team/shared/link
routes, account cancellation, bounded retry/Retry-After, recovery, canonical member
isolation, timeout separation and version-aware own overlays. Native acceptance
uses `integration_test/project_comments_cloud_post_macos_test.dart` and the isolated
real-handler/DynamoDB bridge, plus existing read-only and local native workflows.
Commands, screenshots and boundaries are recorded in
[acceptance](evidence/pro11_cloud_post_20261016/README.md).

The [full comments checkpoint](evidence/pro11_full_checkpoint_20261016/README.md)
also exercises the surrounding publication, copy/bundle, cache, sharing and
download paths. Include legacy projects without comments: packaging must preserve
their music fingerprint so accepted Owner/Editor/Frozen publications become clean
and unchanged Auto skips another upload. A separate legacy export with comments
must retain its derived clip targets. Native root posting also restores damaged
read-cache and outgoing-journal fixtures through the actual help dialog; saved
posts remain visible and eligible pending sends resume without an incoming read.

PRO-11 cloud reply acceptance (2026-10-16): the same posting suite now covers
root/reply dependency ordering, frozen payloads after restart, sparse and lost
receipts, other-author and other-member threads, personal/team/shared Viewer
routes, denied/resolved/deleted parents, legacy-journal upgrade, old-cache reply
capabilities, account cancellation and per-thread drafts. Keep an unrelated main
draft while switching threads during reply persistence: posting a reply must not
mark all drafts saved. The regression reproduced a real draft-loss edge before
the correction.

Native posting acceptance exercises online lost reply receipts, offline root plus
reply, unsent reply restoration and existing recovery through the real editor/JUCE
and isolated backend/DynamoDB bridge. Wait for the existing project loading overlay
to disappear before checking native clip restoration; comments readiness alone
does not mean the music restore has finished. The final run passes all three native
workflows. Final client/backend results, startup-boundary attempt, screenshots and
retained Figma comparisons: [reply acceptance](evidence/pro11_cloud_replies_20261016/README.md).

PRO-11 bundle compatibility (2026-10-16): run
`test/project_comments_portability_test.dart` with bundle/persistence/copy/cache/
publication regressions. `tool/run_project_comments_bundle_compatibility_verification.py`
accepts `--flutter` and `--evidence`; it creates isolated source trees for
`34d9fd3d` and `6a22d97d`, demonstrates root-sidecar rejection, imports metadata-based
output, edits/saves/re-exports music, then verifies the current-reader return path.
No old production source is patched; installed dependencies are reused.
`test/project_comments_bundle_compatibility_test.dart` is opt-in to that runner.
The native local-comments journey additionally exports, imports and reopens the
file, checks discussion/source bytes, and verifies JUCE playback advancement and
callbacks. Backend integration checks legacy personal/workspace music writes
preserve canonical comments and shared legacy restrictions remain enforced.
Record exact reader provenance; these source contracts do not establish signed
released-app or physical-device execution. Results and commands:
[bundle acceptance](evidence/pro11_bundle_compat_20261016/README.md).

The [follow-up import review](evidence/pro11_bundle_compat_review_20261016/README.md)
adds regressions for `1e999`/`-1e999` and recursively nested annotations in both
metadata and earlier sidecars. Music must import and unreadable data must remain
intact. Do not assert a platform-specific nesting threshold: stacks differ.
A blocked destination comment-file write must still surface its filesystem
failure without modifying music. Keep recovery handling at the annotation-import
boundary; these cases require no schema or music-loader change.

PRO-11 cloud resolve/reopen (2026-10-16): run the existing cloud-write/read,
controller/UI and sharing/publication regressions. Focused cloud-write cases cover
offline root → replies → resolve ordering, frozen retries and lost status receipts,
sparse metadata receipts beside fetched replies, newer reopened/deleted states,
explicit conflict review, missing cached capability, destination write failure,
personal/team/Viewer/Editor routes and account switching. Status changes must keep
both composers and perform no incoming refresh or music write.

The native posting journey enables resolution explicitly and taps the existing
Resolve/Reopen controls as a shared Viewer. It recovers a lost resolve receipt,
reopens offline across editor reopening, resumes without another GET, and checks
unchanged music/source rows. Run it with the same isolated backend/DynamoDB bridge
as posting, alongside native shared-reading and signed-out local/playback journeys.
Inspect pending/resolved/offline/reopened captures. Commands and results:
[cloud status acceptance](evidence/pro11_cloud_resolve_20261016/README.md).

The [cloud status review](evidence/pro11_cloud_resolve_review_20261016/README.md)
adds competing team/shared resolve and reopen cases where the requested state is
already achieved, fresh deletion, acknowledged reply/draft retention, missing
targets, uncertain matching-state receipts and paused offline status ordering.
A definitive rejected intent may be retired by a newer authorized snapshot, but
must not generate a fabricated acknowledgement or clear unrelated work. Do not
treat missing/inaccessible entries as tombstones. Pausing a status action must
not let a later reply overtake it during retry.


PRO-11 cloud own-message editing/deletion (2026-10-16): run the cloud-write/read,
controller/UI and sharing/bundle/publication regressions. New acceptance covers
personal/team/shared Viewer/Editor edits and deletions, own versus imported/other
author eligibility, offline durable edits with separate drafts, immutable retries,
lost/malformed receipts, newer remote edits/deletions, explicit conflict review,
old capabilities and account changes. Test both coalescing/cancelling a creation
that has never dispatched and queuing deletion behind a potentially sent creation;
Retry must preserve dispatch history. A held project lock verifies that claims
send the latest coalesced payload. Deleting a posted root retains replies; deleting
the last message hides the thread. Failed local saves keep the actual edit dialog
and replacement input open.

The native shared-Viewer journey uses actual edit/delete dialogs and real backend
handlers/DynamoDB Local, recovers a lost edit receipt, reopens an edited reply
offline, deletes the root while retaining the reply, opens/cancels the existing
feedback composer from the desktop comments menu, and recovers final deletion.
Phone header glyph alignment/filtering/report callbacks are captured in widget
acceptance: the macOS desktop shell cannot be resized into a phone shell. Inspect
the native and phone captures; do not alter unrelated desktop layout for this test.
Exact commands, failed attempts, correction and final results are retained in
[cloud edit/delete acceptance](evidence/pro11_cloud_edit_delete_20261016/README.md).


PRO-11 cloud export/independent-copy acceptance (2026-10-16): run
`test/project_comments_cloud_portability_test.dart`, the existing local portability
and DAW-copy suites, then affected cloud sharing/cache/history/publication and
Frozen-contract regressions. Cover personal/workspace/shared Viewer/Editor,
durable pending roots/replies/edits, resolved/deleted history, missing bindings,
damaged caches/journals, account/session/source changes and cleanup after a late
failure. Independent discussion IDs/attribution, private-state exclusion and
source/journal byte retention must hold. A library snapshot must not fetch broader
member history or send pending work. Active-editor broader history must remain
readable without pinning on coincidentally matching copy geometry. Rendered-copy
clip locations stay unavailable absent an exact mapping. Re-run the unchanged
older-source readers because the shared serializer/exporter is exercised.

The native shared-Viewer journey exports/imports and makes an independent copy
from the actual editor's readable snapshot. Both reopen with all discussion and
audio loaded, independent identities and no private comment state. Materialization
performs zero GET/POST requests and changes neither original project bytes nor the
canonical journal. Inspect `native-cloud-bundle-imported.png` and
`native-cloud-independent-copy.png`; this increment changes no comment layout.
Commands, source versions, results and interrupted/compile attempts are retained
in [cloud portability acceptance](evidence/pro11_cloud_portability_20261016/README.md).
Restore the ordinary debug build and stop only the isolated native fixture servers.
Physical device, signed released-binary and deployed multi-account checks remain
release gates rather than claims made by these source/native-fixture tests.


PRO-11 owner historical client import acceptance (2026-10-16): run
`test/project_comments_cloud_import_test.dart` with cloud read/post, local comments,
portability, bundle/persistence, sharing/cache and Owner/Editor/Auto publication
regressions. Cover personal/workspace/shared owners; deny import based on mere
team moderation or shared access. Check local source markers versus downloaded
sidecars, fresh versus cached capability, root/reply ordering, one queued import,
stable legacy-ID mapping, lost receipts, restart/offline, cross-device replay,
source/account changes, newer canonical versions/tombstones, deleted/resolved
history, Unicode and audio/MIDI anchors. Malformed/unsupported/oversized annotations
must remain intact while the music opens. Independent copies get only newly
created eligibility state; exported discussion never contains private device data.

The native shared-Viewer journey also creates local owner history in the actual
editor, binds that working project to the fixture's verified cloud member, loses
an import receipt, reopens offline, resumes outgoing work and reopens the complete
canonical thread. Actual backend ownership/receipts run through DynamoDB Local.
Inspect the retained owner-history captures and verify source music/comments and
backend music records stay unchanged. Evidence and exact commands are in
[client import acceptance](evidence/pro11_cloud_import_20261016/README.md). Restore
the ordinary debug build and stop only this increment's fixture services afterward.

Also close an editor with only a prefix of historical discussion queued: library
copy/export must ask to reopen and leave the journal/network untouched, while the
active editor's snapshot contains the full history. Repeat library materialization
after import completion and verify all messages remain present without a refresh.


PRO-11 first-publication handoff acceptance (2026-10-16): extend the existing import
fixture with library/editor personal, workspace and shared handoff, concurrent
callbacks, comments written during bootstrap, offline retry/restart, current-author
drafts/conflicts, draft consumption and incomplete export guards. Run Owner receipt
recovery and legacy acknowledgement regressions; unavailable comments must leave
music publication successful. Preserve same-family preparation and ordinary cloud
posting/permissions. Native acceptance must perform actual initialize/PUT/complete/
status requests through the real local backend, hand off the same open controller,
retain both drafts, reopen and play the music. Do not substitute manual cloud JSON
assignment for the publication boundary. Record completion markers as well as exit
codes: an interrupted Flutter native test may exit zero without completing. Restore
the ordinary debug build and stop only the increment-owned loopback fixtures.
[Evidence and exact commands](evidence/pro11_publication_handoff_20261016/README.md).

PRO-11 publication bundle acceptance (2026-10-16): inspect the actual uploaded
metadata for Owner first publication, subsequent canonical publication and manual/
automatic Editor publication. Keep private drafts and stale downloaded sidecars
out of the payload. Verify readable pending work, complete local history before
bootstrap, unavailable/recovery/partial-history omission, empty editors, session
changes and immutable retry bytes. Preserve existing prepared audio, clip identity,
music fingerprints for stable source IDs, destination and permissions. Run affected
publication/bundle/copy/cache/persistence regressions and both unchanged older-source
readers. Native acceptance inspects real initialize/PUT/complete/status uploads:
first local discussion, canonical re-publication without incoming reads, and offline
first bootstrap; then reopen and advance actual playback. Finish with ordinary debug
build restoration and owned loopback cleanup.
[Evidence and exact commands](evidence/pro11_publication_bundles_20261016/README.md).


PRO-11 cache replacement acceptance (2026-10-16): run
`test/project_comments_cloud_replacement_test.dart` alongside comments, download/
cache, replacement/recovery, copy, publication and music-persistence suites. The
focused suite invokes real verified and legacy download/import helpers; pause
delivery and compare complete annotation/cache/journal bytes, including retry data
and private drafts. Cover re-download/concurrent opening, a held acknowledgement,
pre/post music commit interruptions, registry recovery, session/account/association
changes, dirty Editor recovery and Viewer downgrade/denial. Downloaded annotations
never seed or replace canonical history.

The existing native comments journey adds a checksum-validating production
download/cache replacement of an actually published project, offline reopen, both
composers, pending work, explicit retry without duplicate receipts and advancing
playback. Its local gateway fixtures music manifest/content only; publication and
comment requests continue through real handlers and isolated DynamoDB Local. Run
with the recorded isolated defines, require `All tests passed!`, restore the ordinary
debug build and stop owned loopbacks. No feature flag activation or deployment.
[Commands, results and boundaries](evidence/pro11_cloud_replacement_20261016/README.md).


PRO-11 Restore Copy acceptance (2026-10-16): run
`test/project_comments_version_restore_test.dart` and existing version, comments,
bundle/copy/cache/publication and music-persistence regressions. Verify current
threads/replies/resolution/tombstones and historical attribution in independent
restored copies, exact source/canonical bytes, pending work/private-draft exclusion,
legacy metadata/root bundles, deterministic legacy clip IDs, damaged/missing current
JSON recovery, malformed discussion guards and partial-copy cleanup on cancellation.
Cloud restoration reuses cached portable snapshot guards without HTTP/delivery.
The existing native journey now restores an actually published project with offline
pending work, opens/plays its independent copy, reopens the source with both drafts,
and explicitly delivers its pending operation once. Restore the ordinary debug build
and stop owned loopbacks; keep cloud comments default-off.
[Exact checks and fixture boundaries](evidence/pro11_version_restore_20261016/README.md).


PRO-11 same-family cloud Frozen acceptance (2026-10-17): run family preparation and
comment historical-import suites, plus affected comments/publication/download/cache/
bundle/copy/music-persistence regressions. New cases exercise actual Owner/Editor
Frozen creation from live and retained discussion, damaged working sidecars, source
attribution for unstaged history, portable identity retention, private-data exclusion,
unchanged canonical journal/drafts, and recoverable publication of local Frozen history.
The existing native journey now creates/publishes/downloads a Frozen member through
production helpers against real authenticated backend handlers and DynamoDB Local.
Verify the shared canonical discussion, no reseeding, source/member pin isolation,
offline member switching, member-specific retry exactly once, drafts and playback.
Run real family/import/access backend regressions; require native completion, restore
the ordinary debug build and stop owned loopback fixtures. Keep comments default-off.
[Exact commands, results and fixture boundaries](evidence/pro11_frozen_20261016/README.md).

PRO-11 split-anchor acceptance (2026-10-17): run the resolver, split action,
timeline, portability, serialization and persisted Undo suites with affected
comments/bundle/copy/version/cloud-publication regressions. Verify audio/MIDI
internal and final boundaries, repeated splits, comments posted on children,
overlapping trim extensions, source-tempo rescaling, independent duplication,
deleted/ambiguous targets, fractional MIDI history, bad optional metadata and
failed/partial right admission. The older-source host runner's new-project fixture
also includes optional music `commentSource` metadata; do not patch those readers.

Use the existing offline `integration_test/project_comments_macos_test.dart` with
`PRO11_SPLIT_ANCHORS_ONLY=true` and its local-only API/telemetry configuration for
real editor/JUCE split/move/duplicate/delete, save/reopen, persisted Undo/Redo,
Locate/rendered pins and playback. It uses a synthetic WAV plus the built-in synth,
not a cloud fixture. Wait for the actual debounced music save before simulating
restart through widget disposal, and reveal moved pins before asserting rendering.
Require both `All tests passed!` and `[ProjectCommentsSplitAcceptance]`, then restore
the normal debug build without test defines. No cloud flag activation is needed.
[Exact commands, results and limits](evidence/pro11_split_anchors_20261017/README.md).


PRO-11 moderation acceptance (2026-10-17): run comments controller, cloud-post,
cloud-read and UI suites plus affected sharing/publication/cache/bundle/persistence
regressions. Cover owner/workspace-admin versus ordinary member/Viewer/Editor,
imported attribution, root placeholders, moderated replies, explicit whole-thread
confirmation, pending-work gating, old capabilities, lost/malformed receipts,
offline restart, role loss, version review and account changes. Backend contract
unit tests install SDK stubs: run them in a separate interpreter from real
DynamoDB integration tests. The latter cover transactional authorization and
redaction through actual HTTP handlers.

Use the existing `integration_test/project_comments_cloud_post_macos_test.dart`
with `PRO11_MODERATION_ONLY=true` and its isolated loopback bridge/DynamoDB to
publish a local discussion, moderate imported history through the production UI,
recover a lost root-delete receipt, stage/restart/retry whole-thread deletion,
retain private drafts and advance JUCE playback. Restore the ordinary debug build
and stop owned fixtures afterward. Cloud comments remain default-off; released
binaries, physical devices and deployed multi-account flows remain release gates.
[Exact commands, evidence and limits](evidence/pro11_moderation_20261017/README.md).


PRO-11 assistance foundation acceptance (2026-10-17): run the new
request/service suites and existing comments/anchor/auth/AI regressions. Backend
checks include the handler/contract, native auth, usage/organization allowances,
prompt grants, provider adapters/runtime configuration and legacy/V3 routing.
Keep the six protected-resource checks intact. Test source edits/deletion,
account/session/opening changes, cancellation, UTF-8/limits, malformed/command
output, missing routes, failures and byte-for-byte preservation of project,
comment/journal data and composers.

Use `tool/test/comment_assistance_bridge.py` with DynamoDB Local and the opt-in
`test/project_comment_assistance_integration_test.dart` to exercise the real
handler and atomic accounting through Dart. It verifies personal/team/shared
callers, education allowance, quota denial, provider-output rejection and refund
without real provider calls. No UI/native/audio code changes in this increment;
waveform/temporary-view native acceptance belongs to the next UI increment.
[Exact commands and fixture boundaries](evidence/pro11_assistance_foundation_20261017/README.md).

The assistance foundation review also runs the actual Claude/Gemini adapters
against deterministic raw upstream responses, covering complete output versus
truncation, blocked/paused/tool outcomes and missing completion markers. Check
rejection before quota finalization and failure refunds. Existing shared adapters
remain unchanged. [Review evidence](evidence/pro11_assistance_review_20261017/README.md).


PRO-11 assistance UI (2026-10-17): run `project_comment_assistance_view_test.dart`
plus the existing context/service, comment UI, chat, keyboard, sharing and
persistence suites. Check exact root/reply targeting, shared/workspace access,
source/session/opening changes, disabled Comments, cancellation, explicit retry,
locale/large text and unchanged composers/files. The actual native harness is
`integration_test/project_comment_assistance_macos_test.dart`; use the local
assistance bridge/DynamoDB and restore the normal build. Record fixture boundaries
and distinguish existing editor/timeline diagnostics from new issues.
[Acceptance](evidence/pro11_assistance_ui_20261017/README.md).


PRO-11 private saved suggestions (2026-10-17): Saved-assistance coverage exercises bounded concurrent/idempotent persistence, immediate reopen during first save, account/session isolation, primary/recovery/unsupported/oversized inputs and UI explicit-regeneration behavior. The replacement suite now seeds actual saved AI output before production download/update/recovery helpers, and copy/version coverage verifies exclusion from real bundles/copies. The native journey generates through the local handler, reopens offline, changes the source, explicitly regenerates, and restores in a separately launched app process with zero AI requests. Fixtures use synthetic auth/OpenAI output, actual handler/accounting and JUCE; this is not live-provider acceptance.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): Focused session/view/V3 tests cover mandatory
preview for auto/confirm plans, explicit once-only Apply, stale-state rejection,
permission/account/opening cancellation, authenticated refresh fencing, bounded
response reads, private pending-plan/history isolation and latest-entry Undo.
The native assistance journey now requests an actual V3 plan through the production
local handler and DynamoDB accounting with deterministic OpenAI output, then checks
preview, the comment target despite another selection, Apply, Undo/Redo, restart and
advancing playback. Authentication and provider output remain fixture boundaries.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

The comment-suggestion native fixture also holds a real second action, disposes
the editor, and verifies that the next opening waits for transaction settlement
through the existing process-wide audio shutdown future. Final focused checks
cover preflight rejection/replanning and contained Undo errors. The accepted
matrix is 2,010 client checks (17 opt-in skips), 217 final focused checks, 319
backend checks, the private native journey and two ordinary native V3 regressions.

## PRO-11 translation/profile/capture acceptance

Run the translation, translation-UI, consent and capture suites alongside existing
comments, packaging, lifecycle, AI, producer-privacy and account regressions. The
focused UI suite exercises phone/tablet/desktop menu hit targets. DynamoDB Local
checks current author presentation and role changes without mutating discussion.
The native assistance journey has an explicit `PRO11_COMPLETION_ACCEPTANCE` mode
using the real local handlers, deterministic OpenAI output, temporary usage tables
and an in-memory conditional object-storage fixture. It checks offline restore,
photo preview and apply/Undo joins with advancing playback. Commands, screenshots,
source hashes and fixture boundaries are recorded in
[completion evidence](evidence/pro11_translation_profiles_ingestion_20261017/README.md).
The follow-up review adds long-thread metering coverage (hidden replies wait for
scrolling), actual scrolling at large text sizes, and the 100-authors-plus-caller
profile-page boundary. Its reproduction logs and current-source native checks are
recorded in the completion evidence's `review` directory.

PRO-11 final acceptance (2026-10-17): see the
[coverage matrix, fixture boundaries and fresh Figma comparisons](evidence/pro11_final_acceptance_20261017/README.md).
The local native journey accepts `PRO11_FINAL_ACCEPTANCE_VISUALS=true` to set
phone display metrics and the mobile theme/platform policy before the app starts;
`PRO11_VISUAL_AUDIT=true` then captures the landscape states. Settings and tool
finders use stable semantics rather than desktop-only hover hints. Close expanded
chat explicitly before opening phone settings, since its tap-away layer consumes
the first outside tap. These are macOS-hosted layout checks, not physical iOS
keyboard/lifecycle acceptance. The backend contract check also verifies that
profile signing can read only the avatar S3 prefix and the existing read-only R2
download credential. Final evidence records live-route preflight separately from
isolated handler tests; no rollout or private live-account access is implied.

PRO-11 authorized live follow-up (2026-10-17):
[deployment, two-account API/storage/provider results and exact boundaries](evidence/pro11_live_acceptance_20261017/README.md).
The opt-in `project_comments_live_acceptance_test.dart` uses private
`PRO11_LIVE_QA_CONFIG` plus `PRO11_LIVE_STAGE=publish` (server comments disabled)
and `import` (enabled acceptance window). `project_comments_live_viewer_test.dart`
uses an actual direct grant, production gateway/checksum download and verified
cache; it blocks transport offline and discards one acknowledgement after a real
server commit. Retry stages work asynchronously, so tests await observed delivery.

`integration_test/project_comments_live_macos_test.dart` requires the same private
fresh-QA manifest, isolated project roots/preferences and `PRO11_VISUAL_EVIDENCE`.
It uses real password login, account policy, OpenAI and V3; no fake provider or
manual cloud-metadata assignment. Wait for verified cloud bootstrap rather than
its temporary recoverable local state. Verify saved gain before playback applies
existing volume automation. A separate temporary bundle identity avoids other
worktrees' Mixroom debug windows; restore the normal debug build afterward.
Use `benchmarkLive` for this native journey so awaited real framework frames
continue to run, and wait for the timeline to unmount when closing the editor.
The temporary ad hoc QA configuration omits unused Apple sign-in/shared Google
keychain groups without changing checked-in signing or entitlements.
These tests perform real QA writes and are skipped without explicit configuration.
Never supply a real user's credentials or commit the private manifest/tokens.

Assistance context carries the effective clip slider as `gainUi` (0–3), rather
than an ambiguous unitless `gain`. Current handlers retain legacy input support;
cache matching treats the unit clarification as changed context. Protected normal
chat/V3 resources and musical gain conversion/execution remain unchanged.

PRO-11 updated Figma composer/actions alignment (2026-10-17):
[evidence and fixture boundaries](evidence/pro11_comments_ui_alignment_20261017/README.md)
record 19 UI checks, 169 affected regressions and a passing isolated native journey.
The count represents unresolved threads, including readable pending posts and
surviving replies, rather than drafts or reply totals. Direct per-message trash
uses the existing authorization/confirmation path. Fixtures must settle private
draft writes before fake-time pumping; cloud thread/root attribution must match.
Check wrapped text separation from the reply input with the added action, and
verify EN/KO/JA labels, 1,000-count large text and 320/402/1387/1728-wide edges.
This increment performs no deployment or production API/provider writes.

PRO-11 wide comments list/thread interaction (2026-10-17):
[evidence and comparison](evidence/pro11_comments_list_thread_20261017/README.md)
cover populated list plus anchored card, independent reply/main drafts, filter
and scroll retention, X/Escape, compact resizing and publication handoff. A
deterministic local-save regression switches between threads with identical
draft text while a reply commits, and closes a thread before another save
settles; neither completion may replace the chosen UI or clear another draft.
Timeline checks cover Escape with and without the wide shell under read-only
music access. Keep platform overrides reset inside the widget test body before
the binding's invariant check, in addition to teardown cleanup.

The isolated native journey uses the existing opt-in visual-audit flag, real
editor widgets/local persistence/JUCE and blocked networking. It selects list
rows and Locate through UI controls, checks both composers and count-toggle
behavior, and verifies bundle reopen plus advancing playback. Its deterministic
local fixtures do not constitute another live cloud/provider run. Restore the
ordinary debug build without QA defines afterward. Broader screen-file analysis
is compared with isolated starting-source snapshots so existing diagnostics are
distinguished from new ones; scoped comments components must remain clean.

PRO-11 author-header and branch comments UI review (2026-10-17):
[inventory, renders and comparison](evidence/pro11_comments_author_ui_review_20261017/README.md)
cover settings/tools/pins, both composers, counts, lists/threads, author preview,
message/moderation dialogs, translation, private AI/cache/failure states, V3
preview/Apply/Undo and the training-preference row. Readable metadata and accurate
labels are checked with authenticated Owner/Editor/Viewer fixtures; local profile
fields cannot invent a cloud role. Comment body text uses the space beneath the
light card's actions. Wide native acceptance asserts that bubbles remain clear of
the existing panel handle and retains the save/export/import/reopen/playback path.

`project_comments_privacy_ui_test.dart` mounts the actual privacy screen with
mock preferences/account state and networking forbidden. It checks that the
new opt-in remains off and that its title and switch remain reachable together
at narrow widths. Only this new row opts into the wider narrow-screen subtitle.
The standard layout remains the default for other privacy controls.

Visual fixtures use the existing shipped Pretendard fonts and, when explicitly
capturing on macOS, host Japanese/emoji fallback fonts through
`project_comment_visual_fonts.dart`. No system font is copied into the repo or
shipped by this helper. Screenshot helpers await the decoded waveform asset and
pump after scroll-to-control so captures show the actual target state. Constrain
fixture cards to the viewport and paint the compact list above timeline pins,
matching the production overlay order. Keep isolated fixture and production
provider/storage acceptance claims separate.

### PRO-11 private comment chat opening exchange — 2026-10-17

The waveform opens the chosen source/location and automatic private reply in the
familiar chat presentation, preserving the existing assistance/cache/V3 machinery.
`test/project_comment_assistance_view_test.dart` checks long-source reply
visibility, Escape and late-result discard, a moved clip followed by unavailable
location, saved offline answers, failed cache reads/writes, source/session guards,
Viewer actions and explicit preview/Apply/Undo. Existing normal-chat history,
drafts, keyboard-motion and header-control suites remain applicable.

`integration_test/project_comment_assistance_macos_test.dart` uses the isolated
native editor and actual loopback assistance/V3 handlers with temporary DynamoDB
Local accounting and deterministic OpenAI output. It checks exact commented audio
clip/time while another MIDI clip is selected, preserved comment/AI composers,
list and Back/Escape, offline cached roots/replies, explicit stale regeneration,
preview/Apply/Undo/Redo, rollback, opening settlement, save/reopen and advancing
JUCE playback. Locate the count control by its accessible All Comments tooltip;
the composer intentionally no longer contains literal All. Stop owned fixture/app
processes and restore the ordinary debug build after the QA identity/defines.

[Results, renders and fixture boundaries](evidence/pro11_private_comment_chat_20261017/README.md).
This presentation increment adds no follow-up conversation, deployment, backend
change or cloud-comments activation. Earlier live two-user/provider/storage results
remain separate evidence; physical devices and signed releases retain their gates.

### PRO-11 release review and simplified comments panel — 2026-10-17

[Evidence, live fixtures and remaining release gates](evidence/pro11_release_readiness_20261017/README.md).
Default rows follow the updated Figma hierarchy. Translation/settings are menu
items, not permanent controls below every message. Open Comment actions before
looking up `comment_translate_*` or `comment_translation_options_*`. Native and
widget tests open threads by their author/message text: a row's geometric center
can now land on a real action icon. Do not change product behavior to accommodate
an old center-tap assumption. Keep drafts, translation originals, explicit auto
consent, viewport bounds and permitted per-message trash covered.

This pass prioritizes macOS. Shared Dart/platform checks cover iOS/Android source;
physical iPad/Android testing is deferred at the user's request. Older-source
bundle and real API/storage consumers are distinct from actual signed released
binaries. Preserve the synthetic QA accounts/projects, restore the comments
backend flag to off, stop only owned local fixtures and restore the ordinary
macOS debug identity after native QA.

The subsequent [comments UX simplicity review](evidence/pro11_comments_ux_simplicity_20261017/README.md)
checks composers, dialogs, private-AI stages, translation and privacy settings.
The phone/wide list workflow asserts the selected Unresolved/Resolved filter's
checkmark as well as the resulting content. Keep the Figma list title and
existing filter/report behavior; use current checked-menu components.

### PRO-11 extended native macOS audit — 2026-10-17

[Results and fixture boundaries](evidence/pro11_final_macos_20261017/README.md).
Run external native accessibility/keyboard automation separately from
`IntegrationTestWidgetsFlutterBinding`: enabling AppKit semantics mid-test can
invalidate the test binding's initial semantics-handle count. For live native
resize/focus/dialog journeys use Flutter's documented `benchmarkLive` policy;
allow deliberate shrink/dispose boundaries to render before mounting the next
host, and wait for observable closure instead of assuming a zero-duration pump
has painted. Reset deliberate provider failure modes between interrupted runs.
Keep actual AppKit window dimensions distinct from `setSurfaceSize` results.

Use a separate QA bundle identifier/preferences and isolated projects for native
input. Preserve live QA accounts/data, stop owned fixtures, restore the ordinary
`lib/main.dart` debug build, and check that QA/loopback defines are absent before
handing the app back for manual testing.

Avatar regressions must exercise a semantics tap as well as a pointer tap: an
outer labeled button with `ExcludeSemantics` around its visual child must expose
the same activation callback itself. The final audit reproduces the missing
action before the fix and dispatches both default-profile and custom-pin actions
afterward. Native automation's injected Command chord delivered Enter with
`meta=false`; do not label that a hardware shortcut pass or change application
shortcuts to accommodate it. Use proper Flutter modifier down/up events for the
automated regression and retain physical Command-key/IME checks for manual QA.

### PRO-11 complete recheck and native iOS widgets — 2026-10-18

[Fresh results, C01–C25 mapping and simulator boundaries](evidence/pro11_complete_acceptance_20261017/README.md).
Run the complete client suite with bounded concurrency (`flutter test --no-pub
--concurrency=2`) separately from expensive native builds. Preserve assertions;
wait for persisted retry/readiness rather than assuming compilation and disk
work finish inside a short fixture deadline. Native translation helpers must
wait for a matching element before evaluating `.first`; use `describeMatch` in
failure diagnostics so an empty first finder cannot throw before the wait.

`flutter test --no-pub -d <simulator-id>
integration_test/project_comments_mobile_ui_test.dart --reporter expanded`
reuses production comments, assistance, translation and privacy widget scenarios
under the native integration binding. It uses `fullyLive` because these widget
scenarios explicitly pump zero-duration frames, plus registered test text input.
Do not describe controlled test viewport/keyboard metrics and synthetic services
as full editor, native keyboard/IME, audio or live-mobile acceptance. Current
iPhone/iPad full-editor attempts fail before project loading at `input_open`;
record that outcome rather than bypassing the existing audio validator.

Private assistance keyboard regressions must open a cached answer from an
already focused launcher in the same editor focus scope. Escape must close the
private surface without HTTP, losing either composer, or stealing focus again
on unrelated rebuilds. The new focused-launcher case is red before the narrow
FocusNode correction and passes on host, native iPhone/iPad and macOS journeys.

Live checks use only retained synthetic QA accounts/projects. Keep real-provider,
R2, photo and S3 checks distinct from deterministic local fixtures. The temporary
comments flag window is restored off; stop owned loopback handlers and restore
normal build entry points/identities without deleting live QA data.

### PRO-11 manual-test visual corrections — 2026-10-18

[Evidence and before/after renders](evidence/pro11_comments_ui_fixes_20261018/README.md).
Keep pin geometry independent of lane height: rendering the entire Figma marker
with `BoxFit.fill` flattens short circles and stretches tall ones. The focused
pixel regression checks all four sides of the avatar ring at heights 20, 94 and
180 for resting and selected states. Preserve the native asset aspect ratio and
vary only the stem. A retained thread selection identity must not make a closed
thread appear selected; compare its resting face before/after a new draft.

The Mac journey now taps both a row and the blank canvas below all rows through
the real timeline gesture path. Separately reproduce an empty first audio row
plus a second MIDI row through native pointer/text input. Cover card/sidebar
14 px bodies, replies, 12 px metadata, translated content, action menus and
localized large-text wrapping. Passing functional/overflow tests alone do not
prove the artwork is round or the text readable. Inspect the actual native
renders, keep isolated QA separate from the user's project, and restore the
ordinary app build before handoff.

### PRO-11 posted comment sidebar regression — 2026-10-18

[Results and native captures](evidence/pro11_comments_sidebar_fix_20261018/README.md).
Assert actual `comment_list_thread_<id>` rows after posting through the real
editor, before opening the count control. A visible desktop sidebar must show
its matching discussion while the controller surface is `thread` or `none`;
do not infer list visibility from `isListOpen` or hide its rows in those states.
Choose All through the real checked-menu entry while a card remains open and
assert both resolved and unresolved rows. Keep phone surface exclusivity,
sidebar filters/scroll and drafts covered. No remote refresh or data migration
is needed for this presentation correction.

### PRO-11 ordinary-build cloud readiness — 2026-10-18

[Current results and fixture boundaries](evidence/pro11_viewer_readiness_20261018/README.md).
Run ordinary configuration checks without a `CLOUD_PROJECT_COMMENTS_ENABLED`
define or enabled service injection. A passing opt-in fixture does not prove the
normal Owner/Viewer entry works. Assert the settings toggle for both roles, actual
shared download, canonical history, reply, offline reopen/retry and unchanged
Viewer music. Keep old read-only/root-only milestone fixtures explicitly gated;
do not depend on disabled global defaults. The standard app and deployed backend
now include comments; do not restore the old acceptance-window disabled state.

Settle composer/keyboard animations before native pointer taps. Scope AI and
translation message actions to the chosen card when the sidebar displays the
same message. Live permission-check wrappers must accept expected error bodies
without assuming `entries`, page snapshots fully, and restore QA grants in a
`finally` block. Verify the restored grant afterward.

Training delivery needs both normal telemetry and explicit device/account
consent. A deliberately telemetry-disabled UI run cannot establish fresh S3
delivery. Verify a fresh event window and matching Apply/Undo/Redo identifiers
without copying source bodies into evidence. Preserve synthetic QA data, stop
owned local fixtures and restore the ordinary debug build after native testing.


## Workspace sharing (PRO-214)

PRO-214 validation extends cloud permission/sharing/publication/download/family suites and adds workspace quota and discussion continuity cases. Run `test_workspace_project_sharing.py`, `test_cloud_workspace_quota.py`, and `test_workspace_project_comments.py` with the backend unit harness; run their DynamoDB integration counterparts against an isolated loopback endpoint with dummy credentials. Retain Personal sharing, account-switch/revocation, explicit View enforcement, audio-only Exit and publication-lock regressions. No live user data is required.

## PRO-128 desktop companion

The [companion verification notes](pro128_daw_pet.md#verification) list the
focused lifecycle, optional speech, placement, drag and chat regression tests,
PNG preview generation and macOS build command. Audible system voice and real
AI server replies remain manual acceptance checks.

## Unified assistant verification

Use the pinned Flutter toolchain and CI Python 3.12. Run the backend Makefile checks and the agent protocol and session tests. The socket tests use a loopback fixture and a temporary local execution journal. Use disposable Postgres and Redis for migration and gateway checks. [AI refactor test report](ai_agent_refactor/TEST_REPORT.md)

Run the gateway receipt recovery test with `AI_AGENT_WS_STORAGE_TESTS=1` against disposable loopback PostgreSQL and Redis after `alembic upgrade head`. Give the database a name ending in `_test`. The test uses a scripted model.

To run the macOS V4 transport fixture, set `AI_AGENT_BASE_URL` to a free `ws://127.0.0.1:<port>/v1/ai/ws` address using `--dart-define` and run `flutter test -d macos integration_test/ai_agent_native_delivery_test.dart`. The test binds the loopback address itself and opens a project in a temporary root.

For the combined native test, start disposable loopback Postgres and Redis, migrate the database through Alembic `head`, and run `AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 uv run pytest -q tests/test_ws_storage_integration.py -k real_native` from `backend/ai_agent`. The harness starts the FastAPI gateway, launches Flutter and injects a lost receipt. [Test prerequisites and results](ai_agent_refactor/TEST_REPORT.md)

## Composer V2 verification

Run V2.1.1 macOS comparison fixtures serially and separate from the full Flutter suite. The closure scenario pauses approval after asynchronous validation, discards the grant, then requires a durable stale receipt and no write. It also measures an ordinary row before and after same-path replacement and a resolved automation edit. Preserve the raw logs and capture index when diagnosing timing, state or teardown failures. [Current acceptance and reproduction](composer_v2/TEST_REPORT.md)

Run `test_composer_v2.py` for MIDI preservation, source safety, seeded rendering and candidate selection. The opt-in macOS full-stack case exercises the local MIDI-LLM provider and the native transaction. [Composer V2 fixtures and commands](composer_v2/TEST_REPORT.md)

The native V4 `two_minutes` fixture uses disposable PostgreSQL and Redis, scripted model responses and an actual debug JUCE render. Its reproduction command and evidence assertions are in the [production reliability report](composer_v2/PRODUCTION_RELIABILITY.md).

Use the native V4 `vlog_pitch_range` scenario to reproduce a cold-session instrument capability mismatch. The fixture compares the advertised Tubular Bells range with the committed pitches and exercises the same production entry point as the editor. See the [run details](composer_v2/PRODUCTION_RELIABILITY.md).

The Composer V2 native `phrase_refinement` fixture measures three real JUCE renders, exercises durable confirmation and verifies the single applied edit and Undo. The accompanying test report records the local meter prerequisites and optional WAV capture for listening. [Composer test report](composer_v2/TEST_REPORT.md)

Run the V2.1 MIDI native fixture matrix serially with completely separate Flutter unit runs. The corpus builder uses the captured native PCM, exact approved edit receipt, editor snapshot and Undo readback. Preserve the per-scenario Flutter and pytest output when a native case fails, including teardown stalls. [Fixture commands and results](composer_v2/TEST_REPORT.md#music-intelligence-v21)

The Direct MIDI Produce listening fixture compares hosted notation and Direct MIDI generation from the same approved plans. Its native renderer checks editable note events before writing a complete mix and track stems. Keep generation receipts, render hashes and unavailable takes together. The optional live V4 vlog test requires a loopback gateway, a worker and an explicitly authorized OpenAI budget. [Produce commands and listening results](composer_v2/DIRECT_MIDI_PRODUCE.md)
