---
name: ui-design
description: UI design rules. Load before you create or restyle a screen, component, page or stylesheet. Not for logic-only frontend changes or harness:html-report pages.
---

# UI design

Follow the first source that settles a question:
1. The user's instructions.
2. The repository's own UI design document, theme or CSS variables. Keep its colours, fonts and class style.
3. The `harness:ui-style` skill. Load it only when the repository has no style of its own. Then copy its variables, names and values unchanged. Do not invent a palette.

A `DESIGN.md` can describe system architecture instead of UI. Check its headings before you read the rest.

## Before you code
For a new screen or a redesign:
1. Write a plan of about 10 lines: the style source from the list above, an ASCII wireframe and the primary user action of each view.
2. Ask "would I generate this layout for any SaaS prompt?" Revise the generic parts of the layout, not the colours, and say in one line what changed.

For a small edit, skip the plan and match the UI around it.

In both cases, use semantic CSS variables. Where the repository has none, copy the block from `harness:ui-style` first. Do not hardcode hex values in components. Use framework palette steps (`blue-600`, `slate-500`) only where the repository already does.

## Look
- Do not use pure white (`#FFFFFF`) or near-black (`#000000`, `#0B0B0B`) as the main canvas.
- Use one restrained accent colour.
- Use one sans font for the UI and one mono font for code, IDs, shortcuts and aligned numbers.
- Give normal text a contrast of at least 4.5:1 against its background, in light and dark mode.

## Avoid generic AI looks
Unless the user or the repository's style asks for them, do not use:
- indigo or violet gradients, aurora blobs, glassmorphism or neon glows;
- a cream canvas with an editorial serif and a terracotta accent;
- a bordered, shadowed card around every group, or a 3-column card grid. Prefer whitespace, type scale, 1px dividers, compact rows and tables;
- `ALL-CAPS` eyebrow labels, `01/02/03` numbers without meaning, a single coloured or italic word in a headline, or `→` on every button and link;
- emoji in headings, tabs, buttons, navigation or empty states.

## Status, motion and copy
- Show a status badge only for an abnormal, in-flight or actionable state (`FAILED`, `SYNCING`, `D-3`). Do not show an idle `ACTIVE`, `LIVE` or `VERIFIED`.
- Use motion only for direct user actions (120-180ms) and for active loading or streaming. Respect `prefers-reduced-motion`.
- Write plain, literal labels. No hype such as "Supercharge", "Effortless" or "Next-gen".
- An empty state is one plain sentence and one primary action.
- Never show stack names, raw database enums or prompt text to the user.

## Before you finish
1. Search the changed UI lines, ignoring case, for hex values outside the style file and for `#6366f1`, `#8b5cf6`, `#f4f1ea`, `#fbf9f5`, `#d97757` and `animate-pulse`. Search for `blue-` and `slate-` too if the repository does not use palette classes.
2. Read every visible string as a user who never saw the prompt. Delete filler.
3. Look at screenshots at desktop and mobile width, in light and dark mode if both exist. If you cannot render the page, report that as not checked.
4. For a new screen or a redesign, remove borders, badges and dividers that add no hierarchy.
