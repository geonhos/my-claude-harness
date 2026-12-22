---
name: ui-style
description: Default UI colours, type, spacing and motion values (Soft-Neutral). Load only when harness:ui-design says so, for a repository that has no style of its own.
---

# Default UI style: Soft-Neutral

Use these values only when the repository has no style of its own. Copy the CSS block as it is: same names, same values. You may leave out variables that the page does not use.
Mood: clean, calm, restrained, neither bright nor dark. Reference: Linear, Things 3, Raycast.

## Colours

- `--bg-canvas` is the page, `--bg-surface` a panel, `--bg-elevated` a modal or popover, `--bg-subtle` a hover or inset area.
- `--on-accent` is the text on an `--accent` or `--accent-hover` fill. White fails on the dark-mode accent.
- Text, accent and status colours reach 4.5:1 on all four backgrounds. Check the contrast again if you change one.
- Borders do not reach 3:1. Do not let a border be the only sign of a control or a state.

```css
:root {
  color-scheme: light;
  --bg-canvas: #f2f3f5;
  --bg-surface: #fafafb;
  --bg-elevated: #ffffff;
  --bg-subtle: #e9ebee;
  --border-hairline: #dcdddf;
  --border-strong: #c5c8ce;
  --text-primary: #20242a;
  --text-secondary: #525864;
  --text-muted: #646a75;
  --accent: #2f6f7e;
  --accent-hover: #255b68;
  --accent-soft: #e3eef0;
  --on-accent: #ffffff;
  --status-ok: #2e7656;
  --status-warn: #8c6114;
  --status-danger: #b3423e;
  --font-sans: "Pretendard Variable", "Pretendard", -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", sans-serif;
  --font-mono: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
}

/* With a theme switch, repeat this block under [data-theme="dark"]
   and change this selector to :root:not([data-theme="light"]). */
@media (prefers-color-scheme: dark) {
  :root {
    color-scheme: dark;
    --bg-canvas: #1e2126;
    --bg-surface: #252930;
    --bg-elevated: #2c313a;
    --bg-subtle: #323842;
    --border-hairline: #383e48;
    --border-strong: #4b5361;
    --text-primary: #e6e8ec;
    --text-secondary: #aab1bc;
    --text-muted: #9ba2ac;
    --accent: #68acba;
    --accent-hover: #73b7c5;
    --accent-soft: #263b41;
    --on-accent: #1e2126;
    --status-ok: #64b08b;
    --status-warn: #d19e3e;
    --status-danger: #e18986;
  }
}
```

## Type

| Name | Size / line height / weight / letter spacing |
| --- | --- |
| page-title | 20px / 1.3 / 600 / -0.02em |
| section-title | 15px / 1.35 / 600 / -0.015em |
| body | 14px / 1.6 / 400 |
| compact | 13px / 1.45 / 400 |
| meta | 12px / 1.4 / 500 |
| micro | 11px / 1.3 / 500 |

Use `font-variant-numeric: tabular-nums` for aligned numbers.

## Spacing, radius and motion

- Spacing: unit 4px, control gap 8px, section gap 24px, panel padding 16px, row height 36px.
- Radius: control 6px, panel 10px, modal 12px, pill 9999px.
- Motion: fast 120ms, standard 180ms, both `cubic-bezier(0.2, 0, 0, 1)`.
