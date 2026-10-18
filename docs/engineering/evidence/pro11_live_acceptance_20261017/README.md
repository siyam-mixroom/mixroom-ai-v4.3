# PRO-11 live backend acceptance — 2026-10-17

This follow-up was explicitly authorized to deploy additive backend support and
create two synthetic accounts. It supersedes the earlier isolated acceptance's
statement that the new routes were absent. Production music/sharing code remains
unchanged. The real-provider native journey passes; final cleanup and rollout
state are recorded below separately.

Final state: both production stacks are `UPDATE_COMPLETE`. Backend support remains
deployed; `CloudProjectCommentsEnabled=false` has been restored, and the client
source default is also false. Afterward, both retained QA accounts can still read
their profiles and existing AI limits, and personal/workspace/shared project reads
pass. Only comment reads return the intended `503 COMMENTS_DISABLED`. No provider
generation or destructive cleanup is performed by that final smoke check.

## Live evidence

| Boundary | Evidence |
| --- | --- |
| Existing personal project: real R2 upload/complete, byte-exact download and foreign-account denial before/after deployment | `legacy-project-before-deployment.json`, `legacy-project-after-deployment.json` |
| Actual client first publication while comments are disabled; original discussion/drafts retained | `live-library-publish.log` |
| Fresh-process authorized historical handoff, same import IDs and no duplicate revision on repeated callback | `live-library-import.log` |
| Owner/Viewer roots/replies, own edit/delete, foreign edit/delete denial, moderation denial, version conflicts, resolve/reopen, deleted root with surviving reply, Editor/Viewer changes and revocation | `two-user-comments-live.json` |
| Two real users concurrently create four threads/four replies; competing own-message edits produce one success and one 409 | `concurrent-comments-live.json` |
| Real workspace upload/download and permitted legacy member music overwrite preserve the exact canonical discussion; admin moderation does not grant history import | `team-comments-live.json` |
| Actual production gateway/checksum/cache path; Viewer posts offline, reopens, loses an acknowledgement after real commit and retries once; music bytes unchanged | `live-viewer.log`, `native/viewer-result.json` |
| Five real OpenAI generations: English/Korean suggestions and English/Korean/Japanese translation; invalid/anonymous requests rejected without quota consumption | `real-provider-results.json`, `real-provider-summary.json` |
| Current server consent, real conditional S3 writes/reads, duplicate acknowledgement, collision, revocation, privacy rejection, legacy snapshot redaction and real avatar upload/signed read | `capture-profile-live.json` |
| Native real-provider Apply/Undo/Redo outcomes actually delivered to S3 with suggestion/planning/application/Undo IDs; two transactions have matching Apply/Undo/Redo joins | `native-live-capture-status.json`, `native-capture-joins.json` |
| Real macOS password login, translations, offline saved suggestion with zero assistance requests, real V3 preview/Apply, correct target despite another selected clip, Undo/Redo, save/reopen and advancing playback | `live-native.log`, `native/result.json`, `native/live-preview.png`, `native/live-thread.png` |
| Unchanged actual old cloud clients against live API/storage, music edit/upload/download and canonical comment retention | `old-live-consumers.json`, `old-live-pre-comments.log`, `old-live-release-source.log` |
| Actual unchanged old bundle readers and current→old→current music round trips | `older-bundles/older-source-results.json` |
| Actual deployment hashes, old route definitions, tables/buckets/schedules and scoped function changes | `final-backend-audit.json` |
| Final disabled flag, retained QA profiles and personal/workspace/shared music reads; existing AI limits and anonymous rejection | `comments-flag-false-review.json`, `final-post-window-smoke.json` |

Old source versions: `34d9fd3d409128054f1d87e4d2ab00d7e965a917`
(`1.4.0+64`) and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`
(`1.3.10+61`). Original library code was not patched. The consumer tests supply
fresh real QA session identities and reuse installed dependency versions; they
are not execution of a signed released binary or its authentication UI.

## Compatibility and deployment boundaries

- All 97 existing API paths / 211 HTTP methods including OPTIONS retain their
  exact definitions. No existing table, bucket or schedule is replaced or
  reconfigured. Existing music, sharing, download, owner upload and normal AI
  function code/environment hashes are preserved.
- App additions: comments table/function/role, two comments paths and the capture
  path. Four existing app functions receive scoped consent/capture/cleanup
  changes: SocialAuth, Users, ProjectTelemetry and CloudProjectMaintenance.
- LLM addition: independent authenticated comment-assistance function/role/path.
  No normal chat/V3/Mix function or provider/model setting is changed. A later
  correction changes only the new assistance module.
- Existing PRO-117 legacy shared-write restrictions remain unchanged. Comments
  introduce no new minimum-app-version requirement. Old detached exports may
  omit discussion they do not understand; original/canonical discussion remains.
- Portable comments remain optional `meta.json.projectComments`, bundle version 2.
  Older readers accept new exports; working projects retain `comments.json`.
  Credentials, private drafts, caches, queues and saved AI answers stay outside
  portable bundles.
- Test accounts are fresh `pro11qa-…@example.invalid` identities. Account/profile/
  quota records use existing conditional builders; verification-email delivery
  is deliberately outside this fixture. Real password sign-in, authorization,
  entitlements, API calls and configured R2/S3/DynamoDB/OpenAI follow afterward.
- A fresh synthetic Studio organization/workspace and two memberships use the
  existing provisioning builders. No existing organization, paid subscription,
  billing configuration, provider configuration or real user's session is used.
- Native files/path providers and preferences are isolated. Network-offline
  cases block requests at the client boundary; they do not change host networking.
  The gateway and signed-object transport are real, with no loopback remapping.

## Demonstrated corrections

1. Existing native profile reconstruction could drop comment-training consent.
   Preserve its three existing fields; the focused test reproduces the old failure.
2. The initial Users environment exceeded Lambda's 4 KiB limit. The update rolled
   back. Omit two purchase-webhook-only Google PubSub variables from Users while
   retaining them globally/webhook-side. The accepted Users environment is 4,033
   serialized bytes. The new retained empty table was reattached through a
   reviewed ownership-only import; no existing resource was imported/replaced.
3. The narrow telemetry package initially lacked a new contract module, then
   exposed its older repository helper signature on an authenticated call. Restore
   the prior telemetry package while correcting dependency closure, and add only
   the existing source's optional strong-read method to that packaged repository.
   Default read behavior and the remaining repository AST are unchanged. Real
   capture and the legacy snapshot path subsequently pass.
4. Workspace author presentation used an organization accessor that also queries
   seat counts. The deliberately narrow comments role cannot perform that query.
   Read the existing base organization record instead; retain the same IAM policy.
   Actual owner/team labels and photo hydration now pass.
5. Real AI output interpreted a raw gain slider as decibels. Current context now
   uses bounded `gainUi`; server instructions distinguish internal slider values,
   clip gain and track volume. Legacy `gain` requests remain accepted. The changed
   context fingerprint requires explicit regeneration of prior saved context.

## Regression results

- 441 LLM tests: `final-llm-regressions.log`.
- 59 app/auth/capture/comment unit tests: `final-app-regressions.log`.
- 45 profile/users/maintenance tests: `final-profile-maintenance-regressions.log`.
- 10 comments infrastructure contracts: `final-contract-regressions-configured.log`.
- 25 assistance backend tests: `gain-unit-backend-regressions.log`.
- 87 assistance/model/cache/view/translation Flutter tests:
  `gain-unit-client-regressions-configured.log`.
- Protected normal V3 contract and long-route resource checks:
  `protected-v3-contract-regressions.log`, `protected-long-route-regressions.log`.
- Final five-file analysis and documentation freshness pass:
  `final-live-analysis.log`, `final-docs-freshness.log`. Diff whitespace checks
  pass. Both production-writing headless tests skip without private configuration:
  `live-tests-default-skip.log`. `final-artifact-check.json` verifies current QA
  passwords/tokens and private manifests are absent from this evidence directory.

Counts overlap and must not be added. Earlier broad 2,106-client, 129-DynamoDB-
Local and full native/Figma acceptance is linked in the
[prior report](../pro11_final_acceptance_20261017/README.md); it is historical
isolated evidence, not an additional live result in this run.

Failed attempts are retained. In particular, first test fixtures omitted required
context/identity fields, assumed Retry awaited delivery, or checked static gain
after playback applied existing automation. The test's `onlyPumps` frame policy
also stalled an awaited real framework frame (`!_expectingFrame`). The successful
journey uses `benchmarkLive` and explicitly awaits editor unmounting; no product
frame behavior changes. The final native run passes in 35 seconds with zero
assistance requests for the restored answer and one explicit real V3 planning
request. No failed attempt is counted as a passing journey.

Native QA uses a temporary `ai.mixroom.pro11qa.comments` bundle identity and local
ad hoc signing. Its temporary entitlements omit unused Apple sign-in and shared
Google keychain groups; checked-in signing and entitlements are unchanged. Another
worktree's ordinary Mixroom app is left untouched. The ordinary debug build was
restored successfully without this temporary configuration or live Dart defines:
`restored-ordinary-debug-build.log`, `ordinary-build-restored.json`.

## Release and cleanup boundaries

Actual signed released-binary acceptance and physical phone/tablet acceptance
remain explicit gates. Mac-hosted layouts do not prove physical iOS behavior.
The earlier all-14-screen Figma review remains applicable; no surrounding UI layout
is redesigned here.

The user explicitly chose to keep the two synthetic accounts and their test data
after automatic approval review required separate deletion authorization. The
destructive cleanup script has not executed. Deletion-fence and deleted-author
live acceptance therefore remain unperformed; unit and isolated deletion checks
do not substitute for this live result. These identities are fresh reserved-domain
QA accounts, not existing customer accounts. Credentials remain in a restricted
private local file outside the repository. See `qa-retention-status.json`.

A failed disposable QA-stack creation preceded the production rollout. AWS
explicitly denies `DeleteStack`, and its initial app-stack rollback could not
delete 21 empty tables / 3 buckets. The LLM QA stack has no remaining resources.
See `failed-qa-stack-inventory.json`. No alternate role or deletion workaround
is attempted. The three separately created QA SSM signing parameters were removed;
the dedicated artifact bucket was emptied, but `DeleteBucket` is also denied.
An authorized AWS administrator must finish those disposable stack/bucket removals.
These are separate stage resources, not production tables/buckets.

`production-deployment-status.json` and early deployment/package reports retain
failed or intermediate checkpoints. They are historical evidence. The final
deployed package/hash and compatibility authority is `final-backend-audit.json`,
read again after the disabled flag was restored; do not use an earlier temporary
deployment manifest to redeploy.
