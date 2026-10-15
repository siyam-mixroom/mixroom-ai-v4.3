# Sharing QA corrections — 2026-10-15

Local corrections only. No PR update, push, deployment, configuration change,
production project mutation or email sending. The existing dirty tree is retained.

## Findings and disposition

1. **Preparation diagnostics:** reproduced missing/stale plugin renders reaching
   the generic uncertain-save message. Publication now raises a structured,
   localized compatibility requirement before reservation. Missing/malformed local
   project data also receives safe packaging errors without exposing paths.
   Verified renders still publish while canonical plugin state remains unchanged.
   The original QA bundle was unavailable; its exact exception is not established.
2. **Library:** pagination moved out of quota/sync settings. Next pages load near
   the list bottom; loading and Retry stay in the list. Three empty/non-visible
   continuations require explicit Load more; repeated cursors and timed-out
   requests stop visibly. Feature-off behavior retains its existing list structure.
   Rectangular glass bands did not reproduce in these renders. No speculative
   shader changes were made; native-GPU reproduction remains separate.
3. **Viewer FX:** the read-only path now participates in existing height reporting
   and desktop/tablet parent-inspector selection. Inline inspection remains
   scrollable. Mutation callbacks/native plugin windows remain unavailable, and
   a disposed selection cannot call back into its parent.
4. **Legacy Owner:** user-approved source-only comparison identified the deployed
   guard that rejects an omitted `member_kind`. Running that implementation in the
   existing regression reproduces 403 `OWNER_REQUIRED`. The corrected branch
   already accepts this legacy omission under all existing ownership/scope checks.
   Its unit and actual DynamoDB Local cases pass. **The live artifact is still
   uncorrected because no deployment was performed.** See deployed-comparison.txt.

## Executed verification

- **190 unique affected app checks:** a passing 188-check suite plus two added
  missing/malformed-file regressions. Eight final edge checks include those two
  and six overlapping cases. No skips.
- **14 focused backend checks** and **6 actual DynamoDB Local transaction checks**
  passed, including legacy HTTP publication/disabled status, session revocation,
  same-base concurrency and accounting invalidation. No production data used.
- **19 overlapping layout executions** passed: ten library cases and nine Viewer
  FX cases. Inspected phone/tablet/desktop library renders, scroll/pagination
  states, expanded families and enlarged-text FX views. These are production
  widget layouts, not fresh native-audio or mobile-runtime evidence.
- Affected analysis: 45 inherited warnings/infos, no new path/code diagnostics.
  Effects diagnostics were compared with the saved pre-correction source.
  Final packaging/localization analysis and whitespace checks also executed.
- Owned DynamoDB Local port 8971 was stopped after verification. No ordinary app
  build was replaced or user session restarted. PR review head remains
  `48eb8d3f4efe25c1f7f68b719e95c58c54715b5a`.

## Repeatable scope

```sh
flutter test --no-pub test/owner_cloud_publication_test.dart test/daw_viewer_effect_inspection_test.dart test/cloud_project_sharing_ui_test.dart test/cloud_project_localization_test.dart test/project_compatibility_service_test.dart
PYTHONPATH=backend/app_api/tests:backend/app_api/src python -m unittest test_cloud_project_owner_uploads
```

Real transaction cases are the first six non-artifact methods in
`test_cloud_owner_upload_dynamodb.OwnerUploadDynamoDBTests`, using the repository's
loopback-only `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` setup and fake local credentials.
The old protected-artifact replay was not rerun or counted in this correction.

Hashes: source-sha256.txt. Logs, recoverable before-copies and the approved deployed
source download remain in private `/private/tmp/pro117-qa-corrections-20261015`.
No raw deployment URLs, credentials, source ZIP or production logs are included.

## Native follow-up

See [focused native follow-up](../pro117_qa_native_20261015/README.md) for the
confirmed legacy Share publication, incomplete native reopening attempts,
verified normal-build restoration and prepared, undeployed one-module backend
candidate. Do not treat that partial run as native acceptance of all four issues.
