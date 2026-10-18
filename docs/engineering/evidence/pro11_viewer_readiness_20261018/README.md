# PRO-11 ordinary-build and Viewer readiness — 2026-10-18

The missing Viewer toggle was a real configuration failure: the normal client
default and deployed comments endpoint were disabled. Earlier enabled fixtures
did not prove the ordinary build worked. The red default-configuration test and
two real accounts reproduced this mismatch. Ordinary builds and the deployed
backend are now enabled without a special comments define.

## Correction and deployment

- Enable the existing client default and matching production profile. All six
  comment service capabilities inherit that ordinary default: read, create,
  reply, resolve, message changes and historical import. Server authorization
  remains authoritative.
- Enable the deployed `CloudProjectCommentsEnabled` parameter using the existing
  deployed template. The reviewed change modifies only the comments function's
  environment plus the API's dynamic reference to that function. No resource
  replacement, IAM/code/table/music-route change or migration is involved.
- Set the source SAM/config defaults to enabled for subsequent deployments.
  Existing override seams remain for tests/recovery; users need no setup.
- Keep the per-person/device Comments visibility toggle and privacy/automatic
  translation preferences separate. Enabling the feature does not opt users
  into training collection or automatic translation.

Before (local artifact), review (local artifact),
final live state (local artifact). The final stack is
`UPDATE_COMPLETE`, both deployed comments settings are true, and the deployed
comments code hash is unchanged. **The backend remains enabled.**

## Executed verification

| Check | Result |
| --- | --- |
| Complete client suite with ordinary defaults | **3,852 scenarios pass**, 25 opt-in cases skipped, concurrency 2. Summary (local artifact). Live opt-ins below are run separately. |
| Focused cloud/default configuration | **126 pass**. Older read-only/root-only milestone fixtures now explicitly restrict capabilities, preserving their original assertions. Log (local artifact). |
| App API units | **890 pass**. One expired billing fixture is renewed in memory only; repository billing code/test is unchanged. Summary (local artifact), log (local artifact). |
| LLM/provider/auth/usage and protected routes | **441 pass**. Log (local artifact). |
| Cloud/comments infrastructure contracts | **23 pass**. Log (local artifact). |
| Real DynamoDB Local | **129 pass**: authorization, concurrent/conditional operations, replies, resolve/reopen, changes/deletion, historical imports and cleanup. Log (local artifact). |
| Unchanged older-source readers | Both `34d9fd3d` and release source `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` accept metadata-based bundles and mixed-version music round trips. Exact sources/results (local artifact). |
| Native ordinary Owner → Viewer | **Pass** with actual password sign-in, deployed comments API and verified shared gateway download. Both accounts have the settings toggle; the Viewer reads the Owner's new comment and posts a reply. Offline post/reopen/retry appears once for the Owner on reopening. Viewer music bytes remain identical; playback advances. No comments service/config override. Log (local artifact), result (local artifact). |
| Live Viewer lost acknowledgement | **Pass** after a real server commit: restart/retry retains one entity and unchanged music bytes. Log (local artifact), result (local artifact). |
| Real shared access | Editor-to-Viewer downgrade retains commenting; revocation denies reads/posts; the Viewer cannot edit/delete the new Owner message or its thread. The retained QA grant is restored. Fresh scope (local artifact). |
| Real team and storage | Team members share the canonical discussion. Actual R2 upload/download and a permitted legacy-style member music overwrite retain the exact discussion. Admin moderation does not grant import authority; revoked members are denied. Result/boundary (local artifact). |
| Native real provider | Actual OpenAI suggestion/translation, language override, automatic-translation toggle, zero-request offline restoration, V3 preview/Apply/Undo/Redo, durable reopen, offline reply delivery and advancing playback pass. Log (local artifact), result (local artifact). |
| Real consented ingestion | Six fresh events reach S3, including one Apply transaction with matching Apply/Undo/Redo joins. Source bodies are excluded from this evidence. Result (local artifact). |
| Source analysis | No issues in seven changed config/test/harness targets. Log (local artifact). |

Actual Mac captures: Viewer settings (local artifact),
Viewer reads and replies (local artifact),
offline reopening (local artifact),
Owner's immediate sidebar (local artifact).

## Scope and fixture details

The changed-source inventory (local artifact) records 143 current
source/test/config files and their hashes. Review and verification follow the
comment entry/configuration, verified binding, publication/history handoff,
canonical reader/outbox, permissions, local/portable persistence, timeline
anchors, private AI/translation/profile and consent-delivery paths. The complete
client/backend suites also cover copies, cache replacement, restoration, Undo,
music persistence and localization. Earlier per-increment native and rendered
Figma evidence remains linked in the implementation plan.

The first ordinary-default client run found five tests relying on the old
implicit disabled rollout stages. Their fixtures now declare those restrictions;
production stays enabled and the clean full run above retains all assertions.
Native pointer helpers settle composer animation before tapping, and AI finders
scope the selected card because the visible sidebar also renders the same
message actions. These are test-harness corrections, not relaxed assertions.

An intermediate access-report wrapper mishandled an expected 403 response. The
synthetic grant was restored immediately; the corrected completed check restores
it unconditionally and verifies access afterward. No real-user grant was touched.

The isolated provider run with telemetry deliberately disabled correctly produced
no new training events. The final consented run uses ordinary telemetry settings
and the QA account's explicit opt-in. Its repeated Apply fixture changes only a
private QA row gain to ensure a real before/after action; all discussion, other
music fields and cloud metadata remain intact. No existing user is enrolled.

Native paths, accounts and caches are synthetic/private. The two retained QA
accounts, their team/projects and test data remain available. Raw orchestration
stays in `/private/tmp/pro11-viewer-readiness-20261018/`; credentials, bearer/share
tokens, provider payloads and user source bodies are excluded from this report.

## Handoff

The ordinary `lib/main.dart` Mac debug build is restored with the regular bundle
identity and no QA/loopback/comments override. The existing user app/project is
left intact; its running instance must be restarted to load new code.

For comments authored locally before cloud comments were enabled, open the
original project once as its Owner in the updated build so the existing guarded
handoff can finish; then reopen it as the Viewer. Incoming discussion is
intentionally refreshed on reopening. No project recreation or resharing is
required. The visibility toggle is per person/device, not a shared permission.

This is macOS/code/backend readiness. Physical iPad/Android, the previously
recorded full-iOS-editor audio-startup blocker, and actual signed older binaries
remain the device/release gates already recorded in the plan. Older-source
compatibility is not presented as a released-binary test.

Final cleanup: task-owned DynamoDB and QA app processes are stopped; synthetic
accounts/data are retained and the original user app is untouched.
Cleanup (local artifact), ordinary build (local artifact),
documentation check (local artifact).
