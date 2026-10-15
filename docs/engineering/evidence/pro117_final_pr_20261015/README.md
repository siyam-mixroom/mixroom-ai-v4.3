# PRO-117 pre-PR review — October 15, 2026

This review checks the sharing-only changes against current main (`b959440369199ee8959eb9938622416b49fe900f`), preserving the original dirty checkout and excluding local credentials, CLI state, signing requests, generated caches and unrelated work. The existing reviewed file manifest was refreshed with the subsequent workflow, iPad-container, mobile-header and access-panel changes. Source code added since the previous workflow audit was reviewed separately; unchanged critical boundaries retain their earlier evidence.

The feature implements personal Original/Frozen-family sharing, explicit first publication/preparation, direct View/Edit invitations and role management, access/Edit requests, account-required View links, scheduled localized emails, current download authorization, protected recipient caches, local Editor drafts, fixed-base Manual/Auto publication, private recovery and safe member/group deletion. Recent/Browse/Shared with Me and native destinations use the same authorization/opening boundaries. New feature defaults remain disabled; the checked-in production profile is an explicit opt-in with public routing values only.

## Review corrections

Two UI-test weaknesses were exposed by the final concurrent app run. The phone family-menu test used Flutter's synthetic font, whose different wrapping put its intended tap behind the floating footer; the same case passed with the actual bundled fonts. The suite now consistently loads those production fonts. Recent-history acceptance now waits for its visible result through the existing bounded helper rather than assuming filesystem work completes in a fixed 400 ms. No application save, permission, upload or scheduling logic was changed during this final review.

## Executed verification

See `checks.json` for exact final counts and results. The scope includes the selected sharing app regressions with all eleven real Dart/Worker/DynamoDB delivery cases, focused and wider App API tests, actual DynamoDB transactions, both storage SDK contracts, Worker authorization/streaming, runner cleanup contracts, infrastructure/profile contracts, SAM, OpenAPI comparison, affected analysis, documentation and whitespace.

The initial Worker invocation omitted its required local-database environment; the correctly configured rerun executed all cases. Initial validation invocations also exposed missing temporary tooling configuration; completed runs are counted. These setup failures are retained privately and are not reported as passing tests.

Unchanged macOS native audio/Auto and protected-reader evidence is reused from the previous scoped milestones. No fresh full native journey, physical-device acceptance, audible listening or installed third-party-plugin acceptance is claimed in this pass. The latest iPhone simulator reached an input-open audio-startup failure before DAW readiness; the relocation has production-widget render evidence, not a completed simulator DAW/audio run. User confirmation that iPad Recent/protected opening works is retained in its dated correction evidence; it does not establish full mobile acceptance.

## Findings and remaining gates

- No additional production blocker was reproduced in the final reviewed boundaries. Passing checks cover their exercised cases and do not guarantee every OS/provider/event ordering.
- The wider API retains the known Toss same-plan legacy-renewal test failure (expected 200, actual 404). OpenAPI retains eight findings also present on main; affected analyzer findings are inherited, with zero additions and zero errors.
- Two exact, hash-pinned historical rollback archives are unavailable. Their two replay cases are explicitly blocked and not executed; they were not replaced with newer artifacts. Other available retained-record replays execute against their supported protected artifacts.
- Exact released-binary compatibility, complete supported mobile runtime/physical-device save acceptance, the latest fully loaded native UI preview, live-provider/IAM/released-client acceptance and peer review remain separate release gates.
- This review performs no deployment, changes no production configuration and sends no real email. Previous authorized production deployments/email activation are historical records, not evidence that every later local correction is already deployed.

## Repeatable checks

Use the compatible Flutter/Dart SDK, Python with boto3/PyYAML, Node 24, the existing fixture dependencies and an owned loopback DynamoDB Local instance. Required rollback environment variables must point to their exact recorded archives.

```sh
# Include project_library_paths, notices/localization/automation and acknowledgement
# suites in addition to the selected list; checks.json records the exact selection.
xargs flutter test --no-pub --concurrency=2 --reporter expanded < docs/engineering/evidence/pro117_final_pr_20261015/app-suites.txt
python -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_*.py'
python -m unittest discover -s backend/app_api/tests
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8961 RUN_CLOUD_UPLOAD_SDK_TESTS=1 python -m unittest discover -s backend/app_api/tests/integration
(cd cloudflare/cloud-project-downloads-worker && CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8961 node --test test/*.test.js)
sam validate --lint --region ap-northeast-2 --template-file backend/app_api/template.yaml
dart tool/check_docs_freshness.dart --changed-file-list /tmp/review-files.txt
git diff --check
```

Full integration discovery requires the two missing historical archives; without them, explicitly enumerate the blocked cases rather than substituting artifacts or claiming full rollback coverage. The exact executed suite list and sanitized result summaries are retained beside this document. Temporary source checkpoints, original logs and review staging state remain under `/private/tmp/pro117-final-pr-20261015`.
