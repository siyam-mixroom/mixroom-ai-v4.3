# App Architecture

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-17
Update trigger: Update this when navigation, state ownership, service
boundaries, backend contracts, or top-level product surfaces change.

The editor imports locally selected MIDI through a native codec and commits the resolved instrument lanes and starting mix together. Finder drop and the file picker share the same preview and import workflow. A disposable debug project can retain a decoded MIDI performance alongside the editable clips and prepare audio locally. [Standard MIDI files](standard_midi_files.md) The editor resolves a bank by its signed bundle descriptor or explicit reference digest and shares verified content-addressed storage. Existing local performance projects load independently of creation eligibility. An unrecognized archive opens with the compatible projection and editing disabled. New advanced imports require an explicit editor choice, a verified asset and fresh authenticated flag data.

Split and copied archived clips retain a source lane reference while the editor assigns the child its own clip and note identities. Those references follow the usual editor mutations and serialization.

Native General MIDI preparation in the opt-in macOS editor passes a timed clip schedule through the existing JUCE loader. The same native clip admission and retirement rules apply to the schedule and its bank lease.

## Shape Of The App

Mixroom is a Flutter app with native audio processing. The Flutter layer owns
screens, user workflows, app state, persistence orchestration, cloud calls, and
most product logic. The native engine owns low-latency audio work and platform
audio details.

The V4 debug waveform meter runs on the editor machine. Flutter owns the temporary JUCE artifact and sends scoped measurements to the worker over the existing read-only query. [Composer evaluation](composer_v2/EVALUATION_SPEC.md)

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

Current editor, metadata and in-place bundle writers serialize updates by the
canonical local project path. The editor holds the project writer lock through
revision validation and the atomic replacement. A second process that read the
same earlier revision must reopen before saving. Older clients need the
independent compatible-copy path for projects with General MIDI archives.
[Project file model](project_file_model.md)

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

Local comments use a separate `ProjectCommentsController` and atomic sidecar store.
The editor supplies current clip geometry and original factual context; timeline
Comment gestures never call music edit callbacks. Comments is the first project
setting and replaces the main AI composer while enabled, independently of the
active timeline tool. Pins and light phone cards/lists share components with the
dark landscape panel, which retains the existing meter. Turning Comments off
restores the AI composer and draft. The local flow needs no account or network;
cloud discussion uses the account/canonical boundaries described below.
Comment pins and thread cards are projected into the timeline viewport, with
clip-row coordinates adjusted for vertical scrolling. This lets replies use the
visible area even when a project's track content is short.

The shared bundle writer carries portable discussion in optional
`meta.json.projectComments`, keeping the existing bundle version and legacy ZIP
paths. Local sidecars and canonical journals retain their formats. Fresh imports
materialize the metadata into the existing annotation importer; earlier root
sidecars retain precedence. Music updates preserve destination discussion.
Discussion bodies, private drafts and queues stay outside music JSON/fingerprints;
none of that data grants cloud authority. Optional clip `commentSource` metadata
records only current/source-ancestor identities and spans, following the existing
music save/Undo boundary so pins survive splits. Both children rotate comment
identity while music clip IDs keep their existing semantics. Pins and Locate
share one resolver; independent paste drops inherited lineage, while load and
identity-preserving Undo retain it. Posting itself still performs no music write.
See [bundle compatibility](evidence/pro11_bundle_compat_20261016/README.md).
See [split acceptance](evidence/pro11_split_anchors_20261017/README.md).

The disabled-by-default PRO-11 backend now has a separate comments handler,
canonical access adapter and base-table store. Its create/read foundation checks
personal, group/link and workspace read authority independently of music writes;
source/access/account records participate only as transaction conditions. A
thread/root/identity guard/receipt and document counters commit together. Reads
use signed revision-bound pages. App controllers are not connected to these
routes yet; their local-only boundary above remains in force. See the
[backend contract](../../backend/app_api/README.md#project-comments-backend-createread-foundation-pro-11).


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

When `AI_AGENT_BASE_URL` is configured, the editor uses `lib/ai_agent/` to connect to the FastAPI gateway. One LangGraph agent handles answers, planning, editing and production. The Flutter session recovers active runs and journals batches. The existing Flutter executor enforces project access, validates the digest, and verifies each atomic batch through the DAW. [Unified AI agent ADR](adr/0004-unified-agent-runtime.md)

Composer V2 delivers MIDI through those same commands. V4 row analysis can request a common bounded render window and reuse a measurement once the editor has verified source bytes, routing and resolved automation. [V2.1.1 verification](composer_v2/TEST_REPORT.md#music-intelligence-v211-closure)

The chat shows recoverable task-plan revisions and sends active task steering separately from queued follow-ups. A local completion inbox bridges the session to the existing project transcript save. [Reliability checks](ai_agent_refactor/RELIABILITY_TEST_REPORT.md)

The V3 compatibility path has these entry points:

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

The comments backend [create/read review](evidence/pro11_backend_review_20261016/README.md)
enforces the existing portable anchor/context and optional-language contracts.
Deleted-parent responses project a deletion timestamp with redacted message text.
These are boundary corrections within the existing service; no new service,
client state, permission or persistence format is introduced.

The subsequent [backend thread operations](evidence/pro11_replies_resolve_20261016/README.md)
add replies and versioned resolve/reopen inside the same comments service/route.
Reply parent checks and both member ACLs commit with HEAD/message/receipt writes;
replies do not advance the thread status version. Server commit ordering keeps
the retained root first. Typed acknowledgements contain only affected entities.
The app still uses its existing local controller; cloud client wiring is later.

The [edit/delete backend increment](evidence/pro11_edit_delete_20261016/README.md)
extends the same operation parser/store and receipt format. Message changes use
their own version; parent tombstones block fresh changes and redact child bodies
on snapshot and receipt reads. Last-message deletion detects surviving siblings
with a bounded, paginated query guarded by the existing HEAD transaction, then
tombstones the empty parent atomically. No new service, table, IAM authority or
app/UI wiring is introduced. Physical lifecycle cleanup remains a prerequisite
to activation.

The [historical import increment](evidence/pro11_imports_20261016/README.md) reuses
the operation parser/store and transaction/receipt protocol. A separate capability
derives import rights from the actual source project owner, not moderation. One
historical root or reply appends per request. Private parent source binding and
existing ID guards prevent cross-document merges or overwrites. Historical author
IDs/display never become account/profile keys or edit authority; the real importer
is stamped separately. Existing v1 portable fields plus additive provenance/origin
labels remain compatible with the unchanged Dart model. No new endpoint, service,
table, IAM authority, client/UI state or dependency is introduced.

The PRO-11 parent lifecycle increment reuses the hourly cloud maintenance entry
point for bounded discussion cleanup. Private HEAD source metadata maps the
separate table to authoritative personal-family or workspace parents. A terminal
transaction precedes body/receipt removal; the existing checkpoint resumes
unfinished partitions. Access removal and member deletion do not delete a
surviving shared discussion. See [lifecycle evidence](evidence/pro11_lifecycle_20261016/README.md).

The [lifecycle review](evidence/pro11_lifecycle_review_20261016/README.md) tightens
cleanup progress for large byte-limited pages and permanent per-document errors.
It changes only the existing maintenance helper; public routes and UI are unchanged.

### PRO-11 cloud read foundation — 2026-10-16

`ProjectCommentsService` performs one authenticated, fully validated paginated
read per editor opening. `CloudProjectCommentsTarget` treats project JSON as hints
and validates the server's account/canonical/source binding; shared recipients
also retain verified DAW context. `ProjectCommentsCloudReader` owns account-scoped
derived read views outside replaceable project caches. The controller renders
cached/current snapshots in the existing comments surfaces, with cloud mutations
disabled for this increment. Feature flag `CLOUD_PROJECT_COMMENTS_ENABLED` defaults
false. No polling, music source mutation or new project-list entry is introduced.
See [acceptance](evidence/pro11_cloud_read_20261016/README.md).

PRO-11 posting increment (2026-10-16): `ProjectCommentsCloudOutbox` owns one atomic
account/canonical journal for pending and acknowledged root creations and new-root
drafts. Member read caches remain separate; the controller merges own entities
without losing fetched replies or replacing newer tombstones. Only `create_thread`
is enabled in this slice. Read failures and request timeouts do not invalidate a
cached outgoing session. See [acceptance](evidence/pro11_cloud_post_20261016/README.md).

The [cloud reply extension](evidence/pro11_cloud_replies_20261016/README.md) reuses
that outbox for `add_reply`, with frozen command payloads, offline root dependencies
and per-thread drafts. Reply capability is checked separately from root creation
and music editing. Sparse receipts merge only affected entities; the journal keeps
own messages and the necessary root, while read caches continue to restrict
offline history to the opened member. The existing composer and message metadata
show durable reply/status updates. Incoming reads remain reopen-only.

The [cloud resolve/reopen extension](evidence/pro11_cloud_resolve_20261016/README.md)
adds `set_resolved` to the same journal and authenticated operation endpoint.
Status changes wait for earlier writes to that thread and freeze the expected
server version. Pending status is a view overlay over the retained server base;
it never invents an acknowledged entity version. Sparse status receipts update
thread metadata while preserving fetched/queued replies. One pending status
action per thread prevents contradictory offline toggles. A confirmed version
conflict pauses for reopen/review; a new explicit action against a newer displayed
version gets a new operation ID. Cached resolution capability must be explicit.
Team and shared commenters retain their existing music permissions.

The [own-message change extension](evidence/pro11_cloud_edit_delete_20261016/README.md)
adds `edit_message`/`delete_message` to that queue and endpoint. Requests freeze
message versions independently of thread status; optimistic edits/tombstones
stay in the display overlay. Posted roots keep their replies on deletion. Only
never-dispatched creations may coalesce or cancel locally; private dispatch
history survives retry and the locked claim sends the persisted payload. Any
potentially sent command retains its UUID/body until receipt recovery. Confirmed
conflicts keep replacement text for explicit review/copy instead of silently
retrying against newer content. Explicit edit/delete read capabilities gate
offline actions. The existing feedback composer serves comment reporting; no
music/publication API or incoming polling changes. Whole-thread moderation remains
separate, and cloud comments remain default off.


The [cloud portable snapshot increment](evidence/pro11_cloud_portability_20261016/README.md)
adds an explicit `ProjectCommentsPortableSnapshot` boundary to existing exports and
independent copies. It captures the active editor's readable view or a library
member's retained authorized cache merged with canonical own work. Reading never
refreshes comments, repairs storage or dispatches the outbox. A null discussion
is deliberate and suppresses an untrusted project-folder sidecar. Source/session
checks surround preparation; invalidated results are removed. JSON transformation
and serialization run in a worker. Copies/imports keep independent IDs and
historical attribution; exact-unavailable source locations remain list-readable.
Explicit Keep Both and device recovery copies share this boundary. The publication,
autosave, cache replacement, version and same-family Frozen production paths retain
their previous behavior; their canonical materialization remains a later step.


PRO-11 owner historical client import uses `project_comments_cloud_import.dart`
for worker preparation and the existing canonical outbox for one-message durable
imports. Fresh server capability selects eligible local history; cached authority
can only resume a staged fingerprint/cursor. Actual ownership remains backend
controlled, including workspace uploader ownership versus moderator privileges.
Portable/downloaded device state is never adopted as source eligibility. A new
private `localHistorySource` marker identifies independent local discussions;
legacy local `draftsByAuthor` envelopes remain accepted. Managed caches and the
legacy cloud download import path cannot register local history. Original source
files remain intact, and canonical newer versions/tombstones always win overlays.
See [client import acceptance](evidence/pro11_cloud_import_20261016/README.md).

A closed-project library snapshot refuses a partially materialized historical
import and asks to reopen; the active editor can export its complete source
preview offline. Once all history is represented in the journal/cache, library
exports/copies proceed normally without network requests or journal writes.


PRO-11 first-publication handoff runs after confirmed publication and guarded local
association. `project_comments_publication_handoff.dart` coordinates one finite
attempt outside publication locks, using the existing reader, owner import and
outbox. The editor registers its current local or cloud controller; adopting cloud
state preserves its inputs, surface, selection and tool. Library publication drains
due work once without a background service. First-binding failures preserve the
eligible local source for offline reopening/retry; staged imports use the normal
canonical path. Same-owner personal-to-shared acknowledgement preserves the open
snapshot and capabilities without incoming reads. Music success is independent of
comment availability. [Evidence](evidence/pro11_publication_handoff_20261016/README.md).

Cloud publication also captures portable discussion through the existing helper
before taking the source file lock. Active editors supply their frozen readable
view; closed projects use the retained canonical cache/outbox, or a complete eligible
local history before any canonical binding exists. Capture performs no comment HTTP,
delivery, repair or draft persistence. Unreadable/incomplete history produces an
explicit absent annotation payload and an existing progress/notice message; source
discussion and canonical journals stay intact and music publication continues.
An empty editor does not invent a discussion. The immutable capture can outlive its
editor, while account/session/source-binding checks remain active. Owner/Editor/Auto
staging and legacy library/editor personal/team uploads use the same path. Retried
publication uses its original prepared bytes. The following checkpoints cover cache
preservation, version restoration and same-family cloud Frozen integration.
[Evidence](evidence/pro11_publication_bundles_20261016/README.md).


PRO-11 cache replacement preservation (2026-10-16): canonical discussion, route
views, outbox/retry metadata and private drafts remain outside replaceable music
folders. Verified Owner/Viewer/Editor replacements and legacy personal/workspace
downloads use their existing access, conflict and commit/recovery paths. In-place
updates keep destination annotation/recovery files. Downloaded annotations remain
portable input only; they cannot replace canonical state, dispatch work, refresh
discussion or authorize historical import. Normal editor reopening uses the
authenticated comments reader. Integrated regression and native download/reopen/
retry/playback acceptance verify the existing behavior; no production changes or
new synchronization mechanism are required.
[Evidence](evidence/pro11_cloud_replacement_20261016/README.md).


PRO-11 Restore Copy now uses the existing portable discussion boundary. The
library captures retained cloud discussion before taking the source file lock;
local discussion is frozen under that lock. JSON versions and legacy bundles
restore historical music with today's readable discussion as an independent copy.
Legacy bundles use music-only replacement, excluding old annotations. Source
canonical state, queues, retries and private composers remain untouched; restoration
performs no comment HTTP. Account/session/binding checks run through final commit,
and failed partial copies are removed. Existing music-only recovery remains usable
when current project JSON is damaged. No new synchronization or backend API.
[Evidence](evidence/pro11_version_restore_20261016/README.md).


PRO-11 same-family cloud Frozen integration (2026-10-17): creation captures current
readable source context through the existing publication snapshot helper. The
independent music-copy helper receives an explicit absent annotation snapshot;
portable discussion is then attached without remapping identities or granting local
history-import eligibility. Inherited locations stay source-member-labeled and
unavailable on the new member. The existing verified download and authenticated
comments reader establish the new member's canonical discussion on opening.
Pre-existing Owner Frozen members with eligible local history use ordinary
post-publication handoff, including family preparation and receipt recovery.
No discussion duplication, draft transfer between members, incoming refresh during
publication, new service or endpoint. Member-specific cached views and queues retain
their current offline/access behavior.
[Evidence](evidence/pro11_frozen_20261016/README.md).


PRO-11 moderation controls (2026-10-17) extend the existing comments controller,
reader and durable outbox. Backend-issued moderation and operation capabilities
control others' message deletion and explicitly confirmed whole-thread deletion;
ordinary shared/team read access does not grant them. Header trash remains a
single-message action. Cloud mutation is independent from music save, retains
private drafts and uses the same account/session cancellation, immutable commands,
version review and receipt recovery. No new service, endpoint, music mutation or
incoming refresh mechanism. [Acceptance](evidence/pro11_moderation_20261017/README.md).


PRO-11 comment assistance foundation (2026-10-17) adds an immutable
source/context builder and dedicated cancellable text-only client. Its new
handler/function shares the existing LLM HTTP API, authentication, provider and
accounting helpers while preserving existing chat/V3 resource blocks. It performs
no cloud-discussion lookup, music command, persistence or shared post. Response
IDs and opening/source/account fences reject stale results. UI/conversation
persistence and explicit V3 application follow later.
[Evidence](evidence/pro11_assistance_foundation_20261017/README.md).


PRO-11 comment assistance UI (2026-10-17) adds the Figma waveform action to
readable roots/replies and a temporary private surface built from existing chat
components. It uses the dedicated text-only service for every access role, owns
its keyboard/lifetime, and preserves comment surfaces, tools and composers. One
result is retained in memory for the current account/session/opening; no project
chat or music write occurs. [Acceptance](evidence/pro11_assistance_ui_20261017/README.md).


PRO-11 private saved suggestions (2026-10-17): The assistance view now performs a private saved-suggestion lookup before generation. A narrow helper reuses atomic comment-file storage in a separate account/discussion/member namespace outside music folders, read snapshots and journals. Matching answers restore without network calls; stale/unreadable state requires explicit regeneration. Accepted finite saves keep their original identity when the view closes.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): A device-only suggestion session owns the
immutable comment intent, per-attempt preparation, mandatory private preview and
explicit Apply. It forks existing V3 preparation without sharing normal chat or
pending-plan state, and uses the shared transactional executor with a private
result sink and source/session guards. Active application settles before autosave,
editor exit or access-recovery capture; its music actions keep existing Undo and
publication behavior. Executable plans and outcomes are not persisted.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

PRO-11 updated Figma composer/actions alignment (2026-10-17) changes only the
shared comment widgets and localized labels. The composer displays the comment
SVG plus unresolved-thread count and the inspected blue fill; All Comments stays
the accessible action/title. Counts use existing controller state, with no remote
refresh or persisted counter. Per-message trash reuses current delete permission
checks and the existing single-message confirmation, separate from whole-thread
moderation, Resolve and Report issue. Narrow rows wrap without shrinking action
targets. [Verification](evidence/pro11_comments_ui_alignment_20261017/README.md).

PRO-11 wide comments list/thread interaction (2026-10-17) adds one transient
combined surface to the existing controller. Wide layouts retain the list while
showing the chosen anchored conversation; compact layouts render only the
conversation. Closing its bubble preserves a previously opened wide list, while
the All Comments control or a different right-panel tab closes both. Locate uses
the existing thread-opening path so reply drafts are captured before selection
changes. Local reply completion leaves a later selection/composer untouched.
No discussion storage, cloud synchronization, permissions or music behavior
changes. [Verification and Figma comparison](evidence/pro11_comments_list_thread_20261017/README.md).

PRO-11 author-header/UI review (2026-10-17): comment rows present the author's
name and existing descriptive access label. The simplified resting list keeps
routine time/location in hover details, with timestamps in opened threads and
pending/error feedback when needed. Current server profiles, local authors and historical/unavailable
attribution retain their existing trust boundaries; no job-title field or
permission source is added. Light cards give message text the full width beneath
the header actions. Wide cards reserve the existing side-panel handle's 32 px
intrusion. The new training-preference explanation can extend beneath its title
on narrow screens; its default, wording and consent behavior are unchanged.
[Visual inventory and verification](evidence/pro11_comments_author_ui_review_20261017/README.md).

PRO-11 private comment-to-chat opening exchange (2026-10-17): the existing
assistance view presents the labeled comment/location and automatic private
Mixroom reply using the familiar chat surface, controls and message styling.
Only presentation, reply visibility and location labels change; the bounded
service, cache, lifetime checks and V3 preview/Apply/Undo remain the authority.
No normal chat submission, history/pending-plan mutation or shared comment post
is introduced. Back/Escape preserves the comments surface and all composers.
Follow-up messages remain a separate increment.
[Verification](evidence/pro11_private_comment_chat_20261017/README.md).

## PRO-11 completion boundaries

Comment translation reuses the authenticated text-only assistance service and a
separate private bounded cache. Automatic work is opt-in, serialized and guarded
by source-row/account/opening lifetime. Current author presentation is separate
from canonical discussion and permission authority. Explicit-consent capture uses
the existing atomic comment device envelopes, an independent bounded delivery
helper and the telemetry bucket; existing Undo record IDs join AI/apply/history
outcomes without a second executor or music format change. Capture failures do
not fail comments or music. [Evidence and limits](evidence/pro11_translation_profiles_ingestion_20261017/README.md).

The Figma-focused panel keeps translation and its preferences inside the existing
per-message overflow menu alongside editing. Its text widget supplies menu items
to the row; it retains the same account/source/visibility guards, private cache,
manual generation and opt-in automatic translation. Healthy cloud status does
not occupy the list; recovery/pending/error notices remain visible. No storage,
backend or permission change is involved.
[Release review and panel comparison](evidence/pro11_release_readiness_20261017/README.md).
Comment filters use the same checked-menu treatment as translation preferences
to make their existing selected state visible, without adding another option or
permanent control. [Simplicity review](evidence/pro11_comments_ux_simplicity_20261017/README.md).

The [final macOS audit](evidence/pro11_final_macos_20261017/README.md) separates
Flutter surface-size coverage from real AppKit window/keyboard interactions.
Native frame-policy and current-menu corrections are confined to acceptance
harnesses. Comment avatars expose their existing tap callback to macOS
accessibility; their inner visual semantics remain excluded to avoid duplicate
labels. Application storage, permissions, backend and other editor behavior
retain the preceding release review's source baseline. Physical mobile
acceptance remains separate.


## Workspace sharing (PRO-214)

PRO-214 extends the existing Share, publication, authenticated delivery and managed-cache paths to Studio/Education projects. Workspace authority comes from server project, organization, workspace and membership records. Access management remains separate from project ownership and music editing; no new sharing service or website route is introduced.

## Desktop AI companion

[PRO-128](pro128_daw_pet.md) adds a desktop editor overlay owned by
`DawPetController` and `DawPetOverlay`. It observes project-chat lifecycle and
visible assistant replies. Optional macOS system speech lives in
MainFlutterWindow; UI observation preserves the existing AI execution boundary.

V4 passes mixing goals through the existing editor transaction and evaluates playable MIDI at execution time. The worker verifies production against the editor's receipts and revision-bound audio. See the [production reliability report](composer_v2/PRODUCTION_RELIABILITY.md).

The regular local macOS V4 editor owns full-song rendering and loudness measurement. The backend receives scoped measurements and checks the approved targets. Temporary WAVs stay on the device.
