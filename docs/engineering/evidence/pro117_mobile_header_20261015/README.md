# Mobile Projects header correction — 2026-10-15

The physical Android screenshots exposed a real navigation defect: the top bar forced at least 130 logical pixels per tab into the remaining space between the sort and refresh/select buttons. On a phone, auto-centering that scroll strip hid other destinations and clipped their labels. Earlier tests called ensureVisible before selecting a tab, so they did not establish simultaneous visibility.

The corrected narrow layout gives Recent / Browse / Shared with Me the full available width. Existing sort and refresh/select controls occupy a second row; Browse's source selector shares that row. Wider layouts retain the existing single-row glass bar. Layout decisions use actual constraints, safe-area insets and measured localized text. Normal labels retain the existing typography; wrapped labels grow vertically, and accessibility text that cannot fit two lines uses full-width selectable glass rows. The search field also grows with system text size after visual inspection exposed clipped enlarged hint text.

No navigation destination, cloud request, permission, project format, scheduler or production switch changes. The same Dart layout applies to iOS and Android. Existing flag-off navigation and Demo behavior remain covered.

Verification: a new no-scroll phone regression failed before the correction. The final affected sharing UI, glass-control and Projects suites pass 111 checks, including ten new header cases. They cover 320/412/768/1280 widths, all selected destinations, English/Korean/Japanese and 2× text, visible labels, text bounds, search line height and existing actions. Dedicated Japanese renders use the existing host-font test convention. Five existing analysis infos remain; no new findings. Whitespace checks pass.

Private operation directory: /private/tmp/pro117-mobile-header-20261015. It retains the source checkpoint, unsuccessful commands and successful reruns. Early compile errors were corrected; disk-space failures are not counted as successful runs. Only generated Android intermediates and stale generated kernel tracks were removed to recover space; source, evidence, user projects and device data were preserved.

The Android phone was disconnected by the user before installation of this correction; no new Android or iPad build is installed by this pass. The requested iPhone 16 simulator runtime result is recorded separately in checks.json. Rendered widgets are layout evidence, not a substitute for physical-device runtime testing.

The final iPhone 16 simulator build and launch passed. The actual authenticated Shared with Me screen was visually inspected with all three tabs readable; the user also reported “seems fine.” The full actual-account screenshot stays private; repository screenshots use controlled widget fixtures. No publication/audio journey or physical-device update is claimed by this UI pass. Dedicated Japanese rerendering passed two overlapping cases.
