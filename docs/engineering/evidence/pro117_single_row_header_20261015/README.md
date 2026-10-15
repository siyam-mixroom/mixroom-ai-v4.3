# Single-row phone Projects header — October 15, 2026

The header keeps **button / Recent / Browse / Shared with Me / button** in one row. Compact headers use 12-point labels, tighter gaps and the available header width; buttons retain their 48-pixel targets. The localized labels wrap when needed. Corner actions stay aligned to the first row even at larger text sizes. Browse's source selector stays below the header, with no empty second row on Recent or Shared with Me. Other segmented controls retain their previous font/line-budget defaults.

Executed: **112 affected checks passed** across sharing UI, segmented glass controls and Projects multiselection. The 13 header/localization cases and two separate Japanese-font renders overlap that total. Checks cover 320/390/412/768/1280 logical widths, all three selected tabs, first-row corner geometry, English/Korean/Japanese and 1×/2× text. Phone production renders were inspected; these are layout evidence, not fresh iOS/Android runtime acceptance. Five inherited analysis infos remain, with zero new findings/errors. Whitespace passes.

No save, permission, upload, cache, backend or lifecycle code changed. Unchanged backend, delivery and native-audio evidence from the parent PR is reused; those suites were not needlessly rerun. No deployment or real email send occurred.

```sh
flutter test --no-pub test/cloud_project_sharing_ui_test.dart test/shell_segmented_glass_test.dart test/projects_cloud_multiselect_test.dart --reporter expanded
CLOUD_SHARING_UI_SCREENSHOTS=/tmp/single-row-renders flutter test --no-pub test/cloud_project_sharing_ui_test.dart --name 'library header|library navigation and source menu'
CLOUD_SHARING_UI_LOCALE=ja CLOUD_SHARING_UI_SCREENSHOTS=/tmp/single-row-ja flutter test --no-pub test/cloud_project_sharing_ui_test.dart --plain-name 'library header stays readable in ja'
dart analyze lib/screens/projects.dart lib/widgets/app_shell_figma.dart test/cloud_project_sharing_ui_test.dart
```

The Japanese capture uses the existing test-only host font seam; app font configuration is unchanged. Private before/after source and detailed logs remain in `/private/tmp/pro117-single-row-header-20261015`.
