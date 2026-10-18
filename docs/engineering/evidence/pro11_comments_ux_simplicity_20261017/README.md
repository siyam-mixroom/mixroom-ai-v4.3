# Comments UX simplicity review — 2026-10-17

Reviewed the comments feature beyond its resting side panel. The guiding rule
is the Figma hierarchy plus the app's existing controls: keep frequent actions
visible, secondary choices in context menus, and detailed explanations in the
surface where the user needs them. This is not a redesign of unrelated app UI.

## Findings and scope

| Surface/workflow | Review |
| --- | --- |
| Comments toggle, tool and composer | Single existing toggle; Comment is last in the tool menu. Composer shows text, help and icon/count; Post appears with text. No new configuration step. |
| Pins, list and selected thread | Avatar/body/core actions stay visible. Details live in hover/opened-thread views. Reply and root composers retain separate drafts. |
| Filter menu | One concrete clarity correction: use the existing checked-menu style to show Unresolved, Resolved or All. No additional option, filter logic or report-action change. |
| Edit | One field, Cancel/Save. A failed save keeps text in place and gives an inline explanation. |
| Delete/moderation | Cancel/Delete; message deletion explicitly preserves replies, whole-thread deletion explicitly includes them. Choices remain permission-gated. |
| Profile preview | Photo/fallback, name, available username/access and Close. No editing or permission controls. |
| Help/recovery | Ordinary help has one Close action. Recovery, Retry and saved-edit review appear only when relevant. No healthy-sync paragraph in the resting list. |
| Report issue | Reuses the existing editor feedback composer; optional context/screenshot choices remain there, not in comment rows. No new reporting flow. |
| Private AI | Source/location and one response. Thinking has Cancel; successful editable advice has Use suggestion; preview has Apply/Cancel; completion offers Undo while valid. Viewer alternatives remain contextual. |
| AI stale/offline/error/cache states | One explanation and relevant retry/back actions; saved-output failures remain nonblocking. No shared chat post, automatic execution or extra setup. |
| Translation | Translate/Show original and preferences remain inside overflow. Language selection uses checks. Auto-translation is optional with an allowance confirmation; originals and cached/offline behavior are retained. |
| Training consent | Its existing off-by-default switch and detailed disclosure stay in Privacy settings, outside the normal commenting flow. No consent popup or analytics/debug setting added to comments. |

The two-line production change is in `project_comments_ui.dart`; the existing
phone/wide workflow additionally verifies the selected filter and captures both
states. Other reviewed production surfaces remain as they were. See the scoped
before/after diffs in this folder.

## Verification and visual evidence

**65 focused UI tests passed** (`widget-checks.log`): comments rows, profile and
edit/delete/help/report interactions, filters/draft preservation, private AI and
preview/Undo/cancellation/stale/error states, translation options/viewport bounds,
and consent settings. Includes narrow/large/localized text and wide layouts.

Fresh renders are in `widgets/`, including
phone selected filter (local artifact),
wide resolved filter (local artifact),
edit-save failure (local artifact),
whole-thread confirmation (local artifact),
profile preview (local artifact),
private preview (local artifact), and
translation confirmation (local artifact).
Representative states were visually inspected alongside the prior actual native
captures and retained Figma references. The broader screenshot inventory is test
output, not a claim of a new physical-device journey for each image.

The preceding [release review](../pro11_release_readiness_20261017/README.md)
contains the actual macOS offline/export/reopen/playback/moderation and live
provider/storage/two-user evidence. Those workflows are not rerun or relabeled
as new live acceptance for this small filter presentation change. Figma assets,
backend contracts, permissions, storage and unrelated editor UI remain unchanged.
Physical iPad/Android testing stays deferred as requested; this review does not
close the previously recorded device/signed-binary/extended-native-audit gates.

Final scoped analysis is clean, documentation freshness passes, and the ordinary
macOS debug build passes with `com.mixroom.mixroomapp`, `lib/main.dart` and no QA
or loopback defines (`final-checks.json`). No deployment or activation occurred.
