# Easier Share and optional plugin audio — 2026-10-15

The Owner Share flow no longer requires a separately prepared Frozen/compatible
mix. Sharing publishes the intact canonical project through the existing verified
pipeline. Current compatible audio is included; stale projections are omitted.
The active capable DAW attempts audio preparation automatically before a fresh
snapshot, using its existing renderer and staged/locked commit. Missing/partially
restored plugins or render failure leave source sharing available with a localized
playback notice. Saved siblings are never rendered through the wrong native graph.
Projects shares directly without opening a DAW merely to render.

Invitation controls precede the informational notice, including on narrow screens.
Existing published Share resolution remains immediate and does not render/upload.
Recipients retain the existing unavailable-plugin playback protection. Editor
publication and independent-copy compatibility checks remain enforced. This
explicit UX decision supersedes the earlier mandatory compatibility check for
Owner sharing only; it does not promise plugin-free playback without valid audio.

## Safety and recovery

- Optional preparation runs only for new snapshots; pending immutable operations
  and completed receipts skip it and reuse the same bytes/operation.
- Session/account cancellation and source-write policy are checked throughout
  automatic rendering and again under the existing locked compatibility commit.
  Cancellation/denial cannot become an optional-render warning.
- Automatic preparation stages audio beside the project. It does not create a
  family member, reset the synced baseline, request an Auto upload or publish on
  its own. Existing limits, hashes, bindings, authorization and receipts remain.
- Malformed source containers still fail before initialization in both relaxed
  Owner sharing and strict compatibility modes. Plugin settings remain canonical.
- Playback guidance is UI state, not permission, revision or persisted schema.
  A guidance-read failure cannot turn an acknowledged publication into failure.

## Executed evidence (overlapping executions, not one summed total)

- **181** Owner/family/Share UI/localization suite checks passed.
- **74** family/Editor/plugin-compatibility/localization executions passed; these
  overlap the earlier family/localization checks.
- Final affected-boundary rechecks: **22** family/localization, **33** Editor
  publication, **six** malformed-source mode cases, and **one** full real-service
  preparation-to-Share widget handoff passed. These are overlapping rechecks.
- **12** final production layout cases cover English/Korean/Japanese, 320×568,
  640×360, 768×1024 and 1280×800, enlarged text, long lists and keyboard access.
  Earlier 12 renders were repeated after placing the notice below invitations.
- Analysis retains **193 inherited warnings/infos, zero errors**. No diagnostic
  falls on newly added/replaced lines. Final Share-panel analysis is clean.
  Changed-line/doc whitespace checks pass.

The new regressions cover source-only Original/Frozen sharing, optional audio
capture before initialization, actual bundle contents, stale audio omission,
unchanged plugin state, unavailable-plugin recipient playback, cancellation,
retained-operation retries and unchanged Editor compatibility enforcement.
The first new widget handoff attempt exhausted its 150-frame poll without a
preparation error. A bounded 300-frame poll (stopping immediately on an actual
error) passed with one initialization/PUT/completion and no republishing. Its
failed attempt is retained and excluded from passing counts.

Reviewed renders include phone notices in all three languages, Korean tablet and
Japanese desktop, plus constrained landscape. Existing host-font fallback artifacts
in unrelated Japanese controls are layout-test limitations, not new runtime proof.
These are production-widget renders, not mobile runtime or installed-plugin proof.

No new native/JUCE, installed third-party plugin, physical mobile, provider or
released-client execution is claimed. Native rendering itself reuses the existing
implementation; the new automatic invocation still needs capable-host acceptance.
No app was restarted/rebuilt/installed, and no deployment, production setting,
email, push or PR update occurred. The running app does not contain this source
correction yet. Existing protected recovery/rollback floors remain unchanged.

## Reproduction

Use the recorded Flutter SDK and test configuration. Commands are:

```sh
flutter test --no-pub --reporter expanded test/owner_cloud_publication_test.dart test/cloud_project_family_preparation_test.dart test/cloud_project_sharing_ui_test.dart test/cloud_project_localization_test.dart
flutter test --no-pub --reporter expanded test/cloud_project_family_preparation_test.dart test/editor_cloud_publication_test.dart test/project_compatibility_service_test.dart test/cloud_project_localization_test.dart
flutter test --no-pub --reporter expanded test/cloud_project_family_preparation_test.dart test/cloud_project_localization_test.dart
flutter test --no-pub --reporter expanded test/editor_cloud_publication_test.dart
flutter test --no-pub --reporter expanded test/owner_cloud_publication_test.dart --plain-name 'preparation explains malformed'
flutter test --no-pub --reporter expanded test/owner_cloud_publication_test.dart --plain-name 'confirmed preparation continues to Share'
CLOUD_UI_REVIEW_ARTIFACTS=<private-output> flutter test --no-pub --reporter expanded test/cloud_project_ui_layout_test.dart
```

Logs, reviewed renders and source/artifact hashes are adjacent. Exact before-copies,
full render set and local correction diff are retained at
`/private/tmp/pro117-sharing-playback-ux-20261015`. No raw share token, credential,
signed storage URL or customer record was used for these checks.
