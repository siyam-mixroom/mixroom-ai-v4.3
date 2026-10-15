# Deployed sharing/backend alignment — 2026-10-15

The seven active sharing/cloud consumers now contain the branch's current Python
sources. The deployed ZIP is
`4c4cbff593ad7794ff7f9e8c1ebfa0322c9908d6472d6adf89ebfea306dd07e6`.
They cover sharing, exact-member destinations, Owner/Editor uploads, download
authorization, email delivery, maintenance and legacy cloud collaboration.
All 26 stack functions were inventoried; unrelated stale copies of cloud modules
in other function packages were not treated as active sharing endpoints or blindly
redeployed. Eighteen unrelated functions remained unchanged.

The comparison found the optional avatar DTO, Frozen label numbering and the
legacy Original preparation fix missing from some runtime dependency packages.
The download Worker's deployed bundle matches the branch exactly and required no
deployment. The first code-only alignment completed successfully; a final update
also connected uploaded object-backed avatars to the existing photo URL helper.
Only the two public-profile consumers gained photo-read configuration: existing
read-only R2 download credentials and S3 GET limited to `profile-avatars/users/*`.
Signing validates the current account's avatar prefix and configured bucket.
Photo failure retains initials and never blocks access management. No storage
writes, routes, tables or feature switches were added.

The Users endpoint received only its existing four-field avatar-reference
preservation correction; its other live source/configuration stayed intact. Its
separate ZIP is
`2708b118529504328c4a2c1f9ec453dba5dbd52765fec6449d8a8ba396a115eb`.
The optional public avatar URL accepts bounded expiring URLs up to 2,048 characters;
legacy externally supplied profile URLs retain their existing validation.

CloudFormation is `UPDATE_COMPLETE`; all eight updated functions are active and
successful. All 211 declared HTTP methods were verified present, 19 table
definitions and all live parameters stayed unchanged. Email delivery remains
enabled on its existing one-minute schedule. The change set also reevaluated
unchanged API/rule references; no replacement of project/account records occurred.
Actual deployed photo-read policies were inspected. No project, grant, invitation,
request or manual email operation was performed. An existing synthetic Owner
session was used for read-only verification.

Final executed checks: **365 cloud backend, 34 legacy cloud, 15 profile, 11
infrastructure, six actual DynamoDB Local, and 72 app checks**. Required checks
had no skips. The uploaded-photo regression failed against the preceding code and
passed after correction. The actual deployed People response now includes
@mixroomdevtest2's uploaded photo; the returned URL fetched its image with HTTP
200 and no app bearer/cookie. Owned listing and exact-member resolution return
200. Thirteen read-only landing/authentication smoke cases pass. Affected Dart
analysis is clean. SAM baseline and candidate retain the same four inherited
W2001 warnings and lint exit 1; there are no new findings. The unrelated known
Toss finding was not rerun. Recent CloudWatch metrics had not yet matured; zero
datapoints are not represented as proof of scheduled invocation.

One orchestration mistake allowed final execution to overlap the last structural
review. The applied change set was subsequently compared in full with the saved
baseline, including the two exact read-only roles/settings and Users-only helper
patch. Post-deployment hashes, configuration, routes and live responses passed;
no unexpected change was found. `changeset-review.json` labels this timing.

Private rollback packages, templates, commands and raw API/photo metadata remain
at `/private/tmp/pro117-backend-alignment-20261015`. Repository evidence contains
only sanitized results and hashes. The protected source archive hash is in
`checks.json`. Preserve all sessions, receipts, quota reservations, grants,
accepted emails and local work. The earlier Original-only floors remain invalid.
For a photo-only rollback, retain the legacy preparation fix and the Users
avatar-reference preservation patch; fall back to initials without reversing
project or access state. Never restore a historical template that disables
already-enabled sending or loses creation/family accounting protections.

The PR was not updated and nothing was pushed. This is backend alignment and
focused contract verification, not a new full native journey, mobile release,
exact released-binary compatibility proof or peer-review approval.
