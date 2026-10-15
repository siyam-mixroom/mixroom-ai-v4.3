# Reported family-card correction — 2026-10-16

A single published mix was rendered as a full expandable family with a second
complete card inside. Owner/title/role appeared repeatedly. The member helper also
looked only for recipient caches, so an Owner's ordinary associated local project
could be labelled Not on device. Two focused tests reproduce these defects before
correction; the before screenshot matches the reported layout.

Single-member groups now use one project card, without expansion or the redundant
count row. Real multi-member families retain expansion and exact member actions;
the parent shows Owner/role once. Owner device freshness uses its real local
binding and accepted baseline, and unknown stays unknown. A lone surviving Frozen
retains the group and distinct member names. Open uses the existing conflict path;
confirmed cloud deletion uses the existing group transaction and protection.

The public Owner label comes from profile display data, with the existing username
fallback; no raw account-ID display fallback was found. No customer record was read
or rewritten to guess whether the screenshot's public name was intentional.

## Verification

156 distinct affected checks pass, including 16 new regressions, with no skips.
The first run passes 150 checks; the subsequent 20-case navigation/shell run adds
six distinct cases and repeats 14. A one-case settled-conflict rerun also overlaps. Tests cover one/multiple members, Owner/Viewer/Editor, phone/tablet/
desktop, surviving Frozen, menu/confirmation restrictions, ordinary Owner presence,
no content fetch before conflict choice, and unchanged local file bytes.

```sh
flutter test --no-pub test/cloud_project_sharing_ui_test.dart test/cloud_project_ui_layout_test.dart test/projects_family_group_contract_test.dart test/project_family_group_test.dart --concurrency=2
flutter test --no-pub test/cloud_project_sharing_ui_test.dart --plain-name 'single Owner member Open menu preserves local-cloud conflict choice'
flutter test --no-pub test/cloud_project_sharing_ui_test.dart test/shell_segmented_glass_test.dart --name 'library header|single surviving Frozen|single Owner member Open menu|local-only library|segmented bar|single option can wrap'
```

Set `CLOUD_SHARING_UI_SCREENSHOTS` for renders. Compare production analysis with the
saved pre-fix file in the same source folder: five inherited infos before/after,
zero new findings, zero affected-test findings. Source/log/image hashes are in
[results.json](results.json). The recoverable checkpoint and full logs remain in
`/private/tmp/pro117-family-card-correction-20261016`.

These are production-widget renders using real fonts, not fresh native runtime or
JUCE evidence. No backend/protocol, publication, accounting or permission change
is required. No deployment, live grant/project mutation, email or source-data
migration occurred. The shared one-card renderer retains current verified opening.
The prior broad statement that all UI was good was stronger than this evidence.

Enlarged-text inspection also reproduced split English navigation words at
320 width/1.6x text. The existing full-width accessibility fallback now triggers
when a Latin word would fragment. The 20-case follow-up covers English/Korean/
Japanese at 1/1.6/2x, normal-size widths, shell geometry and affected Frozen/menu
renders. The corner buttons stay at the top. This adds no navigation surface.

![Reported layout reproduced](before.png)
![One card after correction](single-owner-desktop.png)
