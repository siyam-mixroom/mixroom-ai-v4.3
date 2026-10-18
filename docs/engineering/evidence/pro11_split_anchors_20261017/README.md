# PRO-11 — split-anchor inheritance, 2026-10-17

Comments now follow surviving audio/MIDI source points through clip splits,
including repeated splits, save/reopen and persisted Undo/Redo. Original anchors,
discussion identities and creation facts remain unchanged. New comments on split
children use distinct current identities, so extending one child over another's
source content cannot steal an inherited pin.

## Implementation

- One optional `commentSource` block in the existing music clip JSON: internal
  version 1, current anchor ID, audio-microsecond/MIDI-beat unit and ancestor
  source spans. Source spans partition inherited identities at each cut. Internal
  endpoints belong to the right child; the original end belongs to the final one.
  This is a flat per-child source mapping, without a graph or new sync service.
- Music clip IDs retain existing behavior: left keeps its ID, right receives a
  new one. Both comment identities rotate to distinguish newly posted points from
  inherited ones if trim extensions later overlap. Context `clipRef` matches the
  anchor, and bounded `facts.clip.clipId` records the actual music clip ID.
- Pins, draft pins, Locate and list locations use one resolver. A source point
  outside its retained trim or with ambiguous/deleted targets stays unavailable;
  it never attaches to the first clip by filename, name or array position.
- Existing clip serialization, loader and identity-preserving clip/row/persisted
  Undo restores carry the optional metadata. Cut uses existing presence/trim
  commands, preserving old/new left lineage and the right payload. MIDI trim
  history retains fractional endpoints. Posts themselves still do not enter the
  music Undo stack or mutate music.
- Ordinary paste/step/row duplication starts with independent identity. Source
  replacement retires the old lineage without claiming an exact source mapping;
  its existing Undo payload restores it. Optional metadata insertion order is
  excluded from the replacement's exact-state map-order comparison.
- Cut admits the right child before trimming the original. Rejected/no-op or
  throwing admission leaves the original alone; post-admission failure removes
  the new child. A failing left update rolls back both steps or surfaces the
  existing rollback-incomplete error. Paste actions retain the admitted child's
  payload in `finally` so the cut can recover it after a late failure.

No UI styling/assets, backend code, endpoints, permissions, portable comments
schema, bundle version or feature flags changed. Independent copies/bundles keep
source spans as music metadata while retaining existing independent discussion
IDs and private-data exclusions. Canonical cloud authority remains unchanged.
The incremental baseline and exact branch/head are in `source-before.json` and
`source-version.json`; `implementation.diff` isolates this work from inherited
dirty branch changes.

## Verification

The focused resolver and action suites exercise audio/MIDI points, exact internal
and final endpoints, move/trim/reverse/stretch, repeated cuts, newly posted child
anchors, source-tempo rescaling, JSON round trips, overlapping trim extensions,
duplicate independence, ambiguous data, fractional MIDI history and admission/
rollback failures. A connected read-only timeline case verifies the real pin
follows the right child. Two actual bundle export/import cases preserve both
inherited and new child anchors, independent discussion and source/private state.

- Full affected client run: **1,371 passed across 62 suites**, 12 existing opt-in
  skips, zero errors. `client-command.json`, `client-summary.json`, `client.jsonl`.
  This includes **21 added cases** plus serialization/Undo and V3 resource/sample
  replacement coverage, comments, sharing, publication, downloads/cache, bundle,
  copies and version restoration.
- The compatibility driver skipped by that command was then run through its
  actual host runner: both unchanged readers at `34d9fd3d` and `6a22d97d` passed
  root-sidecar rejection/control, metadata import, music edit/save/export and
  current-reader return checks. The new fixture includes `commentSource`.
  `older-readers/older-source-results.json` and phase logs retain exact source
  versions/hashes. The other 11 opt-in Worker/live-fixture journeys were not
  rerun; no backend source changed in this increment.
- Static analysis: zero errors and **no diagnostics on changed lines**. The large
  existing editor/timeline/model scope still reports 258 existing warnings/infos,
  so its analyzer exit is 2 rather than a clean whole-file result.
  `analysis-machine.log`, `analysis-summary.json`.
- `client-source.json`, `native-source.json` and `scope-checks.json` verify that
  production/test source remains unchanged after the accepted runs. Documentation
  was finalized afterward. The ordinary macOS debug build succeeded without test
  defines (`normal-build-summary.json`); no owned native-test app or loopback
  service remains running (`owned-native-apps.json`).
- File-model, application architecture, engine-boundary and testing docs were
  updated. Three broad AI-document watches are assessed in
  `documentation-applicability.json`, as allowed by the freshness checker, rather
  than adding unrelated planner/capability edits. The exact-scope check still
  exits 1 for those three watches (`docs-freshness-scope-final.log`); their
  applicability is recorded explicitly. The separate branch-head check passes
  with no committed changes, and does not substitute for reviewing this dirty
  increment's documentation.

### Real native acceptance

The final run passed with the real macOS editor and JUCE engine. It covers both
audio and built-in MIDI, comments posted before/after a split, move, repeated
boundary split, duplication, deletion/Undo, ordinary music autosave, two project
reopenings and persisted split Undo/Redo. Locate brings the moved pins into view
before asserting rendered markers. Four discussions and six final clips survive;
native transport advances from 2.2 to 3.059 seconds with 74 additional callbacks.
`native-command.json`, `native-summary.json`, `native.log`.

The journey uses the existing signed-out offline harness, a temporary library,
synthetic WAV and built-in instrument. All HTTP is rejected and remote telemetry
is disabled. Production semantic placement/cut/move/duplicate callbacks and the
existing editor evaluation Undo/Redo/delete bridge invoke the real editor paths;
split metadata and cloud associations are never assigned by the test. This is
current macOS acceptance, not physical iOS/Android or deployed-cloud execution.
No new UI design state was added and no screenshot capture is required by the run.

Two unsuccessful harness attempts are retained. The first disposed the widget
before the normal debounced music autosave; reopening correctly loaded the older
two-clip music state. The test now waits for the actual saved right-child metadata
before simulating restart. The second verified persistence/Undo but asserted a
14-second pin before scrolling that time into view. It now uses normal Locate
before asserting the pin. No production validation or location assertion was
relaxed. `native-attempt1.*`, `native-attempt2.*`. The initial connected timeline
fixture also omitted the required music digest; its failure is retained in
`timeline-focused.log`, and the complete final client run verifies the corrected
fixture.

## Compatibility and boundaries

New and pre-existing projects use the same optional metadata lazily when they are
next split; no recreation, resharing or bulk migration is required. Existing clips
without it retain their prior serialization and direct source-point behavior.
Splits performed before this metadata existed cannot be reconstructed safely by
guessing; a previously orphaned comment remains readable/unavailable unless an
exact original target is restored.

Older apps may ignore/drop the optional music field. Source-reader compatibility
is verified separately with the unchanged pre-comments and release-source readers;
their new-project fixture now includes it. That remains distinct from running
signed released binaries. Physical-device keyboards, deployed multi-account
journeys, the earlier unavailable pinned rollback archive and broader final-ticket
release gates remain tracked in the grand plan. This increment does not implement
moderation UI, AI, translation, cloud profile delivery or training ingestion.

Cloud comments stay default-off. No deployment, activation, migration, commit or
push is part of this increment.
