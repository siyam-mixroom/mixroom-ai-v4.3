# PRO-11 final macOS audit — 2026-10-17

This closes the extended native resize/keyboard audit requested after the
[release review](../pro11_release_readiness_20261017/README.md) and
[simplicity review](../pro11_comments_ux_simplicity_20261017/README.md).
Physical iPad/Android testing is deferred to the user's devices. No deployment,
backend activation, application redesign or storage/permission change belongs to
this pass.

## Native results

- `native-resize.log`: clean passing extended solo/offline journey. Covers actual
  editor widgets and JUCE, comment/reply creation, separate drafts, list plus
  anchored thread, Locate, X/Escape, count toggle, tool-menu Escape, profile,
  edit/cancel, comments/AI draft retention, moved-clip context, resolve/reopen,
  save/reopen, portable export/import and byte-identical audio. Playback advances
  to 3.0127 seconds with 70 new callbacks. Captures: `native-resize/`.
- `native-cloud.log`: clean passing full cloud journey. Shared Viewer read/write,
  resolve/reopen, edit/deletion and retained replies, offline/restart/lost receipt,
  historical import, real publication/recovered completion, publication while
  open, offline first-publication recovery, checksum-validated production
  downloader/cache replacement, version restoration and Frozen member integration.
  Each lifecycle journey verifies discussion/draft retention, exactly-once retry
  and playback. Captures: `native-cloud/`.
- `native-ai.log`: clean passing 47-second assistance/completion journey. Covers
  waveform source targeting, private saved answers, offline reopen without new
  generation, explicit stale regeneration, cancellation/Back/Escape, V3 preview,
  confirmed Apply, compound Undo/Redo, partial-action rollback and held-execution
  opening settlement. Manual/override/opt-in automatic translation, original
  text, offline cache/error behavior, hydrated read-only photo preview and
  consented capture pass. Fourteen events arrive at the actual capture handler
  with zero failures and matching Apply/Undo identifiers. Native playback advances
  to 3.0127 seconds. Captures: `native-ai/`; bounded counters: `fixture-summary.json`.

The resize suite changes the rendered surface from 1387×969 to 1728×1117 and back.
These dimensions are not claimed as AppKit window drags; the separate interactive
native audit records real window dimensions and keyboard events.

## Actual AppKit window and keyboard audit

The standalone fixture runs the real editor with ordinary
`WidgetsFlutterBinding`, separate QA preferences and an isolated existing
project. Two historical fixture threads and initial comments visibility were
prepared before opening it. Settings/tool activation and new-project creation
are covered separately by the passing native integration suite. The existing
settings popup is not exposed to this automation tool's accessibility tree;
that limitation is not treated as a successful external toggle click.

Actual native zoom and edge dragging exercise **1360×788 → 1512×949 →
1182×720 → 1180×720**; attempts to shrink farther respect the minimum. The
corrected build repeats the 1512×949/1180×720 cycle. See
`interactive-window-samples.json` and `interactive-*.png`.

The simple list, count, anchored conversation, Korean fixture text and private
reply remain readable at minimum size, without clipping the new controls or
the existing master meter. Native typing/Return, explicit Post, Tab, Escape,
list/thread reopening, delete confirmation/Cancel, author preview, retained
drafts and cold process reopening are checked. The existing music sections and
engine state digest remain unchanged. Actual transport playback advances past
10.26 seconds with new realtime callbacks after reopening.

One real accessibility defect was reproduced: the avatar's outer button
excluded its visual child's semantics but did not expose the tap action.
`avatar-before.log` fails against the original source. The correction delegates
both pointer and accessibility activation to the same existing callback,
preserving custom pin actions and the read-only preview. The native app now
opens that preview through accessibility, and Escape returns to comments.
`final-widget-checks.log` has **67 passing affected UI checks**, including
native-semantics dispatch, custom callback coverage, Command-Return root posting
and Control-Return reply posting with real Flutter modifier key-down/up events.
The shortcut also has an isolated pass in `keyboard-shortcuts.log`. Scoped
analysis is clean. The full native journeys above precede only this callback-exposure fix;
the focused UI/native preview and rebuild checks cover the final correction.

**Physical keyboard boundary:** this native automation sends held
`super+Return` as Enter with `meta=false` to Flutter, so it cannot independently
prove the hardware Command shortcut. It also does not reliably inject Korean
IME/clipboard text into Flutter. Those attempts are not counted as passing
hardware/IME acceptance. See `native-key-diagnostic.json`; proper modifier
handling and Korean persistence are covered by the Flutter/native suites.
Physical Command shortcuts and Korean IME/paste belong in the user's manual
macOS check. No application shortcut workaround was added for injected events.

## Harness corrections and fixture boundaries

The extended resize suite uses Flutter's documented `benchmarkLive` policy,
which respects native engine frames and avoids waiting for artificial pumped
frames during AppKit focus/resize. Its steps log progress and retain bounded
failure diagnostics. The assistance suite uses the same policy, waits for
closure explicitly, renders its deliberate dispose/reopen boundary and opens
translation through the current overflow menu. No production workaround was
introduced for test-frame behavior.

Diagnostic runs are retained and **not counted as passing acceptance**:
`native-resize-accessibility-inspection.log` completed its workflow but failed
teardown because external accessibility inspection enabled semantics mid-test;
the background/artificial-frame runs were incomplete. The assistance diagnostic
logs record artificial-frame assumptions, a synthetic shrink/restore boundary
skipped without an intervening native frame, an inherited deliberate provider
failure mode, an incomplete `onlyPumps` run, and a menu lookup before its first
frame. One compilation ran out of local disk space; only completed QA compiler
outputs were cleared. A completion attempt explicitly disabled telemetry and
therefore correctly produced no consented capture events; the harness now rejects
that configuration up front. Native UI automation runs separately from Flutter's
test binding to avoid changing its semantics baseline.

All fresh native runs use a separate QA bundle identifier, isolated projects and
preferences, the actual application widgets and real JUCE. The cloud fixture
uses production Python handlers and DynamoDB Local, synthetic authentication
and fixture object storage. The assistance fixture uses production handlers,
accounting and deterministic OpenAI responses; profile/capture delivery uses
the production handler with conditional in-memory storage. These are not new
live AWS/OpenAI/two-user checks. Those real-service checks, older-source
compatibility results and exact source versions remain recorded in the linked
release review. Actual signed older binaries remain a separate release gate.

The first standalone debug-driver launch also hit disk pressure while writing
its incremental kernel/extracting the isolated sample pack; its diagnostic log
is retained. The fixture blocks optional external Spleeter model prewarm. That
unawaited prewarm call is unchanged from `34d9fd3d`; it is not a comments change.
Subsequent compiled-app launches, isolated project load and playback work offline.

## Final handoff

The ordinary macOS debug rebuild passes with **`com.mixroom.mixroomapp`**, target
**`lib/main.dart`** and no QA, loopback or explicit cloud-comments-enable defines.
`final-state.json` records the checked build. All owned native apps and local
handler/DynamoDB processes are stopped; temporary DynamoDB tables are gone.
`local-fixture-cleanup.json` records this cleanup. Live synthetic accounts and
project data are retained as requested. Only verified completed PRO-11 compiler
caches were removed for disk space; source, projects and evidence were retained.

`source-changes.json` identifies the four changed source/test files relative to
this pass's 1,145-file snapshot: one avatar callback-exposure correction, its UI
regressions and two native harness updates. Backend/native/assets/other editor
source is unchanged by this pass. Cloud comments remain default-off and no
deployment occurred.

Scoped analysis, added-line whitespace checks and documentation freshness against
the complete dirty/untracked branch file list pass (`scoped-analysis.log`,
`whitespace-check.json`, `docs-freshness.log`). The ordinary rebuild compiles the
final application source after the avatar correction.

The macOS code/automated-native pass is ready for the user's manual review before
PR. Prioritize physical Command-Return/IME/paste and normal device input in that
review. Physical iPad/Android and signed older binaries remain separate release
gates; the previous live-service/older-source evidence is not relabeled as a new
physical-device run here.
