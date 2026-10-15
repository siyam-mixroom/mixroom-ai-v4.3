# Sharing localization acceptance — 2026-10-14

Local source changes cover the supported English, Korean and Japanese locales.
543 initial resource entries grew to 544 after visual inspection caught a missing
error-description key. Existing L10n now serves app-owned labels, dynamic errors,
accessibility text, roles, request/link controls, cards/navigation, and family
preparation/recovery status. User-entered names and canonical titles stay data.

The first affected run passed 111 app checks. Follow-up runs passed 23 selected
translation/request/layout cases and 79 sharing/translation checks after correcting
four parenthesized request-description paths and unavailable-person fallbacks.
These replays overlap; counts must not be added together as unique checks.
Twelve locale/viewport cases cover English/Korean/Japanese at 320/640/768/1280
widths and text scale 1.6. Four Japanese cases were recaptured with the installed
system Japanese face because the isolated widget engine lacks normal CJK fallback.
The 102 resulting captures contain synthetic profiles/projects; representative
screenshots are retained here. Screenshots are production-widget layout evidence,
not mobile runtime or an actual-app Japanese-font claim.

Visual review found and corrected English leakage in request descriptions and an
error notice, plus Japanese headings that wrapped awkwardly. Menus, People lists,
keyboard-constrained sharing, preparation, request/review, conflict/error, and
Share/Export renders were inspected across the supported locale/width captures.
Long project names intentionally ellipsize; required descriptions/actions wrap or
remain scrollable. No new layout exceptions were reported.

348 focused cloud backend tests pass. 36 actual DynamoDB Local cases exercise all
nine logical email event types (including role variants) through the production
scheduled handler, loopback HTTP provider, regional locales, acceptance/replay,
disable, retry, suppression and uncertain outcomes. No live messages were sent.
Names/titles are escaped in HTML and locale fallback remains English. Public
handoffs negotiate supported browser languages and keep generic no-lookup pages.

The normal real-account macOS debug build passes. Source defaults are unchanged.
Analysis retains the previous 193 findings for the same scope and zero errors;
including the existing FX file reports 40 additional existing diagnostics. SAM
lint, docs freshness and whitespace checks pass. Unchanged OpenAPI retains its
eight inherited missing-response findings. The prior wider billing/Toss failure
is not rerun or reclassified by this presentation pass.

The previous completed native recovery/publication/permission journey and Auto
interval evidence are reused for matching source boundaries, recorded in
`reused-evidence.json`. No additional native audio journey was needed for these
presentation changes. Mobile runtime, actual-app Japanese font rendering, exact
released-client compatibility, live localized provider/inbox delivery and peer
review remain separate gates. Production config/scheduled delivery is untouched.
Nothing has been pushed or deployed.

See `checks.json` for source/build archive hashes and current outcomes. Archives
are local source packages; build/tests validate current sources, not a separately
extracted archive replay. `source-hashes.json` records runtime/test paths and
`local-review.json` records the local-only cloud review snapshot.
