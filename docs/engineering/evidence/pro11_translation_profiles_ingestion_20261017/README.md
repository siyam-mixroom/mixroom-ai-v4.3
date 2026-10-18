# PRO-11 — Translation, author profiles and optional capture

Implemented on `pro-11-project-comments`, preserving the existing dirty work at
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`. No deployment, migration, dependency
change, cloud-comments activation or public music/comments/bundle format change.

## Delivered behavior

- **Translation:** manual root/reply translation, en/ko/ja target override and an
  explicitly opted-in automatic setting. Automatic generation is serial and
  scoped to open source rows. Text-only generation uses the existing configured
  OpenAI/AI allowance path. Originals remain authoritative; failures never post
  a translated human comment or edit music.
- **Private offline cache:** source text/version/language/contract matching, with
  separate local/cloud/member translation directories. The existing atomic
  32-entry / 256-KiB cache handles bounds, recovery, concurrency and failure.
  Matching results need no HTTP, bearer refresh or extra prompt. Changed input
  selects another key. Unreadable caches require explicit generation and retain
  their original bytes.
- **Author presentation:** authenticated reads hydrate current names, usernames,
  photos and descriptive project access. Imported authors remain historical.
  Own local faces reuse AppUser updates. Signed URLs are ephemeral, excluded
  from human documents, cached read snapshots and portable exports. Safe public
  snapshot photo references remain portable. Broken/removed/deleted/offline
  cases retain safe fallback; avatar previews remain read-only.
- **Capture:** explicit device/account comment-training opt-in, default off, plus
  analytics and the live server author preference. Existing accounts and new
  devices are not automatically enrolled. Revocation fails closed locally even
  when its account update cannot complete. Commenting/AI/translation are
  independent of optional capture.
- **Durable events:** local mutations/cloud commands and their queued events share
  an atomic device commit; cloud delivery is recorded separately. Private AI
  outcomes join suggestion/planning/application IDs and existing persisted Undo
  record IDs. Bounded private Undo links support ordinary/private Undo/Redo after
  reopening, without changing the music/Undo format. Event capacity is optional:
  it preserves already queued work and cannot exhaust human drafts/outboxes.
  Consent preparation stays inside the existing atomic write order; coalesced
  offline edits join the operation actually delivered, and cancelled unsent
  posts are recorded as cancelled. Unknown imported anchor fields and private
  paths cannot pass capture construction or queued-event delivery.
- **Privacy/storage:** own eligible creation/edit/reply text and allowlisted
  creation facts only. Other/imported authors' text, private generated answers,
  drafts, photos, audio, credentials and machine paths are excluded. Recursive
  broad snapshot/producer sanitizers prevent alternate nested/translated capture.
  The existing encrypted telemetry bucket uses conditional per-author/event
  keys, idempotent acknowledgements and account-deletion fencing/cleanup.
  Client-reported provenance and event delivery are not server comment authority,
  training acceptance labels or executable plans.

## Verification record

Final counts, recorded commands, source hashes and outcomes are in
`verification-summary.json`. Logs retain earlier failed attempts and their
corrections rather than hiding them. Native results use the production editor,
service/store code and real local handlers, with these explicit fixture boundaries:

- Synthetic accounts/preferences and isolated project/cache files, never the
  user's library or deployed account data.
- Actual DynamoDB Local AI usage accounting; deterministic OpenAI responses
  exercise the real suggestion/translation/V3 handler paths. No paid provider
  requests are made.
- Actual capture handler, validator, repository, compression and conditional-key
  behavior against an in-memory S3 fixture. Native profile photos use an existing
  app icon as synthetic uploaded-image bytes. Real S3/R2 signing/deletion/IAM
  remain deployment acceptance gates.
- The native journey verifies manual/override/automatic translation, original
  toggling, cached offline reopen, source/error states, read-only photo preview,
  capture delivery and exact Apply/Undo joins. Existing targeting, preview-only
  behavior, Apply/Undo/Redo, rollback, forced opening settlement, drafts,
  save/reopen and advancing native playback remain covered.
- A separate native process restores saved translation and suggestion files while
  the assistance client is offline. Handler counters prove zero new assistance
  and V3 requests. Native preferences are isolated test preferences; production
  OS preference persistence remains a physical-device acceptance check.
- The actual unchanged older-source readers at `34d9fd3d` and
  `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` accept current bundles and complete
  mixed-version round trips. Private translation/capture data stays excluded.

| Check | Result |
| --- | --- |
| Broad affected client run | 2,100 passed; 17 skipped across 108 files |
| Final storage/cloud/publication/replacement run | 255 passed |
| Final translation/cache run | 40 passed |
| Other final focused checks (overlapping) | 105, 21 and 2 passed |
| AI/provider/auth/usage/backend compatibility | 323 passed |
| Capture/consent/profile/backend regressions | 167 passed |
| Actual DynamoDB Local comments authorization/lifecycle/import/profile roles | 129 passed |
| Native journey and fresh-process offline restoration | Passed; 14 captured events; zero restoration AI requests |
| Scoped analysis | Zero errors and zero new diagnostics versus the pre-task source |

The broad run preceded the final privacy and write-order corrections; the
subsequent focused/store/native runs cover those changes. Counts overlap and
should not be added. The main native run preceded two brace-only lint edits;
their exact reversible source delta is recorded in `native-formatting-delta.json`.
The cold-process native run and ordinary debug build compile the final source.

The [follow-up review](review/README.md) records two later corrections: lazy
thread rendering prevents automatic translation of hidden replies, and the
profile-page reader accepts 100 entry authors plus the current caller. Its source
hashes and checks supersede the earlier completion source for those two files.

A large valid discussion exposed a profile-overhead regression under the previous
32-MiB transport cap. The bounded transport allowance now includes current photo
metadata (64 MiB), while the 8-MiB human document and page bounds stay unchanged.
The reproduced failure and corrected capacity/reading checks are recorded.

## Visual review

Fresh Figma renders inspected: `858:15474` (phone thread) and `858:20479`
(landscape discussion), in addition to the prior complete 14-screen review.
Existing pin/avatar/card, waveform, resolve and glass-menu styling is retained.
Translation/original controls extend the ticket's text workflow using the same
fonts, alignment and app menu surfaces. Surrounding non-comment editor UI is not
redesigned.

Open the side-by-side comparison (local artifact).

| Figma landscape thread | Current native translation |
| --- | --- |
| Figma thread (local artifact) | Native Korean translation (local artifact) |

Additional captures: settings (local artifact),
automatic (local artifact),
offline restore (local artifact),
unavailable (local artifact),
profile preview (local artifact),
cold-process restore (local artifact).

## Release boundary

Cloud comments remain default-off. Actual configured OpenAI, deployed S3/R2
credentials/permissions/conditional writes/account cleanup, released older
binaries and physical phone/tablet checks remain explicit release gates. No new
model-training pipeline is introduced. Future dataset consumers must respect
capture provenance, consent and deletion markers rather than treating resolution
or application alone as accepted-fix labels. Owned fixtures are stopped and the
ordinary debug build restored at completion.
