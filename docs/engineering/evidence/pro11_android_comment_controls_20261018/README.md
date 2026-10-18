# Android comments controls — 2026-10-18

Three reported UI issues are addressed in the existing comments widget:

**Follow-up:** the zero-shift measurement below did not catch the separate
20 px stem for time-only comments. The [subsequent mobile audit](../pro11_mobile_audit_20261018/README.md)
corrects that caller and checks the actual row top/bottom as well as selection
stability. These earlier captures are not evidence of full-row markers.

- The light phone list uses `MixroomFeedbackSurface` with its existing frosted
  material and radius with unchanged contents. The final tint is 80% opaque,
  per the user's follow-up; its header remains dark for readable white labels. The dark sidebar
  retains its existing material.
- Explicit Send accepts the visible composing candidate before calling the
  existing root/reply post path. Ctrl/Cmd+Enter retains the controller's IME
  guard. Permissions, persistence, durable queues and backend contracts are
  unchanged.
- Avatar centers remain at the stem endpoint for both draft/selected and resting
  markers. The previous size-dependent offsets moved the face by 34.6469 logical
  pixels after posting. Stem/face assets and circular aspect ratios are retained.

Verification:

- English/Korean Send reproduction (local artifact) fails with the original UI;
  both corrected workflows (local artifact) pass, including the shortcut guard.
- Pin reproduction (local artifact) records the original 34.6469 px jump. That
  failing run was interrupted after its assertion, not counted as acceptance.
  Both stem-height cases pass (local artifact).
- 180 affected tests pass (local artifact): comments UI/controller/cloud posting,
  translation UI and popup material. After the pin correction, the complete
  41-case comments UI suite passes (local artifact); the final opacity version
  also passes all 41 cases (local artifact). These are overlapping
  runs, not 221 distinct scenarios. Scoped analysis (local artifact) passes.
- A physical Samsung SM-S918N runs the ordinary `lib/main.dart` application with
  production service configuration in a separately named `Mixroom Comments Test`
  package. This preserves the differently signed existing release app and data.
  No repository signing/application-ID change or deployment is involved.
- The actual Samsung keyboard supplied a non-collapsed candidate. A single root
  Send changed thread count 3→4 and cleared the composer; a single white-card Send
  changed that thread's message count 1→2 and cleared the reply. The native
  controller uses a personal-cloud binding and the rendered reply reports Synced.
  Root before (local artifact), after (local artifact),
  reply before (local artifact), after (local artifact).
  The probe reads only composition ranges/counts from the debug VM; it does not
  execute source or mutate controller state. Text was entered through actual
  keyboard taps and submitted through the visible buttons.
- Visually reviewed the actual frosted phone list (local artifact) over
  the timeline and posted reply (local artifact), plus the saved Figma
  phone-list render. This is focused physical Android acceptance, not a claim
  that every mobile, social-login or released-binary workflow was revalidated.

Final physical check on the 80%-opaque build passes. In a fresh local project,
the selected avatar's native bounds are `[668,594][772,698]`; after posting and
closing the card, its resting bounds are `[690,616][750,676]`. Both centers are
**(720,646)**, a **zero-pixel shift** on the actual phone. See the
measured result (local artifact), native log (local artifact),
draft (local artifact) and posted (local artifact) captures. The final
less transparent frosted list (local artifact) was visually
inspected. The earlier populated frosted capture uses the initial 60% tint and
is retained only as an intermediate comparison.

The final Android build is installed and running; the ordinary Mac app was
rebuilt and relaunched from the idle library, with `lib/main.dart`, its normal
bundle identity and no QA/loopback defines. Build verification (local artifact).
Scoped analysis, whitespace and documentation freshness checks pass. Existing QA
accounts, projects, discussion and both Android installations are retained. No
fixture service or extra ADB port forwarding remains running.
