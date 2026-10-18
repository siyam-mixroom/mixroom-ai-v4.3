# Mobile comments follow-up — 2026-10-18

The reported short/high avatar pin was real. The earlier zero-shift check missed
the time-only timeline-anchor path, which supplied a 20 px stem. The shared
timeline now supplies normal row height for that path, with the avatar at the
bottom. Time, lane association, persisted anchors and cloud identity are unchanged.
No native platform, authorization, backend or file-format changes were needed.

## Fresh verification

- The actual timeline regression fails before the correction on Android, iOS and
  macOS (before (local artifact)); all three pass afterward
  (after (local artifact)). It also verifies clip movement, fixed timeline
  positions, vertical scrolling and usable replies in short projects.
- 947 affected checks pass (local artifact), four optional checks skipped.
  Exact 36-file scope (local artifact): comments/model/storage/controller,
  cloud reading/posting/import/replacement, portability/restoration, AI/cache,
  translation/privacy/l10n, timeline interactions, sharing/access controls,
  keyboard motion, popup material and Android navigation. This is an affected
  suite, not another complete whole-repository or live-provider run.
- 93 native iPhone simulator widget checks pass (local artifact), using
  iPhone 16 Pro / iOS 18.6 and the existing production-widget harness. Includes
  both composing candidates, localized/long text, edge/keyboard layouts,
  overlapping markers, dialogs, moderation, private AI, translation and consent.
  Input and metrics are injected by this harness. It is not a full DAW/audio,
  native iOS keyboard or physical-device acceptance result. The previously
  recorded full-editor simulator audio-startup gate remains separate.
- Analysis has zero errors and the same 66 warnings/notices before and after (local artifact).
  The pre-fix comparison uses an isolated temporary source tree with identical
  resolved dependencies. No unrelated analyzer cleanup was performed.

## Actual Android app

Samsung SM-S918N runs the ordinary application and production configuration in
the separate **Mixroom Comments Test** package. The differently signed release
app and all data remain installed and untouched. No repository package/signing
change is involved.

The row measurement (local artifact) checks the real row bounds
`y=575..875`, avatar center `y=838` (37 physical pixels from the bottom), and
white stem samples at both the upper and middle row. Selected/resting centers
differ by only half a physical pixel from raster rounding. See the
draft (local artifact), resting marker (local artifact),
open card (local artifact) and
80%-opaque frosted list (local artifact).

A second actual keyboard reply starts with composition `0..4` and one message,
then a single visible Send yields two messages and an empty composer:
before (local artifact), after (local artifact).
The project automatically became cloud-bound through normal publication; no
metadata or controller state was assigned by the probe. The native reply shows
Synced, resolution is blue (local artifact), and
reopening restores the composer (local artifact).

Normal exit/save, process restart and opening that same project restore its
cloud-bound root and reply: result (local artifact),
actual reopened discussion (local artifact),
workflow log (local artifact), restart log (local artifact).
The debug probe reads only counts/composition/binding state; entry, submission,
resolution and navigation use actual UI controls.

## Audit boundary

Reviewed shared phone/tablet/desktop comment placement, keyboard anchoring,
composer and surface switching, lifecycle draft flush/resume, Viewer dock,
permission-dependent actions, locale resources and private assistance lifetime.
Compared marker geometry with the saved updated Figma phone render. Existing
cloud/team/shared/offline and recovery checks pass in the affected suite; this
pass does not claim new physical offline/network, two-user, provider, signed older
binary or physical iOS acceptance. Prior live evidence remains recorded separately.

The earlier position-only evidence is explicitly superseded for full-row
geometry. QA accounts, test projects and discussion are retained. No deployment,
production flag change or synthetic-data deletion was performed.

The ordinary Mac build succeeds (local artifact) with `lib/main.dart` and is
running from this workspace with a kernel newer than the fix. The updated Android
test app remains installed and open. To recover disk space, only the duplicate
temporary APK and reproducible iOS build output were removed; installed apps,
source and project data were preserved. Documentation and whitespace checks pass.
