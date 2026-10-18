# PRO-11 local editor implementation evidence

Date: 2026-10-15. Branch: `pro-11-project-comments`. SDK: Flutter 3.47.4 /
Dart 3.13.3. This implements the local editor increment of the
[approved plan](../../project_comments_implementation_plan.md), using the
[14 retained Figma screens](../pro11_figma_visual_review_20261015/README.md).

## Implemented behavior

- Comments is the first Project Settings row, initially off. Its preference is
  local to the project/author. Enabling it replaces the main AI composer with
  Comment / All, regardless of the selected timeline tool; disabling it restores
  the existing AI draft.
- Comment is the last timeline tool. Clip taps capture a fixed source point;
  blank timeline taps capture fixed project time and an optional lane. Drag/pan
  gestures do not place comments or mutate music. Enter can place at the playhead.
- Pins, selected pins, light thread/reply cards, phone All overlay, and dark
  landscape panel reuse the Figma assets and existing app primitives. The
  landscape panel retains the meter and uses the header-only focused-thread state.
- Local post/reply, own edit/delete, resolve/reopen, filtering, current-position
  sorting, Locate, overlap selection, read-only author preview and safe avatar
  fallback work. Missing/trimmed targets retain readable original context.
- Posts commit to `comments.json` before acknowledgment. Author-scoped private
  drafts survive reopening and stay out of bundles/copies. Failed saves retain
  text; exit, rename and compatibility-copy transitions flush drafts first.
- Portable copies/imports receive independent IDs and retain historical author
  and original context. Comments remain separate from music Save/Undo and audio.

The native walkthrough exposed a settings/chat gesture conflict: expanded chat's
tap-away layer could consume the first settings-switch tap. Opening settings now
collapses chat while retaining its text. Actual screenshot review also caught
the Figma pin asset's orientation; the asset is now flipped in its wrapper so
the stem starts at the timeline point and the avatar sits inside its bottom bulb.

## Checks

| Evidence | Result |
| --- | --- |
| Combined existing editor + comments run (local artifact) | 407 passed. |
| Historical-author fallback regression | Seven component tests passed, adding one distinct case to the combined run. |
| Final UI/timeline subset (local artifact) | 9 passed after the pin/composer corrections. |
| Frozen/copy/UI follow-up (local artifact) | 58 passed after the final compatibility-copy draft guard. |
| Final component render checks (local artifact) | 7 passed, including 2x text with fixed avatar initials. |
| Native macOS offline journey (local artifact) | Passed with the real editor and JUCE engine; audio startup succeeded on both openings. |
| New comments source/tests static analysis | No issues. |
| Edited editor/timeline/project manager analysis | No errors; unused-code/style diagnostics remain in these large existing files. |
| Docs freshness and whitespace checks | Passed. |

The native test uses a signed-out author, isolated temporary library, synthetic
audio and rejected HTTP requests. It operates the real settings/tool/post/reply
controls, verifies AI draft restoration, moves a clip and checks both resolved
position and immutable original facts, resolves/reopens, disposes/reopens the
editor and verifies persisted discussion. Timeline placement gestures are also
covered separately by the connected timeline tests; the native test places its
point through the production semantic placement callback.

Run `integration_test/project_comments_macos_test.dart` with `-d macos --no-pub`,
local API/LLM endpoints, and these Dart defines:

```text
PRO11_VISUAL_EVIDENCE=/private/tmp/pro11-local-ui-evidence
APP_API_BASE_URL=http://127.0.0.1:1
SUBSCRIPTION_API_BASE_URL=http://127.0.0.1:1
LLM_PROXY_API_BASE_URL=http://127.0.0.1:1
POSTHOG_API_KEY=
SENTRY_DSN=
APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY=false
```

## Visual review

The manifest records source and hashes. The actual rendered feature screens were
visually compared with the retained Figma references:

| Render | Review |
| --- | --- |
| Native settings (local artifact) | First-row toggle, divider and existing settings hierarchy. |
| Native thread (local artifact) | Stem/pointer, compact light body, avatar, actions and reply field; Comment / All footer and retained right meter. |
| Native All (local artifact) | Correct selected marker, centered dark-panel header and row actions below the message. |
| Phone thread component (local artifact) | 352-wide light card and 294-by-48 composer. |
| Phone All component (local artifact) | 356-wide translucent light list and inline row actions. |
| Landscape list component (local artifact) | Dark rows and actions below each message. |
| Large Korean text (local artifact) | Wrapping and scrollable card at 2x text scale. |

Component renders are test harness images. The native images show a real macOS
editor with a one-clip synthetic project; its fixture does not supply waveform
peaks. iPhone/iPad OS keyboard behavior still needs device acceptance. Flutter SVG
rendering ignores the assets' SVG filter shadows; native card shadows and the
correct Figma path geometry remain visible.

## Remaining milestones

Shared/cloud-bound projects are excluded until canonical discussion storage and
authorization are integrated. Team/Viewer/Editor synchronization, reopen-only
incoming fetch, outgoing retry operations, split-source inheritance, AI actions,
user-text translation, and training ingestion/upload remain pending. Original
factual location/music data is already captured locally; no training upload or
AI action is exposed by this increment. Released older binary readers have not
been proven to accept bundles containing the new sidecar.
