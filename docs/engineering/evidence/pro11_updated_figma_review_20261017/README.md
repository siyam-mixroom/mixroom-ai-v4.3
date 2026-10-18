# Updated comments Figma review — 2026-10-17

Reviewed all three supplied boards and visually inspected 21 relevant screen
renders: nine mobile, eight tablet and four desktop. This is a comparison pass;
no app implementation, backend, deployment setting or user data was changed.

- Side-by-side comparisons and all 21 design screens (local artifact)
- Screen IDs and original render dimensions (local artifact)
- [Mobile board](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-2183)
- [Tablet board](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-29608)
- [Desktop board](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-99958)

The section responses contain sparse metadata. Individual screens were therefore
rendered at full readable resolution; the composer, thread and panel also received
individual design-context inspection. The tablet overview export timed out, but
all eight relevant individual tablet screens downloaded and were inspected.
Temporary asset URLs are excluded from this report and its inventory.

## Exhaustive inventory recheck

The follow-up read-only Plugin API audit inventoried **142 screen frames** across
the supplied boards: 70 mobile, 44 tablet and 28 desktop. It handles rotated
frames and nested membership, and separately checks standalone comment text,
pin-sized geometry and image-only references outside those frames.

The 21 comment-focused captures cover the identified settings, pin, tool,
keyboard-open, thread and list states. Eight additional candidates/references
were rendered and visually checked: four sharing/access dialogs whose profile
circles resemble comment markers, the loose account panel, a bitmap library
reference, the general mobile editor and the populated desktop default with its
inactive Comment tool. These add no distinct comment interaction. The one loose
bitmap is a project-library reference, not an omitted comments screen. No comment
text or pin-sized circles were found outside the inventoried screen frames.

This is a structural audit of all 142 frames and a visual review of the 21
comment-focused screens plus eight candidates/references; it does not claim all
unrelated account/export/editor screens received individual visual acceptance.
The full source inventory and checks are in
`exhaustive-inventory-check.json` (local artifact), with extra
renders in `audit-extras/` (local artifact). The existing design findings stand;
no app or backend change was made during this recheck.

## The three written adjustments

| Requirement | Updated Figma | Current implementation | Required alignment |
| --- | --- | --- | --- |
| Comment icon plus count instead of All | The composer uses an icon-only control; a numeric count is not shown in the reviewed comment states. | `ProjectCommentComposer` still renders the text `All`, with no count. | Add a speech-bubble/count control. Derive the count from the discussion and visibility rules used by the list; do not count private drafts or deleted placeholders. Keep All Comments as an accessible name. |
| Distinct comment-mode bar color | Comment states use a more saturated blue treatment, visibly different from the normal AI composer. | There is already a separate comments composer, but it uses the earlier blue-to-light-gray gradient. | Update only the comments treatment. The inspected desktop composer uses `rgba(0,130,255,0.15)` to `rgba(0,130,255,0.5)`; current code uses `0x80195EA0` to `0x80F4F4F4`. Retain existing responsive placement, draft and keyboard behavior. |
| Delete icon on each comment | Phone All Comments has a header trash icon. Individual rows mostly show Locate, waveform/AI and circled Resolve; thread cards show waveform and Resolve. A trash action is not consistently present on individual messages. | Single-message deletion exists behind the overflow menu. The phone header also has Delete selected comment. | Expose a trash/eraser action on each permitted root/reply. Reuse the current message-specific permission check and confirmation. Keep Resolve, Edit, Delete thread and Report issue distinct; add no bulk-delete meaning. |

The boss's written adjustments remain authoritative where the drawings do not yet
show them. They are not all already implemented by either the updated screens or
the branch.

## Existing matches and additional differences

- Comments remains the first settings row. The existing toggle controls local
  presentation; the new review does not change account/cloud permissions.
- Comment is the final tool after Select, Stretch, Paint, Cut and Delete. The
  speech bubble, circular avatar pins, stems and selected treatment follow the
  same design family. Some desktop drawings expose all tools inline; the existing
  editor selector and surrounding shell are separate from the requested comments
  adjustments.
- The light thread uses the same 352 px nominal width, approximately 28 px avatar,
  12 px author text, 10 px body text and 42 px gray rounded reply input. The phone
  list overlay and landscape right-panel placement already follow the design.
  Additional replies, translations, sync states and accessibility text legitimately
  increase height; they must remain readable.
- **Desktop list and thread coexistence differs.** Node `1018:81510` shows a thread
  bubble and populated All Comments side panel together. Current
  `ProjectCommentsTimelineOverlay` renders the card only for `CommentSurface.thread`,
  while the editor populates the list only for `CommentSurface.list`. Opening a
  thread currently leaves a header-only side panel. Align this interaction in a
  separate, focused UI-state change while retaining selected thread and both drafts.
- **Author headers differ.** Figma shows `Name | Senior Producer` or a similar
  title; current rows show `Name | time · sync state`. Hydrated access labels
  already exist in the profile preview. If included inline, use verified labels
  or historical attribution, never the design's fictional job titles. Preserve
  timestamps and pending/offline feedback.
- The waveform/Mixroom action is present in the integrated app. The fresh widget
  fixtures intentionally omit its callback, so their missing waveform is a fixture
  boundary, not a production regression.

Several settings/pin reference screens retain Type/Usage even with Comments shown
as enabled. Keep the user's existing explicit rule: enabling Comments replaces
the main AI input regardless of the selected editing tool. Do not infer new
permissions or remove commenting from Viewers from those partial reference states.
The listen-only mobile reference's Request Edit control continues to use PRO-117's
existing access workflow.

## Evidence and next implementation scope

The existing `test/project_comments_ui_test.dart` was rerun against current source:
**14 tests passed**; fresh renders are in `current-widgets/` and the log is
`current-ui-check.log`. They cover composers, thread/list, localization, large text,
editing/deletion and moderation menus. These are component fixtures, not new native
or physical-device acceptance. Integrated captures are linked from the preceding
successful native and live runs; failed diagnostic captures are excluded from the
comparison page.

Start with the three explicit adjustments in the shared comment widgets. Follow
with the desktop list/thread interaction and author-header alignment. Preserve
existing backend contracts, permissions, private assistance/translation, music
controls, drafts and queues. No backend or synchronization change is indicated by
these design findings. This review does not claim the newly identified differences
have already been fixed.
