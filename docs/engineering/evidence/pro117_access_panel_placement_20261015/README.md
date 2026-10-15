# DAW access panel placement — October 15, 2026

Viewer access now occupies the existing AI-bar slot. The Viewer AI input, expanded chat history and floating expanded chat surface are suppressed, including after an Editor downgrade. The access/Owner panel retains its existing protected actions. Its real bottom dock is measured by Scaffold so both directly queued and helper-generated notices clear the dock at enlarged text sizes. Playback controls and permission guards retain their behavior.

Editors have no floating access overlay. Edit access, Owner, save status and the existing save-mode/publication/access/recovery/copy/export action menu appear first in Project Settings. The section uses existing localization and glass components. Save policies, journal formats, publication callbacks, permissions, Auto scheduling and cloud configuration were not changed. Ordinary Owner/local AI and bottom controls retain their previous placement.

## Verification

- 51 focused checks passed across the access placement, existing access banner, notice layout and DAW policy suites. Fifteen are new cases in the placement suite. No skips.
- Viewer notices, stable upright positioning and text scaling at 320/768/1280 logical pixels and 1×/2×; Editor Settings at the same widths in English/Korean/Japanese at 1.6×. Disabled publication remains disabled and recovery actions dispatch correctly.
- Three overlapping Japanese render cases additionally passed in a fresh process using the host Japanese font. This is a widget-render font seam, not a production font change or mobile runtime validation.
- Affected analysis reports the same 188 inherited findings as the previously recorded same-scope baseline, ignoring line movement: zero additions and zero errors. Whitespace checks passed.
- The existing native runner was updated to open Editor actions through Settings and to dismiss Settings before Back. It was analyzed; full native sharing/Auto/audio journeys were not rerun for this presentation-only change.
- The running iPhone 16 simulator accepted hot reload. Attempting the existing shared project stopped before DAW readiness with native audio diagnostic `engine_initialization/input_open`. It was safely returned to Projects. No actual loaded-DAW preview or playback is claimed. Screenshots here are production-widget layout evidence, not full native DAW or physical-device evidence.

No deployment, push, invitation/grant change, publication or email send was performed. The real-account macOS app was not restarted. The simulator remains at Projects.

## Repeatable commands

Use the repository's compatible Flutter/Dart SDK and existing dependencies:

```sh
SHARED_ACCESS_PLACEMENT_ARTIFACTS=/tmp/shared-access-renders flutter test --no-pub test/shared_project_access_placement_test.dart test/shared_project_access_banner_test.dart test/shared_project_notice_layout_test.dart test/daw_project_access_test.dart --reporter expanded
SHARED_ACCESS_PLACEMENT_ARTIFACTS=/tmp/shared-access-renders flutter test --no-pub test/shared_project_access_placement_test.dart --plain-name ' / ja' --reporter expanded
dart analyze --format machine lib/screens/audio_editor.dart lib/widgets/shared_project_access_banner.dart test/shared_project_access_placement_test.dart integration_test/owner_cloud_download_macos_test.dart
git diff --check
```

Source hashes are in `source-sha256.json`; executed counts and limitations are in `checks.json`. Private pre-edit source checkpoints and detailed operational logs remain outside the repository under `/private/tmp/pro117-access-placement-20261015`.
