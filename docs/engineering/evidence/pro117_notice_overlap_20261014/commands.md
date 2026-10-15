# Shared access banner / transient notice correction

```sh
SHARED_NOTICE_VISUAL_ARTIFACTS=/private/tmp/pro117-notice-overlap/renders flutter test --no-pub test/shared_project_notice_layout_test.dart test/app_toast_consistency_test.dart test/shared_project_access_banner_test.dart test/daw_viewer_effect_inspection_test.dart test/daw_project_access_test.dart test/editor_panel_ui_test.dart --reporter expanded
dart analyze lib/widgets/shared_project_access_banner.dart test/shared_project_notice_layout_test.dart lib/screens/audio_editor.dart
git diff --check
```

Build: `flutter build macos --debug --no-pub --target=lib/main.dart` with the existing private real-account define file. No configuration values or credentials are copied here. The corrected real-account app remains running for user testing.

The six renders were visually inspected at phone, tablet and desktop widths. They use actual production banner and popup components with enlarged text. The notice is above the measured banner, including when a Projects notice survives navigation. Existing ordinary-editor dock, keyboard, dismissal and action regressions remain in the 62-check total. No unrelated native timer journeys were rerun.

The first native review exposed default floating-widget rotation on each new location instance. The correction disables that animation, gives locations value equality, and tests repeated rebuilds/dock changes at intermediate animation frames. Clip-inspector actions now use disabled controls rather than relying only on downstream mutation guards.
