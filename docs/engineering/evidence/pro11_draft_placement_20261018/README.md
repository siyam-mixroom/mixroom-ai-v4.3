# Draft placement follow-up — 2026-10-18

An abandoned empty preview retained its anchor, causing later typing to reuse
the old location. Empty and whitespace-only placements now clear on dismissal.
Root focus loss, timeline/ruler/scrollbar navigation, closing the software keyboard
and opening another comments surface hide unposted previews. Authored drafts keep
their text/context privately; reopening keeps their pins hidden until resumed.
Old saved empty placements are ignored. Draft preview pins no longer intercept
timeline gestures; posted pin interaction is unchanged.

No comments schema, cloud operation, backend, profile, localization or visual
redesign is involved. Empty draft context is omitted from private persistence;
posted discussion, retry journals and reply composers retain their behavior.

- Four original reproductions fail (local artifact), then pass (local artifact).
- Actual timeline navigation through the draft marker passes on Android, iOS
  and macOS platform variants (local artifact).
- 598 affected checks pass (local artifact): controller, comments UI,
  cloud posting/import, timeline and sharing/publication regressions. Includes
  personal/shared/workspace empty drafts, legacy saved placements and written
  draft restoration. These are not 598 new or native test scenarios.
- Scoped analysis (local artifact), docs freshness (local artifact) and whitespace
  checks pass.
- The physical Samsung runs the corrected ordinary app in the existing separate
  test package. Actual controls/keyboard place an empty pin, pan, resume at the
  new time, close the keyboard and preserve an authored draft through navigation.
  The native result (local artifact) passes. The fresh placement (local artifact)
  matches the editor clock at 2,392,000 μs; after later navigation the
  written draft (local artifact) keeps that target while the clock
  advances to 3,779,000 μs. The preview is hidden in both the
  keyboard-dismissed state (local artifact) and
  written-away state (local artifact).
- Initial (local artifact) and final (local artifact) discussion counts
  remain one thread/two messages. Only the temporary test text was cleared through
  the actual input; no comment was posted, deleted or edited by this check.

The debug probe reads only counts, composition and time/visibility fields; it
does not inject code or mutate state. Its initial getter/map inspection error
was corrected before the passing native sequence. No forwarding remains.

Both fresh builds (local artifact) are running: normal Mac application,
and **Mixroom Comments Test** on Android. Existing app data and retained synthetic
QA projects remain intact. The existing Mac Viewer project was reopened and its
empty composer dismissed through normal controls. Physical iOS acceptance was
not rerun; shared code and platform variants cover this increment's iOS behavior.

## Selected row follow-up

The bottom composer and desktop C shortcut passed no lane; timeline Enter also
passed no row. They now capture the current selected row, using its stable ID in
both the timeline anchor and creation context. Selecting another row dismisses
an empty placement even while input retains focus. Written drafts retain their
original target. Explicit clip and below-track placement behavior is unchanged.

- The isolated native Mac regression (local artifact) passes actual composer
  typing, empty row changes, written target preservation, and Enter/C placement.
  Its [second-row preview](native-draft-second-row.png) is captured in the editor.
- 599 affected tests pass (local artifact), including a Viewer
  keyboard-placement regression. The first run (local artifact) found a
  platform-override cleanup error in that new test; the standard platform-variant
  setup corrected it without another production change.
- Final analysis (local artifact) has no errors/warnings; four existing
  informational findings remain in the timeline test file. Docs checks (local artifact)
  and whitespace checks pass.
- The physical Samsung [preview](phone-draft-second-row.png) spans Track 2 and
  places its avatar at the bottom. The keyboard subsequently closed, and the
  read-only probe (local artifact) confirms its empty
  anchor/preview cleared. The longer typed row-switch sequence was not completed
  on the phone: an accessibility idle timeout and later keyboard closure stopped
  input. Those cases passed in the native Mac and host tests.
- A separate two-row QA project, **Untitled Project #5**, was created through the
  ordinary New Project/Add Row/settings UI. No comment was posted, and the
  existing authored draft in project #4 was left intact. Synthetic QA data is
  retained as requested.

Both ordinary apps were rebuilt and launched. Artifact verification (local artifact)
confirms version 1.4.0+67 and that both artifacts follow all changed production
sources. Mac uses `lib/main.dart` without fixture overrides; Android retains the
separate Comments Test identity and original app data. No backend change or
deployment was needed for this fix.
