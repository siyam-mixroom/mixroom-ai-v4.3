# Comments UX review and manual follow-up — 2026-10-18

The normal macOS build was launched for the user. Review and regression tests ran
headlessly so they did not manipulate the user's open project or steal focus.

## Corrected findings

- **Remaining header gap and oversized actions:** compact cards no longer reserve
  empty space below the author for taller actions. Normal paragraph leading and
  the existing 14 px body text are retained, with an explicit 2 px layout gap
  between author and message. A tighter intermediate render was rejected by the
  user as cramped; it is not the final layout.
  Waveform is approximately 20.7×13 px, resolve 16 px, menu 16 px and close 14 px;
  trash retains its aspect ratio near 16 px. Action slots remain separate from
  drawn glyph sizes. Blue resolved state and the visible blue send arrow remain.
  Before/current fixture comparison (local artifact).
- **Posted reply hidden in a long thread:** confirmed that persistence succeeded
  but the newly posted reply stayed below the viewport. Successful reply posting
  now reveals the end of that same discussion, with bounded layout passes for
  variable-height lazy rows. Failure, closure, a replaced controller or another
  selected discussion cannot redirect this scrolling. No incoming synchronization
  or comment-delivery change. Reproduction (local artifact),
  visible posted reply (local artifact).
- **Another discussion inherits scroll position:** confirmed a 350 px offset was
  carried from one long thread to another. The message list now starts a separate
  scroll position for each selected controller/thread; composers retain their
  existing independent persistence. Reproduction (local artifact),
  chosen root after switching (local artifact).

The first reproduction of switching matched both message and input scrollables;
the corrected reproduction targets the message list and fails on the actual
350 px product offset. No test tolerance was relaxed to make the fixes pass.

## Review coverage and results

Fresh Figma desktop `1018:81510` and high-fidelity children `1018:83360` and
`1018:83476` were inspected visually. Existing comment assets and overall panel
arrangement are retained. The user's newer compactness/readability directions
override the drawing's original tiny body type and earlier resolve enlargement.

Reviewed all 98 initial renders through contact sheets and inspected relevant
cards/dialogs at full size. Final output includes 100 renders, adding the two long
discussion cases (inventory (local artifact)). These cover pins, cards,
sidebar/filter/empty/combined surfaces, private drafts, edit/delete/moderation,
profiles, help/report, translation settings/results/confirmation, private AI
loading/errors/cache/preview/Undo, consent UI and localized/large-text layouts.
They are component fixtures, not 100 live account or native device journeys.

- **203 tests passed** across UI, translation, assistance, privacy, controller and
  cloud posting suites (log (local artifact)). Includes shared Owner/Editor/Viewer
  profile/permission fixtures, team/personal/offline reply queues, delayed saves,
  account changes and separate composers. The two long-thread checks fail before
  their production fixes and pass afterward.
- Following the final text-spacing correction, all **89 UI checks passed again**
  (final UI log (local artifact)). The final correction changes typography only;
  the 114 controller/cloud-post checks above retain the same logic. Repeated runs
  are not added to the distinct-check count.
- Focused analysis reports **no issues** (log (local artifact)); whitespace
  and documentation checks pass.
- Normal macOS debug build succeeds with `lib/main.dart`, ordinary bundle ID and
  no QA/loopback defines (verification (local artifact)).

This increment changes only the shared comments UI and its tests/documentation.
No backend, music, cloud authorization, bundle/schema, deployment or user-data
changes. The preceding native macOS journey remains earlier evidence; it was not
rerun over the user's active manual session. Actual physical mobile acceptance
remains separate. The running ordinary app must restart to load the latest build.
