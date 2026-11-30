---
type: troubleshooting
status: active
updated: 2026-11-30
sources: ["#359", "#370", ask 1796000289-1536-19643, ask 1796011736-29534-5744, mods/harness-workers/hooks/model.ts:53]
verified_by: analyst asks 1796000289-1536-19643 and 1796011736-29534-5744 (read of the 2.1.332 host types)
---
# Mod host UI defaults: AbovePrompt is per plugin, Pane `Text` wraps

**Symptom.** A mod author expects to order the band against other plugins' bands, or reads a one-row cut in the pane as a host limit, and fixes the wrong layer.

**Cause.** Two host facts from the Claude Code 2.1.332 types (the version the `harness-workers` mod was checked against, `mods/harness-workers/README.md`):
1. `AbovePrompt` is asked once for each plugin ("Asked once for each plugin" in the host's `.d.ts`). Ordering among plugins is an `AbovePromptList` hook job, not a shared `next(e)` chain that one plugin can sit in front of or behind.
2. A pane `Text` wraps by default. A one-row cut in this mod therefore always comes from `truncate` in `mods/harness-workers/hooks/model.ts`, not from the host.

**Fix.** Do not build ordering on a `next(e)` chain for `AbovePrompt`; use the `AbovePromptList` hook if ordering matters. When a pane line is cut to one row, look at `truncate` and its `cols` argument first. The `.d.ts` line numbers in the issues (`d.ts:14153`, `:14242-14260`, `:17699`) belong to the host's generated types, which the repo does not hold; open the types of the installed version and search for the quoted text.

**Evidence.** Analyst asks 1796000289-1536-19643 (#359) and 1796011736-29534-5744 (#370).
