# Comment names and controls — 2026-10-18

The [subsequent manual UX review](../pro11_ux_independent_20261018/README.md)
supersedes the icon sizes and header spacing below. Username preference and
reply-send contrast remain in place.

Corrections from the user's macOS screenshot:

- Names now prefer the supplied username over `displayName`, with a trimmed,
  nonempty display-name fallback. Cloud profiles already supplied the username;
  no backend or account-data change was needed. Historical attribution remains
  attached to its original author.
- Light-card action rows are 28 px instead of 32 px, vertically centered with
  13 px author text. This removes the excess header-to-message gap while keeping
  full-width message bodies and two-line long-name handling.
- Resolve glyphs are 20 px. Resolved state is opaque Mixroom blue (`#0082FF`)
  in both light cards and the sidebar. SVG opacity is controlled once by the
  widget, so the selected color is not faded by a second asset opacity.
- Bottom composer and desktop tool comment glyphs are 20 px instead of 24 px;
  timeline tool glyphs use the normal requested tool size. Hit areas are retained.
- The light reply composer explicitly uses a dark-blue send arrow instead of
  inheriting the dark editor theme's pale foreground. Sending still follows the
  existing write permissions, draft and posting behavior.

## Verification

| Check | Result |
| --- | --- |
| Comments UI suite | **35 passed** (log (local artifact)); username/fallback, shared Owner/Editor/Viewer hydration, header gap, actual reply submission, resolve/reopen, long names and EN/KO/JA layouts. |
| Affected regressions | **297 passed** (log (local artifact)); timeline, controller, cloud reader/profile capacity, translation, assistance and localization. |
| Focused analysis | **No issues** (log (local artifact)); changed comments widget and both test harnesses. Analysis including the two large editor files has zero errors and retains existing warnings/infos. |
| Native macOS journey | **Passed** (log (local artifact)); typed reply, visible send, post, resolve/reopen, sidebar/count, persistence, bundle round-trip and advancing JUCE playback (3.024 seconds / 71 callbacks). |

Visual inspection covers the username/reply card (local artifact),
narrow Korean at 2× text (local artifact), actual
native reply arrow (local artifact) and
native resolved card/sidebar (local artifact).

The native fixture is the actual macOS editor with signed-out/offline services,
an isolated project/preferences root and the existing QA bundle identity.
Authenticated role checks use deterministic server-profile fixtures. This UI
increment makes no claim of another live provider, backend deployment or physical
mobile acceptance. No music, cloud permission, schema or synchronization changes.

The first added native assertion read before AppKit painted the send control;
the final test waits for that real frame before asserting color and clicking.
The completed QA process was stopped after verifying its QA-only bundle identity.
The user's ordinary app instances and open projects were left running untouched.
The ordinary macOS debug build is restored separately for manual retesting.
