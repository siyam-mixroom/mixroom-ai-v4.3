# PRO-11 cloud publication bundles — 2026-10-16

## Result

Cloud publication now packages the current readable discussion through the existing
snapshot/export boundary. The shared finite handoff helper captures an open editor's
view, or the retained account/member cache and canonical outbox for library work.
It performs no comments HTTP request, queue dispatch, repair or draft persistence.
Capture completes outside the project file lock, so a pending local comment write
can settle without deadlock. The immutable capture can outlive its editor; source
binding and account/session checks remain active.

Owner/Editor/automatic staging copies portable discussion into its immutable
snapshot. Legacy editor and library personal/team uploads pass the same capture
into the shared exporter. The existing exporter writes schema-1 discussion inside
`meta.json.projectComments`, keeps bundle version 2, and omits the root sidecar.
No exporter signature, backend endpoint, public wire/schema contract, dependency,
music fingerprint algorithm, prepared-audio policy or permission changed. Existing
clip identity normalization/audio packaging is reused. Comments alone do not trigger
music publication or bypass the existing unchanged-checkpoint optimization.

Before a canonical cache binding exists, an independently eligible local history
can supply the complete publication document. This publication-only opt-in leaves
explicit standalone export/copy guards unchanged. A closed project with incomplete
historical materialization does not publish a prefix. Unreadable/unsupported or
unreviewed recovery data produces an absent annotation payload and the existing
progress/notice affordance, preserving original files and canonical work while
music publication continues. Missing annotations never delete cloud discussion.
Empty editors/draft-only empty documents do not invent portable discussion.
Downloaded sidecars and other-account caches never replace canonical authority.
Private drafts, credentials and device metadata stay excluded.

Publication retries reuse their original checksummed bundle, including the captured
discussion, even if later local comments change. New Frozen member association,
version restoration and cache replacement remain subsequent lifecycle increments.
The earlier first-publication historical handoff remains independently responsible
for importing eligible local history after confirmed publication/association; a
portable bundle never grants import authority or seeds another canonical journal.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Complete affected client run | **1,272 passed**, 12 existing opt-in skips, zero failures, 54 suites | `client-command.json`, `client-summary.json`, `client.jsonl` |
| Focused publication/import/portability checkpoint | **166 passed** before final empty/recovery cases; all included in final full run | `focused.txt` |
| Actual DynamoDB Local comments/Owner/Editor/sharing | **160 passed** | `backend-command.json`, `backend-exit.json`, `backend.txt` |
| Complete native macOS journey | **Passed**, including 3 real publications/PUTs and 17 durable comment receipts | `native-command.json`, `native-exit.json`, `native.txt`, `native-fixture-final.json` |
| Both unchanged older-source readers | Passed with mixed-version music and current-discussion round trips | `older-readers.txt`, `older-readers/older-source-results.json` |
| Core helpers/tests/native analysis | Clean | `analysis.txt` |
| Large editor/library callers | 197 pre-existing diagnostics; zero changed-line findings | `analysis-callers-final.txt`, `analysis-callers-final-scope.json` |
| Documentation freshness | Passed | `docs-freshness.txt` |
| Ordinary macOS debug app | Rebuilt without test defines | `restore-debug-build-final.txt` |
| Source/scope/whitespace and fixture cleanup | Recorded separately | `implementation.patch`, `source-verification.json`, `final-verification.json` |

New checks cover personal/workspace/shared active capture, pending full history,
no incoming read/delivery, empty editors, unreviewed recovery, closed partial import,
untrusted sidecars, account changes, editor disposal after capture, immutable retry
bytes, malformed source annotation preservation, complete portable messages and
private-file exclusion. Manual and automatic Editor publication inspect the actual
uploaded metadata against a seeded canonical discussion while retaining an
untrusted working sidecar. Existing publication, family, legacy acknowledgement,
copy, cache, compatibility-audio and music persistence regressions remain included.

Native acceptance inspects the actual checksummed uploaded ZIPs through real local
initialize/PUT/complete/status handlers and DynamoDB Local. First publication carries
its complete local discussion despite a lost completion acknowledgement. A subsequent
save after reopening carries the canonical document, preserves the original local
annotation bytes and issues no incoming comment read. A third actual publication
succeeds while initial comment bootstrap is offline; offline authoring/restart/retry
then imports both local comments once. Reopen, both private composers and advancing
native playback pass. Backend music source rows remain unchanged after publication
baselines. The synthetic object-store fixture validates bytes/checksums, with HTTPS
checks unchanged in production and only synthetic test hosts mapped to loopback.

Current native captures were visually inspected; this increment changes no layout.
The source proof records a minor post-test-start style correction: two existing
notice callbacks gained braces around their `if` bodies to satisfy analysis. Their
conditions and calls are identical; every other production/test source matches the
full successful run. `post-test-start-style.patch` retains that exact difference.

Older readers are exact, unpatched production sources at
`34d9fd3d409128054f1d87e4d2ab00d7e965a917` (1.4.0+64) and
`6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` (1.3.10+61). They reject the old
root-sidecar layout, accept metadata bundles and preserve supported music edits.
These source checks use installed dependencies, not signed released binaries.
Physical-device and deployed multi-account release acceptance remains pending.

## Retained initial finding and boundaries

The first regression invocation caught the early comments-capture project read
preceding the existing safe missing-file error boundary. The guarded source read is
now shared by both preparation reads; the original error/privacy assertions remain
unchanged. `focused-initial.txt` retains the finding; the fixed focused and full runs
pass. No assertions or test timeouts were weakened.

No backend deployment, feature activation, bulk migration, commit or push. Cloud
comments remain default-off. Owner/Editor/Auto permissions and destination/conflict
selection are unchanged. New Frozen association and version/cache replacement,
moderation UI and AI/translation/profile/ingestion work remain open.
