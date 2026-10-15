# Sharing profile avatars — 2026-10-15

People rows use the current Owner/collaborator profile photo when available.
The existing 28px circle, role background color, initials, spacing and role controls
remain intact. Missing, malformed, inactive/mismatched or failed photos retain the
same initial. No new action, label, permission or project-file state is introduced.

The existing authenticated public-profile DTO now optionally includes avatar_url.
It reads the existing profile field; no route, lookup service, IAM or table change
is needed. Older responses and clients keep their existing behavior. Invalid URLs
and embedded URL credentials are excluded. Image requests carry no app bearer
token or session cookie. HTTP(S) follows the existing profile-photo contract.

Executed: **72 app checks**, **111 focused backend checks**, **10 existing API/SAM
rollout contract checks**, and clean affected Dart analysis. Changed-line whitespace
passes. Coverage includes old profiles, unavailable accounts, invalid URLs, Owner
and collaborator photos, real PNG decoding through an isolated image server,
failed-image fallback, image-request credentials, immutable People/grant state,
removal/session handling and existing phone/tablet/desktop People layouts.
The reviewed production-widget render shows a synthetic loaded blue avatar beside
the unchanged green initial. It is layout evidence, not physical-mobile runtime.

Initial test-only failures (missing transaction-read fixture, invalid fixture PNG,
and image-client cleanup order) were corrected; final runs above pass. They remain
in private scratch and are not counted as successful executions. Temporary PyYAML
validation tooling is outside the project; app dependencies were not changed.

Commands: flutter test --no-pub --reporter expanded
`test/cloud_project_access_management_test.dart test/cloud_project_sharing_service_test.dart test/cloud_open_resolver_test.dart`;
Python unittest modules `test_cloud_project_sharing test_cloud_project_access_management test_cloud_project_links test_cloud_project_family`;
`python -m unittest discover -s tool/test -p cloud_rollout_contract_test.py`.
The recorded toolchain/configuration and before-copies are at
`/private/tmp/pro117-sharing-avatars-20261015`.

Changes remain local: no app rebuild/install, backend deployment, account change,
email, push or PR update. The app/backend must receive these changes before the
new avatars appear in real-account sharing responses. Source and render hashes
are adjacent. No real profile photo, token, credential or customer record was used.
