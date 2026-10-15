# Browse startup — 2026-10-16

Projects now opens on Browse with On Device selected, as requested. Recent remains
first visually; tab order is unchanged. The initial PageView index comes from the
same visible-tab list as selection/swiping, avoiding a highlighted Browse tab with
the wrong page underneath. Demo-only and flag-off defaults remain unchanged.

34 focused checks pass, including six new startup/transition cases at 320/768/1280
with cloud on/off. Existing checks cover explicit Recent access, pending/corrupt
history, protected recipient card status, confirmed deletion, navigation gates,
normal and enlarged localized headers. Tab changes do not create history entries.
Affected analysis has zero new findings (five inherited production infos unchanged).
Phone/desktop production-widget renders were visually inspected. This is a Dart
navigation default change shared by macOS/iOS/Android, not new device runtime proof.
No backend/deployment, live data, email, publication or permission change occurred.

```sh
flutter test --no-pub test/cloud_project_sharing_ui_test.dart --name 'Browse defaults|final navigation|Recent|Figma reference Recent|Editor draft status|flag-off navigation|disabled cloud|library header'
```

Source/log/render hashes are retained in [results.json](results.json). Full logs and
recoverable pre-change files are in `/private/tmp/pro117-browse-default-20261016`.
