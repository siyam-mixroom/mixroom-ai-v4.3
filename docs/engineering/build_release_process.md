# Build And Release Process

Owner: Release Engineering  
Status: Draft  
Last reviewed: 2026-10-18
Update trigger: Update this when build commands, release targets, signing,
store requirements, compliance gates, SDK requirements, deployment steps, or
release ownership changes.

## Purpose

V4 assistant builds configured with `AI_AGENT_BASE_URL` require a replay-enabled gateway. Apply the additive backend migration and roll gateway and worker together before enabling the build define. [Assistant rollout and rollback](ai_agent_refactor/MIGRATION_AND_ROLLBACK.md)

PRO-11 current readiness (2026-10-18): ordinary app builds and the deployed
comments endpoint are enabled, including Viewer/team collaboration. No special
comments launch define is required. This supersedes the historical default-off
increment notes below. The activation reuses the deployed template and changes
only the comments parameter/environment; existing music routes, code, storage
and authorization are preserved. [Review and verification](evidence/pro11_viewer_readiness_20261018/README.md).

This page gives engineers the technical release path. The compliance checklist
still lives in `docs/RELEASE_COMPLIANCE_CHECKLIST.md`.

For shared-cloud rollout, compare the actual deployed template and code before
creating a change set. The [current compatibility preflight](cloud_project_compatibility.md)
preserves existing routes, tables and parameter values and prepares a disabled
cloud-only candidate, excluding unrelated Producer Training additions. Local SAM
lint/build does not authorize deployment or prove live IAM/storage compatibility.

## Pre-Release Checks

Build app releases with Flutter 3.47.4 and its bundled Dart 3.13.3. The exact
Flutter version is enforced by `pubspec.yaml` and the Windows build workflow.

Run docs freshness:

```bash
dart run tool/check_docs_freshness.dart --base origin/main
```

Developers can also enable repo-owned Git hooks:

```bash
git config core.hooksPath tool/git-hooks
```

The hook scripts live in `tool/git-hooks/`.

Run analysis and tests appropriate to the change:

```bash
dart analyze
flutter test
```

Run the AI IP source gate for every app release candidate:

```bash
dart run tool/check_ai_ip_boundary.dart --static
```

For backend changes, run the relevant backend test suite from the backend
directory before deploying.

For MIDI importer changes, verify bundled instrument resolution, starting mix, and save, reopen, undo and export on the candidate app through the local MIDI fixture. Use the same file-picker acceptance on targets that use native browsing. [Standard MIDI verification](standard_midi_files.md#verification-and-rollback)

Run the edited-MIDI Flutter fixtures and the independent Mido readback before promoting changes to source-map or controller export.

The isolated General MIDI archive requires its own debug fixture. Use the synthetic reference corpus to reproduce the renderer measurements and require native device budgets and released-client writer compatibility before enabling the development workflow in a release. [General MIDI evidence](evidence/midi_playback_20261206.md)

## Platform Build Notes

### Android

Build the requested artifact:

```bash
flutter build apk
flutter build appbundle
```

Before Play submission, verify the final APK/AAB passes Android 16 KB native
library alignment checks.

### iOS

`juce_audio_engine/ios/juce_audio_engine.podspec` selects the correct JUCE
archive automatically for simulator, debug device, and Profile/Release device
builds.

App Store Connect requires builds made with the iOS 26 SDK starting
2026-04-28. Run:

```bash
./tools/ios/check_xcode_26_sdk.sh
```

### macOS And Windows

Use the Flutter desktop build commands and check platform-specific plugin,
file-access, and signing behavior before release.

```bash
flutter build macos
flutter build windows
```

For the signed website DMG and Sparkle update archive, follow
`docs/MACOS_AUTO_UPDATE.md` and use `script/package_macos_release.sh`. Do not
publish a raw `flutter build macos` output.

Scan each release-equivalent output before signing or distribution. Pass the
APK/AAB archive itself and the unpacked iOS, macOS, and Windows application
directories so assets, native/AOT binaries, frameworks, and symbol bundles are
included:

```bash
dart run tool/check_ai_ip_boundary.dart --artifact <artifact-or-directory>
```

Any V3 or other-AI finding blocks distribution. Update the reviewed manifest
only when a value is proven non-sensitive; do not allowlist an unrelated prompt
or direct-provider marker to make a release pass.

## Backend Deploys

App API and AI proxy deployments use AWS SAM and related scripts. Start with:

- `backend/app_api/README.md`
- `backend/llm_proxy/README.md`
- `docs/REMOTE_OPERATIONS.md`
- `docs/BETA_AWS_OPENAI_SETUP_CHECKLIST.md`

Do not treat app release and backend release as independent when auth, billing,
entitlements, AI actions, feature flags, or cloud project behavior changes.

The internal cloud upload/quota protocol has no public route. Deploy every
accounting-aware project writer before explicitly reconciling owner ledgers or
using its sessions. `CloudProjectMaintenanceEnabled` defaults to `false`; enabling
its hourly cleanup schedule is a separate deployment decision. Pause internal
publication and invalidate affected owner ledgers through the internal
`invalidate_cloud_project_owner_quota(owner_user_id)` operation before older
writers resume. Reconcile affected owners after
restoring the accounting-aware backend. Preserve grouped-project guards during
rollback. Ordinary legacy personal/workspace cloud requests retain their formats,
including uploads initialized before deployment. Public sharing still requires
deployed storage/IAM and gateway verification, client View mode, remaining member
quota flows, and released-app compatibility checks.

For the separate authenticated-download increment, deployment order is:

1. Deploy the publication-aware, accounting-aware backend writers first. New
   publications record the completed receipt ID and verified ETag; older
   receipts are not migrated. Reconcile ready owner ledgers under the rules above.
2. Deploy the read-only authorization handler with
   `CloudProjectAuthenticatedDownloadsEnabled=false`. Its IAM grants only
   transactional/project/auth reads, configured secret reads and published
   object reads; no management or storage-write permissions.
3. Configure one gateway service secret in AWS SSM **SecureString** and the
   Worker's `GATEWAY_SERVICE_KEY` Cloudflare Secret. Set the backend parameter
   name and explicit HTTPS backend/storage origins in environment-specific
   configuration. Never commit secrets, signed URLs or `.dev.vars` files.
   R2 additionally needs a dedicated read-only, bucket-scoped key pair in
   `CloudProjectDownloadR2SecretArn` or
   `CloudProjectDownloadR2SecretParameterName`. Only the download function's
   adapter credential variables are overridden; its IAM cannot read the upload
   writer secret. Verify read-only provider scope live. S3 uses its read-only role.
4. Build/verify `cloudflare/cloud-project-downloads-worker` separately from
   `cloudflare/downloads-worker`. Keep its `DOWNLOADS_ENABLED=false`,
   `workers_dev=false`, `preview_urls=false` and empty production routes until
   the controlled deployment is approved. The existing installer bucket/routes
   are unchanged. Add no direct bucket binding to the private Worker.
5. In a controlled environment, enable both independent switches for test
   accounts and verify real provider conditional/range reads, S3 version IDs,
   narrow IAM, secret configuration, revocation, large streaming and receipt
   integrity. Native account/session validation is required on every request.
   Public routing/client rollout and sharing activation are separate steps.

See the [Worker deployment/testing instructions](../../cloudflare/cloud-project-downloads-worker/README.md).
Old personal/workspace clients continue using their existing presigned route;
the new path does not migrate projects or change their responses. Released-app
compatibility checks remain mandatory before public activation. Consumers of
the new path must verify full size/checksum before committing cache identity.

Normal app builds enable authenticated cloud downloads and include the production
HTTPS gateway. Alternate environments must explicitly override public routing and
use their matching backend/Worker configuration. Grouped caches retain local
editing when delivery is disabled and cannot use legacy publication fallbacks.

Every subsequent backend/app increment must preserve additive data and support a
tested compatible rollback artifact. Follow the [cloud deployment and rollback
runbook](cloud_project_rollback.md): stop server entry points/maintenance and pause
publication, retain authoritative in-flight outcomes and committed work, restore
the safety-aware foundation, invalidate ledgers before older accounting-unaware
writers, then restore all accounting-aware writers and reconcile before enabling.
A pre-guard backend is not a supported target. No deployment occurs in the owner
consumer increment; macOS debug build and controlled local journey verification
do not replace live provider/IAM, playback or released-app compatibility checks.

For an AI V3 client release, deploy and verify the authenticated context-only
`/v1/llm/v3/responses` route before distributing a build with
`AI_V3_PRIMARY_ENABLED=true`. Backend contract v3 owns all V3 semantics and
provider policy. Keep `AI_V3_SERVER_CONTRACT_ENABLED=true` and
`AI_V3_LEGACY_CLIENT_CONTRACT_ENABLED=true` while released legacy clients need
compatibility. A client build with `AI_V3_PRIMARY_ENABLED=false` keeps the
existing V1 route; the app never silently retries an individual failed V3
request through V1.

### PRO-167 replay deployment order

Deploy the opt-in V3 `Idempotency-Key` replay support before distributing the
client that automatically resumes suspended requests. The existing conversation
state table stores namespaced replay records with a 24-hour `expires_at` TTL;
legacy conversation mappings have no expiry field. Keep existing deployed API,
table identities, compatibility flags, and request deadlines intact.

Before release, verify no-header V1/V2 compatibility, duplicate and concurrent
replay, pending `Retry-After`, payload mismatch, and single usage/provider
accounting. Backend rollback after client rollout must retain replay support and
its records; returning to a backend that ignores the header is unsafe for those
clients. No deployment is performed by the local PRO-167 verification.

Automated recovery evidence and the outstanding physical iPhone gates are in
[the ticket analysis](pro167_audio_lock_screen_analysis.md). Local tests and iOS
builds do not establish audible lock/unlock, call/Siri, or affected-iPhone-X
acceptance. Do not mark the ticket resolved on automated evidence alone.

## Default sharing builds (current)

Normal `flutter run`, `flutter build macos`, `flutter build ipa`, and
`flutter build appbundle` include the supported sharing workflow, authenticated
Viewer/Editor opening, Manual/Auto publication, access refresh, links and final
Projects navigation. No sharing `--dart-define` arguments are required. The app
contains the verified public production API/gateway/storage origins and branded
link origin; no credentials or signed URLs are compiled into it.

The optional `config/cloud_project_sharing.production.json` profile matches these
defaults. Explicit overrides remain for isolated testing, alternate environments
and compatible rollback. They do not authorize access: current backend permissions,
account/session checks and Owner quota remain authoritative. Backend/Worker/email
kill switches remain independently available. Merging code does not update an
installed client; users receive this behavior when they install the new build.

The dated pre-activation notes below describe historical verification configurations.
Their disabled-client defaults are superseded by this section. New backend-stack
SAM defaults stay disabled; preserve the current deployed parameter values during
backend updates rather than resetting them to template defaults.

## Release Sign-Off

Before public release, record owners for:

- app build and store upload
- backend deploy
- auth/billing verification
- privacy/legal compliance
- licensing and third-party notices
- crash/analytics monitoring
- rollback decision


The 2026-10-10 post-separation verification passes the complete native Owner and
Viewer journeys on PRO-117. Both restore the ordinary debug artifact with new
entry points disabled; Viewer source content/history and independent copies
survive the local delivery disable/compatible restore cases. See the testing
playbook's safe-cleanup/native-rerun evidence. This local check does not create a
packaged rollback release or satisfy live provider/IAM, other-platform or
released-app compatibility gates. No deployment or activation occurred.

PRO-117 recipient delivery remains disabled and undeployed. A supported app
rollback must retain managed-cache recognition and verified read-only reopening
when entry flags are off. Record protected source/build hashes and follow the
[server-first rollback instructions](cloud_project_rollback.md#managed-recipient-cache-rollback-boundary).
The isolated native runner restores the ordinary disabled macOS debug artifact
and cleans only its own services/library. Release/provider/released-client gates
remain separate from local native evidence.

`CloudProjectSharingEnabled` defaults to false independently of download switches.
Disable the invitation/discovery Lambda before restoring a protected older
backend; preserve committed grants, operation receipts and pending email intents.
The [rollback runbook](cloud_project_rollback.md#gated-invitation-rollback)
records the tested source artifacts and retained-data rehearsal. New routes have
no storage-write or Postmark-secret permissions. Public activation and email
delivery remain separately verified release gates.

### Owner publication build switch

`CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED` defaults true. Normal builds include the
verified production HTTPS staging origin. Alternate environments must explicitly
allow their own HTTPS staging origins; uploads still reject other origins and redirects.
Backend initialization/completion can be disabled independently; authenticated
status/abort are retained for recovery. Follow the accounting-aware deployment
ordering and retained-data rollback instructions in `cloud_project_rollback.md`.
The macOS verification runner restores ordinary `main.dart` with normal build
defaults. `OWNER_NATIVE_RESTORE_DEFINES` can explicitly select a different protected
restore profile; an ordinary restore no longer silently disables sharing.

Use `DAW_RETAINED_VIEWER_DISABLED_NATIVE_VERIFICATION=true` with the existing
runner/toolchain configuration to verify populated Viewer caches with the entry
build flag false. The runner still requires a completed report and restores the
ordinary disabled debug artifact. Activation and production rollback artifacts
must include the immutable legacy publication, account-lifecycle invitation and
flag-independent trusted-cache corrections described in `cloud_project_rollback.md`.

## Permission-refresh verification builds

The opt-in native runner also verifies foreground/manual access reduction with
`DAW_ACCESS_REFRESH_NATIVE_VERIFICATION=true`, then restores the ordinary disabled
macOS debug build. `CLOUD_PROJECT_ACCESS_REFRESH_ENABLED` now defaults true; the
historical explicit-disabled restoration remains available only as an intentional
override for protected-cache verification. This changes no signing, release target,
SDK requirement or deployment procedure. Permission-refresh rollback uses the
protected artifact/retained-cache checks in [the cloud rollback runbook](cloud_project_rollback.md);
local debug/source archives remain rehearsal evidence, not released artifacts.

The permission-refresh increment is locally verified with ten completed native
journeys and ordinary disabled-build restoration. Its source/debug archives and
SHA-256 manifests are recorded in `cloud_project_rollback.md` and
`/private/tmp/pro117-access-refresh-n442qnir/checks.json`. Production switches
remain off. These local checks do not approve deployment, activation, live IAM
or released-client/signed-release compatibility.

## Editor sharing release boundary

Editor invitations/removal and opted-in discovery reuse existing disabled sharing
and Editor-entry/publication controls. No new production flag or IAM expansion is
required. Retain an Editor-sharing-aware backend/email rollback artifact before
activation; Viewer-only event/grant readers are insufficient for retained Editor
invitations. Deploy nothing as part of local verification. Keep sending disabled
and preserve committed data during server-first disable/restore/re-enable checks.
See `cloud_project_rollback.md` and the isolated Editor-sharing evidence.

The Editor-sharing increment is locally verified with 11 completed native journeys,
993 app checks and retained-record rollback replays. Source/debug hashes and exact
results are in the rollback runbook and increment evidence. Production switches
remain disabled; deployment/public activation and signed-release compatibility
remain separate gates.

## Direct-access activation boundary

The October 12 direct-access increment is local-only and uses existing disabled
sharing/email switches. Deploy compatible code disabled, retain tested artifacts,
and verify actual IAM/providers/released clients before separately approved
activation. There is no index creation, bootstrap scan or schema migration.
Email senders enabled against the new retained event types must understand direct
access changes and request cycles. Disable sending before restoring any older
reader; keep the access-management-aware floor for supported re-enable.

## Link-sharing verification scope (2026-10-12)

The link increment remains disabled and undeployed. Preserve the dedicated stable share-signing SecureString and deploy only a compatible link/request-aware backend, Worker, email reader and protected app. See the cloud rollback runbook for retained source hashes and disable/re-enable ordering. Native verification restores the ordinary disabled debug build; fixture transport and tokens never enter production configuration.

## First-publication and navigation release floor (2026-10-13)

`CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED` now defaults true alongside the sharing
entries. Explicit false still preserves the compatible legacy navigation. No deployment is part of this
increment. Every accounting writer must be compatible before explicit reconciliation
or creation activation. Retain a creation-aware backend/app rollback artifact: older
slot-blind maintenance/abort/reconciliation and legacy publication fallback are unsafe
for pending creation records. Disable initialization/completion server-side first,
retain status/conditional abort and committed data, and follow
[the rollback runbook](cloud_project_rollback.md). The isolated native runner restores
the ordinary disabled macOS build once at the end, including failure cleanup.

## Shared-family increment (2026-10-13)

Frozen members require the family-aware protected backend/app/email/Worker floor described in cloud_project_rollback.md. Disable sending and publication entry before restore, preserve status/abort and retained data, and verify pending/committed member reservations and tombstones. The opt-in family native runner restores the ordinary disabled build; no deployment or activation occurs.

### Optional production build profile (2026-10-15)

`config/cloud_project_sharing.production.json` is the checked-in, non-secret
profile for the existing production App API and authenticated download gateway.
It selects every supported sharing entry, Editor Manual/Auto publication,
permission refresh and final library navigation. It contains only booleans and
public HTTPS routing values; never add account credentials, tokens, signing keys,
signed URLs or provider secrets. Authentication remains normal app sign-in.

Ordinary Flutter commands need no profile. To supply the equivalent public
configuration explicitly, use the same optional profile on all supported platforms:

```sh
flutter build macos --debug --dart-define-from-file=config/cloud_project_sharing.production.json
flutter build ipa --release --dart-define-from-file=config/cloud_project_sharing.production.json
flutter build appbundle --release --dart-define-from-file=config/cloud_project_sharing.production.json
```

For the existing macOS signing/packaging flow, pass the same Flutter argument to
`script/package_macos_release.sh --dart-define-from-file=config/cloud_project_sharing.production.json`.
Normal signing/notarization requirements still apply. These commands do not
publish an app; mobile runtime, exact old-client compatibility and peer review
remain release gates. The current macOS debug build using this profile is verified;
mobile commands are documented, not executed/runtime-validated by this pass.

A bare build, including `script/build_and_run.sh` and the normal signing/packaging
flow, now includes sharing. `tool/test/cloud_rollout_contract_test.py` and
`test/cloud_project_default_config_test.dart` keep the public profile and normal
client defaults aligned. No private `/tmp` define file or backend secret is needed.
Server controls and platform/released-client verification remain separate.

## PRO-11 backend create/read foundation (2026-10-16)

The SAM candidate adds `ProjectCommentsTable`, two isolated API routes and
`CloudProjectCommentsEnabled=false`. Existing functions receive no comments
permissions. The new function can condition/read source ACLs but cannot write
music, project quotas, grants, accounts or object storage. The API CORS allowlist
adds the existing authenticated share-token header. SAM lint, route/IAM contracts
and local transactions are verification, not deployed IAM proof. This increment
does not deploy, enable comments or connect clients. Keep activation gated until
the remaining operations, deletion/privacy lifecycle and client acceptance pass.
Retain the table across replacement/rollback; see the comments section of
[rollback guidance](cloud_project_rollback.md).

The [focused create/read review](evidence/pro11_backend_review_20261016/README.md)
corrects portable input/response validation only. It adds no deployment step,
permission, stored format or rollback floor; the activation gates above still
apply, and no live enablement occurred during the review.

The replies/resolve increment extends the same gated operations route. Its only
IAM addition is comment-table `ConditionCheckItem` for an atomic reply parent
guard; source-write permissions are unchanged. Keep comments disabled until the
remaining lifecycle and client acceptance work completes.
If a staged environment accepts reply rows, retain a reply-capable comments
reader as described in [rollback guidance](cloud_project_rollback.md).

The edit/delete increment adds no IAM/schema resources or activation. Require
author/moderation, entity conflict, deletion/retry and portable snapshot checks
from [acceptance](evidence/pro11_edit_delete_20261016/README.md). Retain its capable
comments reader/writer after staged use, and include any pre-reserve staged rows
in capacity acceptance as described in rollback guidance. Physical parent/account
cleanup and app sync remain activation prerequisites.

Historical imports extend only the existing gated operations contract. No SAM/IAM
resource or permission changed. Acceptance must include actual project ownership,
unverified attribution, duplicate/lost delivery, source binding, deleted-parent
protection and portable model checks from the [import evidence](evidence/pro11_imports_20261016/README.md).
After staged imports, retain a capable reader/writer or disable comments as
documented in rollback guidance. Parent/account physical cleanup and app sync
remain prerequisites to production enablement.

PRO-11 lifecycle cleanup extends the existing maintenance function with a local
comments-table binding, read/condition-only account access, a narrow checkpoint
key and transaction-only comment writes. Keep the existing schedule state under
operator control; disabling the comments API does not pause cleanup. Require
personal/shared-family/team deletion isolation, bounded interruption/retry and
late-write tests from [lifecycle acceptance](evidence/pro11_lifecycle_20261016/README.md).
Inventory older staged HEADs without source routing before activation. No
production deployment/enablement occurred; app integration and full ticket
acceptance remain outstanding.

Lifecycle review adds large-discussion, abandoned-preparation and per-document
failure-isolation regressions. Require the corrected maintenance helper for that
acceptance; no SAM/IAM, deployment flag or activation change is included. See
[review evidence](evidence/pro11_lifecycle_review_20261016/README.md).

### PRO-11 first client read slice — 2026-10-16

`CLOUD_PROJECT_COMMENTS_ENABLED` defaults false in Flutter as well as the existing
backend gate. Deploy/verify required snapshot `project_binding` before staged
client activation. This slice reads/caches comments and deliberately disables
cloud mutations; no public rollout or deployment was performed. Require outgoing
operations and cloud portability acceptance before releasing the full feature.
Local/native and synthetic HTTP read acceptance is recorded in
[evidence](evidence/pro11_cloud_read_20261016/README.md).

PRO-11 outgoing root increment (2026-10-16): the same default-off client comments
flag now gates reads and root creation. Existing compatible POST handlers are reused;
no backend/IAM/resource deployment is required by this client change. Require native
receipt-loss/offline recovery and regression acceptance before enabling a staged
build. Replies and other cloud actions remain disabled. Evidence:
[posting acceptance](evidence/pro11_cloud_post_20261016/README.md).


PRO-11 moderation client (2026-10-17) adds no endpoint or deployment step.
Cloud comments remain default-off. `PRO11_MODERATION_ONLY=true` is an isolated
native-test selector, never a release define. Restore the ordinary macOS debug
build without test defines after acceptance. Actual released binaries, physical
devices and deployed multi-account authorization remain release gates.
[Acceptance evidence](evidence/pro11_moderation_20261017/README.md).


PRO-11 assistance foundation (2026-10-17) adds source-only
`CommentAssistanceFunction` and one route under the existing LLM API. Existing
chat/V3 resources and protected checks remain intact. There is no deployment,
new table, migration or comments flag activation in this increment. The new
client treats an absent route as unavailable and does not fall back to executable
chat. `PRO11_ASSISTANCE_URL` selects an isolated test fixture and is not a release
define. UI wiring, live-provider/deployed acceptance and device checks follow.
[Evidence](evidence/pro11_assistance_foundation_20261017/README.md).


PRO-11 assistance UI acceptance (2026-10-17) covers the native waveform action,
actual local handler/accounting, source selection, private state, cancellation,
offline retry, reopening and playback. Restore the ordinary macOS debug build
after the opt-in harness. This adds no deployment or activation: deploy additive
assistance backend support before releasing the UI; cloud comments remain
default-off. Live OpenAI/deployed-account and physical-device acceptance remain
release gates. [Evidence](evidence/pro11_assistance_ui_20261017/README.md).


PRO-11 private saved suggestions (2026-10-17): Private saved suggestions add no backend endpoint, table, public wire/bundle version or migration. Existing project/bundle readers are unaffected. Cloud comments remain default-off; this increment performs no deployment. Accepted native checks use a real local handler/accounting repository with synthetic auth/provider boundaries; live OpenAI/deployed-account and physical-device acceptance remain release gates.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): PRO-11 Use suggestion acceptance adds mandatory private preview/Apply, correct anchor targeting, compound Undo/Redo, rollback and separate-process offline cache restoration. This local-handler/native evidence retains synthetic auth/provider boundaries; live-provider/deployed-account and physical-device release gates remain. No deployment or cloud-comments activation is included.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

## PRO-11 completion release gates

Translation and author presentation require their additive backend support; optional
comment capture additionally needs the new telemetry route, scoped storage/profile
permissions and explicit current account/device consent. Existing profiles default
to capture off and older clients retain their music/profile workflows. Cloud
comments remain default-off. The initial implementation checkpoint performed no
deployment: [local checks and boundaries](evidence/pro11_translation_profiles_ingestion_20261017/README.md).
The subsequently authorized additive production rollout and real two-account,
OpenAI, S3/R2/DynamoDB, older-source client and native macOS acceptance are recorded
in the [live report](evidence/pro11_live_acceptance_20261017/README.md). Existing
music/sharing/normal-AI routes and storage definitions are preserved. Read that
report for the final backend flag, cleanup state and remaining gates; actual signed
older binaries and physical phone/tablet acceptance remain required before release.


## Workspace sharing (PRO-214)

PRO-214 updates the manifest whitelist on the existing Share download gateway; it adds no gateway or download path. Update that existing gateway and every workspace accounting writer and shared authorization consumer before enabling the updated client: collaboration, uploads, sharing/destinations, download authorization, comments and maintenance, plus other handlers packaging those common modules. Retain existing feature switches and parameter values. Do not roll back to accounting-unaware writers after workspace counters become ready. No deployment or live-data migration is part of this PR; released-client and live IAM/storage acceptance require separate rollout verification.

## PRO-128 desktop companion build

The [companion TTS bridge](pro128_daw_pet.md) is part of MainFlutterWindow.swift;
validate it with a macOS build as well as Flutter tests. Existing signing,
entitlement, dependency and release procedures still apply. Windows/Linux
provide the visual companion; system voice reading is currently macOS-only.
