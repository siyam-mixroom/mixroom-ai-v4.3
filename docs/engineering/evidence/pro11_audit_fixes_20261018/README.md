# PRO-11 audit fixes — 2026-10-18

Branch: `pro-11-project-comments`, based at `34d9fd3d409128054f1d87e4d2ab00d7e965a917`.
This verifies the current working implementation, including its existing uncommitted
feature work. The four functional findings from the independent audit are fixed.

| Finding | Root cause and correction |
| --- | --- |
| Protected legacy clips lost comment targets | Protected openings skipped deterministic normalization. Missing IDs then used wall-clock values and duplicates remained ambiguous. All openings now normalize in memory; cloud derivation uses the actual cloud member, canonical JSON and encoding-neutral audio filenames. Valid saved IDs remain unchanged. Protected project bytes are not written. Export/copy/restore use the same namespace. |
| First publication could change a legacy local target | Freeze local missing/duplicate IDs before the first music snapshot in Prepare, library upload and editor upload. This preserves comments arriving during upload. Use the existing guarded file lock/atomic write. Already-current prepared audio uses the existing metadata rebase; stale audio remains stale. Bound/managed sources are excluded. |
| Copied unavailable history blocked the whole handoff | The preparer rejected any `locationUnavailable` marker, including tombstones. Preserve it as an optional strict boolean in owner-only historical import. Original anchors/context, replies and redacted tombstones survive. It does not grant access or make a missing location actionable. IDs, versions and authorization rules retain their existing contracts. |
| Comment-mode keys mutated music | Timeline Paste/step duplicate and global editing/recording/MIDI dispatch lacked a Comment-mode boundary. Block those keyboard mutations while preserving text-field editing, comment submission, safe navigation/playback and ordinary Select-mode behavior. |
| Phone outside taps reached the timeline | The phone list had no consuming dismissal region. A transparent region now dismisses the list before the underlying timeline receives a tap; top navigation, composer and transport remain available. Draft text and anchor remain unchanged. |

## Verification

| Check | Result |
| --- | --- |
| Final full client suite, concurrency 2 | **3,862 passed, 25 intentional opt-in skips, 0 failures**. Summary (local artifact). |
| Affected publication/import/cache/portability suites | **220 passed**. Summary (local artifact). Included local first upload, comments arriving during upload, current/stale prepared audio, Owner/Editor publication, missing-source errors, recovery and family preparation. |
| Backend comment units / infrastructure | **34 / 10 passed**. Units (local artifact), infrastructure (local artifact). |
| Actual authenticated handler + DynamoDB Local transactions | **131 passed**. Log (local artifact). New coverage includes unavailable history, mixed valid roots, replies, resolution, tombstones, replay, Viewer access and unchanged source records. |
| Two live QA users, shared and workspace projects | Passed owner import, collaborator reads, import denial, original context preservation, redacted tombstones, idempotent replay and unchanged music revision. Results (local artifact). |
| Real macOS local editor | Passed Comment keyboard isolation, draft preservation, posting/replies, normal save/reopen, bundle import and advancing JUCE playback. Log (local artifact). |
| Real macOS protected legacy opening | Passed missing-ID loading, stable target/geometry over reopen, reopen-only refresh, cached reads after HTTP failure, account switching and byte-identical protected project JSON. Log (local artifact). |
| Phone layout in real macOS editor | Passed first outside dismissal, retained anchor/composer, settings/tool workflows, save/reopen, export/import and playback. Log (local artifact). This uses the existing phone-layout platform override, not physical iOS/Android execution. |
| Real two-user macOS app | Passed normal Owner/Viewer toggle, post/read/reply, production gateway download, offline post/reopen, explicit retry without duplicates, Owner reopen and playback. Log (local artifact). |
| Unmodified older-source readers | `34d9fd3d409128054f1d87e4d2ab00d7e965a917` and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` accepted metadata-based new/existing bundles, edited/saved/re-exported music and completed updated-reader round trips. Exact versions/results (local artifact). |
| Analysis / documentation / whitespace | Zero scoped analysis errors; existing diagnostics retained. Updated native harness analysis has no issues. Complete-branch documentation freshness and whitespace checks pass. Analysis (local artifact), docs (local artifact). |

One heavily parallel intermediate full run had three asynchronous settlement
failures in unchanged sharing-UI/outbox tests. Both complete unchanged suites
passed all **241** checks when run alone; the final complete suite above also
passes. No assertion or timeout was weakened. Unchanged-suite rerun (local artifact).

Native harness corrections keep fixture boundaries honest: the protected read-only
milestone explicitly disables mutation methods and uses a fresh exported backend
snapshot; compact menus may still offer read-only translation/reporting. The phone
journey explicitly closes the ordinary AI surface before reopening settings.
The retained live discussion has many rows, so the live harness scrolls to the
posted thread through the actual list instead of assuming it is already built.

## Deployment and compatibility

Deployed one changed module, `common/project_comments_contract.py`, using an
exact copy of the current deployed package. Every other archive entry remained
byte-identical. The reviewed CloudFormation change set changed only comments
function code and its dynamic API reference; no table, IAM, music route or
production parameter changed. Stack status is `UPDATE_COMPLETE`, the function
is active, and comments remain **enabled**. Preflight (local artifact),
deployed state (local artifact).

Bundle version 2 and portable comments schema 1 remain unchanged. Old music
requests remain supported. The existing detached older-app export allowance
still applies: an older standalone re-export may omit comments it cannot read;
original files and canonical cloud discussion are preserved.

The ordinary macOS debug build is restored: `com.mixroom.mixroomapp`, target
`lib/main.dart`, no QA/loopback/comments override defines, normal comments default
enabled. Build verification (local artifact). Task-owned native
QA processes and DynamoDB Local were stopped. Synthetic cloud QA users, team,
projects and data were retained. Cleanup (local artifact).

## Visual review and remaining release gates

Fresh native captures were inspected against the retained Figma screens. The
current [phone list](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-23384)
was fetched again; backing rectangle `956:23903` specifies the existing 356×488,
30-radius, 60%-opacity light surface. That styling is retained. The large Add Row
control in the one-track phone fixture can be seen through the translucent panel;
unrelated editor layout/material redesign is outside these functional fixes.

- macOS Comment mode (local artifact)
- Protected legacy cached discussion (local artifact)
- Phone list (local artifact) → after outside dismissal (local artifact)
- Live Viewer reply (local artifact)

Physical iPad/Android acceptance and actual signed older-client binaries remain
release gates. The older-reader checks execute exact source with installed test
dependencies. This increment does not claim physical-device or signed-binary
coverage, or automatic repair of previously unresolvable historical locations.
