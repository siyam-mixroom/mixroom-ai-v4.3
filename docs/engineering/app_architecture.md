# App Architecture

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-16
Update trigger: Update this when navigation, state ownership, service
boundaries, backend contracts, or top-level product surfaces change.

## Shape Of The App

Mixroom is a Flutter app with native audio processing. The Flutter layer owns
screens, user workflows, app state, persistence orchestration, cloud calls, and
most product logic. The native engine owns low-latency audio work and platform
audio details.

The cloud compatibility preflight pins deployed API/table identities and verifies
old upload initialization followed by current completion. It changes tests and
deployment-review evidence only. Existing authentication and service ownership
remain unchanged. The sharing backend, private Worker delivery, scheduled email
and branded handoff are deployed. Ordinary app builds now enable sharing without
feature defines; optional false overrides remain for tests and rollback. Installed
clients must receive the updated build. Server authorization and operational
disable controls remain authoritative.

Top-level surfaces:

- `lib/main.dart`: app bootstrapping and global initialization
- `lib/screens/`: route-level product screens
- `lib/widgets/`: reusable UI and large embedded surfaces
- `lib/helpers/`: application services and workflow helpers
- `lib/models/`: shared app data models
- `lib/ai/`: chat, AI actions, local models, and cloud AI orchestration
- `juce_audio_engine/`: Flutter plugin and native JUCE implementation
- `backend/app_api/`: authenticated app backend
- `backend/llm_proxy/`: AI proxy and model/tool contract
- `cloudflare/cloud-project-downloads-worker/`: authenticated private streaming
  delivery; Python App API retains account and cloud-permission checks
- `admin_site/`: employee-facing operational UI

## Main Client Areas

### Projects

Entry points:

- `lib/screens/projects.dart`
- `lib/helpers/project_manager.dart`
- `lib/helpers/cloud_project_service.dart`
- `lib/helpers/project_version_store.dart`

The projects surface owns project list UX, project open/create flows, local
project metadata, and cloud sync touchpoints.

The internal Original upload protocol now retains a verified completed receipt
for revision-pinned authenticated downloads. A separate Cloudflare Worker calls
the read-only App API authorization handler on every manifest/GET/HEAD/range,
then streams the selected immutable object with no client-facing storage URL.
Infrastructure-template switches remain disabled until explicit operational
activation; the existing production deployment is enabled. Existing personal/
workspace download routes and the installer Worker are unchanged. Owner, direct
Editor/Viewer and link-Viewer opening require current authenticated authorization. See
[Project And File Model](project_file_model.md) for the delivery/cache contract.

The owner app path now reuses Projects opening/conflict dialogs and existing
bundle import/recovery. `CloudProjectService` gates the HTTPS transport;
`AuthenticatedCloudDownloader` verifies streamed bytes; `VerifiedCloudProjectCache`
serializes the account/group/project cache; `CloudProjectImportContext` stages
identity/revision with content. Per-project writes serialize final replacement
against local saves. Auth generation guards survive token refresh but cancel on
logout/replacement/disposal. Normal builds include the production HTTPS gateway
and upload-origin allowlist and enable verified Owner/Viewer/Editor entry. Grouped
Owner caches remain locally editable while unsupported legacy cloud publication
is blocked. Enabling an entry point never establishes project permission. See
[cloud deployment/rollback](cloud_project_rollback.md) for mandatory later gates.

Cloud family presentation uses the authoritative published-member count. A single
member uses the ordinary project card; only multi-member families expose expansion.
Nested member rows inherit the visible parent Owner/role. Owner presence/freshness
uses ordinary associated local projects as well as protected recipient bindings.
Card/menu opening stays on the existing local/cloud conflict boundary; presentation
never creates or upgrades permission.

### Audio Editor

Entry points:

- `lib/screens/audio_editor.dart`
- `lib/screens/audio_timeline_pro.dart`
- `lib/widgets/effects_panel.dart`
- `lib/widgets/sample_browser_panel.dart`
- `lib/helpers/audio_project_persistence.dart`

The editor owns timeline UX, clip and row editing, import/export entry points,
AI-assisted production workflows, and most user-facing audio production state.

PRO-167 keeps recoverable audio failures within the existing editor, route
coordinator, and native lifecycle queue. Backgrounding pauses transport and
capture; return or Play restores the device without rebuilding the live project.
Pending AI flows retain their request and transaction state within this editor
session and wait for foreground/audio readiness at safe execution boundaries.
Stop, access loss, and editor exit still cancel work. See the
[recovery analysis](pro167_audio_lock_screen_analysis.md) for evidence and limits.

### Account And Auth

Entry points:

- `lib/screens/auth_gate.dart`
- `lib/screens/login.dart`
- `lib/screens/account.dart`
- `lib/helpers/auth_service.dart`
- `lib/helpers/app_user_service.dart`
- `backend/app_api/src/handlers/api_auth.py`
- `backend/app_api/src/common/auth.py`

The client uses app API auth endpoints for modern app auth. Cognito remains in
the repo for employee auth and compatibility paths.

### AI

Entry points:

- `lib/ai/chat_pipeline.dart`
- `lib/ai/cloud_llm_service.dart`
- `lib/ai/v3/ai_v3_planner_service.dart`
- `lib/ai/project_state_builder.dart`
- `lib/ai/assistant_action_timeline_reducer.dart`
- `backend/llm_proxy/src/handlers/api_responses.py`
- `backend/llm_proxy/src/handlers/api_mix_resolve.py`

The Flutter app builds deterministic project facts and executes validated
actions. The backend owns V3 semantic instructions, the canonical provider tool
schema, model/runtime policy, and provider calls. Already released context-only
clients send `mixroom_v3_context_v1` and remain on frozen backend contract v3.
Updated clients send `mixroom_v3_context_v2` to the current contract through
authenticated `/v1/llm/v3/responses`; older provider-shaped clients remain on a
third, separately gated legacy path. Backend V1 and V2 support must precede the
updated app release. Adaptive, compact, retrieval, and capture planners are not
shipped in Flutter.

Current V3 commands are reversible and explicitly classified for immediate
local execution. The client prepares the complete plan, rechecks its state
digest, executes one atomic transaction, verifies exact readback, and only then
adds the completion receipt to chat. The existing pending-plan UI remains
available for a future command explicitly classified as requiring confirmation.

## Backend Areas

### DAW Shared Access

`DawProjectAccessContext` is supplied by authenticated opening before the
editor loads content or starts native audio. `DawProjectAccessPolicy` validates
the account/session generation and exact account/group/member/revision
association. Project JSON supplies cache identity, never permission. An explicit
shared opening without a valid context fails closed. Ordinary local projects
retain their existing behavior. The authenticated downloader supports verified
Owner, direct Editor/Viewer and link-Viewer access to individual family members.

The same policy guards editor mutation entry points, undo capture/execution and
history traversal, direct native editing callbacks, and DAW-owned persistence.
Persistence rechecks after asynchronous preparation and acquisition of the
existing project lock. Compatibility remains a separate restriction. Viewer
solo/mute uses a listening overlay; graph hydration, transport, meters and
read-only effect inspection continue normally. Viewer render/inspection work
uses temporary storage rather than changing source assets.

Independent Viewer copies use `daw_project_copy.dart` and the existing bundle,
duplication and compatibility helpers. They allocate fresh local identity and
history, remove cloud/access/family metadata, and write rendered promotion only
to the destination. A successful copy opens a fresh editable editor. Recipient
navigation, Editor publication and permission-reduction refresh use these existing
boundaries. `CLOUD_PROJECT_VIEW_MODE_ENABLED` defaults to true for normal builds;
it never grants editing to an established Viewer context. Trusted retained
managed caches also remain openable read-only in disabled builds; editor startup
validates their registry/context, association and session independently of that
entry flag. The 2026-10-11 correction adds no AI planner or execution boundary;
the current AI ADR, adaptive-planner and capability-matrix contracts still apply.

### App API

`backend/app_api` handles users, auth, entitlements, billing, feedback,
collaboration, admin APIs, feature flags, project telemetry, and webhooks.

### LLM Proxy

`backend/llm_proxy` handles cloud AI requests. Keep model/provider behavior
server-side unless there is a deliberate local-only feature.

### Admin Site

`admin_site` is an employee-facing operational surface. It should use admin API
contracts rather than duplicating backend business logic.

## Rule Of Thumb

Put UI state near the screen, workflow state in helpers/services, persistent
shape in models, and low-latency audio behavior in the engine. If a change needs
the Flutter app and the engine to agree on behavior, document the method-channel
contract in [Flutter/native bridge](flutter_native_bridge.md).

## Verified recipient opening (PRO-117)

The following initial backend/UI descriptions record the original gated rollout.
Current defaults and deployed state are described above; the complete current
contract is in [the sharing API consumer](cloud_project_sharing_app_api.md).

Gated direct-Viewer opening uses the existing authenticated manifest/content
service and cache coordinator. Recipient bundles live in account-partitioned
managed library folders; a versioned registry outside source content binds
verified owner/Viewer access to the exact local folder/ID and imported revision.
Pending bookkeeping participates in existing staged-file recovery. One shared-aware
resolver handles online/cached/On Device opening before DAW policy/native startup.
Disabled entry or missing listing cannot confer local edit permission. Ordinary
Owner/local paths and public backend contracts remain unchanged. See the
[project file model](project_file_model.md#verified-recipient-caches) and
[rollback boundary](cloud_project_rollback.md#managed-recipient-cache-rollback-boundary).

The independently disabled sharing handler now provides direct Viewer invitation
and current shared discovery for one published personal Original. It reuses
read-only app authentication, account/profile/claim records, download receipt
validation and CollaborationTable transactions. Activation, grant, durable retry
receipt and email intent commit together. The existing user index is discovery
only; returned projects are reauthorized. No app sharing UI, new notification
system, paid-plan gate or email sender is activated by this backend boundary.

## Initial gated Viewer sharing Projects UI (historical: 2026-10-10)

Projects now has a disabled Viewer invitation/discovery consumer in the existing
cloud service. Its in-memory attempts retain one UUID through uncertain retries
and panel reopening. A manifest-only Owner preflight precedes invitation input;
the backend transaction remains authoritative. Shared with Me has separate rows,
cursors, errors and account/session cancellation, and never contributes recipient
projects to legacy storage or upload entitlements. One visible-tab list drives
controls and pages, with a horizontal strip on narrow layouts. Existing protected
cache/editor entry supplies copy and export initial actions. The flags default
to false and no backend protocol, deployment or permission architecture changed.
See [the API consumer contract](cloud_project_sharing_app_api.md). Final navigation,
Editor access, full sharing panels and live Postmark/inbox validation remain unfinished.


## Cloud invitation handoff

Typed `mixroom://projects/{group}/members/{project}` classification precedes
education acceptance. `OpenMixroomService` owns native ingress, the small
`ProjectInvitationDestinations` notifier retains one credential-free 24-hour
preferences target, SignedInShell selects Projects, and Projects resolves the
exact authenticated descriptor through CloudProjectService. AuthGate naturally
retains the target through sign-in and required-profile completion. Resolution
and verified cache opening use the existing account/session generation guard.
New links cancel unresolved work and wait behind an open editor's normal back
flow. Explicit links require current authorization and cannot use cached/raw
fallbacks. Protection of existing managed caches remains independent of entry flags.

### Explicit Owner publication boundary

`OwnerCloudPublication` shares account/project operation serialization with verified
cache replacement and uses the existing project-file write boundary only for
snapshot capture and provenance acknowledgement. Network operations hold no file
lock. Projects preparation/manual sync and DAW Auto/exit saves call this coordinator;
legacy projects stay on their existing protocol until explicitly prepared. Durable
UUID intents/immutable bundles live outside sources and recipient access records.
Server permission, revision and quota transactions remain authoritative. Entry flags
default on for normal builds; grouped/managed-cache protection does not depend on
those flags.

## Editor device drafts in managed cloud caches

Editor opening uses the existing exact-project destination, download verifier,
managed-cache coordinator and DAW access policy. The additive `include_editor=true`
resolution opt-in leaves older Owner/Viewer consumers unchanged. Normal builds
enable Editor entry; explicit disabled overrides preserve cache protection.
Current verified access and imported revision/integrity are separate registry fields;
local Editor persistence retains its imported base and never calls upload routes.

The existing cache registry owns import bookkeeping and account/local bindings.
Content, title and asset baselines detect drafts before replacement. Private recovery
snapshots live outside source caches, with assets and a completion marker, without
consuming a local project slot. Recover device draft creates an independent editable
copy through the existing copy limit. Permission refresh on reopening can downgrade
access; transient offline failures retain only previously verified local editing.
Managed protection remains active in disabled builds. Manual/Auto Editor publication
uses the existing role-aware publication coordinator; foreground/manual access
checks can reduce an open session. Live permission upgrades remain deferred.

## Shared access checks while the DAW is open

The enabled-by-default `CLOUD_PROJECT_ACCESS_REFRESH_ENABLED` switch allows foreground
and explicit manifest-only checks for validated managed Viewer/Editor contexts.
`SharedCloudAccessRefresh` coalesces requests and owns the existing six-second
account/session-bound cancellation budget. It introduces no polling, importer,
backend endpoint or permission store. Current access remains separate from the
imported revision; only verified reopening may upgrade access.

The shared reduction path freezes the central DAW policy synchronously, stops
new publication and quiesces native input/editor windows before registry waiting.
It retains restrictive access, preserves the working model/undo/assets privately
and resolves uncertain uploads through existing status/abort recovery. Historical
receipts may acknowledge a committed base without restoring Editor permission.
Availability failures keep established device drafts; recovery failure keeps the
window frozen and blocks destructive exit/copy until Retry succeeds. Playback
hydration and native graph loading are unchanged. See the implementation plan,
project-file model and rollback runbook for evidence and activation gates.

## Role-aware sharing integration

The existing cloud service now supports role-validated Viewer/Editor invitation
operations, both-role conditional removal and explicit Editor discovery opt-in.
Viewer wrapper defaults remain compatible. `discoveryRole` is a display hint; the
verified downloader/cache policy still owns permissions and imported provenance.
The Share panel extends existing glass controls, and Shared cards reuse registry
draft state. No separate permissions service, importer, publication coordinator
or notification system is added.

## Direct-access management

The existing sharing handler delegates role/request transactions to the focused
`CloudProjectDirectAccess` boundary. Approval and manual role changes share one
grant transition; invitation/removal join its pending-request closure checks.
`CloudProjectService` supplies typed operations to the existing Share panel and
small Project Access/Review Requests surfaces. Request UI is not an authorization
service and never mutates the DAW context. Verified reopening and existing access
refresh remain responsible for upgrades and reductions respectively.

Link sharing reuses the sharing service and managed-cache opening boundary. Typed
share handoffs and validated capabilities stay outside project content. Opening
the Owner DAW Share | Export chooser has no save side effect. Choosing Share
starts required first-time preparation through the existing coordinator and
source-write boundary; an already-published project shares its accepted version
without another upload confirmation. Link fallback supplies View
only; current authenticated permission remains required before content access.

## Device-only sharing and library history (2026-10-13)

First Owner publication extends the existing journal/coordinator with an explicit
creation branch; it does not introduce another uploader or permission service.
Stable account/local identity and an absence-checked backend transaction create
revision one, followed by provenance-only local acknowledgement. Projects uses
one gated Recent/Browse/Shared tab list and a separate Browse source selection.
Device-local Recent lives outside source directories and delegates opening to the
existing protected resolver; it never carries authority or advances cached revisions.
See the sharing API consumer, project-file model and rollback runbook for contracts.

## Shared-family increment (2026-10-13)

Shared-family operations extend the existing publisher, journals, registry and protected resolver. Group counters and verified member records determine membership; source JSON and list roles confer no access. Editor-created candidates remain private until verified import. Cloud deletion preserves device work and uses bounded authoritative accounting. Recent is account/group scoped and remembers the last opened member.

### Shared-project presentation review (2026-10-13)

Projects cards reuse the existing glass surfaces and one owner/permission row:
Can Edit and View Only are display labels, separate from device-draft/cloud status.
Managed On Device entries show Shared Cloud and download presence; Recent uses its
device-local opening history rather than source-bundle timestamps. Neither labels,
requests nor listing metadata grant access. The complete responsive/native UI
inspection inventory is in [the UI review](evidence/pro117_ui_complete_20261013/review.json).
No service, permission or persistence ownership changes accompany these visual fixes.

## Projects phone header (2026-10-15)

The phone header keeps the sort button, Recent/Browse/Shared with Me tabs and
refresh/select button in one top row. Compact headers use smaller labels and
tighter gutters while retaining 48-pixel controls. Browse alone shows its source
selector below that row. Larger text remains wrapped/readable; other segmented
controls retain their default typography. This is shared Flutter layout for iOS
and Android, with no permission, publication or persistence changes. See
[focused layout evidence](evidence/pro117_single_row_header_20261015/README.md).


### Owner Share entry responsiveness (2026-10-15)

Projects and DAW Share render a cancellable glass dialog before asynchronous
resolution or retained family-journal checks. Already-published groups open access
management without constructing a live DAW snapshot, taking the source-write lock,
hashing assets, or routing through Upload latest changes. Existing journals and
newer local work are retained; opening Share does not initiate another save for
those groups. Current authorization still gates invitations and link operations.

For an unprepared local/legacy cloud Original or unfinished family preparation,
the explicit Share action starts the existing durable preparation flow without
a second Prepare click. Verified publication and local acknowledgement transition
to access management in the same dialog. Library refresh follows dialog closure
and cannot delay invitation controls. Failures retain Retry/conflict/recovery
behavior; preparation panels used outside this entry remain explicit by default.

## Browse default — 2026-10-16

Projects opens on Browse with On Device selected. Its PageController initial
index is derived from the same visible-tab list as the controls and swiping.
Recent and Shared with Me remain explicit destinations.

## Sample-library context reliability (PRO-166)

The editor's shared library builder omits an entire unavailable root after a
filesystem failure, while retaining healthy roots and instrument capabilities.
Snapshot text and lookup catalogs publish together; incomplete scans are usable
for the current request and are rescanned on the next request. Reselection renews
access and invalidates context. Account/session guards reject late restoration
results. This adds no backend or planner boundary.

PRO-166 audit: asynchronous default-root preparation reapplies defaults to the
latest user roots and validates the originating session. Removed folders stay
removed; shared grants release only after their last retained root is removed.
Startup bookmark results also merge into the latest roots only while their
original path/token still match, preserving newer additions and grant renewals.
