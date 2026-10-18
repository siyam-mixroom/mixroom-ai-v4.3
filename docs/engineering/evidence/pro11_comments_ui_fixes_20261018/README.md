# PRO-11 comments visual corrections — 2026-10-18

The subsequent [posted-comment sidebar correction](../pro11_comments_sidebar_fix_20261018/README.md)
removes an incorrect header-only presentation rule; use that follow-up for
current sidebar visibility behavior and fresh native Post/All verification.

The user's manual Mac test exposed defects missed by the earlier visual audit:
stretched pin circles, a closed thread retaining its enlarged marker, and
undersized comment text. Those defects are corrected in the comments UI. The
previous passing functional tests did not establish acceptable pin geometry.

## Changes and design comparison

- **Round pins at every lane height:** the existing Figma SVG is rendered at its
  original aspect ratio. Only the 2 px stem changes length. The avatar remains
  centered inside the original white circle/pointer. No replacement icon or
  backend/anchor format was introduced.
- **Predictable selection:** a closed thread uses its resting marker even when
  its selection identity is retained. Beginning another comment therefore does
  not shrink the previously closed marker. Drafts/open threads retain their
  selected appearance.
- **Readable comments:** bodies and reply inputs are 14 px, sidebar authors and
  headings are 14 px, and metadata/translation notices are 12 px. Compact card
  authors retain 12 px with two-line wrapping and a tooltip. The sidebar title
  grows for accessibility text rather than imposing a fixed height.
- Figma's simple action placement, original assets, count control, blue Comment
  composer, private AI workflow, menus, permissions and localization are retained.
  Translation remains in the existing action menu. No new permanent controls.

Fresh rendered/design-context inspection used desktop nodes `1018:79520` and
`1018:81510`, card `1018:81394`, resting pin `1018:81354` and sidebar children
`1018:83476`/`1018:83481` in the supplied updated Figma file. The original card
uses 10 px bodies, 12 px authors, a 352 px width and a 24 px radius. The user's
explicit readability request takes precedence over copying that 10 px body.
Resting/selected faces remain the design's 16/27.723 px sizes; their circles no
longer stretch with the timeline row.

Before/after pin comparison (local artifact) shows short, regular and
expanded heights in both resting and selected states. It uses enlarged crops
of actual widget renders; the artwork itself is unchanged.

## Verification

| Check | Result and boundary |
| --- | --- |
| New geometry/selection regressions | Ring pixel checks and closed-thread selection fail on the prior implementation. All three focused regressions pass after correction, including readable body/reply/sidebar sizes. Before (local artifact), after (local artifact). The earlier red run was stopped after a new test fixture waited on unpumped draft IO; that fixture was corrected without weakening the product assertions. |
| Affected host tests | **298 pass** on final source: comments UI, timeline gestures, translation, assistance/application, privacy and EN/KO/JA localization. Log (local artifact). |
| Full native macOS comments journey | **Pass** on final source: actual production-canvas row/below-row taps, unchanged existing resting face, posting/replies, settings/tools, cards/sidebar/actions/profile/edit, resize/drafts/Escape, reopen, bundle export/import and advancing JUCE playback. Log (local artifact). |
| Exact two-row native reproduction | Separately launched normal-binding editor with an empty first audio row and a second MIDI clip; native pointer/text input posts on both rows, places a lane-free draft below both, and opens the sidebar. Ring shapes and existing face size remain correct. Music digest remains unchanged. Details (local artifact), below rows (local artifact), sidebar (local artifact). |
| Visual review | **93 rendered states** reviewed through all eight sheets, with full-size inspection of representative cards, lists, long/localized text, dialogs and native screens. Inventory (local artifact). These include controlled widget fixtures, not 93 independent live account journeys. |
| Scoped analysis | No issues in both changed production widgets and both changed test harnesses. Log (local artifact). |
| Ordinary app restoration | Normal `lib/main.dart` macOS debug build succeeds, normal bundle ID restored, no QA/loopback/comments-activation defines. Build (local artifact), verification (local artifact). |

Native evidence: replies/card (local artifact),
sidebar (local artifact),
row draft (local artifact),
below-row draft (local artifact),
settings (local artifact).

Rendered-state review sheets:
1 (local artifact), 2 (local artifact), 3 (local artifact),
4 (local artifact), 5 (local artifact), 6 (local artifact),
7 (local artifact), 8 (local artifact).
Selected full-size widget images are in `widgets/`. The inventory records all
render names/hashes and identifies which full-size images are retained here;
remaining raw renders are in `/private/tmp/pro11-comments-ui-fix-20261018/`.
The separate native render inventory (local artifact) records all
15 native captures, with five retained at full size.

## Boundaries

Production changes are limited to the two comments presentation widgets.
Persistence, music, sharing, cloud authorization, providers and public formats
are unchanged. No new localized strings are introduced. No deployment or cloud
flag activation was performed. Existing synthetic QA accounts/data are retained.
This pass uses local/signed-out native fixtures and controlled widget services;
earlier live two-user/provider/storage evidence remains separate.

The user's open ordinary app/project is left untouched. The rebuilt normal app
must be reopened to load these fixes. Native QA uses a separate bundle identity
and private project directory. Xcode requires ordinary system-cache access;
the sandbox-only final attempt failed during Swift dependency resolution before
running a test, then the same test passed with normal cache access. Physical
mobile and full iOS audio-startup gates remain as recorded previously.
