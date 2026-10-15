# Operational gap closure — 2026-10-15

The reviewed cloud corrections/localization are deployed. All six targeted Lambdas
are active on runtime ZIP SHA-256
`74eff7a9d5f842a858b5f49087df69a810f1aa15171a242d61f94947d3047780`.
The exact-member destination now has the dedicated share-key setting and a narrowly
scoped conditional SSM read. Key existence/type and actual role policy were
verified; the key value was not read. The caller could not use IAM simulation, so
this is deployed-policy/configuration inspection, not a live authenticated key-read
proof.

Deployment occurred in two reviewed changesets: first persist already-on email
activation, then apply code/key wiring. The review JSON records pre-execution state;
`deployment-result.json` is the successful post-execution verification. All 213 API
methods and 19 tables stayed unchanged. The CloudFormation dependency reevaluation
also listed unchanged API/rules and conditional schedule-permission replacements;
rule names/targets and API definitions were verified stable. Legacy Lambda definitions
and all unrelated environment values remained unchanged.

The candidate overlays exactly seven reviewed cloud source files onto the prior
live dependency ZIP; it adds no unrelated billing/admin/auth changes. The candidate
was tested after extraction with its packaged dependencies. `checks.json` reports
executed counts, overlap/setup rerun, reused evidence and remaining limits. No
migration, grant/content/account change, manual event/send, Git push or remote PR
was performed. Existing automatic sending continued; five observed scheduled
invocations had no errors/throttles. This pass did not send a new live inbox message.

The checked-in `config/cloud_project_sharing.production.json` contains only gates
and public HTTPS routing. Its macOS build passed; source defaults remain disabled.
The same build argument is documented for iOS/Android, but their runtime and exact
released-client compatibility remain open. No update-policy/minimum-version change
was made. Prior native/Auto evidence is reused because its production boundaries
were untouched.

## Repeatable checks and rollback

From the repository, run:

```sh
python3 -m unittest discover -s tool/test -p cloud_rollout_contract_test.py -v
flutter build macos --debug --no-pub --dart-define-from-file=config/cloud_project_sharing.production.json
git diff --check
```

Exact candidate/package preparation, test logs and prior runtime ZIPs are retained
in the operation-owned local directory `/private/tmp/pro117-gap-release-20261014`.
Packaged focused/wider tests run with unittest discovery from its extracted
`packaged-tests/backend/app_api/tests`; real transaction execution uses
`run_packaged_transactions.py` and a disposable DynamoDB Local endpoint. The one
missing-archive setup case was rerun via `packaged-rollback-retry.log`; no test was
silently skipped. `legacy_upgrade_cases.py` and `replay_previous_live.py` record
source-protocol/storage replay evidence, not released-client execution.

Disable scheduling then sending on a new sender blocker. Preserve all grants,
requests, leases, accepted emails, publications, reservations and protected work.
Retain the current family-aware floor and dedicated signing key. A historical
stack template alone is not a safe email rollback: its Code reference predates the
actual previously live email metadata fix. Use the retained actual package or the
current corrected runtime and preserve infrastructure email activation deliberately.
See the current rollback runbook for the supported floor.

The wider App API run retains the known Toss test failure. Transformed candidate
and baseline validation retain the same four W2001 unused-parameter warnings.
Inherited analysis/OpenAPI findings were not represented as new failures or fixed.
Next: authenticated live corrected link acceptance, actual supported old-client and
mobile runtime validation, then peer review. These remain explicit release gates.
