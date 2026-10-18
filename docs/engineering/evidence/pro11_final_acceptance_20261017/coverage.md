# PRO-11 acceptance coverage

This maps the implementation plan's exact C01–C25 scenarios to evidence from this
run. **Pass means available automated/isolated native coverage, not unrestricted
production or physical-device acceptance.** Open release checks are explicit.
All test paths below are relative to repository root unless marked as logs.

| ID | Coverage in this run | Remaining release check |
| --- | --- | --- |
| C01 | Local model/store/controller tests; `native-local.log` and cloud bootstrap offline restart; preserved local drafts, replies, edits, status and playback. | Physical OS suspension/restart. |
| C02 | `project_comments_ui_test`, timeline interactions and editor panel/chat/bottom-control suites; native settings, tool, hide/show, composer/draft restoration. | Physical phone/tablet keyboard and safe-area behavior. |
| C03 | `audio_timeline_interactions_test`, anchor/split tests, native placement and existing-pin workflows. | Physical multi-touch/IME and gesture acceptance. |
| C04 | All 14 fresh Figma renders; comparison page; 50 UI/layout tests, native local/cloud/AI captures, long Korean/Japanese component states. | Physical keyboard/rotation/device chrome; no claim of full-screen pixel equality. |
| C05 | `project_comments_cloud_post_test`, actual DynamoDB integrations; native post independent of music publication and lost receipt retry once. | Live configured network/auth behavior. |
| C06 | Cloud read/controller tests and native `incomingReadsDuringRetry=0`; actual server snapshot isolation. | Two deployed devices: A posts, B unchanged until reopen. |
| C07 | Actual DynamoDB concurrency/change/status/import suites; cloud outbox/controller conflict/draft recovery tests. | Live simultaneous accounts and network latency. |
| C08 | Cloud post/import/replies/status tests; native offline restart, dependencies and exactly-once receipt recovery. | OS process kill with production storage/network. |
| C09 | Actual handler/DynamoDB access checks for Owner, Editor, direct/link Viewer and workspace membership; Dart caller-entitlement handler integration. | Deployed personal/team/share auth flows. |
| C10 | Personal/team publication/handoff, cloud store/portability/replacement tests, native first publication and canonical Frozen reuse. | Live cross-device personal-to-shared conversion. |
| C11 | Auth/lifecycle/maintenance tests, account/session/read binding tests; native logout/account clear. | Actual membership expiry/revocation/account removal propagation. |
| C12 | Cloud read/replacement/queue permission tests; downgrade retains commenting but never grants source writes; account-bound offline storage. | Live Editor-to-Viewer transition. |
| C13 | Anchor resolver, split inheritance and timeline interaction regressions; move/trim/reverse/stretch/duplicate/delete/Undo identity handling. | Physical gesture variants; no inferred orphan remapping. |
| C14 | Stable missing/duplicate IDs in resolver/project/bundle tests; old-source new/legacy project round trips. | Cross-device native legacy fixtures. |
| C15 | Cloud post/import/anchor tests; original context and unsaved/current-revision availability guards. | Live newer music publication observed on another device. |
| C16 | `project_comments_cloud_replacement_test`, version restore, persistence/copy/cache suites; native real downloader/checksum/recovery and pending work/offline reopen. | Production download/storage interruptions. |
| C17 | Frozen creation/open/portability/import tests; native same-family verified publication/download, member-isolated pins/drafts and offline switching. | Actual compatibility-device/member links. |
| C18 | Portability/store/bundle/copy tests; native portable export/import and independent copy; no private cache/journal/draft leakage. | File exchange through actual released apps. |
| C19 | Bounded/malformed/recovery/filesystem tests across store, caches, import, HTTP and handlers; native offline/bootstrap/provider error and explicit retry states. | Real disk exhaustion and production rate/deadline behavior. |
| C20 | Assistance/cache/session/V3 regressions; native correct target, private preview, explicit once-only Apply, compound Undo/Redo, rollback, opening settlement and zero-request restore. | Real configured provider and physical navigation. |
| C21 | Translation service/cache/UI tests; native manual/override/automatic, original toggle, offline cold restore, edited source/error states. | Provider linguistic quality and physical IME. |
| C22 | Profile validator/capacity/hydration/access tests, final read-only credential contracts; native synthetic photo and read-only preview, image fallback UI. | Deployed S3/R2 signed reads and current account/profile updates. |
| C23 | Capture privacy/consent/queue/backend tests; actual local handler with 14 events and Apply/Undo joins; conditional S3 fixture, deletion fence, no generated private answer capture. | Deployed storage/IAM/retention/account-deletion behavior. |
| C24 | Both unpatched older-source readers plus mixed-version round trips; released-source cloud consumer; canonical-history retention for legacy writes and protected existing-route contracts. | Actual released binaries and deployed older-client music workflows. |
| C25 | New/existing local/personal/team/shared fixtures across import/post/read/publication/cache suites, native first-publication/reopen workflows and legacy projects. | Final live new/existing two-device journeys after rollout. |

The aggregate results and fixture limitations are in [README.md](README.md).
Historical step evidence remains available from the implementation plan; this
matrix does not convert historical/source-level evidence into a physical test.
