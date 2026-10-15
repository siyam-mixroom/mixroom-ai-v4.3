# Focused acceptance and review closeout — 2026-10-15

The current Mac correction journey passed. The iPhone simulator library/Share UI
was inspected, and its retained-container path regression was corrected. Exact
released-binary compatibility and independent approval are still open gates.
This pass made no deployment, grant/project mutation or email-send operation.

## Executed

- One completed isolated macOS production-path journey: partial family preparation,
  invitations/People/requests UI, clean Owner Share without publication, protected
  Frozen download/reopening, Viewer effects/automation inspection and export,
  Editor immediate Auto exit with revision-2 acknowledgement and the same cache,
  manual revision-3 publication, downgrade around its completed receipt,
  restrictive acknowledgement, private work and editable independent copy,
  and delivery to the Viewer. Its 28 report steps are not 28 test cases.
- Five JUCE observations: 0.522–0.580 seconds advancement, 56–60 additional
  callbacks, nonzero peak output. Recursive Viewer source bytes, inventory and
  modification times match through listening/export/reopening. No mocked audio.
- **33 focused app checks** passed, including three new simulator-path regressions,
  physical-iOS relocation and restrictive metadata cases, Projects isolation and
  current reading of an older-source saved document. The separate one-test reader
  execution overlaps those 33 and is not counted twice. Two-file analysis is clean.
- **One reconstructed release-source contract** passed through the current backend,
  actual DynamoDB Local and Worker: ordinary legacy upload/list/download; explicit
  sharing; preserved Owner reads/local work; actionable unsupported writes/deletion;
  recipient exclusion; old local save. Source is `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`
  (+61), with current installed dependencies and fixture authentication. This is
  neither released +60 binary execution nor login/DAW/export UI validation.
- Current iOS simulator and normal macOS debug builds passed. The normal real-account
  Mac app was relaunched and its Projects screen inspected. Build artifact inventory
  hashes are recorded; source feature defaults remain disabled.

## iPhone runtime/layout result

iPhone 16, **iOS 18.6**, current 1.4.0+64 debug build. Physical iPad/Android were
left untouched at the user's request. Recent/Browse/Shared with Me and both corner
buttons fit the same top row. My Cloud, family search, Owner menus, existing Share,
People, View/Edit dropdown and the on-screen-keyboard layout were inspected.
The existing published Share panel opened without a preparation/upload prompt.
Screenshots contain no share URL, signed storage URL or credentials.

Updating the simulator changed its application-container UUID, leaving one retained
cache path at the old location. The new regression fails before the correction.
The metadata decoder now recognizes this same-user/same-simulator-device move,
preserving exact library suffixes, account/provenance/reduced access and all existing
validation. Other devices/users, physical/simulator crossing and traversal remain
rejected. This adds no persisted format or permission and changes no Mac path.
After installing again with data preserved, the recovery/access warning is absent.

The retained shared project reaches audio startup but displays **Audio couldn't
start**. Back returns safely to Projects. Simulator DAW/audio acceptance therefore
remains **blocked**, consistent with the earlier recorded input-open failure; this
pass does not establish its underlying audio cause or physical-device behavior.
No audio hardware/security setting was changed to bypass it.

## Released artifacts and remaining limits

The freshly downloaded official macOS +60 archive matches the earlier hash and
size; Sparkle verification succeeds. Apple `ditto` extraction was used. Three
explicit `codesign --verify --deep --strict` rechecks reject the arm64 signature.
An earlier apparent success was not reproducible and is not counted as a pass.
The directory-isolation probe also leaves SharedPreferences in the current profile.
The binary was not run, modified, re-signed or installed over the current app.
Only owned duplicate archive/extraction files were removed; hashes/results remain.
Official mobile policy remains minimum 1.1.0/latest 1.2.3; no policy was changed.

Actual supported released clients, complete physical-device runtime acceptance,
the two unavailable historical rollback archives, independent peer review and
merge/release approval remain explicit gates. Andrew is already requested on PR
92; no independent review is represented as completed by this work.

## Retained evidence and repeatable commands

Earlier broad counts in the [PR baseline](../pro117_final_pr_20261015/README.md)
and [backend alignment](../pro117_backend_alignment_20261015/README.md) are reused,
not freshly executed here. No scheduling/lifecycle code changed; full timer/native
and unrelated SDK/proxy suites were not repeated. The fresh immediate Auto-exit
case is recorded separately. Inherited Toss, analysis/OpenAPI/SAM findings remain
as documented; successful focused analysis does not erase wider inherited findings.
The automatic documentation checker flags five broad audio/build/AI watch matches;
`docs-applicability.json` records why those contracts remain unchanged. This is an
explicit manual applicability review, not a claim that the automatic check passed.

With the pinned toolchain from the testing playbook:

```sh
flutter test --no-pub test/project_library_paths_test.dart test/released_project_file_compatibility_test.dart test/projects_cloud_multiselect_test.dart
dart analyze lib/helpers/project_library_paths.dart test/project_library_paths_test.dart
DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=true DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION=true OWNER_NATIVE_AUTOMATIC_FOREGROUND=false node tool/run_owner_cloud_native_verification.mjs
python tool/run_released_cloud_contract_verification.py
flutter build ios --simulator --debug --no-pub --dart-define-from-file=config/cloud_project_sharing.production.json
flutter build macos --debug --no-pub --dart-define-from-file=config/cloud_project_sharing.production.json
```

The native command also requires the explicit restoration profile and isolated
Flutter/Python/DynamoDB paths; see the testing playbook. This run restored the normal
real-account profile, rather than the bare disabled profile. Private complete logs,
checkpoint and test resources are under `/private/tmp/pro117-final-acceptance-20261015`.
Repository evidence contains sanitized measurements, source comparisons, screenshots
and artifact hashes. Native services and owned keep-awake resources were finalized.
