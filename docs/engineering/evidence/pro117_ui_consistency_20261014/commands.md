# UI consistency verification

Use Flutter 3.47.4 / Dart 3.13.3. Set the six optional screenshot environment
variables documented in the testing playbook to operation-owned directories.

```sh
flutter test \
  test/cloud_project_ui_layout_test.dart \
  test/cloud_project_direct_access_test.dart \
  test/cloud_project_link_sharing_test.dart \
  test/cloud_project_access_management_test.dart \
  test/cloud_project_sharing_ui_test.dart \
  test/shared_project_access_banner_test.dart --reporter expanded

dart analyze \
  lib/widgets/cloud_project_share_panel.dart \
  lib/widgets/cloud_project_access_panels.dart \
  lib/widgets/cloud_project_link_controls.dart \
  lib/widgets/cloud_project_preparation_panel.dart \
  lib/widgets/cloud_project_share_export_panel.dart \
  lib/widgets/cloud_project_notice_dialog.dart \
  lib/screens/projects.dart lib/screens/audio_editor.dart \
  test/cloud_project_access_management_test.dart \
  test/cloud_project_direct_access_test.dart \
  test/cloud_project_sharing_ui_test.dart test/cloud_project_ui_layout_test.dart

git diff --check
```

The macOS build uses `flutter build macos --debug --no-pub --target=lib/main.dart`
with the existing operation-owned real-account define file. Its configuration
hash is in `review.json`. Do not substitute an integration-test target or change
production configuration merely for this visual review.

The final six-suite run passed 162 distinct checks. The 68-check library rerun
and two focused deletion checks overlap this total. Analysis reports 193 existing
warnings/info and no errors; no diagnostic is on an edited line. The broad docs
watch check flags existing architecture documents; unchanged-contract reasons
are recorded individually in `review.json`. Final audit and testing playbook
contain the current UI behavior and evidence links.

Inspect all production renders, then the actual desktop app. Phone/tablet renders
exercise layout only. Confirmation inspection must cancel before committing
access, link, request or deletion changes. Unchanged backend/audio/Auto evidence
is reused separately and is not counted as a newly executed native journey.
