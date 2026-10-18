# PRO-11 comments packaging review — 2026-10-16

The implemented packaging increment is sound after two small import-recovery
fixes. No additional blocking issue was found in the reviewed scope. This is a
review of the [packaging checkpoint](../pro11_bundle_compat_20261016/README.md),
not acceptance of the complete comments ticket.

## Confirmed defects and corrections

1. An embedded number such as `1e999` or `-1e999` decodes to infinity and causes
   `jsonEncode` to throw `JsonUnsupportedObjectError`. That error previously
   aborted music import. The metadata worker now converts this failure into the
   existing recoverable annotation error, retaining the original metadata bytes.
   Both regressions failed before the fix: output (local artifact).
2. Excessively nested annotations can exhaust the model decoder's stack. This
   also aborted music import, for both metadata and earlier root sidecars.
   Import now preserves the unreadable document through the existing recovery
   path. The metadata worker normalizes stack exhaustion as well. Both import
   regressions failed before the fix: output (local artifact). The earlier
   probe (local artifact) identifies the recursive model decoder. No arbitrary
   schema depth limit or general error suppression was added.

A separate regression verifies destination filesystem failures still propagate
and do not change music. The recovery handling remains at the annotation import
boundary. A later comment load may report unreadable input; it must not silently
replace it with an empty discussion. Platform stack sizes differ, so the nested
cases assert successful music import and retained annotation data, rather than a
particular decoder failure threshold.

## Final verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions, 51 suites | 1,139 passed; 12 opt-in cases skipped | command (local artifact), summary (local artifact), output (local artifact) |
| Comments portability cases | All 27 passed, including five added review cases | focused output (local artifact) |
| Unchanged pre-comments source reader | Passed old-layout rejection, metadata import, intentional music edit/save/export | output (local artifact) |
| Unchanged release-source reader | Passed the same contract for new and legacy projects | output (local artifact) |
| Current producer and round-trip reader | Both passed | producer (local artifact), return reader (local artifact) |
| Current native macOS/JUCE local journey | Passed post/reply/resolve/reopen, export/import/reopen and playback | command (local artifact), output (local artifact), capture (local artifact) |
| Scoped Dart analysis | No issues | output (local artifact) |
| Documentation freshness | Passed | output (local artifact) |

The native playback check admitted one clip and advanced transport from 2.2 to
3.059138 seconds, with 74 additional audio callbacks. The actual imported-project
capture was inspected. The ordinary debug app is restored without test defines;
cloud comments remain default-off. No deployment or activation occurred.

The broad run covers comments, bundles, persistence, copies, timeline, cloud
cache, sharing, Owner/Editor publication and Auto scheduling. Eleven opt-in live
publication/download cases were not repeated. The twelfth skip is the bundle
compatibility driver, exercised separately above. Both older readers are
unmodified production sources at the exact revisions in
provenance (local artifact): `34d9fd3d409128054f1d87e4d2ab00d7e965a917`
(1.4.0+64) and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` (1.3.10+61).
Installed dependencies are reused. These are source-reader checks, not execution
of signed released binaries.

## Scope and remaining work

The incremental diff (local artifact) changes one production helper, its tests and
three engineering documents. Of 153 checkpoint source/document files, 148 are
unchanged: scope and hashes (local artifact). The shared exporter, UI/editor,
timeline, cloud queues, backend production/API/IAM, settings and dependencies are
unchanged by this review. The metadata representation, root-sidecar precedence,
archive safeguards, verified cloud authority, independent local import IDs,
private-data exclusion and in-place destination retention remain intact.

The preceding checkpoint's 128 real-SDK/DynamoDB tests, including legacy personal
and workspace write retention and shared-write restrictions, remain applicable;
they were not rerun because this review changes no backend code or upload path.
Its two cloud-native journeys also remain recorded there. This review adds a
fresh local native journey against the final import code. No local test service
was started for this review.

The ticket still needs cloud resolve/reopen, cloud editing/deletion, historical
import and complete cloud discussion materialization, AI assistance, translation,
profile integration, capture/ingestion and final device acceptance. The next
contained step remains cloud resolve/reopen through the existing queue. Released
binary, physical iPhone/iPad and deployed multi-account/two-device compatibility
remain release gates. An older app's detached standalone export may omit comments
it cannot understand, as agreed; original files and canonical discussion remain
preserved.
