# PR-readiness review — 2026-10-18

Reviewed the current working implementation on `pro-11-project-comments`, HEAD
`6c058c2c`, against freshly fetched `origin/main` at `c90f223a`. No new important
feature-code issue was demonstrated. This is a working-tree review: the feature
is still uncommitted. No PR, commit, staging, push or deployment was performed.
No production source was changed by this review.

## Fresh verification

- **3,927 client scenarios pass**, 25 optional scenarios skipped; complete host
  suite, concurrency 2, about 306 seconds. [Summary](client-summary.json).
- **450 LLM/provider/auth/usage checks pass**, including protected-route and
  local HTTP bridge compatibility; **23 infrastructure contracts pass**.
  [Backend results](backend-results.txt).
- Stock App API suite: **889 pass, one fails** in the pre-existing billing test
  with expiry `2026-06-21`. Both that test and its handler [match main](baseline-billing-check.json).
  Reusing the existing temporary runner to renew only this fixture in memory
  produces **890 passes**, with repository source unchanged.
  [Adjustment and result](app-fixture-adjusted-summary.json). The stock suite is
  not represented as fully green; address the baseline fixture through its own
  change or an explicit CI baseline decision.
- Both unchanged older-source readers, `34d9fd3d` and release source
  `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`, accept metadata-based bundles and
  mixed-version music round trips. Root-sidecar rejection and current-to-current
  preservation are rechecked. [Exact sources/results](older-source-results.json).
- Analysis of 100 changed Dart source/test targets: **zero errors**. Existing
  large files report 85 warnings and 200 informational findings. No warning is
  in a new comments file. The sole warning on an added tracked line is an
  unnecessary non-null assertion; it is not a runtime defect.
  [Added-line result](added-line-analysis.txt).
- [Documentation checks](docs.log), whitespace and unresolved-conflict checks pass.
- Read-only live AWS inspection confirms both stacks `UPDATE_COMPLETE`, both
  functions `Active`/`Successful`, comments enabled, and AI provider `openai`.
  [Deployed state](backend-state.json). No live data or configuration was changed.

Initial backend attempts encountered restricted loopback permissions and a
missing temporary `ijson` dependency. Existing temporary dependencies and the
required local-network permission corrected those harness failures. The final
results above retain the unrelated billing exception explicitly.

## Review scope

Traced local/offline authoring and draft dismissal, verified cloud binding and
canonical storage, team/shared access and moderation, posting/replies/status and
deletion, publication handoff, copy/export/import/cache replacement, Frozen
member separation, assistance/Apply guards, translation/profile presentation and
consent-aware delivery. The full host suite covers affected UI, localization,
music persistence, Undo, access, lifecycle and compatibility regressions.

This pass did not repeat the earlier live two-user, real-provider/storage or
native application journeys. Their boundaries and results remain recorded in
[ordinary-build/backend acceptance](../pro11_viewer_readiness_20261018/README.md)
and the latest [Mac/Android draft-placement checks](../pro11_draft_placement_20261018/README.md).
Do not interpret host tests or a healthy Lambda state as fresh device/provider
acceptance of every scenario.

## Before opening a PR

1. Assemble and commit the intended implementation. The source, tests and assets
   remain unstaged/uncommitted; a PR from committed HEAD would not contain them.
   The candidate feature list (local artifact) is an inventory, not an
   instruction to add every pending file.
2. Curate evidence rather than adding all 3,586 files, approximately **819 MiB**.
   Exclude local Python caches, Wrangler/DynamoDB metadata, the certificate
   request and unrelated performance reports. Retain these locally; nothing was
   deleted. Review the unrelated `Package.resolved` PostHog 3.71.4 → 3.92.0 pin
   change separately from comments.
3. Keep the stock billing-fixture exception visible in CI/reviewer notes until
   its separate baseline decision is made.

[Pending-file summary](pending-summary.json). A bounded scan found no strong
private-key, AWS-key, OpenAI-key or JWT patterns in the inspected pending text;
this does not justify publishing raw evidence indiscriminately.

Physical iOS/iPad acceptance, the recorded full-iOS-editor startup limitation,
actual signed older binaries and the unfinished physical Android typed row-switch
sequence remain the previously recorded device/release checks. They are not
claimed complete by this code/backend review. Existing apps and synthetic QA
accounts/data were left intact.

## Publication packaging

After this audit, the user authorized a PR. The implementation, tests, assets,
milestone notes, concise result summaries and two recent native captures are
included in the feature commit. The pre-publication status above describes the
audit snapshot. References labeled **local artifact** identify retained raw
evidence omitted from the commit; no test depends on those captures. Local
prompt exports, generated caches, unrelated reports and the PostHog pin change
remain outside the PR. Original evidence notes are backed up locally.
