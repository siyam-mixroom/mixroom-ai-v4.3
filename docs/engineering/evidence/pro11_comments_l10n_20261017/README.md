# Comments localization follow-through — 2026-10-17

The comments UI uses the app's existing `L10n` mechanism for English, Korean and
Japanese. Both translated comments catalogs now contain the same 142 keys, with
matching interpolation parameters. English resources retain the existing
English-key fallback; all 142 are checked through the actual locale resolver.

Filled missing private-AI retry and executor failure messages, pending cloud
handoff status, copy/export/recovery warnings and the Japanese bundle warning.
Reply counts use full localized phrases. Known comments exceptions displayed
by copy/export catches retain localized action labels without Dart exception
prefixes. Unknown error data, user-entered names and original comment text are
preserved. These changes add no controls or backend/storage contracts.

Verification: 86 affected tests pass across comments UI, private assistance,
translation menus/confirmation, privacy settings and shared localization. Scoped
analysis passes. Tests verify locale switching, singular/plural replies,
profile and deletion dialogs, retry/errors, interpolation, real V3 rollback
message classification, original text retention and existing private/offline
workflows. See test log (local artifact) and analysis (local artifact).

Selected rendered checks: Korean list (local artifact),
Japanese list (local artifact),
Korean AI error (local artifact),
Japanese AI error (local artifact),
Japanese translation options (local artifact),
Japanese narrow confirmation (local artifact),
Japanese macOS-width privacy setting (local artifact).
The translation fixture deliberately makes optional cache storage unavailable,
so its localized nonblocking save notice is expected.

These are Flutter widget renders on macOS, including native host fonts for
Japanese test fallback. This pass does not claim new provider, cloud or physical
device acceptance; the [final macOS audit](../pro11_final_macos_20261017/README.md)
and its manual keyboard/mobile boundaries still apply. The ordinary macOS debug
build is rebuilt for manual testing; no deployment or feature-flag activation.
