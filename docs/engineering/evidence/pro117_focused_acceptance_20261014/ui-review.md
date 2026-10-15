# Sharing UI review — 2026-10-14

The earlier visual pass missed the post-Copy controls. This review corrected that
state and a separately reproduced action-menu clipping defect. It does not certify
unrelated app UI or unexecuted mobile runtime behavior.

| Surface | Reviewed states | Evidence |
| --- | --- | --- |
| Owner Share / Export | Existing published snapshot, local preparation, failure/Retry, no automatic republish | Actual macOS panel; production responsive renders; native acceptance |
| Invitation / People | View/Edit selector, submitting, conflict, historical confirmation, public identity/Owner row, long paginated list and role actions | 84 sharing/menu/card/notice checks; long-list-end renders |
| Link settings | Restricted/Anyone, Copy, copied outcome, disabled/unconfigured/error, Enable/Disable/Reset confirmations | 26 link/responsive checks; actual macOS post-Copy capture; phone/tablet/desktop renders |
| Access requests | Ready/pending/declined/approved/error, View/Edit approval confirmation, switch account | Production link/request/approval renders |
| Projects | Recent/Browse/Shared, family expansion, Owner/role labels, draft/cloud status, search and source/member menus | Sharing UI renders; current real-account Projects inspection |
| Cloud deletion | Member/group wording, Cancel/Delete hierarchy | Owner deletion confirmation renders |
| DAW access menu | Manual/Auto, dirty/saved/uploading/conflict/recovery, downgrade/revocation, disabled actions | All 26 rendered save/access states at 320/768/1280; 16 passing menu/notice checks after padding fix |
| Notice / recovery | Upright compact banner, separate transient notice, large text, Frozen recovery | Production renders; actual #169 Recovery details; completed native journey |
| Keyboard / long content | Focused recipient and send control above keyboard; final collaborator reachable at 1.6 text scale | `share-keyboard-visible-phone.png`, `people-list-end-phone.png` |

The Copy-link reference is Figma node `858:30707` in file
`D69q61kQxsnUPSLCkQu9rb`. Its 18-pixel icon matches the existing local SVG
byte-for-byte. The primary Copy control remains 48 pixels; secondary controls use
44-pixel targets and neutral existing colors with explicit 12-pixel separation.
Explicit standard density preserves those sizes in the compact desktop theme.

The action-menu correction accounts for the existing renderer's 12-pixel end
padding and 2-pixel gaps; six actual rendered-geometry checks failed before the
fix and pass afterward. No global glass component, save lifecycle, authorization
or backend behavior changed for these UI corrections.

[Actual corrected macOS post-Copy state](actual-macos-post-copy.png).
Phone/tablet screenshots are production widget layout evidence, not runtime
validation. 110 distinct checks in this UI review overlap earlier evidence; 42
additional successful executions are repeats. The macOS normal real-account
build passes and is running with the corrected panel open. Analysis of corrected
widgets/tests has no findings. No push or remote PR was created.
