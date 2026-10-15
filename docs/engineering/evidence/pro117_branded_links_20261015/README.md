# Branded project links — 2026-10-15

The website and separately approved production backend update are live and
verified. Updated apps can copy `www.mixroom.ai` links; new email destinations
use that domain. Existing API-hosted links and older consumers remain supported.
No project, grant, request, accepted email outcome or schedule was changed.

The website branch is
[`pro-117-branded-project-links`](https://github.com/eric-mixroom/Mixroom-website/tree/pro-117-branded-project-links),
commit `ac907c166340558aa91bed7ec5b05c258c360d06`, based on the previous website
commit `f7334428fb015cb5a61c284948b41650b319ced1`. Its six files add the
static handoff, focused tests and Vercel routes/headers while preserving the
existing payment/download routing. The branch push was explicitly approved. The
original website checkout was not modified. After explicit approval for the main
push and its possible automatic deployment, remote main was fast-forwarded to
`ac907c166340558aa91bed7ec5b05c258c360d06` and independently verified with
`git ls-remote`. No website PR was created. The user selected Andrew to perform
deployment with existing contributor access; no paid seat was added.
Remote main subsequently reached Andrew's
`718e1fc25e8d58f9ab6b75b31e4d333c37e4f1df` commit, which changes only README.
The actual public HTML/JS match the tested branded-link commit byte for byte.

## Contract and privacy

- Capability: `https://www.mixroom.ai/share#<token>`.
- Group: `https://www.mixroom.ai/projects/<group>`.
- Exact member: `https://www.mixroom.ai/projects/<group>/members/<member>`.

Capabilities stay in the fragment, outside website HTTP requests. The page makes
no fetch, analytics, storage, permission lookup or download. It provides explicit
Open in Mixroom/Get Mixroom actions using existing native destinations; app
authentication and current backend authorization remain authoritative. Malformed
links have no app action. Copy matches existing English/Korean/Japanese backend
messages. Preserve no-store, no-referrer and CSP headers on all handoff routes.

The backend's optional empty-default public-origin parameter affects only the
sharing/email functions. The required legacy `share_url` is unchanged. Additive
`branded_share_url` carries the same token/version; the updated app validates the
trusted website origin and exact token before preferring it. Old apps and absent
configuration retain the previous behavior. Invitations and outcomes use branded
group/member destinations only after activation. No API base, token identity,
permission transaction, upload, cache format or accepted email record changes.

The deployed sharing/email ZIP SHA-256 is
`e12d4a89e741ea192a154f94a9861b116ee5128693b0562aaf0941bc99857e3c`.
It replaces exactly four common modules from the verified deployed protected ZIP.
The reviewed candidate template changes the two consumers and adds the optional
parameter; other resources/parameters/conditions/outputs are preserved. The full
change set was reviewed before execution. CloudFormation is `UPDATE_COMPLETE`;
both updated functions are active/successful at the expected hash. All 24 other
Lambda code/configurations were checked unchanged. Existing routes, tables, IAM,
other parameters and the enabled one-minute email schedule/target are unchanged.
Private rollback/configuration/authentication files remain at
`/private/tmp/pro117-branded-links-20261015/activation`.

## Executed verification

| Check | Result |
| --- | --- |
| App link, service and typed-destination suites | 79 passed |
| Backend link, destination, email and direct-access suites | 100 passed |
| Same backend suites extracted from prepared ZIP | 100 passed; overlaps the preceding 100 |
| Infrastructure contracts | 12 passed |
| Website Node tests | 6 passed, no skips |
| Affected Dart analysis | No issues |
| SAM validate with lint | Passed |
| macOS debug build, existing real-account profile | Passed; running app not restarted |
| Local Chrome handoff rendering | Inspected at 320, 768 and desktop widths |
| Real HTTPS landing routes and script | Four HTTP 200 checks; exact assets and required headers |
| Authenticated production Owner settings | Branded URL, same capability/version and unchanged repeated read |
| Existing API-hosted capability landing | HTTP 200; same native destination and privacy headers |
| Actual deployed response through Dart production parser/native classifier | One passed, plus legacy fallback |

Regressions verify legacy fallback, unchanged token/version/records, branded
clipboard output with same-operation Retry, rejected origins/mismatched tokens,
role/request mail outcomes, exact-member destinations, malformed input, fragment
changes and three locales. No live email was sent. The public Vercel schema
accepts the config. Its own Draft-04 meta-check reports an upstream error in the
unrelated `services.additionalProperties` definition; `vercel-schema.log` records
that separately. Actual hosted routes and security headers now pass independently.

The local browser used the committed production HTML/JS and a loopback-only
test server reproducing the declared paths/security headers. Screenshots show
synthetic identifiers, no real capability. Phone/tablet shots are responsive web
layout evidence, not iOS/Android runtime evidence. Buttons wrap cleanly and the
explicit exact-member app destination is present. The local tab and server were
closed after inspection. Existing app authorization, cache, Auto-timer and native
audio evidence is reused for unchanged boundaries; no new full native cycle is
claimed.
An actual production desktop screenshot is included separately. Real capability
values remain in private local files; neither screenshot nor public evidence
contains them. The read-only controlled-account checks created no link, grant,
publication, request or email event. The existing link was not reset/enabled.

Repeat the focused commands from the repository root:

```sh
flutter test test/cloud_project_link_sharing_test.dart test/cloud_project_sharing_service_test.dart test/project_invitation_destination_test.dart
python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_links.py
python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_destinations.py
python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_email.py
python3 -m unittest discover -s backend/app_api/tests -p test_cloud_project_direct_access.py
python3 -m unittest discover -s tool/test -p cloud_rollout_contract_test.py
sam validate --lint --template-file backend/app_api/template.yaml
flutter analyze lib/config/app_api_config.dart lib/helpers/cloud_project_service.dart lib/models/cloud_project_sharing_models.dart test/cloud_project_link_sharing_test.dart
flutter build macos --debug --dart-define-from-file=config/cloud_project_sharing.production.json
```

The isolated website uses `node --test test/project-links.test.cjs`. Local Python
checks require the existing backend test dependencies and PyYAML. Machine-readable
source/artifact hashes and result logs are adjacent in `checks.json`.

## Deployment sequence and rollback

The user connected `nariman-mixroom` to Vercel. The earlier preview was blocked because
redeploying as the current Viewer requires an upgrade to a contributing member
and adds $20/month. The upgrade was canceled without changing billing or roles.
The tested changes reached website main, then Andrew deployed using his existing
contributor access. No paid seat or falsified commit identity was used. The live
share/group/exact-member routes and JavaScript are verified against tested source.

Automatic approval review also rejected opening a separate website PR because
the authorization covered its branch push only. No website PR was created. A
subsequent explicit main-push approval resolved that boundary. Backend execution
was separately blocked until the user explicitly approved the exact production
sharing/email update; execution then completed and was independently verified.

The production public origin is now `https://www.mixroom.ai`. The actual Owner
settings response passes the current Dart parser, legacy fallback and native URL
classification. Existing AWS links still work. Earlier localization and clipboard
regressions are reused; no full Auto/audio cycle or new live email was necessary.
Disabling the optional origin resumes legacy URLs; retain public website routes
for already-sent links and preserve grants, signing keys, receipts and email
acceptance records. The previous family/accounting/recovery protected floor is
unchanged. Physical mobile workflows, exact released-client compatibility and
independent peer approval remain separate gates.
