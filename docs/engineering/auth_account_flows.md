# Auth And Account Flows

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-12
Update trigger: Update this when sign-in, sign-up, token storage, account
deletion, social auth, subscription identity, or employee/admin auth behavior
changes.

## Purpose

This page explains how Mixroom identifies users, stores auth state, connects
account UI to backend APIs, and separates app-user auth from employee/admin
auth.

## Client Entry Points

- `lib/screens/auth_gate.dart`
- `lib/screens/login.dart`
- `lib/screens/account.dart`
- `lib/helpers/auth_service.dart`
- `lib/helpers/app_user_service.dart`
- `lib/helpers/native_social_sign_in.dart`
- `lib/core/security/sensitive_storage.dart`
- `lib/widgets/delete_account_sheet.dart`

## Backend Entry Points

- `backend/app_api/src/handlers/api_auth.py`
- `backend/app_api/src/handlers/api_users.py`
- `backend/app_api/src/common/auth.py`
- `backend/app_api/src/common/app_auth_tokens.py`
- `backend/app_api/src/common/password_auth.py`
- `backend/app_api/src/common/social_auth.py`
- `backend/app_api/src/common/native_auth.py`
- `backend/app_api/src/common/users.py`

## Main Flows

### App Sign-In

The app collects email/password or native social-provider credentials. The app
API validates credentials and returns Mixroom app auth state. The client stores
sensitive auth material through `SensitiveStorage`, not plain shared
preferences.

### Auth Gate

`AuthGate` decides whether the user sees login, onboarding/account recovery, or
the signed-in app shell. Changes here can affect every app launch and upgrade
path.

### Private cloud downloads

The disabled-by-default download authorization handler calls
`verify_app_bearer` on the actual Authorization header. This additive helper
checks the native access token, then reads the current account and session
strongly consistently. It performs no session-cleanup writes. Missing/deleted
sessions or accounts and expired access tokens deny the request; database
failures remain dependency failures. Existing authentication entry points and
their default reads/cleanup behavior are unchanged.

The Worker also supplies a separate gateway service secret, kept in Cloudflare
Secrets and SSM SecureString. A one-hour transfer token uses a distinct download
audience and purpose and binds the account/group/Original/completed receipt.
It does not replace the app bearer or current permissions. Every manifest,
GET, HEAD and resume independently authenticates and authorizes. Tokens remain
in headers; logs contain only request IDs/status/outcome codes. The Worker
forwards neither credential to storage. The disabled owner app consumer reuses
the existing HTTP/authentication and bounded token-refresh path. No sharing
activation or legacy authentication contract change occurs.

`AuthService.sessionGeneration` is a non-secret asynchronous identity fence.
Logout invalidates it before remote logout completes; sign-in/account/session
replacement invalidates it too. Ordinary refresh of the same account/session
does not. `CloudDownloadOperation` combines this generation with the captured
account and cancels streaming/import/navigation after replacement or disposal.
An account switching away and back cannot revive the old operation. Tokens stay
in request headers and are not cached in project JSON. Existing session storage
and authentication defaults remain in place.

### Account Profile

Account UI reads current user state from `AuthService` and related user helpers.
Backend user records live behind app API user endpoints.

### Delete Account

Deletion starts in `delete_account_sheet.dart`. Social accounts may require
provider re-auth before destructive account removal. Billing cancellation still
belongs to App Store or Google Play where those subscriptions were purchased.

### Employee/Admin Auth

Employee-facing admin auth is separate from normal app user auth. Cognito is
still referenced for admin and compatibility paths. Do not assume app-user auth
and employee auth share the same authorization model.

## Security Rules

- Do not log credentials, tokens, provider identity tokens, refresh tokens, or
  password reset payloads.
- Keep auth tokens in OS-protected storage.
- Treat account deletion as a high-risk flow and test it with email/password and
  each enabled social provider.
- Update legal/privacy docs if the collected identity data changes.

## Tests To Check

- `backend/app_api/tests/test_api_auth.py`
- `backend/app_api/tests/test_auth_runtime.py`
- `backend/app_api/tests/test_password_auth.py`
- `backend/app_api/tests/test_native_auth.py`
- `backend/app_api/tests/test_api_users.py`

## Link-sharing verification scope (2026-10-12)

Share URLs contain a View-link capability, not account permission. Typed share routing precedes education acceptance and retains a 24-hour pending destination through sign-in/profile completion. Authenticated resolution binds retained capabilities to account/group; every cloud content request still validates the actual bearer/current access. Capabilities use existing SensitiveStorage outside project JSON; the macOS preferences fallback remains an explicit limitation. Download session validation/defaults are otherwise unchanged.


## Comments authority foundation — 2026-10-16

The separate, default-off comments endpoints verify an actual app bearer and
strongly read the current account/session with the project ACL. Posting derives
from authorized viewing, independently of music edit rights. Personal ownership,
PRO-117 group/grant/authenticated-link authority and workspace membership/privacy
remain distinct adapters into one comments service. Source/account/session
conditions participate in each comment transaction; workspace expiry is checked
again before issuing it. Receipts and snapshot cursors never substitute for
current access. No existing authentication, invitation or music-write route was
relaxed. Display attribution is stamped from safe server profile fields and
redacted when unavailable; comments logs contain status/outcome only. Details:
[backend contract](../../backend/app_api/README.md#project-comments-backend-createread-foundation-pro-11).

Replies and resolve/reopen use the same bearer/read-access boundary. When a
thread belongs to another family member, both route and parent-member project
records remain conditioned alongside current shared ACL/account/session state.
All current commenters can resolve/reopen, independently of music write or
moderation rights. Receipt replay rechecks both members. The [thread-operation
tests](evidence/pro11_replies_resolve_20261016/README.md) cover link reset,
workspace privacy/expiry, revocation and account/session/source-deletion races.

Message editing now requires matching server-verified authorship, even for an
owner/admin. Deletion permits that author or a current authorized moderator;
explicit thread deletion is moderator-only. Imported display attribution never
grants those author rights. The same transactional ACL snapshots cover role
demotion, grant removal and link reset. Old receipts require current read access
and return current redacted entities. See [edit/delete acceptance](evidence/pro11_edit_delete_20261016/README.md).

Historical imports require `caller == project.user_id` after current scope/read
authorization. Workspace owner/admin/manager moderation alone cannot import another
project owner's history. The existing project snapshot includes that ownership
field, so ownership changes at commit remove import rights even if read/moderation
remains. Imported author/resolver references are unverified labels; safe historical
name/username text is retained without using those references for profile lookup.
The server records the actual importer and import time separately. Existing
receipt recovery still requires current read authority and cannot resubmit history.
See [import acceptance](evidence/pro11_imports_20261016/README.md).

PRO-11 maintenance removes a personal/family discussion after its owner account
is permanently removed/deleted, guarded against concurrent account restoration.
Deleting an uploader's account does not delete a team/workspace discussion;
remaining readers keep it with the existing Deleted member display fallback.
Membership/grant/link revocation affects access, not the lifetime of other members'
comments. Parent/account reads failing cannot authorize destructive cleanup.

The lifecycle follow-up preserves unknown/rebound discussions for review while
allowing cleanup discovery to continue. Unfinished, unbound sharing preparation
is not proof that a deleted private project still has a surviving shared family.
The same authoritative parent/account transaction guards remain in place.

### PRO-11 read client identity — 2026-10-16

Comment reads reuse `CloudDownloadOperation` and the existing bearer request
refresh boundary. Shared recipients require verified DAW opening context; retained
share-link capabilities use the existing header store, never project files.
The response stamps the actual caller and resolved personal/shared/workspace
binding. Cache references are account-scoped locators, not permissions. Account
or session changes cancel work and clear visible cloud comments; future requests
still require current server authorization. Only the currently opened member is
retained in its derived offline view. Outgoing client operations remain pending.

PRO-11 outgoing root increment (2026-10-16): cloud creation reuses current bearer
refresh and retained link-capability headers. A cached server binding plus cached
create capability permits durable offline queueing, not server authorization.
Every dispatched operation is authorized again by the existing API. Queues are
account/canonical-scoped; member routing is revalidated, and account/session changes
cancel requests and reject stale acknowledgements. Permanent access failures pause
operations while preserving text. This grants no music-write capability.


PRO-11 client moderation (2026-10-17) consumes the server's existing
`canModerateComments` and supported operations, never a music role or team
membership hint. Owner/authorized workspace-admin deletion includes others'
verified and imported messages; ordinary commenters retain own verified changes.
Imported attribution cannot grant edit rights, even when its displayed author
matches the caller. Cached optional capabilities permit offline staging only;
missing legacy cache values grant none. Each dispatch and recovered receipt still
requires current server authorization. Account/session changes ignore late
receipts while retaining the originating durable queue. Confirmation and private
drafts introduce no source/music-write permission.
[Moderation acceptance](evidence/pro11_moderation_20261017/README.md).


PRO-11 assistance (2026-10-17) uses native bearer validation and the
caller's existing AI entitlement/organization prompt allowance. Project-owner,
Editor, Viewer or team status does not grant another user's allowance or source
write rights. Supplied project/comment references are local context only; the
proxy never uses them to fetch cloud discussion. Dart uses existing bearer
refresh and account/session cancellation plus a required opening/source guard.
Signed-out/offline comments continue independently; generation needs authenticated
online access. No direct-provider fallback or durable replay is added.
[Evidence](evidence/pro11_assistance_foundation_20261017/README.md).


PRO-11 assistance UI (2026-10-17) uses the existing account/session operation
without a music-write gate. Shared Viewers/Editors and workspace members can ask
about readable messages using their own allowance. Account/session changes close
the private surface; result reuse requires the same session/opening and immutable
source/context. Signed-out comments remain available while assistance asks for
sign-in. [Acceptance](evidence/pro11_assistance_ui_20261017/README.md).


PRO-11 private saved suggestions (2026-10-17): Saved comment-AI answers are account-isolated device data. Runtime reads/provider results retain account/session/opening/source fences; accepted saves use their own finite session guard and original namespace. Sign-out removes in-memory access and cancels commits. A later authenticated session of the same account may read matching saved answers offline without refreshing tokens or reserving a prompt. Cache contents never grant cloud read/edit rights.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): Comment Use suggestion binds existing AI planning to account/session/opening and current source-write permission. Cached text lookup spends no prompt; explicit planning uses the caller’s existing V3 allowance. Editor-to-Viewer reduction cancels preparation/application and settles recovery. Comment ownership grants no music permissions.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

## Comment training consent and author presentation (PRO-11)

`comment_training_enabled` is a strictly boolean, default-off account preference,
changed through the existing profile PATCH. It survives legacy profile updates.
Collection additionally requires explicit consent on the current device/account
and the existing analytics preference. A server grant alone does not opt in a new
device. Revocation fails closed locally when offline; ingestion rechecks the live
server author preference. Anonymous events keep their local provenance and bind
once to an eligible signing-in account. Other accounts cannot adopt bound work.

Cloud author profiles are ephemeral presentation attached to authenticated comment
reads. Historical imported references never trigger profile lookup, signed photo
URLs never become portable author snapshots, and displayed access labels grant no
capabilities. See the [completion evidence](evidence/pro11_translation_profiles_ingestion_20261017/README.md).


## Workspace sharing (PRO-214)

PRO-214 workspace grants require current active, unexpired membership and intersect organization/workspace lifecycle. Owners and authorized administrators manage access; ordinary membership does not grant that authority. Explicit View/revoked grants cap ordinary workspace access, including legacy routes. Existing organization locked/suspended read-only retention remains. Workspace public links and external recipients are unsupported.
