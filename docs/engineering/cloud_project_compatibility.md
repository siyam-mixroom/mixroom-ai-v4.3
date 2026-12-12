# Sharing correction and compatibility evidence

Status (2026-10-16): reviewed backend corrections and localization are deployed;
automatic email activation is persisted in infrastructure. Ordinary app builds
now include sharing and verified production routing without feature defines.
Explicit false overrides remain available for tests/rollback and never weaken
managed-cache protection. Existing installed clients need the updated build.
The [normal-build verification](evidence/pro117_default_build_20261016/README.md)
records fresh affected checks and remaining build/runtime limits.
The latest [acceptance closeout](evidence/pro117_acceptance_closeout_20261015/README.md)
records a passing current Mac journey, iPhone simulator library/Share inspection,
same-device simulator-container recovery correction, and a rerun of the older-source
contract/current reader. Simulator DAW audio and exact released-binary compatibility
remain blocked. See [October 15 backend alignment](evidence/pro117_backend_alignment_20261015/README.md). Earlier dated sections describe their historical scope;
no migration, automatic grouping or update-policy change was introduced.

PRO-11 local project bundles carry the portable v1 discussion in optional
`meta.json.projectComments` while retaining bundle version 2. Local projects still
use `comments.json`; earlier root-sidecar bundles remain readable by the current
app. Fresh standalone imports get independent discussion IDs. In-place music
updates retain destination discussion and private state.

PRO-11 requirement clarified (2026-10-16): supported users who have not updated
must retain their existing music workflows; they simply lack comments UI. The
comments rollout must add no mandatory update or new music/share restriction.
Existing PRO-117 protections continue to apply within each version's capabilities.
Older uploads/exports with no annotation data must never clear canonical comments.

The earlier packaging defect was that the pre-comments `ProjectBundleImport` at
`34d9fd3d` accepts only `project.json`/`meta.json` as root files and rejects a
`comments.json` root entry. Embedding the portable document in existing metadata
corrects that boundary. Both unchanged source readers at `34d9fd3d` (1.4.0+64)
and `6a22d97d` (release source 1.3.10+61) reject the old layout and accept the new
one, including music save/re-export and current-reader return imports for new
and legacy projects. They reuse installed dependencies and do not establish
released-binary execution. An older detached standalone re-export may omit
annotations; original files and canonical cloud discussion remain preserved.
Full cloud materialization remains later work. Exact supported released-binary
and physical-device acceptance stay release gates; no minimum-version policy
change is introduced. See [evidence](evidence/pro11_bundle_compat_20261016/README.md).

## Confirmed compatibility rule

Ordinary older-app personal/workspace workflows keep their legacy contract. After
explicit preparation makes a project shared, legacy Owner reads/local editing
remain available, but unsupported cloud writes/deletion require an update. The
error must not classify the project as foreign, detach it, create another project,
or consume another slot. Recipients never enter legacy listing/ordinary editing.

PRO-83's accepted in-place update and family behavior remain covered. PRO-108 is an
advisory diagnosis of legacy syncing; this increment does not rewrite Auto/Manual
defaults, unassociated uploads, or other legacy behavior. Grouped/managed/pending
publication paths retain their stronger no-fallback guards.

### Experimental General MIDI projects

General MIDI performance archive creation uses an opt-in disposable debug
library. A portable performance bundle retains the archive. A detached
compatible copy uses ordinary instruments and editable notes under a new
project ID. The older-source editor round trip changed and saved the detached
copy with the canonical checksum intact. An older binary with direct write
access to the original local directory can still erase archive data. Canonical
cloud publication stays gated until the server rejects every incompatible
writer and the oldest supported released clients pass the round trip.
[General MIDI acceptance](midi-production/IMPLEMENTATION_STATUS.md#concurrent-writers-and-release-packaging)

## Release provenance and limits

The [official appcast](https://www.mixroom.ai/downloads/appcast.xml) identifies
macOS **1.3.10+60**, a 276,886,744-byte archive. Downloaded SHA-256:
`e20716c58960334a1b910c263e6173ca3241561a030a239fc375ddbd875212da`.
Its Info.plist agrees with that version/build. Sparkle's Ed25519 signature verifies
against the repository public key. `codesign --verify --deep --strict` failed on
the extracted published artifact; this remains an existing artifact-validation
gate, not a cloud-code fix or a claim of released-binary execution. Duplicate
test-owned extractions/archive were removed after recording provenance.

The nearby release source `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` declares
**1.3.10+61**, so it is explicitly a release-source reconstruction, not proven
source provenance for the published +60 binary. Its unmodified cloud service hash
is `c0e761620f37ce91a0ea3bc942489ed6b31113a0cd8bbf01f0c1183fa9273d5b`.
Tests use its actual service/models/library reader/persistence with the current
installed dependency configuration and fixture session bearers. They do not test
its login UI, local DAW UI/export, or exact packaged dependencies.

The [published version policy](https://d22u50embnfa6f.cloudfront.net/app-update/version-policy.json)
lists iOS/Android minimum **1.1.0**, latest **1.2.3**. Available released mobile
artifacts did not establish a complete supported inventory. No new minimum was set.
Windows is outside current supported scope; registration remains deferred.

Actual released macOS execution against loopback remains blocked by artifact
validation and the lack of a verified per-process test transport/library isolation
for that binary. Do not change system trust/proxy settings, install over the user's
app, or run its unconfigured production endpoints to manufacture compatibility
evidence. Mobile runtime/auth-return and released-binary cases remain unexecuted.

## Executed versus retained evidence

Current affected app checks: **276 unit/widget**, plus **11 real
Dart/Worker/DynamoDB delivery cases**. Responsive renders cover 320/768/1280 widths,
collapsed/expanded families (including incomplete-index Retry), long Owner names, keyboard visibility and 1.3× text.
Native and rendered screenshots were visually inspected; mobile renders are not
mobile runtime evidence.

The focused reconstructed release-source case verifies legacy personal
upload/list/download, Owner reads after explicit grouping, actionable shared-write
and deletion rejection without a second upload, recipient exclusion, flat-reader
container exclusion, and an old local write followed by current-reader reopening with its unknown base and work preserved. **14 actual DynamoDB checks** cover
personal/workspace legacy completion/abort, pre-change uploads, grouping races,
late writes, quota/reservation conditions, pinned receipts and compatible restore.
One case may contain multiple assertions; these are not inflated into test counts.

The consolidated current macOS correction journey uses production Owner/UI
preparation/invitations, verified Frozen download, real Editor publication, Owner
role change and refresh, receipt acknowledgement, private work preservation,
continued Viewer playback, independent-copy edit/reopen and recipient delivery.
Every playback observation exceeds 250 ms, increases JUCE callbacks and has nonzero
output. Source contents/inventory/mtimes remain unchanged during listening/export/
copy; publication/provenance changes are recorded separately. The ordinary disabled
debug build is restored and owned services/keep-awake assertions are released.

Prior family evidence is retained at `/private/tmp/pro117-family-sharing-vy1smrdv`:
1,093 app checks (including the 11 delivery cases), 406 focused backend, 158 actual
DynamoDB, two SDK, 21 Worker, 64 native lifecycle, three authentication UI and 190
protected-reader checks. Reused scopes require matching relevant source/configuration
hashes; they are not counted as fresh executions. Production backend/Worker/proxy
contracts remain unchanged. The changed opt-in fixture and native runner receive
fresh delivery/runner checks. Auto timer evidence is reused: only access-banner
display changed in the DAW, with no scheduling/lifecycle mutation.

Known wider-suite findings remain separate: Toss same-plan one-time renewal, 192
inherited Dart analysis findings and eight inherited OpenAPI findings. Affected
analysis must add none. Initial fixture/harness failures and disk-pressure failures
are retained as diagnostics, not passes.

## Repeatable checks

Use the pinned SDK and explicit local Node/Python/DynamoDB toolchains from the
[testing playbook](testing_debugging_playbook.md). For the short native correction
journey, set `DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=true` and run
`node tool/run_owner_cloud_native_verification.mjs`. This mode does not repeat
unchanged Auto timer intervals. It still requires an awake, unlocked macOS desktop
and restores the ordinary build on success/failure. Current runner defaults use
normal enabled configuration; provide `OWNER_NATIVE_RESTORE_DEFINES` only when an
explicit alternate/disabled recovery profile is intended.

For reconstruction, start an isolated DynamoDB Local server, then set
`RELEASE_CONTRACT_SOURCE=6a22d97d`, `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` to its loopback
endpoint, `OWNER_NATIVE_FLUTTER`, `DOWNLOAD_TEST_NODE` and `DOWNLOAD_TEST_PYTHON`, and
run `python tool/run_released_cloud_contract_verification.py`. It copies source
into owned temporary storage, routes only test origins, stores synthetic bearers
in a 0600 configuration, records hashes/limitations, and cleans only its resources.

Android manifest merging/native forwarding compilation executes with
`./gradlew :app:processDebugMainManifest :app:compileDebugKotlin -x :app:compileFlutterBuildDebug`
in `android/`. This validates affected native/configuration code; it is not a full
APK/runtime pass. Full packaging initially hit disk pressure; offline compilation
needed an uncached Android test-runner dependency, resolved for the final pass.

The machine report, exact source/artifact hashes, sanitized screenshots, commands
and final counts are under `/private/tmp/pro117-corrections-tpq06pct`. See the
[rollback runbook](cloud_project_rollback.md) for retained-data requirements and
the compatible protected floor. Peer review may begin with these release gates
visible; this report does not declare deployment/activation or full R27 completion.

The subsequent [app UI review](evidence/pro117_ui_review_20261013/review.json)
changes presentation and uses the same guarded callbacks. It adds no protocol,
project-file, registry or journal format, feature switch, minimum version or
publication-scheduling change. The compatibility inventory and outstanding runtime/
released-client gates above therefore still apply. The focused current macOS
journey and disabled-build restoration pass after these UI corrections.

### Complete UI review — 2026-10-13

The new Can Edit/library ownership rows, inset People controls, disabled states
and device-download labels change presentation only. Managed-cache protection,
legacy defaults, publication protocols and supported rollback floors remain
unchanged. The [UI evidence](evidence/pro117_ui_complete_20261013/review.json)
separates current macOS execution from phone/tablet renders. No mobile runtime
or released-binary compatibility claim is added by these screenshots.

### Real-account test readiness — 2026-10-13

Read-only AWS inspection confirms that the configured live API belongs to
`mixroom-app-api-prod` in `ap-northeast-2`. It serves the legacy personal/workspace
cloud endpoints. It has no grouped sharing, request, upload-session or private
download-authorization routes, and CollaborationTable has no `group_entity_idx`.
Its four existing indexes are ACTIVE, and table deletion protection is enabled.
No separate `mixroom-app-api` staging stack was discovered in this account/region.
This inventory does not establish that no other test environment exists.

The sharing backend is implemented locally; a feature-enabled app alone cannot
test sharing with production accounts. Real-account testing requires a reviewed
environment update: the additive index, compatible accounting-aware writers and
sharing/upload/authorization handlers, configured private HTTPS Worker delivery,
secret references and storage allowlists, explicit Owner accounting readiness,
and controlled server/client enablement. Email scheduling remains disabled for
the personal sharing test unless separately authorized.

The normal `lib/main.dart` macOS app was launched with existing authentication
and the real device library. All new cloud entry flags remain disabled. The
temporary manual fixture app and its owned services were stopped after the user
requested actual account testing instead.

Local SAM lint passes for both source and built templates. A Python 3.12/x86_64
shared-runtime build for `CloudProjectSharingFunction` passes and contains the
common backend source/handlers and dependencies. It is not a full-stack deployment
or live runtime/IAM test. The initial all-function build exceeded available disk
while duplicating identical runtimes; only its generated failed output was removed.

Read-only inventory, dependency/source hashes, build log and runtime ZIP are
retained in `/private/tmp/pro117-real-account-readiness-rxdNWJ`. The runtime ZIP
SHA-256 is `e858c7b45c1d261d96568b4efe8c073dd4b1c8ad917c2b62b341cb66fdafe044`.
No change set, AWS resource update, Worker publication, account creation, email
send or production feature activation was performed. Staging versus production
rollout remains an explicit user decision, followed by review/approval of the
concrete environment change. Existing release and compatibility gates remain.

### Deployed-backend compatibility preflight — 2026-10-13

The actual deployed Collaboration Lambda source and Original SAM template were
downloaded read-only for comparison; no account/session/project records or secret
values were read. The native authentication defaults remain compatible. The new
sharing bearer helper adds consistent read-only validation without replacing the
legacy authentication path.

All 92 deployed API routes retain their handler/API binding. No deployed resource
is removed or changes type. Existing table identities, primary keys, retention,
TTL and indexes are preserved; group membership adds its index. Four fast
infrastructure regression checks now pin this sanitized deployed contract.

Fresh verification passes **123 affected backend unit checks, four infrastructure
contract checks and five actual DynamoDB Local checks**: 132 checks, no skips.
Two of the transaction cases execute the actual deployed repository to initialize
synthetic personal/workspace uploads, then complete them with current code after
the backend update/reconciliation boundary. Bytes, identity, revision and accounting
agree. The other cases cover bodyless legacy completion/abort, mixed upload
protocols and rollback readiness/reconciliation. These are backend upgrade checks,
not released-app binary or real provider execution.

A review-only disabled cloud template was prepared over the deployed baseline.
It updates Collaboration/Admin cloud writers and the additive Collaboration index,
adds six cloud functions, preserves the other 61 deployed resources, uses previous
values for existing parameters, and keeps new entry flags false. It excludes the
four unrelated Producer Training additions that a blind full-template update would
also introduce. Source, built and cloud-only templates pass SAM lint. No actual
CloudFormation change set was created; remote drift, packaging, IAM/storage/runtime
validation and approval still precede deployment.

The [sanitized preflight evidence](evidence/pro117_backend_readiness_20261013/checks.json)
records exact counts, hashes, executed/reused evidence and diagnostic retries.
This pass changes test/evidence files only; no compatibility defect requiring a
production-code correction was reproduced. The real-account sharing journey is
still unavailable until its environment is deployed/configured and explicitly
enabled. Previously documented mobile/released-client gates remain open.

### Authorized real-account setup — 2026-10-14

The user subsequently authorized deployment for real-account testing. The
additive `group_entity_idx` is deployed and ACTIVE. The reviewed cloud-only
backend update completed successfully, preserving all existing tables and all
168 transformed legacy API method definitions. Five existing functions received
the compatible runtime; six sharing/publication/delivery functions were added.
Unrelated Producer Training resources and the existing installer Worker were
preserved. Lambda runtime hashes, environment sizes and disabled HTTP boundaries
were verified live before entry activation.

Genuinely new native accounts now atomically establish an empty ready owner
ledger with their account. Existing or migrated identities never receive a
zero-reset ledger. Six account-birth unit cases and four actual DynamoDB cases
cover this boundary. Explicit guarded operator reconciliation then established
ready accounting for all 1,380 existing identities; one throttled operation was
retried separately. No plan, account, project, grant or storage object was changed
by reconciliation.

Live SAM transformation exposed a schedule defect: intrinsic-valued `Enabled`
properties generated enabled rules even with false parameters. The unexecuted
change set was rejected. Explicit conditional `State` properties corrected both
schedules; seven infrastructure checks, SAM lint and the actual transformed/live
rule checks pass. Project email scheduling and delivery remain disabled.

The company account-owned deployment token is stored in SSM and restricted to
`cloud-project-downloads`. The Worker was deployed disabled, configured with its
service secret, then enabled after backend activation. The app's normal Dart
user agent receives the expected disabled/authentication responses; an invalid
bearer is rejected through the live backend without fetching an object. Python's
default user agent received Cloudflare 1010; no security setting was weakened.
The existing installer version remains `7e1cbe67-4948-4c3c-a0ce-89c872164553`.

The normal macOS debug app was built with real API/gateway URLs and explicit
sharing flags. Source defaults remain false. The deployed runtime ZIP SHA-256 is
`709af0cde5efa4742302ee33278723eb634c327b034ebf2d9e914fee91436867`.
Fresh local evidence includes 186 affected backend cases, nine actual transaction
cases, seven infrastructure cases and SAM/build/whitespace checks. The wider
App API run has 830 passes and the unchanged known Toss failure. Unchanged Dart,
native, Worker and SDK evidence is reused, not counted as newly executed.

This setup enables the user's personal testing. It does not yet establish a
successful real-account Owner-to-recipient publication journey or actual
released-client/mobile compatibility. Live Postmark/inbox, released clients,
mobile runtime and the other documented release gates remain open. No Git push
or remote PR was performed. Operation-owned commands and sanitized results are
retained under `/private/tmp/pro117-real-account-readiness-rxdNWJ`.

### Shared-code Share correction — 2026-10-14

An unchanged Owner Share action compares the live working content, title and assets
with accepted publication baselines. A routine startup/UI checkpoint alone cannot
require publication. The comparison does not persist the project or migrate
automation; normal save callers retain their existing migration behavior. The
correction is shared Dart code for macOS/iOS/Android and adds no project-file or
API fields, route, update-policy change or legacy upload fallback.

The user deferred mobile runtime to later device testing. Exact released-binary
execution and the existing release-artifact provenance limits above remain open.
Provider acceptance of a controlled, labelled test email is recorded separately
from invitation-event/inbox/link acceptance. General email delivery remains off.
See the [current readiness evidence](evidence/pro117_share_readiness_20261014/review.json)
for executed versus reused checks and native outcomes.


## Local audit corrections — 2026-10-14

A01–A18/R01 preserve ordinary personal/workspace defaults and the existing legacy
ungrouped conflict flow. Member-aware consumers may use optional `display_name`;
canonical `name`, upload fingerprints and required payload fields are unchanged.
Existing untagged asset baselines and retained receipts remain readable under the
protected correction floor. No migration or production activation occurs here.
Focused local regression evidence is not a new claim of released-binary or mobile
runtime compatibility. Those acceptance gates remain open.

## Operational gaps closed — 2026-10-15

Six cloud Lambdas now use the exact candidate exercised by the backend and actual
DynamoDB Local tests. The destination Lambda has the dedicated link-key setting
and exact-parameter SSM read policy; no key rotation or secret value read occurred.
The pre-existing enabled email runtime/schedule is now also persisted as
`CloudProjectEmailDeliveryEnabled=true`. Existing 213 API methods, 19 table
definitions, legacy Lambda definitions and other runtime environment values are
unchanged. Five scheduled invocations completed without errors or throttles.

Two old-source/current-backend bridge cases and four previous-live retained-record
replays passed. These establish the exercised protocol/storage boundaries, **not**
released-binary or physical mobile compatibility. No new minimum version or update
policy was set. The explicit enabled build profile replaces private temporary
build defines; bare builds still use disabled source defaults. See [October 15 deployment evidence](evidence/pro117_gap_closure_20261015/README.md).

Next validation remains the actual unchanged supported client/device against the
same backend, then current mobile runtime and peer review. Successful unauthenticated
HTTP smoke checks and inspected IAM configuration do not prove an authenticated
live link-only journey; that remains a separate live acceptance check.

## Legacy Original preparation correction — 2026-10-15

Workflow testing found an Owner preparation guard that rejected older records without `member_kind`, despite the existing validated source boundary accepting them as Originals. W01 applies that same absent-field default during explicit preparation; invalid explicit kinds remain rejected and completion alone attaches the member. HTTP, actual DynamoDB and the completed native Owner journey verify it locally. No deployment occurred. Ordinary old-client source tests and real backend contracts do not replace exact released-binary or physical mobile execution. [Evidence](evidence/pro117_workflow_audit_20261015/README.md).

Workflow-audit UI follow-up W02: Recent retains loading until its first authoritative history read, with account-change/error handling; regression and affected Projects suites are recorded in the current workflow evidence. This changes no stored format or publication/lifecycle behavior. Fresh affected analysis retains 193 inherited findings and adds none. The current normal Mac build includes this follow-up; the iPad has not been updated in this pass.

### Single-member card correction (2026-10-16)

A family remains a group for backend/accounting/authorization even when rendered
as one compact card. No project/cache schema, legacy endpoint, grouping, quota,
role, publication or release policy changes. Ordinary associated Owner folders
are included in device-status presentation. Existing local/cloud conflict and
confirmed group-deletion paths are reused. The [156 affected checks](evidence/pro117_family_card_20261016/README.md)
do not add native or exact released-binary runtime acceptance.

## Browse default — 2026-10-16

The updated library opens at Browse / On Device. Legacy navigation and demo-only
startup remain unchanged, including when cloud or sharing is unavailable. No
project/history schema, permission, release policy or backend change is required.

### PRO-11 read contract gate — 2026-10-16

The first comments client requires snapshot `project_binding` and is gated by
`CLOUD_PROJECT_COMMENTS_ENABLED=false`. Older staged responses without that field
are rejected without replacing a complete cached snapshot. Portable schema v1
is unchanged. Cloud views are currently read-only; bundle materialization and
outgoing sync are not included. Default-off builds preserve existing local
comments behavior and shared-project opening rules.

PRO-11 outgoing root increment (2026-10-16): pending cloud roots live once in the
account/canonical journal outside music-cache replacement. Unknown journal schema,
corruption and mismatched identity block writes without dropping data. Read caches
from the earlier slice acquire create capability only after a successful compatible
read; an unverified first offline cloud opening remains read-only. Default-off
builds retain the journal. Cloud portability/materialization remains deferred.


PRO-11 moderation client review (2026-10-17): new controls depend on the
existing authenticated moderation capability and advertised operations. Missing
older cache/server capabilities disable moderation. This increment changes no
music JSON, `.mixroom` layout, portable schema or release-client workflow; the
recorded older-source bundle checks remain applicable and were not rerun for UI
and queue-only changes. Backend authorization remains authoritative for every
write. Cloud comments stay default-off; released-binary/device gates remain.
[Incremental evidence](evidence/pro11_moderation_20261017/README.md).


## Workspace sharing (PRO-214)

PRO-214 workspace sharing uses explicit discovery opt-in (`include_workspace=true`). Older clients keep Personal sharing results and their ordinary ungrouped workspace workflows; workspace grouped results must not enter an older parser or invalidate a mixed discovery page. Legacy grouped writes remain blocked with update guidance. Updated clients validate workspace identity through descriptors, receipts, cache provenance and recovery. Local tests do not establish exact released-binary, physical-device or live-service compatibility.

Advanced local MIDI performance is restricted to independent portable bundles while released-client round trips are pending. A compatible copy retains editable notes and Mixroom instruments under a new project identity.
