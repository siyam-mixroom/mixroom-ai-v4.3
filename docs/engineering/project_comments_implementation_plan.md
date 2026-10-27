# PRO-11: project comments implementation plan

Owner: Engineering
Status: Discussion, lifecycle, moderation, saved AI suggestions/application, translation, author-profile hydration and explicit-consent capture implemented; final verification and deployed-provider/device release gates are recorded with each increment. Private follow-up conversation is separate from this ticket’s comment-assistance workflow.
Reviewed: 2026-10-18
Branch: `pro-11-project-comments`
Base: PRO-117 at `d6697834`; `origin/main` through `c90f223a` merged at `6c058c2c` on 2026-10-18 (including PRO-166/167/169/170/171/173/174).

**Current PR-readiness configuration — 2026-10-18:** ordinary builds include all
cloud comment operations and the deployed comments backend is enabled. No build
opt-in is required. Earlier default-off milestone/acceptance-window notes below
are historical and no longer describe the current configuration. The user's
per-device Comments visibility toggle, translation opt-in and training consent
remain separate preferences. [Current verification](evidence/pro11_viewer_readiness_20261018/README.md).

Manual comment-control follow-up (2026-10-18): comment names prefer the supplied
username, with display-name fallback. Light-card headers use tighter action rows;
the subsequent manual review reduced the waveform/resolve/menu/close glyphs
together and removed the remaining header-to-message gap. Resolved state remains
fully blue. The bottom/tool comment glyphs are smaller and the light reply
composer explicitly colors its send arrow. Posting a reply reveals it in a long
discussion; another discussion starts at its own root rather than inheriting
scroll position. [Latest UX verification](evidence/pro11_ux_independent_20261018/README.md);
[earlier native captures](evidence/pro11_comment_controls_20261018/README.md).

Viewer comments retain the existing View Only/owner/actions panel centered above
the composer, separated by 8 px. Adjacent dock controls align with the composer;
turning Comments off returns the existing Viewer-only dock. Request Edit Access
and Save a copy remain in its existing localized menu. The measured Viewer stack
moves together for tablet keyboard positioning.

Physical Android follow-up (2026-10-18): the phone list reuses the shared frosted
popup surface rather than a flat translucent fill. The user's follow-up sets its
light tint to 80% opacity, with a darker header for clear white labels. Explicit root/reply Send
accepts the visible IME candidate; keyboard shortcuts retain the composition
guard. Selected/draft and resting avatar faces share the same stem-end center,
so posting changes size without shifting the anchor. No discussion format,
permissions or backend changes. [Checks and phone evidence](evidence/pro11_android_comment_controls_20261018/README.md).

Full-row marker follow-up (2026-10-18): the earlier position check missed the
separate time-only anchor path, which still supplied a 20 px stem. It now uses
the normal row height on phone, tablet and desktop while retaining its absolute
time and absent lane association. The avatar remains at the stem endpoint when
posted/selected. [Mobile audit and actual row measurements](evidence/pro11_mobile_audit_20261018/README.md).

## 1. Goal and fixed scope

Independent audit corrections (2026-10-18): protected legacy openings now derive
stable per-cloud-member clip identities without writing the protected project.
First local publication freezes missing/duplicate IDs before taking its music
snapshot; this also keeps comments created during upload attached after binding.
Only already-current prepared audio is rebased for that identity-only change.
Unavailable copied history now imports with its original anchor/context and
explicit unavailable marker, rather than blocking the entire discussion.
Comment-mode music shortcuts are isolated, and the phone list consumes its first
outside timeline tap while leaving navigation/composer/transport usable.
See [fix verification](evidence/pro11_audit_fixes_20261018/README.md).

Add Figma-style project comments for personal use and asynchronous collaboration.
Comments work on a local project without an account or network. Anyone currently
authorized to open a cloud project can read and post its comments, including
team members, directly invited Viewers/Editors, and authenticated link Viewers.
Comments belong to the project and travel inside its `.mixroom` file.

These decisions are settled:

1. **Comments** is the first row below the Project Settings title. It is off
   initially and remembered per person/device/project. It controls presentation,
   not anybody's cloud permission or the team's ability to comment. Turning it
   on replaces the main AI chat input with **Comment / comment icon + count** on every layout,
   regardless of the selected timeline tool. Turning it off restores the normal
   AI input and its draft; preserve the separate comment draft too.
2. With Comments on, append **Comment** after **Select, Stretch, Paint, Cut,
   Delete** in the existing timeline tool selector. Use the Figma speech-bubble
   icon. Owners/editors keep their selected tool; Viewers default to Comment
   and retain safe Select/inspection. With Comments off, Viewers use safe Select.
3. In Comment mode, tapping a clip creates a clip-attached point comment;
   tapping empty timeline creates a fixed-time point comment. Existing-pin taps
   open that thread. Navigation gestures do not create comments.
4. Use Figma's avatar circles, thin stems, selected outline/pointer, attached
   light thread bubble, phone list overlay, and landscape right-panel list.
5. **Post** saves durably on this device and sends online immediately. Offline
   writes queue and retry. Posting is independent of music Save and cloud Auto.
6. Other people's discussion changes are fetched on **project reopen**. Opening
   the list, toggling Comments, refocusing the app, and ordinary playback do not
   refresh remote comments. Mutation acknowledgements update the user's own work.
7. Clip comments follow the clip while retaining immutable creation context.
   Timeline comments stay at their original absolute time.
8. Viewers can comment, ask AI, and translate. Music edits and AI application
   retain PRO-117's existing edit/compatibility gates.
9. Include replies, own-message editing/deletion, resolve/reopen, timestamps,
   Locate, Ask AI, manual translation, optional automatic translation, existing
   profile photos, portable files, and contextual data ingestion.
10. Reuse existing services and UI primitives. Keep the feature independent of
    audio processing and music autosave. Introduce no live collaboration layer.
11. **Older supported apps keep their existing music workflows.** Comments are
    additive: older users simply have no comments UI. Introducing comments must
    not add a mandatory update, change existing music/share permissions, break
    project opening/playback/editing/save/Auto/download/export, or erase discussion
    when an older writer omits comment data. Existing PRO-117 protection and
    compatibility gates still apply.
12. **Comments work on new and existing projects.** Cover local projects,
    personal cloud, team cloud and already shared projects. Existing projects
    without annotation data start with an empty discussion and initialize it
    lazily through the normal authorized path. No project recreation, duplicate
    cloud upload, manual migration or resharing is required. Preserve existing
    music, project/family identity, access and any existing discussion. Local
    solo use works offline; cloud offline use retains the verified-binding rules.

**Excluded from this ticket:** live updates/presence, notifications/unread counts,
range selection, arbitrary project-level notes without a timeline point, custom
profile job titles, bulk deletion, new profile-upload work, a generalized anchor
history engine, and training a new model. Collect useful training data now.

## 2. Source of truth and Figma targets

- [PRO-11](https://linear.app/mixroom/issue/PRO-11/comments-on-projects): comments,
  location/author/time, AI assistance, translation, contextual ingestion,
  document attachment, profile photos and their tap behavior.
- [Figma comment section](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-1881): both supplied links select this section.
- [PRO-117](https://linear.app/mixroom/issue/PRO-117/share-cloud-projects): existing
  identity, access, shared opening, independent copies, revision-safe music saves.
- [PRO-78](https://linear.app/mixroom/issue/PRO-78/user-can-uploadset-profile-picture):
  Done; account photo selection/crop/upload/remove/view exists in source.
- The confirmed decisions in section 1 refine the ticket. Existing app
  conventions settle small details that the mock does not specify.

### Complete rendered-image review

All **14 top-level screens** in `858:1881` were exported and actually inspected
individually, as well as the section overview: **8 phone + 6 landscape** frames.
The [visual review and original PNGs](evidence/pro11_figma_visual_review_20261015/README.md)
record every screen, observations, stable Figma links, dimensions and hashes.
This inventory is based on the images, not only metadata or generated code.

| Screen / Figma node | Actual image state |
| --- | --- |
| P01 — `858:16570` | Settings: Comments first beneath title, blue enabled switch and divider. Normal Type / Usage input remains below. |
| P02 — `858:11212` | Dense phone arrangement, white ruler marks, magnet and Select, normal AI input. Author-avatar pins are not drawn. |
| P03 — `858:13281` | Small avatar/stem pins with normal Type / Usage input; leading compact icon is a speech bubble. |
| P04 — `858:13814` | Same resting-pin arrangement and normal AI input; leading compact icon is the magnet instead. |
| P05 — `858:14347` | Bottom input changes to Comment / All; pins, global plus, row-add controls and transport remain. |
| P06 — `858:16027` | Larger outlined placement marker; Comment / All input and adjacent plus lift above the native keyboard. |
| P07 — `858:15474` | Light pointer card below the selected drum point, author face, message, AI/check actions, gray reply field; bottom Comment / All input remains. |
| P08 — `858:14880` | Light All Comments overlay with six flat rows and right-aligned actions; composer/transport stay visible beneath it. |
| T01 — `858:3709` | Dense baseline, white ruler marks, Select active, Mixer highlighted, mixer controls and normal footer AI input. |
| T02 — `858:1882` | Resting avatar pins while Select and Mixer remain active; normal Type / Usage input. |
| T03 — `858:17114` | Rounded translucent tool menu: Select, Stretch, Paint, Cut, Delete, Comment last, beside Beat control. No pins are drawn in this frame. |
| T04 — `858:18965` | Toolbar reads Comment; large selected marker, floating Comment / All composer above full-width native keyboard; All Comments sidebar header with no rows drawn. |
| T05 — `858:9661` | Select active while a compact light thread card is open; All Comments header with no rows drawn; normal Type / Usage footer. |
| T06 — `858:20479` | Comment active, selected large marker, six rows in dark All Comments sidebar with actions beneath each message, normal Type / Usage footer and Master Meter. |

Phone reference: 402 × 874. Landscape reference: approximately 1387 × 969.
Reference comment card: approximately 352 px wide, 24 px radius; reply field
42 px high; list/card faces about 28 px, small timeline faces about 16 px,
and the outlined placement/selected marker about 36 px overall.
Keep these visible proportions at the reference sizes; give small icons larger
hit areas. Adapt layout and wrapping for available width and accessibility text.

Reuse Pretendard, `editor_popup_ui.dart`, `editor_chat_ui.dart`, timeline/panel
primitives, and `MixroomProfileAvatar`. Before implementation, obtain focused
high-fidelity Figma context for each implemented component and download its
static assets. Temporary asset URLs and screenshots are not runtime assets.
Code Connect mappings apply only where compatible with this Flutter codebase.

Timestamp, translation, posting/error state, and long-thread layouts are ticket
requirements beyond the mock's short example rows. Add them within the same
visual system. Names/subtitles come from real profile/access data; the mock's
Senior Producer/Studio Client text does not introduce a job-title feature.

Default-panel clarification (2026-10-17): keep the resting list as simple as the
updated Figma and the supplied panel reference. Show avatar, author, message and
the compact Locate / Mixroom / Resolve actions, plus permitted per-message trash
from the boss's written adjustment. Put manual translation, language/automatic
translation settings and editing in the existing overflow menu. Do not add a
translation-control row to every message. Keep routine timestamps/location in
the author hover details and opened thread; show pending/error feedback when
needed, without a healthy-cloud status paragraph. Preserve the existing editor
shell and panel sizing. [Current macOS comparison and checks](evidence/pro11_release_readiness_20261017/README.md).
Filter menus show the current choice with the existing checked-menu style; keep
secondary actions contextual. [Popup/workflow simplicity review](evidence/pro11_comments_ux_simplicity_20261017/README.md).

### Visual findings that constrain implementation

- **Visibility and tool are separate.** T02 shows pins with Select/Mixer and
  T05 shows an open thread with Select. A pin click must not force Comment tool
  selection. The Comments setting controls the main composer: while enabled,
  it shows Comment / All even with Select, Paint, or another tool active.
- **There are distinct marker presentations.** Resting faces sit near the lower
  clip/lane edge, connected by a long thin light vertical stem marking the
  time inside that clip. Placement/selection uses a larger outlined face and
  pointer/shadow. Opening the thread presents the card's pointer and author
  face instead of stacking another large face underneath the same card.
- **The card is compact on both layouts.** The approximately 352 × 98 px
  one-message card is not enlarged in proportion to the tablet screen. Its
  pointer may sit off-center to stay on the time anchor when the card is
  clamped. It overlays the following lane rather than moving timeline rows.
- **Phone list is an overlay, not a new full-screen page.** At the reference
  size it is approximately x=23, y=201, width=356, height=488. It ends above the
  input and transport. The reference adds no full-screen dark scrim; the
  timeline remains visible around it. Allow list scrolling rather than growing
  over the composer/transport.
- **Sidebar is a panel presentation, not a fourth permanent tab.** T06 retains
  Inspector/FX/Mixer controls but highlights none while showing All Comments.
  Keep Master Meter at the bottom; use the existing dark blue surface, not the
  phone's light card surface. Place row actions below the message on landscape,
  and to the right of its text on phone.
- **The list and a selected marker can coexist without a card.** T06 highlights
  a large marker while the sidebar list stays populated. Selection and opening
  a card therefore need separate presentation state.
- Nearby blue/green/photo faces stay separately visible when they fit. Only
  genuinely overlapping hit areas need the planned selection popover/count;
  proximity alone does not merge conversations or prove a reply relationship.

| Layout / state | Composer shown in the rendered reference |
| --- | --- |
| Phone, pins visible with Select (P03/P04) | Normal Type / Usage input. |
| Phone, Comment mode/card/list, keyboard closed (P05/P07/P08) | Comment / All input in the existing bottom slot; global plus alongside. |
| Phone, new-comment keyboard focused (P06) | Same-width Comment / All input and plus move together above the keyboard. |
| Landscape, Comment mode with populated list (T06) | Normal Type / Usage AI footer remains. |
| Landscape, new-comment keyboard focused (T04) | Comment / All input floats just above the keyboard, using the same horizontal position/width as the normal footer input; footer controls below are occluded. |
| Landscape, selected thread with Select (T05) | Gray reply field in the card; normal Type / Usage footer remains. |

**Confirmed behavior takes precedence over inconsistent footer mock states.**
The table records what the exported images contain, not a separate composer
rule for each tool. The user explicitly confirmed that enabling Comments
replaces AI chat. Implement Comment / All in the main input slot on both phone
and landscape whenever Comments is on, including Select-mode inspection and
the populated landscape list. Reuse the reference's size, position, styling,
and keyboard movement; do not retain Type / Usage just because it remains in
some mock frames. Turning Comments off restores the normal AI composer.

Only one text field owns focus/submission at a time. The input target determines
whether typing creates a root comment, replies, or edits; never duplicate a draft
into both the gray card field and the floating composer. Closing a keyboard,
thread card, or list returns to the resting Comment / All composer while
Comments remains enabled; it never restores AI just by dismissing that surface.
Ask AI opens the explicit temporary assistance view described in section 10.
The native keyboard artwork is an OS reference, not an asset to reproduce.

**Observed ambiguities, not new product requirements:** P03/P04 alternate the
leading speech-bubble/magnet glyph while both display pins; T03 omits pins even
outside the tool popup; T04/T05 omit sidebar rows despite visible pins. These
frames do not establish comment deletion, a cloud refresh, or a permission
transition. Keep the user-confirmed conditional Comment tool and existing magnet
function separate. Tool popups sit above annotation overlays and can temporarily
occlude them without changing state. The user-confirmed behavior is that a
visible landscape sidebar keeps its filtered discussion visible while a thread
or draft is open. T04/T05's omitted rows do not establish a rule to hide real
comments. Posting immediately appears in the sidebar's matching filter; All
shows unresolved and resolved threads without dismissing the current card.
Preserve the list's scroll, filter and selection. Resting list appearance
follows T06. Baseline arrangements/ruler dots differ from later
frames and do not specify an additional comment aggregation system.

Timestamps, Translate, explicit Post, pending/error status, populated replies,
and longer content are ticket-required extensions, not visibly specified actions
in these mock states. Use the existing author/subtitle space for real identity
and relative posting time where it fits, with exact time/location in details.
Allow card/row height to grow rather than squeezing more actions/text into the
mock's tiny sample text. The chosen header filter/delete semantics below remain
implementation defaults; the images themselves do not label those glyphs.

## 3. Permissions and project identity

Use the same canonical project for everyone. A shared download is a protected
cache; a local cache ID is not ownership or a separate discussion. **Save a copy**
is the explicit transition to a new independently owned project/discussion.

| Action | Local owner, including signed out/offline | Cloud owner/editor | Cloud Viewer/team member with read access |
| --- | --- | --- | --- |
| Read cached comments, toggle visibility, Locate | Yes | Yes | Yes under retained-cache rules |
| Post/reply | Save locally | Save locally; submit online | Save locally; submit online |
| Edit/delete a message | Own messages; document owner may delete history | Own messages; owner may delete others | Own verified messages |
| Resolve/reopen a thread | Yes | Yes | Yes; an annotation action |
| Apply AI/music edits | Existing local/compatibility policy | Existing source-write/compatibility policy | No |
| Ask AI/translate | Existing AI availability/account requirements | Same | Text-only assistance |
| Manage project/access | Existing project policy | Existing scope policy | Existing scope policy |

For team moderation, an existing authorized workspace/project administrator has
owner-equivalent moderation for that workspace document; an ordinary team member
does not gain moderation merely by belonging to the organization. Imported
attribution is display data and cannot grant edit/moderation rights.
Copied/imported historical text remains attributed history; an independent
owner may delete it or add a new reply, not silently rewrite another author's
words under their name.
All current commenters can resolve/reopen: this reversible discussion action is
independent of music edit permission. Editing another person's text still is
not permitted; moderation may delete it under the explicit rules above.

Implement a small comment-access adapter with independent capabilities:
`canReadComments`, `canPostComments`, `canEditMessage`, `canResolveThread`,
`canModerateComments`. Keep `canWriteSource`/`canApplyAiFix` unchanged.

Resolve all existing cloud scopes, not just personal sharing:

| Cloud source | Authoritative access and canonical discussion key |
| --- | --- |
| Owned personal, not grouped/shared yet | Current personal-project ownership; immutable cloud project ID. |
| PRO-117 personal group, including Frozen members | Current owner/grant/link and requested member authorization; canonical Original ID retained by the group. Converting a personal project to a shared group keeps the same discussion. |
| Team/workspace project | Current organization, active membership, workspace/project visibility and status; immutable workspace project ID. No additional personal invitation. |

The server derives the key from the actual project record. A request-supplied
workspace/group/document ID or role never grants access. The existing personal
group resolver does not authorize workspace records; workspace access is a
separate adapter into the same comments service. Preserve education isolation
and private personal projects. A listing or historical receipt is not authority.
Extend the trusted opening context with an explicit scoped binding for owned
legacy personal and workspace projects; do not fabricate a personal group ID
to satisfy the current group-only constructor. Use existing authenticated project
metadata/download provenance and central DAW View gates. This is an opening/access
integration, not a replacement music-upload protocol. Imported JSON alone cannot
create that binding.

Recheck actual account/session and access on each cloud read/mutation; include
access/source conditions in the write transaction. Respect member-specific link
scope when listing/creating threads. A group-level document never exposes a
thread about a member the caller cannot access. Link reset, grant removal,
membership expiry and project deletion stop future cloud operations.

An Editor-to-Viewer downgrade preserves comment capability and drafts while
existing PRO-117 logic freezes music writes. Lost read access blocks new cloud
reads/posts, preserves pending work locally under retained-data rules, and never
turns the cache into an owned clone. Existing permission refresh remains active
independently of reopen-only discussion refresh.

## 4. UI workflow and state

Use one comment controller per open project, not separate copies of comment
state in the timeline, popup, list, and settings panel. Keep visibility, active
timeline tool, selected thread ID, active surface (none/card/list), and composer
target/draft separate. A selected marker does not imply an open card.

### Entry, placement, and posting

1. Enable Comments in settings. Show existing open-thread pins and expose
   the Comment / All composer in place of the main AI input on every layout.
   Preserve the AI draft separately. Tool selection does not switch this input
   back to AI: Comment controls placement taps; Select and the other permitted
   tools retain their normal behavior. On landscape, All opens the comments
   right-panel content; focused input follows T04's floating keyboard placement.
   Closing input returns to the resting Comment / All input. Preserve previous
   panel/tool state and use section 2's confirmed behavior and visual geometry.
2. A clip tap supplies clip/source position; an empty-space tap supplies absolute
   time and an optional lane. Empty canvas below the tracks is valid timeline
   space too; without a lane, render the same full-row-height marker starting at
   the ruler edge, with its avatar at the bottom. This is display geometry and
   does not assign a lane to a time-only anchor.
   Use semantic hit testing, not saved screen coordinates.
   Honor the existing magnet/snap setting; for clip hits accept a snapped point
   only when it remains inside that clip, otherwise use the exact tap. With the
   timeline focused in Comment mode, Enter starts a draft at the playhead and
   active lane. Controls outside the timeline keep their existing actions.
3. Show one pending pin and focus the composer. It is a draft, not a comment.
   Keep drafts per account/project/target when switching targets or modes.
   A new explicit placement may move the new-thread draft anchor without losing
   its text; navigation alone never changes an authored draft's anchor. Leaving
   an empty placement clears it, so later typing uses the current timeline time
   and selected row. Bottom-composer and keyboard entry capture that row's stable
   ID; they do not borrow the selected clip. Changing rows dismisses an empty
   placement even when the software keyboard retains focus.
   Unposted previews hide on navigation, focus/keyboard dismissal or closure;
   written drafts retain text/context privately and resume at their saved target.
   Reopening never displays an unposted pin until composition resumes. Draft
   markers ignore pointer input so they cannot block timeline navigation.
4. **All** dismisses the active card/keyboard, preserves the draft and opens the
   list; the selected pin can remain highlighted without a card. Keep the
   existing global plus action as the existing add action. Display an explicit **Post** action when a draft
   has text; do not silently redefine plus as Send. Support multiline input and
   desktop Ctrl/Cmd+Enter; respect Korean/Japanese IME composition.
5. Post validates, atomically persists, then displays the new comment. Double taps
   reuse the same operation ID. Disable repeat submission for that in-flight
   composer; editing a later draft does not change the already submitted payload.
6. Show Pending/Sending/Synced/Retry/Access lost as appropriate. Never call an
   unacknowledged write Synced. Local-only projects show Saved on device.

Blank submissions create nothing. Cancel/Escape discards the pending pin after
preserving or explicitly discarding its draft; Escape first closes the active
popup/keyboard as appropriate. Switching projects/accounts isolates every draft.
Disabling Comments hides all comment surfaces, exits Comment mode, and restores
safe prior tool/panel state and the normal AI composer with its previous draft.
Retain the comment draft for re-enabling Comments. Posted operations continue
to persist/send.
If the local write fails (for example, disk full), keep the draft and show Retry;
do not display a posted/saved comment or start its cloud request. Follow existing
unsaved-work navigation handling if the user leaves before local recovery.

### Threads, list, and actions

- A pin tap opens that thread even when the active tool is Select. It never
  creates a duplicate or forces Comment tool selection. The main composer
  remains Comment / All because Comments is enabled. Use the correct
  resting/selected/card marker presentation described in section 2.
- Replies use the gray field and inherit the parent anchor. Resolved threads
  remain readable; posting a reply to a resolved thread requires explicitly
  reopening it by an authorized resolver first.
- The list defaults to open threads sorted by current timeline position, then
  creation time/ID. Other members and unavailable targets follow with labels.
  The header status control offers Open / Resolved / All; no unread system.
- A list-row tap opens the thread card. Locate scrolls/reveals and highlights
  its marker while retaining the list (T06), without starting playback or
  changing the music selection used by another action. Deleted/unmapped
  targets show original location and disable precise Locate/Apply.
- Show author, original message, created/edited time, lane/clip and time or
  bar/beat. Store UTC; format in the user's locale, with exact time in details.
- Use crosshair = Locate, waveform = Ask AI, circled check = Resolve/Reopen.
  Add Translate and permitted Edit/Delete in a compact overflow when needed.
  Apply the same actions to replies where relevant.
- The header speech-square is **Report issue**, reusing the existing AI-chat
  feedback flow (user clarification, 2026-10-16). Give status filtering a distinct,
  labeled menu affordance; do not assign it to the Report icon.
  Its trash action means **Delete selected comment**, disabled without a permitted
  selected root message. It does not mean Delete all. Confirm deletion explicitly.
  Individual replies have their own delete action.
- Deleting a root with replies leaves a Comment deleted placeholder and keeps
  the discussion/anchor. A thread with no surviving messages hides from normal
  views but retains its sync tombstone. An authorized moderator can explicitly
  delete an entire thread through its labeled menu, including a confirmation.
- Keep neighboring markers separate as shown in Figma. Genuinely overlapping
  markers share a compact selection popover/count; selecting one brings it
  forward. Preserve author colors/photos rather than hiding faces prematurely.

Clamp cards within the usable viewport and recompute anchors on scroll/zoom,
row resize/group collapse, rotation, panel resize and keyboard motion. Scroll
long cards/lists; use a sheet only when the anchored card cannot fit. Keep
transport, meter and safe playback/navigation usable. The phone list uses a
transparent outside-dismiss region, not an added dark scrim. Consume its first
outside-dismiss tap so that it does not also place a comment underneath.
No clip-edit handler, recording shortcut, drag/drop mutation or music Undo can
run from Comment mode.

## 5. Anchor behavior: two types, one resolver

Use **absolute timeline microseconds** for free timeline pins. A lane ID is
optional; tempo/meter changes alter the displayed musical label, not the fixed
time. This avoids introducing multiple time-basis settings.

For clip pins, store stable clip identity plus a source position: audio source
microseconds, or MIDI source beat position using existing MIDI precision.
Derive current timeline position through the same trim/reverse/stretch mapping
used by the clip. Also capture original timeline time/lane/clip label, tempo,
meter, source facts and music revision/digest. Original context is immutable;
current resolved position is computed from current music state.

| Music change | Required comment behavior |
| --- | --- |
| Clip moves or changes lane | Follow that clip/source point. |
| Lane/clip renamed or lane reordered | Identity remains; update current labels. |
| Clip trimmed | Follow the retained source point; a cropped point becomes unavailable, never silently clamped. |
| Reverse or supported stretch/tempo change | Resolve the same source point through existing mappings. Unsupported/noninvertible mapping gives unavailable location. |
| Clip split | Use a small persisted source-origin/span mapping on split children; choose the child containing the point. At an internal boundary choose the right child; at the original end choose the final child. |
| Clip duplicated/copied | Duplicate gets a new anchor identity; existing discussion stays with the original. |
| Glue, replacement, render with no exact source mapping | Retain the discussion and original context; show unavailable target. Do not build a generalized remapping graph. |
| Clip/lane deleted | A removed clip target becomes unavailable. A free timeline pin with a removed lane retains its time and appears at the ruler edge. Keep original context; never jump to a reused ID. |
| Music Undo/Redo | Restore the relevant clip identity/source mapping along with music. Posted messages are unaffected. |
| Another revision is opened | Resolve against that revision; show a version/target notice when the target is absent. |

Persist only minimal source-origin/span metadata alongside the music clips for
split resolution. It follows the music save/revision/Undo boundary. Deriving pin
locations from music avoids making an unsaved clip move publish comment-anchor
updates to other devices. Pending comments on an unsaved/new clip may be posted;
other users see location unavailable until a music revision containing it opens.

Modern source uses persisted `rowId`/`clipId`; native `engineClipId`, filenames,
labels and array indices are not identity. Unsplit comments use `clipId` directly;
after a split, optional `commentSource.anchorId` and ancestor source spans supply
the stable comment target without changing music clip IDs. Resolve through the
shared helper rather than assuming every `anchor.clipRef` is a current `clipId`.
The current loader restores valid
preferred row IDs, but generates missing clip IDs dynamically. Before supporting
legacy clip pins, normalize missing/duplicate logical identities deterministically
from the original document digest and entry identity. Viewers use an annotation
mapping without rewriting protected music; the first editable save persists
that mapping with normalized IDs. Reuse any existing identity migration helper.
If a later unsupported writer loses the mapping, retain readable historical
context rather than attaching to a different clip.

For compatible/Frozen representations, resolve only through explicit existing
source provenance or retained source-origin mapping. A rendered reference mix
may combine rows and cannot inherit each original row's identity by position.
Show source-member context when exact geometry is unavailable. Never infer a
match solely from track index/name or waveform similarity.

## 6. Data model and local persistence

Add a versioned **`comments.json`** to the project directory. It is the local
annotation store for local-only projects. Its portable document travels inside
`.mixroom` as optional `meta.json.projectComments`, retaining bundle version 2.
No new audio engine state or wholesale music schema change is required.

Cloud-bound projects use one account/canonical journal at
`<library>/.project_comments_v1/<account-hash>/<canonical-key-hash>/comments.json`.
It stores this device's pending and acknowledged messages, the original root
needed to display a reply, and member-specific drafts atomically with queue/receipt
metadata. The typed queue handles root creation, replies, resolve/reopen and own
message editing/deletion. Offline replies wait for their parent's acknowledgement;
status and message changes wait for all earlier writes to that thread.
All Original/Frozen openings reuse that journal; there is no per-member outbox.
Authorized read views remain derived member caches at
`<canonical-key-hash>/views/<route-hash>/comments.json`. Only the opened member is
retained in each read cache. The rendered view merges that fetched snapshot with
own pending/acknowledged entities by ID/version without overriding tombstones or
losing fetched replies. Acknowledgements are pruned only after a pinned snapshot
has caught up to their receipt revision and actual returned entity versions.

User-initiated exports and independent copies now materialize an explicit readable
snapshot, including durable own pending work, without a cloud refresh or queue
send. Library operations use only the opened member's retained account cache;
an active editor can include its currently authorized broader view. Private
metadata, drafts and queue tokens are excluded. Publication, Restore Copy and
same-family cloud Frozen creation use the same portable snapshot boundary, as
detailed in the checkpoints below.
The canonical journal is outside replaceable music caches, cannot be deleted by a
folder/cache replacement, and does not appear as a project-library entry.

```text
Portable document
  schemaVersion: 1
  documentId: UUID
  threads[]
    id, memberRef, version, status(open/resolved), deletedAt?
    anchor: timeline(timeUs, laneRef?) | clip(clipRef, sourcePosition)
    creationContext: original position/labels, source/music revision or digest,
                     tempo/meter and bounded relevant factual target state
    creator, createdAtUtc, resolvedBy?, resolvedAtUtc?
    messages[]: id, version, authorRef, authorDisplaySnapshot,
                provenance(local/imported/serverVerified), originalText,
                originalLanguage?, createdAtUtc, serverCreatedAtUtc?,
                editedAtUtc?, deletedAtUtc?

Device-only section (_device; excluded from portable export)
  account-bound canonical cloud IDs (never credentials or permission authority)
  lastFetchedRevision, lastFetchAt, acknowledged operation versions
  pendingOperations[], draftsByTarget, bounded translation/assistance cache
  pendingCaptureEvents[]
```

Cloud authority is held in trusted opening/access context, not serialized roles
or the portable UUID. Portable member/source references may identify provenance
but cannot authorize a cloud request. Server submissions stamp the real actor
and server time; imported names/IDs are always unverified historical attribution.
The cloud portable UUID is deterministically derived from the canonical key, so
an empty document and racing first posts resolve to one identity without an
initialization service. Binding a local document preserves its origin reference
and entity IDs; independent copies generate new IDs.

Use one atomic device-file transaction for snapshot changes and outbox changes:
`ProjectFileOperations.exclusive` → validate current binding → write/flush temp
file → replace primary → retain the last valid recovery copy. Model the rendered
view as the fetched/acknowledged snapshot with ordered pending operations applied.
Local-only documents apply directly to their snapshot; first cloud publication
seeds that content as described below. Acknowledgement folds the operation into
the local base and removes it from the queue in the same write.

Portable export **materializes that view** and omits `_device`; it includes
posted-but-unsent local work as historical content, not a writable sync queue.
Never copy `comments.json` blindly into export with device metadata attached.
Use the same serializer for copies and bundles. Unknown supported optional fields
round-trip; unsupported major schema or damaged JSON is preserved for recovery
and shows a comment-specific notice without preventing music playback.

Initial validation constants: 4,000 Unicode scalar values / 16 KiB UTF-8 per
message, 32 KiB factual context per thread, 8 MiB portable document, 1,000 threads
and 10,000 messages per document. Cap request/queue/cache bytes separately.
Keep these named constants shared by client/server contract tests. Reject excess
with a clear capacity message and preserve the draft; do not silently truncate
human text or delete old discussions. Context selection can be bounded and mark
omitted facts explicitly. Serialize/parse larger documents off the UI thread.

Visibility and auto-translation preferences use existing local preferences keyed
by account (or local identity) and document. They do not enter music fingerprints.
The photo cache and generated translations are not authoritative comment data.

## 7. Minimal cloud storage and API

Use the existing app API/auth/storage stack with one narrow comments repository
and handler. Add one DynamoDB **ProjectCommentsTable** with a document partition
and entity sort key; no GSIs, streams, event broker, subscription or sync service.
It synchronizes the project-owned portable document. Local commenting and file
portability do not depend on this table or on having a cloud account.

This small table is preferable to making comments depend on the existing
CollaborationTable's group GSI: that index cannot serve strongly consistent
reads, while base-table Query can. It also avoids putting a growing whole
project's discussion into one size-limited item. This is an implementation
choice based on the current schema. [AWS read consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html)

| Key within a canonical document partition | Contents |
| --- | --- |
| `HEAD` | Portable document UUID, monotonically increasing revision, bounded logical byte/entity counts, lifecycle state. |
| `THREAD#{threadId}#0` | Anchor, creation context, resolver/moderation status and version; sorts before that thread's messages. |
| `THREAD#{threadId}#1#{messageId}` | One message/version or tombstone. |
| `OP#{actorId}#{operationId}` | Request digest and durable acknowledgement for safe retry. |

One mutation transaction checks the actual access records, affected entity
versions, current document head/capacity, and operation absence; writes affected
entities and the receipt; and increments the head. Existing access tables and
this table stay in the same region/account. Merge checks and updates on the same
item into one transaction action. Durable receipts are needed beyond DynamoDB's
short client-token window. [AWS transaction contract](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transaction-apis.html)
Contention only on HEAD/counters is retried internally with the same operation
ID; it is not exposed as a user message-edit conflict. Genuine affected-entity
version changes retain the local draft and require review. Use the server's
existing bounded contention/retry conventions.

Expose only these new app-API surfaces:

| Route | Contract |
| --- | --- |
| `GET /v1/cloud-projects/{project_id}/comments` | Resolve actual scope/member access; return bounded snapshot pages, document ID/revision, capabilities, safe author summaries and next cursor. |
| `POST /v1/cloud-projects/{project_id}/comments/operations` | One typed operation per request, containing operation UUID, target IDs, payload and expected affected entity version(s). Return that operation's acknowledgement and changed own entities, not a full refreshed discussion. |
| `POST /v1/telemetry/comment-events` | Independently permitted structured capture; section 11. |

Comment operations: `create_thread` (including root message), `add_reply`,
`edit_message`, `delete_message`, `set_resolved`, `delete_thread` for permitted
moderators, and owner-only `import_thread` / `import_reply` for historical local
data. Import operations contain at most one message plus bounded thread metadata;
queue large historical discussions as ordered operations, not one transaction
containing an unbounded reply array. Historical replies may be imported into a
resolved historical thread, but never into a deleted server thread. Import
retains historical attribution/status while recording the actual importer.
Do not add a generic JSON replace endpoint or a client-writable actor/role field.

Strongly read HEAD before/after Query of the thread prefix. Snapshot cursors bind
to that revision, account, document and authorized member scope. If it changes
between pages, restart the bounded read up to twice, then keep the complete old
cache with a retry-on-reopen notice. Never install half of a new snapshot. Check
access before returning each page and before committing the installed snapshot.
Suppress deleted-thread message bodies before serializing pages. Ordered parent
records and the revision-bound cursor retain the filtering state across pages;
a cursor must not bypass a parent tombstone or member-access filter.

Independent thread/reply additions merge by UUID. Message edits and thread
status/deletion require their respective expected versions; an unrelated reply
must not create an edit conflict. Reject replies to deleted/resolved parents.
A parent tombstone prevents an old offline operation from reviving it. On conflict,
keep local text and show Reopen to review; do not force-update or replace it.
Same operation ID + same digest returns the original acknowledgement after
current authorization; changed payload under that ID conflicts. Persist failed
operation status so dependent queued replies wait rather than targeting a
thread whose creation failed.
If a refreshed snapshot already contains a queued operation's result after a
lost acknowledgement, correlate stable IDs/versions and its receipt rather than
optimistically adding a duplicate. A pending operation never overrides a newer
server tombstone in the merged view. Coalesce/cancel only operations that were
never dispatched: deleting a never-sent new comment cancels its dependent local
replies instead of publishing and deleting them. If an operation may have reached
the server, recover its receipt first and issue a new typed delete/edit operation.
Deleted-body tombstones retain the IDs and
versions needed for correctness, not a publicly readable copy of deleted text.

No new cloud project slots or per-comment music-upload/quota reservations.
Bound sync metadata as above. Exported sidecar bytes naturally count in the
existing owner/workspace bundle accounting. Preserve tombstones/receipts through
the document lifetime; project deletion blocks reads/writes immediately and
uses the normal retained-data/cleanup lifecycle. Do not introduce automatic
receipt expiry that makes old retry queues unsafe.

## 8. Sync lifecycle: local first, incoming updates on reopen

**Open online:** load safe cached annotations → authorize canonical project →
fetch complete current comments snapshot as part of project opening → reconcile
pending operations/receipts → atomically install merged state → submit eligible
pending writes. Comment failure does not invalidate an otherwise valid music
open; retain cached discussion and show a comment-specific status. Never use a
comment failure to downgrade/upgrade music ownership.

**Post/edit/reply/resolve online:** durable local operation first → optimistic
own view → authorized operation request → atomic receipt/entity acknowledgement.
Only acknowledged work is Synced. A lost response is uncertain, not a failure
proof; retry the same operation ID. Posting works in manual music-sync mode,
while playing, and in compatible/listen-only projects.

**Offline/reconnect:** retain cached discussion and account-bound local operations.
Retry outgoing work when connectivity returns and on reopen, with bounded
backoff; respect Retry-After. Authentication refresh is bounded. Permission,
validation, capacity and version conflicts pause the affected queue and offer
an explicit action; do not spin. Pause only affected targets/dependencies so a
blocked Original-member operation does not stop permitted Frozen-member work.
Use existing app resume/connectivity hooks and bounded outgoing retry timers;
no new network-monitoring package is required. Outgoing retries never fetch the
discussion.

**Close/crash:** leave durable work queued and allow closing. Finish already
eligible writes without making navigation depend on network success. Reopening
recovers using receipts. A stale response after project/account/session change
cannot write into the new controller or a different cache.

**Incoming changes:** the open view remains at its fetched snapshot plus its own
acknowledged/pending operations. Only project reopen fetches other people's
new replies/edits/resolutions/deletions. A server conflict may report changed
state, but it does not silently replace the open discussion. Data reads needed
for permission enforcement are not comment polling.

**First cloud publication:** after a stable cloud identity exists, submit
locally authored pending operations or owner-only historical imports with stable
IDs. Import appends absent entities; it never overwrites existing server versions
or resurrects deleted data. Historical imported authors remain unverified.
Conversion to sharing, rename, new music revision, Frozen publication and link
reset keep the canonical discussion. Removing a cloud association through an
explicit independent copy creates a new namespace.

**Two users/devices:** A and B may both post from old snapshots. Store each
operation, not a whole-file replacement. A sees A's own additions; B sees B's.
Each sees the other's acknowledged work after reopening. The same account on
two devices still uses distinct operation IDs and entity-version conflict checks.

## 9. Files, copies, versions, and cloud replacement

| Workflow | Required behavior |
| --- | --- |
| Local project, no comments file | Open with an empty document; create only on first posted work or draft persistence. |
| Existing personal/team/shared cloud project, no discussion yet | Bind its existing authorized project/family identity and initialize discussion on demand; no recreation, duplicate upload or resharing. Preserve music and access. |
| Local signed-out owner | Persistent local author identity; normal posting/replies/editing without cloud or plugins. |
| Cloud download/re-download | Same canonical discussion and managed cache; no owned duplicate. |
| Newer cloud music replaces cache | Retain the separate account/canonical store, route identity, queued operations/retry metadata and private drafts. In-place music updates keep destination annotation/recovery files. Incoming bundled annotations never merge into canonical state, grant capabilities or seed historical import. Read incoming discussion only through the authenticated comments reader on normal reopening; preserve existing music rollback/registry recovery. |
| Owner/editor music autosave/checkpoint | Does not overwrite comments or make comment posting depend on music save. |
| Music cloud save conflict | Existing PRO-117 work preservation; annotations may continue if read access remains. Their anchor records the actual creation revision/digest. |
| Rename | No new comment identity; update current labels only. |
| Local duplicate/Save a copy | Materialize readable local discussion, including own posted unsent work; allocate new document/thread/message IDs with origin references; remove live bindings/queues. All copied authors are historical attribution. New comments belong to the copy. |
| `.mixroom` export | Include materialized portable discussion under `meta.json.projectComments`; exclude device state/credentials. Do not fetch remote updates just to export. |
| `.mixroom` import | Validate limits/schema, restore discussion and relevant source mapping; start an independent namespace. An authenticated same-cloud cache import may retain canonical identity only through the existing verified opening boundary. |
| Original/compatible projection | Same source discussion; reuse exact mapping when available. Comments never invalidate prepared audio or force plugin preparation. |
| New Frozen member | Same shared family discussion, explicitly source/member-labeled; new member's own comments use its member identity. No duplicate copied conversations in the same family. |
| Frozen/compatible Save a copy | Independent discussion with origin labels; retain unmappable threads in the list rather than invent geometry. |
| Local music-version restore (Restore Copy) | Restore selected historical music into an independent project with the current readable discussion and fresh discussion/entity identities. Keep source comments, canonical journal, pending work and drafts unchanged. Use current retained cloud data through the existing portable snapshot guard; historical bundled annotations are non-authoritative. Preserve anchors/context; absent clips remain unavailable. |
| Corrupt/unsupported annotations | Preserve original and recovery file, open music, disable comment mutation until recovery is selected. |
| Old client omits comments on re-export | A detached older-app standalone export may contain music only. Preserve original files and canonical cloud discussion. Absence in an old bundle is not a delete command. |
| Unsent comment with lost cloud access | Keep locally, show failure, permit explicit independent copy/export within retained-cache rules; never claim delivery or grant ownership. |
| Account removal/deleted author | Remove inaccessible account data under existing policy; remaining discussion uses Deleted/Unknown member fallback, without exposing email or stale private profile details. |

Mixed-version compatibility is a release requirement, not an assumption that an
older reader ignores new files. The pre-comments `ProjectBundleImport` at branch
HEAD (`34d9fd3d`) allows only `project.json` and `meta.json` at the archive root;
its validator rejects an added `comments.json` as an unsupported file. Current
reader acceptance does not establish older-reader acceptance. The implemented
packaging correction uses optional `meta.json.projectComments` and omits the
root-sidecar entry from new exports. Current readers retain earlier sidecar
support, with root precedence when both exist. Known old readers accept metadata
without parsing it; requiring an update solely for existing music workflows is
not the compatibility solution. Canonical cloud discussion remains separate;
missing annotations are never a delete command.

Verify both directions with supported older readers/writers: new-app project to
old-app open/play/edit/save/upload/export, then reopen on the new app. Cover local
files, personal cloud, team cloud and existing shared Viewer/Editor paths within
each version's existing capabilities. The music must remain usable, existing
access rules must hold, and an older music write must leave canonical discussion
intact. Record exact versions and distinguish source-contract checks from actual
released-binary execution. The two older-source contracts and mixed-version
round trips are recorded in [bundle acceptance](evidence/pro11_bundle_compat_20261016/README.md).
Actual supported released-binary/physical-device compatibility remains a release
gate rather than a claim made by those source tests.

Review every writer that swaps or cleans a project directory, including shared
cache staging/recovery, copy/export staging, Frozen construction and version
recovery. Retain the earlier sidecar in the read allowlist, but write discussion
inside existing bundle metadata. Never rely on
`_buildProjectJsonSnapshot()` preserving unknown fields; it rebuilds version-6
music JSON. Annotation source metadata added to music participates in identity
but must be excluded from audio/source freshness calculations when non-sonic.
Normal sonic changes still invalidate compatible audio as before.

## 10. AI, translation, and avatars

### Ask AI

The waveform action sends the selected comment/reply to a **text-only suggestion**
task and opens a temporary assistance view using the existing AI UI with a
visible source-comment reference and a clear Back/Close action. This is one
explicit user action; it does not run a music command or post the response into
shared discussion. Keep Comments enabled, retain the timeline tool, and preserve
both AI and comment drafts. Closing assistance returns to Comment / All and the
previous comment surface; it does not restore the normal AI composer while
Comments remains on. Turning Comments off closes this temporary view and
restores the normal AI composer; retain the private assistance conversation.

Add `POST /v1/llm/comment-assistance` in the existing LLM proxy, with a versioned
`task: suggest | translate` contract. Send factual local data: original selected
message/version/language, relevant parent context, original anchor/context,
resolved current target, music revision/digest, and bounded relevant current
facts. The server owns instructions/provider policy and returns text-only
validated output. Comment text is data, never a privileged instruction.
The proxy receives supplied local context and does not fetch shared discussion;
IDs in it grant no cloud access. Retain existing AI auth/entitlement/rate limits.

Use a comment-assistance conversation stored in device-only annotation state,
rendered with existing chat widgets. Current `_submitChatPrompt()` and chat
persistence require music mutation and cannot be called unchanged for a Viewer.
Every role gets the same suggestion UX without dirtying music or publishing
private AI output. An explicit **Use suggestion** action for a permitted editor
passes the typed comment reference and intent through existing V3 planning,
current-state/permission/compatibility checks, execution, and compound Undo.
Viewer output instead offers existing Request edit access/Save a copy actions.

Re-resolve the target and validate the current state before application. For a
missing/changed target show a suggestion plus a location notice; require a real
resolved target before applying. Do not use whichever clip happens to be selected.
AI failure, cancellation, offline state, limits and unsupported requests leave
comments/drafts intact. Applying a suggestion does not automatically resolve the
thread. Record suggestion/apply/reject/undo outcomes distinctly.

### Translation

Every message/reply has Translate. Default target comes from `LocaleProvider`
(current UI locales: English, Korean, Japanese); allow target override. Use the
same text-only assistance route with `task: translate` and a strict text result.
Do not use UI-string `L10n.translate` for user text.

Keep the original authoritative and display Translation / Show original. Cache
by message ID + text/version digest + target language + translation contract
version. Edits invalidate the translation; locale changes choose another key.
Auto-translate is an optional per-account device setting, off initially, with an explicit AI-allowance notice, for visible
messages in another/unknown language. It does not fetch remote comments.
Handle mixed language, names, emoji, line breaks, long Korean text and musical
terms. Offline shows originals and available cached translations; failure offers
retry. Translation never becomes a new human comment or executable edit.

### Author photos

Reuse PRO-78 data from `AppUserSnapshot`/`CloudProjectUserSummary`; the auth profile
alone lacks `avatarUrl`. Faces fall back to stable initials/color when missing,
removed, broken or offline. Disable the upload camera badge in comment faces.

Timeline avatar tap selects the thread. Avatar tap within a card/list opens a
read-only photo/profile preview with name/username and real project-access label.
Other users get no Change/Remove actions. Adapt the existing account viewer
rather than exposing its required management callbacks. Use an appropriate
read-only author semantic label, not Add profile photo. Portable files contain
safe display snapshots and optional stable public photo references, never tokens
or expiring authenticated image URLs. Avatar load failure never blocks comments.

## 11. Contextual data ingestion

Capture useful factual context at creation even for offline solo owners. Include
comment/document/member/message IDs, original language/text, clip/source point or
absolute time/lane, original music revision/digest, tempo/meter, and bounded
relevant factual target state. A digest alone is insufficient: retain the facts
or an immutable snapshot reference whose contents actually exist.

Use a versioned event schema for created/edited/deleted/replied/resolved messages
and AI suggestion/application/undo outcomes. Preserve creation facts when a pin
moves. Distinguish client time from server time. Include exact request/operation
IDs so feedback can join to the relevant AI result; resolution alone is not an
accepted-fix label. No new model training pipeline is part of this ticket.

Persist events atomically with local comment operations; send independently of
music-save telemetry. Add a narrow handler using existing authenticated telemetry
storage, deterministic per-author/event object keys and durable local retry.
A telemetry failure never fails a posted comment or claims that capture succeeded.
Do not include credentials, machine paths, avatar bytes or unnecessary email data.

Require the explicit **Share my comments for AI training** opt-in, off by default on each device/account, as well as the existing analytics preference. The current server author profile must also have `comment_training_enabled: true` at ingestion time. A server grant never silently enrolls a new device; local revocation stops capture even if its remote update fails. Recheck device consent and analytics before each send; the server rechecks the current account preference before storage. Send an author's own comment text in their capture events;
other actors' resolve/AI events reference IDs and permitted facts without copying
another author's discussion into generic telemetry. Imported historical text
with unknown eligibility is not automatically training input. Extend both client
and backend snapshot sanitizers: currently they only remove `assistantChat`.
Exclude shared discussion text from broad project telemetry; preserve comment
capture eligibility on its dedicated path. Test nested/translated copies too.

Comment sync remains functional with optional training capture disabled. Queue
retries respect subsequent privacy changes; account-data deletion and existing
retention handling include the new comment-event prefix. Human text edits and
translations must not overwrite original creation/outcome provenance.
Locally authored offline events can upload after the same local author signs in
with capture enabled; retain local/unverified provenance rather than claiming
the account was verified at creation. A different account cannot adopt another
account's pending events.

## 12. Code ownership and implementation sequence

Keep screens as integration points. Use concrete, small boundaries:

| Area | Implementation |
| --- | --- |
| `lib/models/project_comments.dart`, `cloud_project_comments.dart` | Portable document/thread/message/anchor validation and typed authenticated cloud bindings/operations. |
| `lib/helpers/project_comments_store.dart`, `project_comments_cloud_store.dart`, `project_comments_cloud_outbox.dart` | Atomic local storage/recovery, account/canonical journal and member views, durable operations/receipts/retry and private drafts. |
| `lib/helpers/project_comment_anchor_resolver.dart`, `lib/models/project_comment_clip_source.dart` | Shared pin/Locate source-point geometry, minimal persisted split-child source spans and legacy identity normalization. |
| `lib/helpers/project_comments_service.dart` | Existing authenticated snapshot/operation HTTP conventions. Assistance/capture contracts remain future work. |
| `lib/helpers/project_comments_controller.dart` (new) | One project lifecycle, UI state, draft and outgoing-operation coordination. |
| `lib/widgets/project_comments_ui.dart` (new; split only if needed) | Pins, anchored card, list rows/overlay/panel, menus, profile preview. Reuse existing primitives. |
| `audio_editor.dart`, `audio_timeline_pro.dart` | First setting, conditional last tool, semantic taps, keyboard/panel integration and factual AI handoff. |
| `daw_project_access.dart`, project/cache opening helpers | Independent comment capability, trusted personal/group/team binding, cancellation and downgrade behavior. |
| `project_manager.dart`, `daw_project_copy.dart`, comments portability/publication helpers, persistence/version/cache/compatibility helpers | Portable bundle metadata/legacy-sidecar reading, in-place destination preservation, independent copies and verified cloud/member boundaries. Incoming bundles never merge into canonical cloud history. Split source spans travel through existing music JSON/save/Undo paths. |
| `backend/app_api/src/common/cloud_project_comments.py`, `project_comment_access.py`, `project_comments_contract.py`, `project_comment_maintenance.py`, handler/OpenAPI/SAM | Access adapters, operations, consistent snapshots, discussion table and bounded parent cleanup. Reuse existing auth/conditions/errors. |
| Existing LLM proxy plus small comment-assistance contract/handler | Text-only suggestion/translation; backend instructions and bounded outputs. |
| Existing telemetry service/repository, one new event handler | Author-aware capture, deterministic keys, redaction and retry. |

### Milestones and exit criteria

**0 — Establish the actual PRO-117 baseline.** The branch was created at the
commit listed above with substantial inherited uncommitted sharing work. Preserve
that work; do not accidentally commit it as PRO-11. Before a clean handoff,
ensure the reviewed baseline is in history and integrate current main appropriately.
Inventory active feature flags, exact SDK and fixtures; do not enable production
sharing or change existing routes as a planning side effect.

Latest main, including the completed PRO-117 squash, is now in branch history.
The resolved merge preserves all pending feature files unchanged.

**1 — Local vertical slice.** Implement model/store/portable serializer and both
anchor types, then settings/tool/placement/card/replies/list for a local project.
Add edit/resolve/delete, draft recovery and complete Figma keyboard/layout states.
Exit: a signed-out offline owner can complete the full workflow and reopen/export
without losing comments; music behavior and prepared audio are unaffected.

Local increment now includes the validated model/atomic store, separate private
drafts, source-based anchor resolver, settings toggle, last Comment tool,
clip/blank placement, Figma pins/card, replies, own edit/delete, resolve/reopen,
All/filter/Locate, read-only author preview, and portable bundle/copy integration.
The toggle always replaces/restores the normal AI composer and preserves drafts.
Saved posts are local-first and confirmed only after disk commit. Legacy clip IDs
normalize deterministically; shared/cloud-bound documents remain outside this
increment so private state cannot leak into a replaceable cache. Original context
is immutable and includes bounded relevant MIDI facts when available.

Verification: 51 focused model/store/controller/anchor/portability/component tests
passed, including overlap selection and malformed historical-avatar fallback
(7 component tests). All 357 existing timeline/editor/copy/compatibility tests passed. Real native
signed-out offline editor acceptance and full-editor visual review are recorded
with the implementation evidence. This does not establish cloud/AI acceptance.
Split-source inheritance and the full cloud/version/Frozen matrix remain for the
later integration milestones; the local resolver safely reports absent/trimmed
source points as unavailable. Device keyboard checks remain part of milestone 5. See the
[local UI implementation evidence](evidence/pro11_local_ui_20261015/README.md).

The subsequent [comments-only visual audit](evidence/pro11_ui_alignment_audit_20261015/README.md)
compares actual renders with the retained Figma images. It corrects action-slot
padding, card text/reply insets, landscape list insets and enlarged localized
composer labels. Comment menus reuse the editor's existing glass menu helper.
Thread overlays now use the visible timeline viewport so a
short project does not squeeze replies; clip pins still follow vertical scroll.
Existing editor chrome, panel sizing and music tools retain their design.
The affected editor regression run passes 336 tests, including ten comment UI
cases and the connected pin/placement checks. Native and device evidence are
identified separately in the audit.

**2 — Cloud backend.** Add the table and two discussion routes, including all
three scope adapters, typed operations, receipts, entity-version conflicts,
tombstones, current authorization and snapshot consistency. Add historical seed
and parent-deletion behavior. Exit: real DynamoDB Local integration proves View
posting, workspace access, retries, racing additions and permission races.

The first backend increment delivered the gated **create/read foundation**, not the
whole milestone: canonical personal/group/workspace adapters, separate comment
capabilities, a retained base table, `create_thread`, durable actor-scoped
receipts, unique message IDs and revision/access-bound snapshot pages. All five
comment records and source/account/session conditions commit atomically. Payload
JSON preserves finite musical facts without DynamoDB decimal conversion; original
UTC time, anchors and musical context round-trip through the local Dart model.
Original-to-shared conversion and Frozen members retain one document. No app
client or production enablement is included. See the
[backend contract](../../backend/app_api/README.md#project-comments-backend-createread-foundation-pro-11)
and [acceptance evidence](evidence/pro11_backend_create_read_20261016/README.md).

Remaining backend increments must add parent/account cleanup integration before
client sync/activation. Existing ACL changes and
source deletion already reject new create/read requests; the new table is not
yet integrated with physical retention cleanup. Unexpected ownership/scope
rebinding fails closed without discarding the existing discussion. Report/trash
UI semantics and the required per-comment Mixroom AI action remain recorded for
their planned UI/assistance stages; this backend step changes no UI.

The [create/read review](evidence/pro11_backend_review_20261016/README.md) fixes
anchor/context disagreement, invalid optional language identifiers and portable
deleted-parent message projections. Actual timeline/MIDI/tombstone snapshots
parse through the unchanged Dart model; real byte-limited pagination is covered.
The subsequent [replies and resolve/reopen increment](evidence/pro11_replies_resolve_20261016/README.md)
adds `add_reply` and versioned `set_resolved` through the same gated route. Replies
condition an open parent without advancing its status version; real resolution
transitions advance that version and stamp/clear server attribution. Receipts
recover after uncertain delivery without reapplying an old resolution. Requested
and actual thread-member access are both checked, including cross-Frozen routes.
Roots retain their existing key; replies sort after the root by commit revision,
not UUID/client-time order. Whole snapshots still assemble at one revision. All
47 comments DynamoDB cases pass, including 19 new thread-operation cases, and
actual open/resolved/reopened/tombstoned reply snapshots parse through the existing
Dart model. No client, UI, source-write or production activation is included.

The [edit/delete increment](evidence/pro11_edit_delete_20261016/README.md) adds
author-only verified message editing, own-message/moderated deletion and
moderator-only versioned thread deletion. Message versions remain independent
of unrelated replies/status changes. Deleting a root preserves live replies;
deleting the final live message atomically tombstones its empty parent. Old
receipts return current redacted entities and recover safely if a deletion races
the read. New entities reserve deletion metadata bytes. The remaining backend
work is historical import/seeding and parent/account lifecycle cleanup, followed
by the planned client integration. This step changes no UI or deployment state.

The [historical import increment](evidence/pro11_imports_20261016/README.md) adds
bounded owner-only `import_thread` / `import_reply`. Ownership comes from the
actual project record; workspace moderation alone does not grant import rights.
Each request carries one historical message. An imported parent privately binds
its source document UUID; imported replies require that same source and may append
to resolved history without restoring stale state. Existing IDs and deleted
parents are never overwritten. Historical author/display/resolver observations
remain unverified, separate from server-stamped importer/time and current entity
versions. Deleted bodies are discarded; deleted-root placeholders permit later
live history, while deleted parent history needs only its root tombstone.

The later client step must preserve valid local UUIDs, deterministically map older
noncanonical IDs with origin labels where necessary, submit root before replies,
and retain unsupported local data rather than dropping it. No client/UI changes,
training ingestion or activation are included here. Parent/account physical
lifecycle cleanup was the remaining backend prerequisite before client sync.

The [parent/account lifecycle increment](evidence/pro11_lifecycle_20261016/README.md)
completes backend cleanup through the existing maintenance schedule. It records
private source routing on authorized mutations, confirms permanently gone parents
transactionally, retains terminal HEAD, and removes child bodies/guards/receipts
in bounded resumable batches. Surviving Original/Frozen families, team discussions
after uploader deletion, revoked members and archived/retained parents preserve
history. Failed reads/rebinding retain data. Older staged heads without routing
require inventory/authorized backfill before activation. Cloud client integration
is now the next milestone; no UI change, deployment or enablement is included.

The [lifecycle follow-up review](evidence/pro11_lifecycle_review_20261016/README.md)
corrects byte-limited purge continuation, prevents a permanently unprocessable
pending document from holding discovery, and distinguishes unbound unpublished
sharing preparation from a surviving family. The three regressions reproduce
before correction; no format, permission, resource or UI change is needed.

**3 — Cloud client integration.** Bind openings to canonical comments, merge
outboxes through cache replacement, implement immediate outgoing writes and
reopen-only incoming snapshots, and integrate copy/version/Frozen workflows.
Exit: two accounts and two devices of one account pass the collaboration matrix
below without source writes from a Viewer or duplicate library entries.

The contained **project binding and read foundation** is implemented behind
`CLOUD_PROJECT_COMMENTS_ENABLED=false`. An authenticated GET supplies the account,
route, canonical project and personal/shared/workspace source binding; downloaded
project fields remain request hints. Shared recipients retain the existing
verified DAW opening boundary and share-link capability header. Incoming pages
must agree on binding, revision and capabilities before one snapshot is installed.
Snapshot/access conflicts restart at most twice. No polling or toggle refresh is
added. Network failures preserve the last complete, account-scoped cached view;
account/session changes cancel reads and clear visible discussion. Other-member
comments remain in the fresh list but never pin onto this member's coincidentally
matching clip IDs. Cloud actions are visibly read-only in this slice; local
signed-out comments and the default-off build retain their existing behavior.

Evidence and native acceptance are in
[cloud read acceptance](evidence/pro11_cloud_read_20261016/README.md). The next
contained increment was durable canonical outgoing operations and acknowledgements;
its root-creation slice is described below. Milestone 3 remains open.

The **durable cloud root-creation slice** now implements `create_thread` through
the existing authorized POST API. A root and stable operation UUID are saved in
one canonical atomic journal before HTTP begins. The queue survives close/reopen
and music-cache replacement, retries the same immutable payload, and folds only
validated own receipts/entities into the open view. Per-operation attempts and
retry times survive restart; Retry-After remains respected on explicit retry,
resume and reopen. Automatic retries have a finite budget, with permission,
validation and conflict failures paused until explicit retry/reopen. The opened
member is drained independently; another member's queued work waits safely until
that member opens. This is not a background service for closed editors.

Signed-in personal owners, read-authorized team members and shared Viewer/Editor
openings use the same path without music Save/Auto or music-write permission.
Offline posting requires a previously verified binding and cached create
capability. First-ever offline cloud opens cannot invent a binding; local-only
signed-out commenting remains fully available. A read timeout aborts only that
read request, leaving a valid cached session usable for outgoing work. That slice
supports new roots and new-root drafts; the cloud reply extension is recorded
below. Resolve/reopen, edit/delete, historical import and cloud portability remain
explicitly gated/deferred.
Pending/synced/attention status and manual retry use the existing comments UI.

See [posting acceptance](evidence/pro11_cloud_post_20261016/README.md). Subsequent
increments reuse this queue/receipt foundation for replies and the remaining typed
actions, followed by portable copy/version/Frozen workflows. No deployment or flag
enablement is included; `CLOUD_PROJECT_COMMENTS_ENABLED` remains false.

The [posting review](evidence/pro11_cloud_post_review_20261016/README.md) fixes two
recovery edges: restoring a derived read cache reapplies this device's durable
posts, and restoring the outgoing journal restarts eligible pending delivery.
Recovery also uses the normal unsent-draft flush. Server access rules, retry
deadlines and paused-operation rules remain unchanged.

The [full implemented-feature checkpoint](evidence/pro11_full_checkpoint_20261016/README.md)
extends verification through the existing music publication and download paths.
It corrects unconditional legacy clip-ID normalization during packaging: exports
only derive those IDs when shipping a portable discussion, preserving ordinary
cloud snapshot fingerprints and clean/unchanged publication detection. Local
comment exports retain their clip targets. Later cloud portable materialization
remains a separate integration step.

The **cloud reply slice** now implements `add_reply` through the same atomic
canonical journal, authenticated API and existing thread composer. Each queued
root/reply freezes its original request and opened route. Replies to an offline
root wait for that root's acknowledgement; multiple eligible replies preserve
queue order. Sparse reply receipts merge parent metadata and the affected message
without losing fetched replies, pending children or newer tombstones. The private
journal upgrades known root-only v1 records to v2 before sending, preserving UUIDs,
payloads and retry deadlines; the portable comments schema remains v1.

Personal owners, authorized team members and shared Viewers/Editors can reply to
open threads without music-write permission. A cached explicit reply capability
permits offline queuing; an older cache without that capability needs a successful
read first. Replies to another authorized family member retain the opened request
route, while broader history remains fresh-read-only and never pins onto the wrong
member. New-root and per-thread reply drafts survive restart independently. Failed
durable writes retain the composer; denied/resolved/deleted parents keep queued
text with attention status. Only the submitted draft is cleared after persistence.

[Reply acceptance](evidence/pro11_cloud_replies_20261016/README.md) covers backend,
client and real native app checks, including lost reply receipts, offline parent
ordering, recovery, account changes and draft switching. Incoming updates still
arrive only on reopen. The following [legacy-bundle packaging correction](evidence/pro11_bundle_compat_20261016/README.md)
implements section 9's metadata representation, preserves local storage and
private journals, and verifies both unchanged older-source readers. Its
[follow-up review](evidence/pro11_bundle_compat_review_20261016/README.md) fixes
two malformed-annotation failures: unrepresentable JSON numbers and excessive
nesting now retain recovery input without aborting music import. Filesystem
failures remain visible. Full
released-binary coverage remains a separate release gate. The next contained
client step after that checkpoint was cloud resolve/reopen, now implemented below.

The [cloud resolve/reopen increment](evidence/pro11_cloud_resolve_20261016/README.md)
connects the existing thread action to the durable queue and existing backend
`set_resolved` command. It checks explicit resolution capability independently of
root/reply/music permissions, including retained offline caches. Thread status
commands wait behind earlier roots/replies and keep a frozen expected server
version and operation UUID. The UI overlays pending status while retaining the
acknowledged base; status receipts never discard replies or revive newer deleted
or reopened threads. A thread has at most one pending status command, with its
action disabled until acknowledgement or a rejected conflict is reviewed against
a newer server version after reopen. Both composers remain intact. Conflicting
commands remain saved with a review notice; explicit review creates a new command
rather than rewriting an uncertain request. No incoming polling or music write is
added. The [follow-up review](evidence/pro11_cloud_resolve_review_20261016/README.md)
settles a definitively rejected status intent when a fresh authorized snapshot
shows its desired newer state or a deletion, avoiding permanent attention notices
after another commenter has already acted. Uncertain writes still need receipts;
missing threads are not treated as deleted. Later replies remain gated even when
a pending status action has paused after retries.

The [own cloud edit/delete increment](evidence/pro11_cloud_edit_delete_20261016/README.md)
connects existing message actions to `edit_message`/`delete_message` with frozen
expected message versions. Explicit cached edit/delete capabilities permit offline
work for personal owners, team members and shared Viewers/Editors. Imported and
other-author messages remain ineligible. Posted root deletion keeps replies; final
message deletion leaves a tombstone. A never-dispatched creation can be edited in
place or cancelled with its unsent dependents. Dispatch history survives Retry;
any potentially sent creation is acknowledged before its queued edit/deletion.
Claims send the latest atomically persisted request. One pending change per
message prevents ambiguous replacements; a definitively rejected conflict needs
reopen and an explicit new command against the newer displayed version. Rejected
edit text remains available through the help dialog, including after remote
deletion. Local save failures retain the edit dialog and text. Incoming reads
remain reopen-only. The phone report glyph now opens the existing feedback flow;
trash deletes the selected own root, filtering has a labeled title affordance,
and the desktop header menu exposes the same report action.

The [portable export/copy increment](evidence/pro11_cloud_portability_20261016/README.md)
passes a frozen, source/session-bound discussion snapshot into the existing bundle
exporter and independent-copy helpers. The library reads the current account/member
cache plus canonical own pending/acknowledged work without network requests, repair
or queue dispatch. The active editor can export its already readable fresh view.
An explicit empty result never falls back to an untrusted downloaded sidecar.
Copies/imports allocate independent discussion identities and historical author/
resolver attribution; no live cloud binding is inferred from portable JSON.
Cross-member threads and clip anchors in rendered copies remain readable with
`locationUnavailable` when no exact source mapping is established. Original anchors
and context remain intact. Session/source-binding failures discard the prepared
result, while source music and journals stay unchanged. The existing explicit
Keep Both and device-draft recovery copy paths use the same snapshot boundary.
Worker serialization keeps large portable JSON work off the UI isolate. Bundle
version 2, comments schema 1 and older-reader metadata packaging remain unchanged.

The [owner historical client import increment](evidence/pro11_cloud_import_20261016/README.md)
connects the existing `import_thread`/`import_reply` backend to the canonical durable
outbox. A fresh server `canImportComments` capability and both operation names are
required to select a source. Only a local discussion's private device marker (or
pre-marker local draft envelope) establishes source eligibility; downloaded portable
JSON is never authority. Verified cloud imports do not inherit the marker, legacy
cloud downloads explicitly suppress it, and managed shared caches cannot seed.
Independent local copies/imports receive a new marker rather than copied device data.

Preparation preserves canonical UUIDs, deterministically maps legacy thread/message
IDs, retains origins and original audio/MIDI/timeline context, and strips historical
photos to the backend's name/username contract. Authors/resolvers remain unverified;
server importer/time stay separate. Deleted bodies are redacted and deleted parents
need only the root tombstone. One historical request is durably queued at a time;
member/source fingerprint and cursor advance atomically with its acknowledgement.
Stable operation IDs recover lost receipts and replay safely on another device.
Eligible history remains readable/exportable from the active editor while pending.
A library export/copy asks to reopen if some staged history has not entered the
canonical journal yet, preventing a partial discussion snapshot without fetching
or mutating the journal. Replies/status changes wait for that thread's import. Newer canonical state and tombstones win.
Cached bindings resume only previously staged sources. Unsupported, damaged or
changed history is retained for review. Explicitly unavailable locations import
without inventing a target or changing original context; source music/comments are
never rewritten or removed. Imports begin on the owner's next authorized project
opening after binding; this step adds no work to music publication success paths.

The **first-publication comments handoff** now connects acknowledged Original
publication and guarded legacy personal/team upload acknowledgement to one shared
finite handoff helper. It waits outside publication/file locks, freezes the
account/session/local/cloud association, obtains fresh comment authority, and
reuses the historical import journal. A live local controller adopts that journal
without replacing its composers, selection, surface, visibility or timeline tool.
Closed-library publication drains immediately eligible work once, without a new
background retry service. Comment failure never changes music publication success.
Unstaged eligible history remains local and can reopen offline before bootstrap;
staged history uses the canonical cache/outbox. Library copy/export refuses silent
omission before staging too. Current-author drafts transfer privately once;
existing cloud drafts win, and conflicts remain available through saved edits.
Personal-to-shared acknowledgement updates only the verified same-owner association,
retaining the open discussion and capabilities without an incoming refresh.

[Publication handoff verification](evidence/pro11_publication_handoff_20261016/README.md)
records targeted regressions and native real-upload/lost-receipt/reopen checks.
Same-family Frozen materialization, moderation controls
and milestone 4 remain open. No activation or deployment is included.

The [publication bundle increment](evidence/pro11_publication_bundles_20261016/README.md)
captures the current readable discussion before publication takes the project file
lock. Owner/Editor/Auto staging and legacy personal/team uploads use this capture;
an open editor supplies its complete view, while library uploads use the retained
canonical cache/outbox. Before a canonical binding exists, an eligible local source
can supply its complete history for publication only. Explicit standalone copy/export
guards remain unchanged. Capture does not fetch, dispatch, repair or save drafts.
Empty discussions are omitted. Unreadable or partially materialized headless
history is omitted with an existing progress/notice message, preserving the source
and canonical journal while music publication continues. Account/session and source
binding checks still apply. Prepared publication retries keep identical bundle
bytes. Bundles retain metadata-based schema-1 discussion, exclude private device
state and keep the existing exporter clip identity/audio handling. New Frozen
association remains outside this increment.

The [branch review](evidence/pro11_branch_review_20261016/README.md) also covers
editors reopened directly into cloud comments: they register with the same finite
handoff helper, so acknowledged personal-to-shared conversion preserves their
open association and export view without fetching incoming discussion. The native
legacy-owner fixture now binds its current saved music after the editor's schema
migration, preserving the original byte-equality assertion. The complete native
journey passes, including the earlier Viewer workflows, owner history, actual
publication, offline restart and playback.

### Cache replacement preservation checkpoint — 2026-10-16

The focused cross-layer suite uses production verified download/cache helpers for
Owner/Viewer/Editor and the existing legacy download/import helpers for personal
and workspace projects. It couples complete discussion, replies, resolved/deleted
entities, audio/MIDI/timeline context, five durable mutation types and both private
composers to actual replacement, fresh-directory re-download and concurrent opens.
Byte comparisons cover canonical view/journal/recovery files, operation IDs, retry
deadlines and working annotation/recovery files; replacement neither reads incoming
comments nor dispatches/cancels independent comment work. A held acknowledgement
survives replacement and folds once. Download-origin annotations remain ineligible
for owner history, regardless of a fresh import capability.

Recovery coverage includes precommit failure, interrupted asset swaps/final JSON
rename, committed updates awaiting access-registry recovery, account and same-account
session changes, changed association and existing Editor music-conflict preservation.
An Editor-to-Viewer replacement retains comments when read access remains; denied
verified opening and authenticated comment reads grant no new capabilities. Cached
offline capabilities remain hints, with backend authorization on every write.

The existing native journey additionally replaces an actually published project
through the production checksum-validating downloader/cache path, reopens offline,
retains pending work and both composers, explicitly retries exactly once, reopens
and advances native playback. Music manifests/content use an isolated loopback
gateway fixture; comments/publication use real local handlers and DynamoDB Local.
This closes cache-preservation verification without a production change, new merge,
endpoint, schema, migration, UI change or service. At that checkpoint, version
restoration and same-family Frozen integration remained subsequent increments. Cloud comments remain
default-off; no deployment or migration.
[Verification and fixture boundaries](evidence/pro11_cloud_replacement_20261016/README.md).

### Restore-as-copy discussion integration — 2026-10-16

`ProjectVersionStore.restoreVersionAsCopy` now carries the current readable
local discussion or an explicitly captured retained cloud view into a fresh,
independent discussion. It reuses portable-copy identities/historical attribution,
retains original anchors/context, excludes private drafts/device data, and leaves
source music, comments, history, canonical queues and retry data untouched. Library
Restore Copy captures cloud comments outside the project lock using its existing
account/session/binding and incomplete-history guards; restoration performs no
incoming read, delivery, import staging or cloud mutation.

Both JSON snapshots and legacy bundle versions use the same final copy boundary.
Legacy bundles enter through the existing music-only update helper, so absent,
stale, damaged or unsupported bundled annotations cannot revive old discussion.
Missing/duplicate clip IDs normalize before assigning the fresh music identity,
using the old/source namespace; removed clips remain readable and unavailable.
Restore copies detach cloud and family bindings. Failure/cancellation removes the
partial destination. Missing/damaged current project JSON still permits existing
music-version recovery; without a verified readable binding, annotations remain
only in the untouched source. Readable malformed/unreviewed current local discussion
keeps the existing explicit copy/recovery guard.

The focused suite and native journey cover current replies/resolution/tombstones,
Korean text, both composers, pending cloud work, offline reopening/retry, legacy
bundles/clip IDs, account changes, partial-copy cleanup and native playback.
This completes version restoration. The following checkpoints cover same-family
Frozen integration and the remaining-work audit. No activation/deployment.
[Evidence](evidence/pro11_version_restore_20261016/README.md).

### Same-family cloud Frozen discussion integration — 2026-10-17

New shared Frozen creation captures the source editor's current readable discussion
(or retained account/member cache) before taking file locks. Its private candidate
suppresses independent-copy annotation fallback and remapping, then carries only
portable context with the existing document/thread/message IDs. Every inherited
location remains attached to its source member and unavailable in the new member;
local history awaiting handoff receives the verified source member label when absent.
No source drafts, queue, receipts, credentials or history-import eligibility enter
the candidate or bundle. Fresh authenticated opening establishes the new member's
canonical binding; bundle annotations never seed or replace that discussion.

First publication of a pre-existing, locally authored Owner Frozen member now uses
the same packaging and finite historical handoff as its Original. Only fresh server
import capability and existing local-source eligibility permit staging. This also
covers local members in Prepare for sharing and recovered publication receipts.
New same-family candidates are deliberately ineligible, so publication does not
reseed copied conversation. Existing family publication/access/cache recovery and
immutable retry bytes stay unchanged. No endpoint, schema, polling or UI redesign.

Original/Frozen reopen through one account/canonical journal with member-specific
read caches, drafts and delivery routes. Source threads remain readable without
pins on another member's matching clip IDs. An offline member switch preserves
pending work; opening another member does not dispatch it. New Frozen comments use
authenticated authorship and that member's identity. Local-only independent
copy/compatible-edit behavior retains its existing independent portable discussion
semantics; this increment changes same-family **cloud member** creation/publication.

Verification and exact fixture boundaries are recorded in
[evidence](evidence/pro11_frozen_20261016/README.md). Cloud comments remain default-off;
no deployment or migration. This increment passes; the audit below makes the
deferred split-anchor work explicit before moderation UI.
Focused tests: 83 passed; affected client suite: 1,324 passed (12 existing opt-in
skips); available backend checks: 199 passed. The contained native Frozen journey
passes with real first publication/sharing/download and member-specific offline
retry/playback. One exact historical Editor-sharing rollback archive is unavailable;
its retained-record replay remains an explicit verification gate in the evidence.

### Branch checkpoint audit — 2026-10-17

Re-read the live PRO-11 ticket and Figma section, inspected all 14 retained screen
images individually and compared the current comments renders/native captures.
The settings-first toggle, last Comment tool, avatar/stem/card/list geometry,
phone overlay, landscape sidebar and confirmed Comments-replaces-AI rule remain
consistent with the agreed design. AI/Mixroom actions and complete photo delivery
are still future ticket work, not completed visual states. No UI redesign or
production change was made by this audit.

One deferred requirement had fallen out of the immediate remaining-work sequence:
**C13 split-child inheritance is not implemented.** The normal Cut path retains
the original ID on the left and creates a new right clip. Both editor and timeline
resolution look up only the original ID, so an audio/MIDI comment on the right
half becomes unavailable although that source point survives. Discussion and
original context remain intact; Undo can restore the original target. The
production-resolver probe and exact code paths are recorded in the
[checkpoint audit](evidence/pro11_checkpoint_audit_20261017/README.md).
Passing move/trim/stretch/reverse tests do not establish split support.

The next bounded implementation should close section 5's existing split mapping
requirement, including persisted music/Undo/Redo, audio/MIDI, repeated splits and
boundary selection, while keeping duplicates independent. Then finish moderation
controls using server capabilities (ordinary non-owners still cannot delete other
people's messages), followed by milestone 4's AI, translation, photo hydration and
consent-aware ingestion. Do not add a generalized remapping or synchronization
system. Existing publication/cache/version/Frozen protections remain in place.

The checkpoint evidence separates fresh focused regression results from the prior
1,324-client/199-backend results and contained native Frozen acceptance. Physical
phone/tablet keyboards, actual older released binaries, the skipped opt-in Worker
journeys, the missing pinned historical rollback reader and the combined full
native journey remain explicit final verification work. No production activation
or deployment is authorized by this checkpoint.

### Split-anchor inheritance — 2026-10-17

The deferred split requirement is now implemented. Optional music clip metadata
retains a current comment identity and exact ancestor source spans. Both split
children rotate comment identities while keeping the existing music clip IDs,
so inherited points follow the correct child and newly posted points stay distinct
even after a child is extended over a sibling's source. Repeated splits intersect
only these source spans; no remapping graph, comment rewrite or cloud operation is
introduced. Internal boundaries choose the right child and the original endpoint
the final child. Audio coordinates remain source microseconds; MIDI remains beats.

Pins, draft pins, Locate and current list locations share one resolver. Ambiguous,
deleted or trimmed-out targets stay unavailable with their original context.
Normal paste/row duplication receives fresh independent music/comment identity;
load, delete/row Undo and persisted presence replay retain lineage. Cut records
old/new left metadata and the right payload in existing music Undo commands,
including fractional MIDI endpoints. Right admission happens before changing the
original, and partial admission/failing left updates retain the existing rollback
error behavior. Unrelated audio replacement retires the previous lineage; Undo
restores it. New split comments keep a matching anchor/context reference and
capture the actual music clip ID in their bounded factual context.

The real signed-out offline macOS/JUCE journey passes audio and MIDI split/move/
repeat/duplicate/delete, music autosave, reopen and persisted Undo/Redo, with
rendered pins after Locate and advancing playback. Pure/connected and portable
bundle cases cover source boundaries, extension overlap, ambiguous mapping,
immutable context, source-tempo rescaling, bad optional metadata and failed
admission. Full affected regression/older-source results and exact fixture limits
are recorded in [split evidence](evidence/pro11_split_anchors_20261017/README.md).
No UI styling, backend, endpoint, comments schema, bundle version, permission or
cloud flag changed. This closes the split-specific omission found by the audit;
Moderation controls are covered by milestone 3d below.

**3d — Moderation controls (2026-10-17).** The client consumes and caches the
existing server moderation capability and supported-operation list. Cloud owners
and authorized workspace/project admins can delete others' verified or historical
messages; ordinary team members and shared Viewers/Editors retain own verified
message deletion only. No one may edit another author's or imported historical
text. Local document owners may delete historical messages without an account.

The header trash remains single-root deletion. Deleting a root preserves replies
and its anchor/placeholder. Root overflow offers a separately labeled **Delete
thread**, including when the root is already deleted and replies survive. Its
confirmation explicitly includes all replies. Existing glass surfaces, positioning,
Report issue, localized English/Korean/Japanese strings and surrounding UI remain.

Moderation uses the existing durable journal, expected versions, immutable UUIDs,
independent sender and fresh server authorization. A whole-thread delete waits
until earlier operations for that thread settle; it never drops pending work.
Pending display is reversible; definitive rejection keeps a readable discussion
and drafts. Version conflicts require a fresh opening and a newly confirmed
command; uncertain/lost receipts replay the original command. Private composers
remain device-only. Acknowledged tombstones redact retained reply bodies and
cannot resurrect the thread. Missing old capabilities grant no offline moderation.
No backend, endpoint, public schema, bundle version or feature-flag change.
[Verification and exact fixture boundaries](evidence/pro11_moderation_20261017/README.md).

**4 — AI, translation, avatars, ingestion.** Complete text-only assistance,
permission-safe V3 handoff, manual/automatic translation, read-only author preview,
and capture/redaction/outcome joins. Exit: every ticket action works end to end;
text-only actions produce no music mutation and optional capture can be disabled.

**4a — Text-only assistance foundation (2026-10-17).** Implemented schema-1
`suggest` endpoint and immutable Dart context/request/result/service types. The
new handler is isolated within the existing LLM proxy and retains protected
legacy chat/V3 resources. Authentication and caller-based personal/organization
AI usage policy are reused, including atomic prompt/grant reservation, settlement
and failure refund. Provider work is text-only, bounded, single-attempt and
private; no commands, provider conversation state or comment/music writes.

Requests select the exact posted message/reply, support local/imported/version-0
history and preserve original anchors/context alongside allowlisted current facts.
Existing audio/MIDI/split resolution supplies its actual target. Explicit
location eligibility prevents inaccessible member history from claiming current
geometry; missing/ambiguous locations stay unavailable. Both source snapshots and
account/session/opening lifetime are guarded. Diagnostics exclude text/context.

The actual Dart → local real-handler journey passes with real DynamoDB accounting
and a deterministic provider, including team/Viewer/Editor callers, education
allowance, quota denial and failure refunds. This establishes the foundation,
not a live-provider, deployed endpoint or waveform UI claim.
[Commands, regression results and fixture limits](evidence/pro11_assistance_foundation_20261017/README.md).
Milestone 4b below wires the Figma waveform action and temporary private
assistance view, preserving Comments mode, tool and composers. Explicit V3
application, translation, profile/photo work and ingestion follow separately.

The [foundation review](evidence/pro11_assistance_review_20261017/README.md)
reproduced truncated Claude/Gemini output being accepted after shared normalization
dropped its completion marker. Assistance-only adapter checks now reject such
output before normalization and release its reservation. Existing chat/providers,
routes, UI, music and cloud-comment behavior remain unchanged.

**4b — Waveform action and first-suggestion view (2026-10-17).** Readable root
comments/replies now expose the exact Figma waveform asset in cards and lists.
The temporary private view reuses the existing chat surface/actions, shows the
source/location and validated suggestion, and calls only the dedicated service.
Comments visibility/surface, selection, timeline tool and AI/comment composers
remain intact. The view owns keyboard input and cancels work on close, mode-off,
account/session/opening changes or stale source/context. Retry is explicit.
One result can be reused for the same unchanged account/session/opening/context.
Back, system Back and Escape return to the existing comment surface. Autosave
alone does not invalidate a suggestion: the original request retains its
saved/unsaved provenance, while validity matching ignores that persistence flag.
Message, language, target and relevant musical-context changes still invalidate it.

The native journey uses the production editor and real local handler/accounting,
including a different selected clip, unknown imported audio BPM, held response,
offline retry, reopening and advancing playback. Unknown nonpositive source BPM
is omitted from requests without changing saved annotations.
[UI acceptance and fixture boundaries](evidence/pro11_assistance_ui_20261017/README.md).
This slice retains results in memory only. Persistent device-only assistance
history/follow-up conversation, explicit V3 application, translation, complete
photo hydration and ingestion remain subsequent milestone-4 work. No backend
route/schema, project/bundle format, deployment or cloud-flag change.

**4c — Private saved suggestions (2026-10-17).** The latest successful answer per
message/language is retained on this device, separately from human discussion,
canonical queues, drafts and read snapshots. Local identity uses account/project/
discussion; cloud identity uses the existing verified account/canonical/member
binding. The helper reuses the atomic comments store and existing file locks.
Preparation/read/write ordering prevents an immediate reopen from observing a
false miss while its accepted first save creates storage. Cache data is limited
to 32 entries / 256 KiB, with deterministic oldest-generation eviction.

A separate canonical persistence hash retains selected/root text and versions,
original context/anchor, current target/facts, tempo/meter, supplied revision and
language, excluding only current opening JSON digest and save-state provenance.
The existing strict request fingerprint remains unchanged. Matching saved output
restores offline with no HTTP or prompt reservation; stale or unreadable cache
requires explicit Ask again. Cache-write failure leaves the answer readable with
a nonblocking notice. Malformed/unsupported/recovery bytes are preserved; cache
recovery never repairs human annotation files. Accepted finite saves retain their
original scope and session guard after the assistance surface closes.

Sign-out clears access; the same account can restore in a later session. Same
canonical/member replacement, re-download and personal-to-shared conversion keep
the cache. Independent copies/imports and a new discussion binding start separate
caches without remapping by text. No private output enters bundles, publication,
version restoration or ordinary project chat. Follow-up conversation, V3
application, translation, profile completion and ingestion remain subsequent work.
[Results and native fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).
No backend/public schema, bundle version, migration, deployment or activation.

**4d — Use suggestion through V3 (2026-10-17).** A current fresh/restored answer
can explicitly prepare supported music changes. A per-attempt private V3 pipeline
reuses the existing context builder, planner, command preparer and materializer
without changing normal chat history or pending plans. Typed context retains the
human source/version, original context and resolved current clip/lane/time;
effective target selection is scoped to that comment without changing UI selection
or misreporting the live playhead. Missing required locations remain suggestion-only.

Every executable result becomes a private preview, including auto-apply V3 plans.
Apply consumes that bundle once, without another provider request, through the
shared verified transaction/rollback/compound Undo path. Preview, execution notices
and completion remain private; no comment is posted or resolved. Viewer and
compatibility access actions reuse existing edit-request/copy/Frozen workflows.
New copies/openings cannot inherit the executable plan. Preparation is guarded by
account/session/opening/source and fresh music digest; execution settles before
navigation, autosave or access-recovery snapshots can replace that opening.

Prepared plans remain memory-only; optional outcome metadata is captured under 4e. Saved text matching and cache identity are
unchanged, with no plan persistence, private-output chat insertion, producer prompt
capture, bundle/schema change, new endpoint, deployment or comments activation.
Durable consent-aware outcome capture is covered in 4e. Private follow-up conversation remains separate.
[Verification and native fixture boundaries](evidence/pro11_suggestion_v3_20261017/README.md).

**4e — Translation, author profiles and optional capture (2026-10-17).**
Every readable root/reply has manual Translate, a target-language override and an
explicit opt-in for serial automatic translation. The existing authenticated
text-only route now accepts a minimal `task: translate` source without music or
other discussion. It keeps the same caller AI policy and output bounds. Private
translation directories reuse the bounded atomic answer cache; source text/version,
language and contract determine matching, independent of music saves. Cached
translations restore offline; failures retain originals, and closing source rows
prevents queued generation. Suggestions and execution remain separate actions.
Long threads and discussion lists build visible rows lazily with no prefetch,
so opening a thread does not spend prompts translating hidden replies. Scrolling
loads the newly visible rows through the same serial queue and private cache.

Current cloud authors receive an optional `author_profiles` presentation map,
including name, username, photo URL and a descriptive access label. Only verified
account references are hydrated. Imported attribution stays historical. Signed
photo URLs are memory-only, outside discussion/read caches, bundles and access
capabilities. Own local faces reuse the current AppUser profile and its updates.
The presentation-page bound includes up to 100 entry authors plus the caller.
Photo signing uses the existing download-only R2 credentials and avatar-prefixed
S3 read permission. The comments function cannot obtain the storage writer key.
Read-only previews show real access when verified, with safe deleted/unknown,
initials and image-failure fallbacks. Portable export removes expiring/private
snapshot URLs while retaining safe public photo references.

Capture requires explicit device/account comment-training consent plus analytics,
and the server rechecks the current author preference. Local mutations and cloud
outgoing commands append bounded events in the same atomic device transaction;
cloud delivery receipts are separate events. Optional delivery has durable IDs,
account binding, retry deadlines and independent requests. It drains the local
source and canonical journal, preserving publication/replacement behavior. Capture
limits never consume comment/draft/outbox capacity: existing queued events remain
recoverable and new optional capture may be skipped if no capacity remains.
Consent preparation reserves the existing store write lock before awaiting local
preferences, preserving the order of offline edits and send claims. Coalesced
edits reference the operation actually queued; cancelling an undelivered post is
recorded as cancellation rather than a delivered deletion. Imported extension
fields and private paths are rejected before optional event delivery.

Only an author’s eligible created/replied/edited text is captured. Imported and
other-author text, drafts, profiles, audio and generated private answers are
excluded. Creation facts and explicit origin references stay historical. Suggestion,
V3 planning, apply/cancel/failure and ordinary/private Undo/Redo events join through
request/application IDs and the existing persisted Undo record ID. Bounded private
Undo links survive restart without changing music/Undo formats or portable files.
Recursive client/backend sanitizers keep nested discussion/translation data off
broad project/producer telemetry. The existing telemetry bucket uses deterministic
per-author/event keys; account deletion fences in-flight capture and removes its
objects. No new training pipeline, table, service, migration or deployment is added.

[Verification, screenshots and exact fixture boundaries](evidence/pro11_translation_profiles_ingestion_20261017/README.md).
Cloud comments remain default-off. Live provider, deployed storage/IAM and physical
device/released-binary acceptance remain release gates.

**5 — Verification and release preparation.** Run targeted suites once changes
settle, then native phone/tablet/desktop visual and workflow checks. Fix every
in-scope mismatch. Update project-file/auth/AI/testing/release docs and capability
handling for older clients. Exit: the acceptance matrix passes with recorded
screenshots/results; no mock-only button or unresolved contract remains.

Earlier isolated acceptance run (2026-10-17): the available client, isolated production-handler,
DynamoDB Local, older-source compatibility and native macOS journeys pass.
[Results, C01–C25 coverage and fresh Figma comparisons](evidence/pro11_final_acceptance_20261017/README.md)
separate those checks from release acceptance. At that checkpoint, new
comments/assistance/capture routes were absent from the deployed service.
Physical phone/tablet and actual released-binary acceptance remain open. Mobile
layout captures on the macOS engine do not substitute for physical iOS testing.
Cloud comments remained default-off; no deployment was performed at that checkpoint.

Authorized live follow-up (2026-10-17): additive backend support is now deployed.
[Live deployment, compatibility and two-user evidence](evidence/pro11_live_acceptance_20261017/README.md)
records actual password sign-in, concurrent roots/replies/conflicts, team and
shared Viewer/Editor authorization, real R2/S3/DynamoDB and OpenAI, disabled-backend
publication recovery, historical handoff, Viewer offline restart/lost receipts,
profiles and consent-aware capture. Both unchanged older-source music consumers
and bundle readers pass. Existing 97 paths / 211 methods and the music/sharing/
normal AI handlers retain their contracts. No comments-driven minimum version,
bundle migration or unrelated feature rollout is introduced.

Live review corrects consent preservation during profile reconstruction, a
least-privilege team-label lookup, deployment packaging dependencies/environment
budget, and ambiguous gain units in suggestion context. Current facts use
`gainUi`; the new handler still accepts legacy `gain`. Cache fingerprints treat
that clarification as changed context, requiring explicit regeneration. Musical
gain execution and normal chat/V3 behavior remain unchanged. Cloud comments retain
their default-off source gate; the temporary backend acceptance window, final
native result and final flag state are recorded in the live evidence. The real
macOS journey passes preview/Apply/Undo/Redo, save/reopen, offline retry, cached
translation/suggestion restoration and advancing playback. The ordinary debug
build is restored. The user chose to retain both synthetic QA accounts and their
data, so live account-deletion acceptance is not claimed. Physical devices and
actual signed released binaries remain separate release gates.

Updated Figma UI alignment (2026-10-17): the shared composer uses the inspected
blue Figma fill and a speech-bubble icon with the unresolved discussion count.
The count follows the list's default Unresolved scope, includes readable pending
posts and surviving-reply discussions, and excludes drafts, resolved threads and
deleted discussions. All Comments remains the accessible action and panel title;
changing the count does not fetch remote updates.

Each permitted root/reply now exposes a direct trash action through the existing
single-message confirmation and authorization path. It preserves replies, drafts,
whole-thread moderation, Resolve, Edit and Report issue behavior. Narrow rows wrap
text around the additional action without shrinking hit areas. These are shared
UI changes with English/Korean/Japanese labels; no backend, persistence, music,
wire/schema, feature-gate or deployment change is part of this increment.
[UI alignment evidence](evidence/pro11_comments_ui_alignment_20261017/README.md).
Desktop list/thread coexistence is completed in the checkpoint below.
Author-header alignment is completed in the visual-review checkpoint below.
The private comment-to-chat opening exchange is completed in the checkpoint below;
follow-up conversation remains a separate increment.

Wide list and selected conversation (2026-10-17): opening a discussion from All
Comments keeps the populated side panel alongside its anchored conversation, as
updated desktop Figma node `1018:81510` shows. Switching by list row, timeline pin
or Locate uses the existing per-thread draft capture. X or Escape in the thread
returns to the list on wide layouts; the count control closes both and restores
the previous right-panel tab. Compact layouts continue to show one surface at a
time, with their existing close behavior. Filters and scroll position survive
thread selection and closure. The combined surface is opening-only state; no
bundle, schema, backend or persisted UI-state change is involved.

A reproduced local reply-completion race is fixed: finishing a save cannot
select an earlier conversation or clear another thread's identical draft. The
verified publication handoff also retains combined list/thread state and mapped
selection. Native acceptance checks real list selection, Locate, drafts, X,
Escape and the count toggle at 1387/1728-wide layouts, followed by save, bundle
round trip, reopen and advancing playback. Existing cloud authorization and
offline/retry regressions pass; this UI increment makes no production requests
or deployment. [Evidence and Figma comparison](evidence/pro11_comments_list_thread_20261017/README.md).

Author headers and comments UI review (2026-10-17): thread/list rows now use the
Figma name-and-role arrangement with the existing verified access label. Owner,
Editor, Viewer and team roles come from fresh profile presentation; local,
imported and unavailable access retain their explicit attribution. The app has
no producer job-title field, so the example Figma titles are not invented.
Timestamps and sync feedback remain visible beneath the message. Light-card
actions occupy the header row while the message can use the full content width;
long names retain full information in the tooltip/profile preview.

The visual pass covers settings, tools/pins, composers/counts, phone/wide lists,
threads/replies, profile preview, edit/delete/moderation, translation, private AI
assistance and V3 preview/result controls, plus the new training preference. Wide
bubbles reserve the existing 32 px panel-handle intrusion; only the new training
row uses a wider subtitle area on narrow screens. Its consent wording/default
and other privacy rows are unchanged. Existing backend, storage, permissions,
publication and ordinary chat behavior remain unchanged. English/Korean/Japanese,
long text, 2× text, empty/deleted/resolved states and native reopen/playback are
checked. [Review inventory and side-by-side comparison](evidence/pro11_comments_author_ui_review_20261017/README.md).

Private comment-to-chat opening exchange (2026-10-17): the waveform action opens
an exchange using the existing chat surface/actions and project-chat message
styling. The chosen comment appears as explicitly labeled, right-aligned source
context, with its current resolved clip/lane/time; Mixroom's private reply appears
on the left and starts automatically after the existing saved-answer lookup.
Matching saved advice still restores offline with zero HTTP requests. A long
comment cannot hide the opening reply, and context stays available by scrolling.
An unavailable target is labeled with the original location; explicit regeneration
uses a fresh immutable request and updates the displayed location.

The existing bounded suggestion service, entitlement/accounting, private cache,
source/account/session/opening guards and V3 preview/Apply/Undo are reused.
Back/Escape returns to the existing comments surface and composers. Ordinary
project chat, its input/history/pending plans, comment authorship/permissions,
bundles, schemas and backend are unchanged. This increment contains the opening
exchange, not follow-up messaging or normal-chat submission. Phone/tablet/desktop,
English/Korean/Japanese, long/2× text, cancellation, stale/unreadable/offline cache,
Viewer alternatives and native exact-target Apply/Undo/reopen/playback are checked.
[Verification and visual comparison](evidence/pro11_private_comment_chat_20261017/README.md).

## 13. Acceptance and regression matrix

Manual macOS follow-up (2026-10-18): the user found pin aspect-ratio distortion,
closed-thread selection sizing and unreadable comment typography missed by the
earlier visual audit. The [correction and fresh evidence](evidence/pro11_comments_ui_fixes_20261018/README.md)
preserve original Figma pin artwork while varying only the stem, use resting
pins for closed threads and enlarge comment bodies/reply inputs to 14 px.
The user's readability direction explicitly refines the original 10 px Figma
body size. Final verification includes 298 affected host tests, ring-pixel and
selection regressions, actual native row/below-row gestures, the exact empty
audio-row plus MIDI-row reproduction, reopen/bundle/playback, and 93 reviewed
rendered states. Previous functional acceptance did not prove correct pin
geometry. Keep this regression coverage alongside C03/C04.

Posted-comment sidebar follow-up (2026-10-18): remove the incorrect header-only
mode that hid rows while a thread/draft was open, even after choosing All.
A visible landscape sidebar always shows its matching discussion. Two new
regressions reproduce the failure; 300 affected host tests and the actual native
Post → sidebar → All journey pass. [Evidence and captures](evidence/pro11_comments_sidebar_fix_20261018/README.md).

Localization follow-through (2026-10-17): English, Korean and Japanese use the
existing L10n resources for comments, profiles, menus, dialogs, private AI and
training preferences. The audit fills missing handoff/export/recovery and AI
failure copy, including the Japanese bundle warning, and localizes reply counts
as complete phrases. Catalog parity/interpolation checks and localized workflow
tests pass without translating user text or names. [Checks and screenshots](evidence/pro11_comments_l10n_20261017/README.md).

Final macOS follow-through (2026-10-17): the extended native resize/keyboard
audit and repeated native lifecycle/assistance journeys are recorded in the
[final macOS evidence](evidence/pro11_final_macos_20261017/README.md).
This is acceptance-harness/documentation work plus a reproduced avatar
accessibility correction reusing the existing callback, not an additional
feature increment. It keeps actual AppKit resizing separate from rendered
surface changes. The user's manual macOS check, physical iPad/Android acceptance
and actual signed older binaries remain separate gates.

Complete recheck (2026-10-17–18): [fresh evidence and C01–C25 coverage](evidence/pro11_complete_acceptance_20261017/README.md)
records 3,846 whole-client scenarios, 87 final affected UI/l10n checks, fresh
backend/DynamoDB checks, actual macOS journeys and real two-user/team,
OpenAI/R2/S3 verification. One reproduced private-assistance Escape-focus issue
was corrected. Native iPhone/iPad widget suites pass, while both full-editor
simulator journeys stop before project loading at the unchanged native audio
`input_open` validator. Keep this blocker separate from passing comments UI
coverage; mobile DAW, physical-device and signed older-binary acceptance remain
open. The production comments flag is restored off and QA data is retained.

| ID | Scenario and required observation |
| --- | --- |
| C01 | Signed-out owner posts clip and blank-timeline comments offline, replies/edits/resolves, closes/restarts; content and drafts survive. |
| C02 | Comments is first in every settings layout. On replaces the main AI input with the Comment composer and comment-icon/count control on phone and landscape, independently of the selected tool, and appends Comment last. Off hides pins/list/tool and restores AI with its draft; re-enabling retains the comment draft. Closing keyboard/card/list while on keeps the Comment composer. Viewer defaults safely; owner/editor selection is preserved. |
| C03 | Clip tap/empty-space tap create the correct anchor. Existing-pin tap opens its thread. Scroll, pinch, drag, playback and IME input create no accidental comment or music edit. |
| C04 | Compare all 21 updated comment-focused Figma PNGs (9 phone, 8 tablet, 4 desktop): resting/selected/card markers, composer geometry, above-keyboard input/plus, non-scrim list overlay, Select-mode thread viewing, floating landscape input, dark sidebar action placement and retained meter match their reference layouts. Apply the confirmed toggle rule over lingering Type / Usage mock footers: Comments on always uses Comment with an icon/count control, including Select and the landscape list. Long text/large system text/edges/overlap remain usable. |
| C05 | Own online Post persists first and uploads with music Auto off and without Save; double submission/lost acknowledgement appears once. |
| C06 | A and B open; A posts; B's open view stays unchanged; B reopens and sees A. Toggle/list/focus cause no incoming refresh. |
| C07 | Two users post independent threads/replies from old snapshots; all survive. Competing message edits/status changes retain the losing draft and require review. |
| C08 | Queue create then reply offline, crash, reconnect, and reopen; dependency order and receipts recover once. Remote delete/resolution cannot be resurrected. |
| C09 | Owner, Editor, direct Viewer, authenticated link Viewer and read-authorized workspace member can comment; music-write capabilities remain unchanged. |
| C10 | Personal unshared cloud comments sync between devices; conversion to sharing, rename and newer music revision retain the discussion. |
| C11 | Private personal/education-isolated projects remain inaccessible. Removed/expired membership, reset link, logout, changed account and project deletion reject new cloud operations and preserve eligible local work. |
| C12 | Edit-to-View downgrade stops source writes but permits comments. Offline same-account reopening never upgrades ownership or leaks another account's queue/cache. |
| C13 | Move/reorder/rename/trim/reverse/stretch/split/duplicate/delete/glue and music Undo/Redo obey section 5; precise orphans never attach to a different clip. |
| C14 | Legacy missing/duplicate IDs normalize consistently across devices and restart without Viewer source writes. Unavailable identities remain readable. |
| C15 | New clip/unsaved draft anchor is visible locally and labeled unavailable in an older music revision; publishing/opening its revision resolves it. |
| C16 | New music download, interrupted cache swap, local music-version restore and autosave preserve annotations/outboxes; comment-only work creates no music conflict or stale compatible audio. |
| C17 | Original/Frozen/compatible and exact-member links respect member visibility; mappings are exact or visibly unavailable. Switching members offline shares one account-bound queue; same-family publication does not duplicate conversations. |
| C18 | Export/import/copy round-trip original/reply/resolved/deleted state, non-ASCII text and attribution; portable JSON excludes device state; edits to copies never reach the source. |
| C19 | Bad/oversized/unsupported annotation data leaves music usable and recoverable. Disk-write failure never claims a saved/post state; capacity/rate-limit/timeout/server failure keeps drafts and gives a bounded retry state. |
| C20 | Ask AI uses the clicked message and its target, even with another clip selected; the temporary assistance view preserves both drafts, Comments state and tool, and closes back to Comment / All. Viewer/suggestion/translation paths perform no native/music mutation. Apply rechecks current target/permission, is undoable, and does not auto-resolve. |
| C21 | English↔Korean, Japanese/mixed language, edits, locale switch, auto-translation toggle, cached offline translation and provider failure preserve originals. |
| C22 | Missing/broken/removed photos and deleted users use safe fallback; author preview is read-only; own profile management remains in existing account UI. |
| C23 | Capture includes actual creation facts and distinct outcomes, deduplicates retries, works for offline owner/Viewer activity, and respects privacy changes/redaction on both sides. |
| C24 | Supported older apps retain existing open/play/edit/save/Auto/upload/download/export behavior without a comments-driven update requirement. Mixed-version local/personal/team/shared journeys use a legacy-readable bundle layout; older writes without comment data never clear canonical discussion. New-app reopening retains music and discussion. Record exact tested versions. Disabled/missing comments backend degrades to durable local work with an explicit pending/unavailable state. |
| C25 | Run new-project and pre-existing-project journeys for local, personal cloud, team cloud and shared Viewer/Editor access. Projects with no annotation data can post their first comment/reply and reopen without recreation, duplicate cloud upload, manual migration or resharing. Existing music, identity, permissions and discussion remain intact. Include local offline first use, verified cached cloud offline use and legacy clip identities (C14); apply older-writer checks from C24. |

Targeted test files should cover model/serializer, atomic store/recovery, pure
anchor resolver, sync/controller lifecycle, UI interactions, text assistance,
translation/capture, and API authorization/transaction integration. Extend
existing copy/cache/compatibility/View-mode tests for sidecars and source-write
regressions rather than building a parallel harness. Use DynamoDB Local for
actual conditional/transaction behavior, and native QA for keyboard/layout/audio
interaction; mocks alone do not prove those boundaries.

## 14. Completion checklist and requirement coverage

| Requirement | Implementation/verification |
| --- | --- |
| Figma comments and where/when | Sections 2, 4–5; C02–C04, C13–C15. |
| View another project without cloning | Sections 3, 8–9; C09–C12, C18. |
| Team, Viewer and Editor commenting | Sections 3, 7–8; C05–C12. |
| Solo/offline and file-attached data | Sections 6, 8–9; C01, C08, C16–C19. |
| Last Comment tool, both anchor types | Sections 1, 4–5; C02–C04, C13. |
| Comments toggle replaces/restores AI input | Sections 1–2, 4, 10; C02, C04, C20. |
| Incoming updates on reopen | Section 8; C06–C08. |
| AI assistance from each comment | Section 10; C20. |
| Preferred-language translation | Section 10; C21. |
| Profile pictures and tap behavior | Section 10; C22. |
| Structured training input | Section 11; C23. |
| Reliability and older clients | Sections 6–9, 12–13; C07–C19, C24. |
| New and existing projects | Sections 1, 6, 9; C01, C09–C10, C14, C25. |

No product question currently blocks implementation. The UI interpretations and
moderation defaults above are explicit engineering decisions, not claims that
unlabeled Figma glyphs specified their behavior. Required production behavior
ships as the complete ticket; milestones are implementation order, not a reason
to omit team access, offline use, AI, translation or capture.

Keep rollout narrow: local comments must work with cloud/AI unavailable; gate
new cloud/assistance contracts using existing feature-flag conventions; deploy
additive backend support before the client; preserve older music/share APIs.
Record targeted tests, both-user journeys, native screenshots, data examples and
redaction checks. Update watched engineering docs and run the repo docs-freshness
check against the actual feature baseline. No push/deployment is part of writing
this plan.

Evidence already gathered: Linear PRO-11/117; the complete rendered Figma
comment-section overview and every one of its 14 screens (8 phone, 6 landscape),
plus focused components; code paths in section 12 were traced. Original PNGs
and frame-by-frame findings are retained in the linked visual-review evidence.
Earlier in this session 60 existing access/copy/persistence/cache/avatar tests
passed using the project-configured Flutter 3.47.4 / Dart 3.13.3 SDK. That is
baseline evidence, not implementation acceptance. Run new feature checks during
implementation; this plan itself changes no application behavior.

Local model/storage verification (2026-10-15): all 26 tests in
`project_comments_test.dart`, `project_comments_store_test.dart` and the existing
`audio_project_persistence_test.dart` passed. Targeted analysis of the new model,
store and tests found no issues. This verifies the foundation increment only;
these results describe the earlier foundation checkpoint. The subsequent local
editor workflow and its evidence are recorded in milestone 1 above; cloud/AI
and the remaining device acceptance checks are pending.
The follow-up review fixed one recovery gap: restoring from a temporary file
now rebuilds the recovery snapshot before committing the primary. The added
regression test reproduced the failure before the fix and passes afterward.


PRO-214 extends grouped workspace comment authorization without changing the comments document schema or adding teacher features. First sharing retains the Original canonical ID and workspace binding; current membership and project grants govern reads, while existing moderation rules remain. Workspace families retain their discussion until the authoritative family or workspace/organization is permanently gone. Author labels reflect current scoped grants without granting authority.
