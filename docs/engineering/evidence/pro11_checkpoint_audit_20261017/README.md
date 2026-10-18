# PRO-11 branch checkpoint — 2026-10-17

The implemented discussion and project-lifecycle foundation remains sound within
the recorded checks. One previously deferred requirement needs to return to the
immediate work list: comments do not yet follow the right child of a split clip.
This is unfinished C13 behavior, not a new regression caused by Frozen creation.
No application, backend, permissions, configuration or UI source changed during
this audit. The implementation plan's status, code ownership and next-step wording
were corrected; earlier dated evidence remains historical.

## Inputs actually reviewed

- Live [PRO-11](https://linear.app/mixroom/issue/PRO-11/comments-on-projects),
  including its current description and relations. Its comments list was empty.
- Live [Figma comments section](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-1881),
  current section overview and fresh settings/thread/phone-list/landscape-list
  screenshots. The section still contains the same 14 top-level screens.
- All 14 retained full-resolution screen images were visually inspected
  individually again, alongside the fresh images, current component renders and
  the earlier real native full-editor comparisons. The retained
  inventory (local artifact) provides every
  node ID and original image. `source-and-figma.json` records this audit's versions
  and fresh screenshot hashes. No signed temporary asset URLs are stored.
- The [implementation plan](../../project_comments_implementation_plan.md),
  local geometry/controller/store/UI, cloud access/reader/outbox/import/handoff,
  packaging/copies, cache replacement, version restoration and Frozen boundaries,
  with the relevant existing tests and preceding evidence.

The Figma section context returned sparse metadata, so actual PNGs were used for
visual inspection. No new UI was implemented from that response. The confirmed
user rule remains authoritative: Comments on replaces AI chat on all layouts,
including mock frames that still retain Type / Usage.

## Finding: split-child inheritance is unfinished

Section 5 and C13 already require a small persisted source-origin/span mapping.
The earlier local milestone explicitly deferred it, but the recent remaining-work
sequence proceeded from Frozen directly to moderation without carrying it forward.

The actual Cut path at `audio_editor.dart::_handleCutClipAt` trims the original
clip into the left child and invokes `_buildPasteAction` for the right. Normal
audio/MIDI paste allocates a new clip ID. `_commentCurrentTime`,
`_commentCurrentRow` and the timeline comments overlay find only `anchor.clipRef`;
`CommentClipGeometry.resolve` rejects another ID. Neither the music model nor its
save/Undo path supplies split lineage to the resolver.

The production-resolver probe (local artifact), whose exact
source (local artifact) is retained, demonstrates both audio and
MIDI: a point at 7 seconds resolves before a 5-second split, becomes unavailable
after it, and remains unavailable when the right child moves to 20 seconds. The
planned result after that move is 22 seconds. A left-side point still resolves;
restoring original geometry resolves the old anchor again. The anchor/context is
not rewritten and the discussion is not lost. This is a resolver/code-path
reproduction, not a native Cut/Undo acceptance claim.

Close this bounded requirement before moderation: persist only the planned split
metadata with music, preserve it through save/reopen/Undo/Redo, resolve audio/MIDI
and repeated splits with deterministic boundaries, and keep ordinary duplicates
independent. Avoid matching by names/files/array position or introducing a general
mapping graph. Until then C13 must not be marked complete.

## Coverage and remaining scope

This table records implementation status, not a claim that every acceptance row
has completed released-app/device testing.

| Plan scenarios | Current status and limits |
| --- | --- |
| C01 local/offline discussion and drafts | Implemented; local/native and store/controller coverage. No account/network needed. |
| C02–C04 settings/tool/input/pins/layout | Implemented base UI; refreshed renders and retained native comparisons inspected. Phone/tablet native IME execution remains a release check. |
| C05–C08 durable posting/replies/status/edits, conflicts/retry/reopen | Implemented using independent comment operations and durable receipts; no live incoming polling. Lost acknowledgements and paused/dependent work have existing tests. |
| C09–C12 personal/team/shared/link roles, revocation/downgrade/accounts | Read-authorized viewers/team members can comment; source-write gates stay separate. Backend authorizes writes freshly. Cached offline capabilities grant no server authority. Ordinary non-owners cannot delete others' messages. Owner/authorized workspace moderation UI remains next work. |
| C13 clip editing and Undo/Redo | Partial: direct move/trim/reverse/stretch and safe unavailable locations are covered. Split-child inheritance is confirmed missing; full connected editing acceptance remains required. |
| C14–C15 legacy identities and revision-dependent locations | Deterministic IDs and exact source points are implemented; unavailable targets retain historical context rather than attaching to another clip. Split is the exception identified above. |
| C16 cache replacement/version restore | Integrated tests cover both grouped and legacy personal/workspace download routes, rollback/commit/recovery, account changes, held acknowledgements, offline work and current discussion on restore-as-copy. Bundled discussion is non-authoritative. |
| C17 Original/Frozen/family | Implemented canonical discussion with member-specific views/drafts/queues. Inherited source-member pins remain unavailable on another member. Contained native Frozen journey passed; the combined full native journey still needs a final completed run. |
| C18 portability/copies | Metadata-based bundle v2/schema1, legacy-root precedence, independent identities and historical attribution implemented. Private drafts, queues and credentials are excluded. |
| C19 damaged input/storage/network limits | Existing recovery/capacity/backoff tests pass. Annotation failure preserves recoverable data and does not invalidate valid music publication/replacement. |
| C20 AI/Mixroom action | Planned, not implemented. Keep the Figma action in the remaining scope; explicit assistance must preserve comments/drafts and recheck Apply permissions. |
| C21 translation | Planned, not implemented: manual/preferred-language/optional-auto behavior, originals and offline cache/failure behavior. |
| C22 profiles | Existing avatar widget, local profile snapshot, safe initials and read-only preview are present. Cloud author photo delivery/hydration and its failure/removed-photo checks remain. No new upload subsystem is needed. |
| C23 ingestion | Bounded original anchor/location/tempo/meter/music digest and relevant clip/MIDI facts are already captured. Consent-aware event ingestion, redaction and outcome joins remain; storing context alone does not complete ingestion. |
| C24 backward compatibility/rollout | Actual unchanged older-source readers previously passed at `34d9fd3d` and `6a22d97d`; legacy personal/workspace music writes retain canonical discussion. Actual released binaries, deployed routes and device compatibility remain gates. Cloud flag remains off. |
| C25 new/existing projects | Existing local/cloud/import/publication fixtures cover first-use and pre-existing discussion without recreation or resharing, with trusted cloud binding. Full multi-device release journeys remain. |

## Visual result

No new alignment/placement defect was found in the implemented comments surfaces.
The top settings toggle, last tool, small avatar/stems, selected pointer, compact
thread, phone overlay, Comment / All input and dark landscape list retain the
agreed proportions and existing editor styling. Report issue is distinct from
selected-root deletion. Current rows also include real time/location and message
menus that the mock does not draw. Their content legitimately increases height.
AI/Mixroom actions and real author photos are unfinished ticket work, so this is
not a claim that the complete ticket matches every Figma state yet.

Fresh Figma and current component comparison (local artifact)

The comparison uses original pixels at 1:1 scale and records crop rectangles in
`make_comparison.py`. Current images were freshly rendered by production Flutter
widgets, not photographed from an iPhone. The card pointer is an overlay concern
covered by the earlier [native comparison evidence](../pro11_ui_alignment_audit_20261015/README.md).
Existing native editor chrome and panel widths were preserved. The current
landscape component fixture is not a whole-editor layout screenshot.

## Verification

- Fresh focused checkpoint: **560 passed across 18 suites**, zero failures/errors;
  one opt-in compatibility driver skipped because this command does not provide
  its host-runner parameters. `client-command.json`, `client-summary.json`,
  `client.jsonl`. Includes comments models/storage/controller/UI, cloud
  read/post/import/portability/replacement, version restore, timeline interactions,
  family creation, legacy publication acknowledgment and bundle regressions.
- The earlier [backward-compatibility host run](../pro11_bundle_compat_20261016/README.md)
  actually executed both untouched older readers and mixed-version music round
  trips. It was not rerun or replaced by the skipped driver in this audit.
- The immediately preceding [Frozen checkpoint](../pro11_frozen_20261016/README.md)
  recorded **1,324 client passes**, **199 backend passes** and successful contained
  native Frozen publication/download/offline retry/playback. Its production
  helpers and unit-test source hashes still match; the accepted native harness
  hashes also match. Those broader/backend/native checks were not rerun here.
- That broader client command had 12 opt-in skips (11 live-fixture/Worker journeys
  plus the separately run compatibility driver). The exact historical
  Editor-sharing rollback archive is still unavailable, and its replay remains
  an explicit gate. The full combined native journey did not finish in the Frozen
  increment; the successful contained run does not imply that it did.
- `source-before-tests.json` and `source-after-tests.json` verify that reviewed
  production/test files did not change during the fresh run. Documentation and
  evidence are this audit's only edits. No native app or fixture was started, and
  the ordinary debug build from the preceding checkpoint remains untouched.

Next: complete split-anchor inheritance, then moderation, AI, translation,
cloud photos, consent-aware ingestion and final release acceptance. No deployment,
bulk migration, feature activation, commit or push was performed.
