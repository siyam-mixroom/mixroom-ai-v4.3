# Follow-up implementation review — 2026-10-17

Reviewed translation, profile presentation and consent-aware capture against the
implementation plan and completion evidence. Before review changes, every runtime
source hash matched the completed cold-process native run.

Two concrete boundary failures were reproduced and fixed:

1. **Off-screen automatic translation.** Opening an 80-message thread requested
   all 80 translations because every reply was mounted. Threads now use lazy
   rendering with no scroll prefetch; discussion lists also disable prefetch.
   The regression verifies that hidden replies do not generate, scrolling loads
   newly visible replies, and distant replies remain untouched. The established
   card layout, composer and translation queue/cache remain unchanged.
2. **Full profile pages.** A valid page can contain 100 distinct message authors
   plus the authenticated caller. The reader's 100-profile bound discarded that
   entire presentation map. Its bound now permits 101. A two-page regression
   verifies all 199 authors plus the caller remain hydrated. Discussion data and
   permission authority are unaffected.

The existing large-text test now verifies real scroll extent and movement rather
than requiring a particular scroll widget class.

| Verification | Result |
| --- | --- |
| Affected client regressions, 14 files | 483 passed |
| Backend capture/consent/profiles/users/comments | 79 passed |
| Current-source native macOS comments journey | Passed: authoring, replies, reopen, bundle round trip and advancing playback |
| Scoped analysis, 39 files | Zero errors; zero new diagnostics |
| Documentation and diff checks | Passed |

The completed source-matched backend and AI-handler/native results in the parent
directory remain applicable: no backend, capture, provider, consent or storage
implementation changed in this review. Its live-service and physical-device
release boundaries remain unchanged. No deployment or feature activation.

Commands, hashes and outcomes are recorded in summary.json (local artifact).
Reproduction logs show the original failures; retained attempts also record test
fixture corrections and the obsolete widget-class assertion. The final regression
and native runs are clean. Native testing uses isolated files/preferences and
rejects network calls. The ordinary debug build is restored after acceptance.

Reviewed current native captures:
thread (local artifact),
list (local artifact),
profile preview (local artifact).
