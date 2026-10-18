# PRO-11 comments UI alignment audit

Date: 2026-10-15–16 (Korea). Branch: `pro-11-project-comments`.

This pass reviews the new comments UI against the [14 retained Figma screens](../pro11_figma_visual_review_20261015/README.md)
and the existing editor's visual language. Production changes in this audit are
limited to `project_comments_ui.dart` and the comments overlay in
`audio_timeline_pro.dart`. Existing editor chrome, transport, track controls,
other tools, music rendering and resizable panel geometry were preserved.

## Direct comparisons

The comparison images contain original screenshot pixels, cropped and placed
side by side without scaling or redrawing. `make_comparisons.py` records the
crop rectangles; the manifest records hashes and source types.

- Phone card, composer and All Comments (local artifact)
- Landscape comments panel (local artifact)
- Full native editor and Figma: All Comments (local artifact)
- Full native editor and Figma: tool menu (local artifact)

Figma and current comments components (local artifact)

## Corrections

| Finding | Correction and check |
| --- | --- |
| Default Material icon-button hit padding consumed message width. The short reference message wrapped and inflated the card. | Keep the explicit local action sizes. The reference sentence fits on one line; the 352px-wide body is 97px high versus Figma's 98px. Avatar/text/reply insets follow the reference. |
| Replies were constrained by scroll-content height in a short project, despite empty visible space below. | Mount only the comments overlay at viewport level and convert row Y coordinates using the vertical scroll offset. A connected regression checks a visible reply and moving clip pins; fixed timeline pins stay fixed. |
| Landscape avatars and the header sat against the panel edge. | Add a 10px horizontal inset within the comments list, consistent with the Figma panel and surrounding panel content. |
| Enlarged Japanese All text could outgrow its fixed pill width. | Preserve minimum pill dimensions while allowing the localized label to grow. Test Korean/Japanese at 2x on a 320px viewport; keep headings on one line with ellipsis. |
| The native own-message menu used the default Material surface rather than the editor's glass menu. | Reuse `showEditorGlassMenu` for comment actions, filters and overlapping-discussion selection. Keep existing route anchoring, keyboard dismissal and editor surface styling; change no shared menu implementation. |

## Reviewed states

Actual renders were inspected for the first settings row, Comment as the last
tool, resting/selected avatar pins, anchored card and pointer, multiple replies,
phone All overlay, six landscape rows, bottom Comment / All input, long Korean
text, narrow enlarged Japanese input, profile preview, own-message menu,
edit/delete confirmation and help. Card bounds are also asserted at phone/tablet
edges with simulated keyboard insets.

The native reply capture (local artifact) shows the corrected card
using available timeline space. The native All capture (local artifact)
shows all six discussions and the retained meter. Native images use the real
macOS editor and JUCE engine with an isolated one-clip synthetic project;
that fixture supplies no waveform peaks. Phone images are production widget
renders with a controlled background, not iOS device captures.

## Verification

| Check | Result |
| --- | --- |
| Affected editor regressions (local artifact) | 336 passed across eight suites. |
| Final component renders (local artifact) | 10 passed, with Pretendard regular/semibold/bold loaded. |
| Comments UI/test analysis (local artifact) | No issues. |
| Timeline/test analysis (local artifact) | No errors or warnings; 66 existing informational style/deprecation findings. |
| Native macOS offline walkthrough (local artifact) | Passed with the final menu/viewport changes; both editor openings reached native audio ready. |
| Docs freshness (local artifact) and targeted whitespace checks | Passed. |

The native fixture verifies settings, the actual tool/composer/reply controls,
AI draft restoration, clip-relative positioning and immutable original context,
resolve/reopen and persistence after disposing/reopening. Its additional visual
discussions use the production semantic placement callback and local store.
All HTTP is rejected; telemetry and remote endpoints are disabled. Use Flutter
3.47.4 / Dart 3.13.3 with
`flutter test integration_test/project_comments_macos_test.dart -d macos --no-pub`
and the previous [local acceptance configuration](../pro11_local_ui_20261015/README.md), adding
`PRO11_VISUAL_AUDIT=true` and `PRO11_VISUAL_EVIDENCE`.
The final native actions menu (local artifact),
profile preview (local artifact) and edit dialog (local artifact)
were visually inspected under the actual app theme. Comment actions, filtering
back from an empty list and overlap selection also pass component checks using
the existing glass menu route.

Intermediate failures were not counted as acceptance. One native visual-harness
attempt tapped a timeline pin instead of the card's profile avatar; its selector
is now scoped to the card (attempt (local artifact)). A subsequent
build encountered a macOS code-signing subsystem error before execution
(build attempt (local artifact)); no signing/project settings
were changed. Obsolete generated caches belonging only to this comments test
were removed when the disk filled. Failed test-harness experiments remained
outside the accepted final regression/render results.

## Intentional differences and limits

Timestamps, current location, reply counts and own-message controls implement
the agreed workflows; the reference uses placeholder job titles and omits those
states. Their content can add row height. Local author initials are fixture data.
Existing native panel widths and unrelated app chrome differ from the Figma
tablet fixture and were preserved. Per-comment AI and translation remain later
milestones, so the local UI does not show nonfunctional AI actions. The explicit
Comments-on rule keeps Comment / All in the footer, including frames whose
Figma mock still contains Type / Usage.

SVG filter shadows are unsupported by Flutter's SVG renderer; the retained path
geometry is used directly and the card has a native shadow. Harness popup/shadow
appearance can differ from the real app theme; native captures are the theme
reference. Physical iPhone/iPad keyboard execution and cloud-role workflows
remain their planned later acceptance work. This audit does not establish the
whole ticket's cloud/AI completion.
