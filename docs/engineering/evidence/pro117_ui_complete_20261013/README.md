# Complete branch UI review — 2026-10-13

All work is local on `pro-117-shared-cloud-projects`. Production entry switches are
still disabled. The live Figma references and the supplied Local/Can Edit/View Only
cards guided the review; app components and supported responsive navigation were retained.

## Scope and result

[Review inventory and source hashes](review.json) cover Projects navigation, source
menus, Recent/device/cloud/shared cards, collapsed/expanded families, preparation,
Share/Export, invitations, People/role/removal menus, links, requests/decisions,
opening/conflict notices, DAW role/save/access states, recovery, read-only effects,
copy/export and disabled editing controls. Figma-matched SVG assets retain their
existing files and rendered geometry. No new icon set or UI framework was added.

The final evidence contains 365 production renders and 214 distinct passing app
checks. The 96-check card/family and later 85-check metadata rechecks overlap those
checks; six recovery cases include three new 160% text cases. Phone/tablet evidence
is rendering, including long names, lists, keyboard and larger text, rather than
mobile runtime verification. Native execution consists of a completed 19-step
restart/recovery journey (nine pre-restart + ten final steps) and the completed
23-step full sharing UI journey. The initial mouse-pointer collision is retained
as a diagnostic failure and is excluded. Test gestures now use separate pointer IDs.

JUCE transport exceeds 250 ms in every measured run, callbacks increase and output
is nonzero. Recursive source inventories/hashes/mtimes stay equal in protected
listening, effects/export and recovery scenarios. Both runners restored the ordinary
disabled build and released their owned services/keep-awake assertions.

Scoped analysis remains at 192 inherited findings, with no introduced findings.
Documentation and whitespace checks pass. Backend/protocol/accounting and production
Auto scheduling did not change; matching corrected backend and unaffected native
reader evidence is reused. Known Toss/OpenAPI findings and platform/release/provider
verification gates remain separate. Broad documentation watch rules matched unchanged
native/audio/AI boundaries; their existing documentation remains applicable, as
recorded in the review. None of those unrelated files was edited by this review.

## Repeatable checks

Use `/private/tmp/mixroom-flutter-3.47.4/bin/flutter` with Dart 3.13.3 and
`DASH__SUPPRESS_ANALYTICS=true`. The optional render roots belong to the operation:

```sh
CLOUD_SHARING_UI_SCREENSHOTS=/tmp/cloud-ui/sharing \
CLOUD_DIRECT_ACCESS_UI_SCREENSHOTS=/tmp/cloud-ui/direct \
CLOUD_ACCESS_UI_SCREENSHOTS=/tmp/cloud-ui/access \
CLOUD_LINK_UI_SCREENSHOTS=/tmp/cloud-ui/links \
CLOUD_PUBLICATION_VISUAL_ARTIFACTS=/tmp/cloud-ui/banners \
CLOUD_UI_REVIEW_ARTIFACTS=/tmp/cloud-ui/stress \
flutter test --no-pub \
  test/cloud_project_sharing_ui_test.dart test/cloud_project_ui_layout_test.dart \
  test/cloud_project_direct_access_test.dart test/cloud_project_access_management_test.dart \
  test/cloud_project_link_sharing_test.dart test/shared_project_access_banner_test.dart \
  test/daw_viewer_effect_inspection_test.dart test/projects_cloud_multiselect_test.dart \
  test/projects_family_group_contract_test.dart test/project_family_group_test.dart \
  test/daw_project_access_test.dart
```

Use the existing `tool/run_owner_cloud_native_verification.mjs` with its isolated
Python/DynamoDB/Java/Node toolchains, as recorded in the testing playbook. Run either
`DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION=true` or
`DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=true`; do not attach an accessibility
inspector during the run. Inspect saved screenshots. No real user data or email is used.

All render/log files are retained at the operation root recorded in `review.json`.
Selected desktop/mobile images and completed native/source comparison reports are
stored here. Share tokens, signed URLs, bearer values and provider credentials are absent.
