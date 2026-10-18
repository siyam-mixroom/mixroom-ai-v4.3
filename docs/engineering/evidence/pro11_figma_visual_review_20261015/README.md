# PRO-11 Figma visual review — 2026-10-15

All **14 top-level screens** in the linked comment-feature section were exported and visually inspected individually: **8 phone + 6 landscape** frames. The section overview was inspected as well. This review used actual rendered PNGs, not generated code as a substitute for seeing the design.

[Implementation plan](../../project_comments_implementation_plan.md) · [Source section](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-1881) · Image manifest (local artifact)

Figma comment-feature overview (local artifact)

## Screen-by-screen observations

| Screen | Figma | Actual image | Visual observation |
| --- | --- | --- | --- |
| P01: Settings | [858:16570](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-16570) | 402 × 874 (local artifact) | Comments is the first settings row; blue on-switch and divider; normal Type / Usage bar remains below. |
| P02: Dense baseline | [858:11212](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-11212) | 402 × 874 (local artifact) | Many short clips and white ruler marks; magnet + Select and normal AI bar. No author faces are drawn. |
| P03: Pins with normal AI input | [858:13281](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-13281) | 402 × 874 (local artifact) | Small blue/green/photo avatar pins, long thin vertical stems, and normal Type / Usage input. Leading compact icon is a speech bubble. |
| P04: Pins with magnet variant | [858:13814](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-13814) | 402 × 874 (local artifact) | Same visible pin layout and normal AI input; leading compact icon is the magnet. This is distinct from P03 despite similar music. |
| P05: Comment input | [858:14347](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-14347) | 402 × 874 (local artifact) | Pins remain; bottom placeholder changes to Comment and trailing pill changes from Usage to All. Global plus and transport retain their slots. |
| P06: Placement with keyboard | [858:16027](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-16027) | 402 × 874 (local artifact) | Large outlined M marker below the drum clip; Comment / All composer and plus move above the native keyboard. Resting pins elsewhere stay small. |
| P07: Selected thread bubble | [858:15474](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-15474) | 402 × 874 (local artifact) | Light pointer card below the selected drum point, author face in the card, AI/check actions, gray Comment... reply input. Bottom Comment / All remains. |
| P08: All Comments overlay | [858:14880](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-14880) | 402 × 874 (local artifact) | Light rounded overlay above the composer, six flat author/message rows and right-aligned Locate/AI/check icons. Timeline remains visible at edges; composer/transport remain below. |
| T01: Dense baseline and mixer | [858:3709](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-3709) | 1387 × 969 (local artifact) | Dense arrangement and ruler dots; Select active, Mixer highlighted and mixer controls on right; normal footer AI bar. |
| T02: Pins while Select is active | [858:1882](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-1882) | 1387 × 969 (local artifact) | Avatar/stem pins over the sparse arrangement while Select and Mixer remain active; normal Type / Usage bar. Visibility does not imply Comment tool selection. |
| T03: Expanded tool selector | [858:17114](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-17114) | 1387 × 969 (local artifact) | Translucent rounded menu lists Select, Stretch, Paint, Cut, Delete, Comment last, beside a narrow Beat selector. No avatar pins are drawn in this frame. |
| T04: Comment placement and keyboard | [858:18965](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-18965) | 1387 × 969 (local artifact) | Toolbar reads Comment. Large marker at selected drum point. Right panel says All Comments with no rows in this particular state. Comment / All input floats above full-width native keyboard. |
| T05: Thread while Select is active | [858:9661](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-9661) | 1387 × 969 (local artifact) | Select is active while a light 352px-wide comment card is open. Card has author/message/actions and gray reply field. Right panel is All Comments but unpopulated; footer is normal Type / Usage. |
| T06: Populated All Comments panel | [858:20479](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-20479) | 1387 × 969 (local artifact) | Comment active, six discussion rows on the dark blue right panel, row actions below each message. Inspector/FX/Mixer controls remain with none selected; Master Meter and normal Type / Usage footer remain. |

## Findings carried into the plan

- Keep comment visibility, active tool, focused text target and selected thread separate. T02 and T05 visibly use Select while showing pins/a thread. The Comments setting determines the main composer's content; the tool determines placement behavior.
- Preserve phone/landscape composer geometry and keyboard positioning. The user-confirmed toggle behavior below determines Comment / All versus AI content, including frames with lingering normal AI footers.
- Resting faces sit near the bottom of their clip/lane and connect through a long thin light stem; placement/selection has a larger outlined face; an open thread replaces the selected marker presentation with the anchored card pointer and its own author face.
- The same compact light thread card appears on phone and landscape. The landscape list instead uses the existing dark panel, with actions below each message and the meter retained at the bottom.
- The phone All Comments overlay ends above the input/transport and does not add a dark full-screen scrim in the reference.
- Nearby pin faces remain separate when they fit; do not cluster them just because they are close.
- P03/P04 differ on the leading speech-bubble versus magnet icon while both show pins. T03 omits pins, including outside its popup, while T02 has them. These discrepancies do not establish a permission/visibility transition; preserve comment state and the user-confirmed tool rules.
- Translation, timestamps, explicit posting, long replies, offline status and destructive-action semantics are not fully drawn. The plan labels their ticket-required additions and chosen semantics separately from observed Figma facts.

## Confirmed composer behavior

The user clarified that turning Comments on replaces AI chat. Apply this on
every layout, independently of the selected timeline tool: the main input is
**Comment / All** while Comments is enabled. Closing a keyboard, card, or list
keeps that composer. Turning Comments off restores AI and its previous draft;
retain the separate comment draft. Per-comment Ask AI opens temporary assistance
and returns to comments when closed.

The screen inventory above intentionally preserves what each image actually
shows. Type / Usage footers remaining in some comment-feature mock frames are
inconsistent with this explicit requirement; their geometry remains useful,
but their AI content does not override the confirmed behavior.

## Evidence integrity

The PNGs are direct Figma screenshot exports without cropping or restyling. The manifest records node IDs, natural pixel sizes and SHA-256 values. Short-lived asset URLs are intentionally omitted. These images are review/QA evidence and must not become implementation assets. Music content, status-bar dates and placeholder author job titles are sample data, not required production content.
