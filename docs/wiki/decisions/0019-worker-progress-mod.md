---
type: decision
status: active
updated: 2026-11-30
sources: ["https://github.com/geonhos/my-claude-harness/issues/369", "https://github.com/geonhos/my-claude-harness/issues/356", "https://github.com/geonhos/my-claude-harness/issues/305", "46a2c4a", mods/harness-workers/hooks/model.ts, tests/mod.test.sh, tests/fixtures/status-v1.json, tests/fixtures/status-v1-recent.json, "https://github.com/geonhos/my-claude-harness/issues/338"]
verified_by: tests/mod.test.sh
---
# 0019: worker progress is a mod in this repository, reading `status --json`

**Context.** The user had to run `/watch` or `harness watch` to see a worker; the conductor shows nothing while a worker runs. Measured for #305: `/watch` was used on about 6 % of asks, always through herdr; of 13 real `open-watch` calls (2026-11-16 to 2026-11-27) none opened Ghostty or Terminal.app. Since 2026-11-13, 208 runs, 74 (36 %) overlapped another run (a lane implementer with a primary analyst or reviewer), so one pane per ask clutters. The gap is not failure; the progress is out of sight.

**Decision.**
- D1: a Claude Code mod, `mods/harness-workers/`, draws a band above the conductor's prompt: one row per running worker or one finished within 60 s, across all work folders; a `▸`/`▾` toggle (the mod's own state) expands the step list; toast on every exit, native notification on failure only. *(Amended 2026-11-30, #338 and #356, see the Amendments below: no 60 s linger, history; the band is one summary line and the detail is in the `/workers` pane.)*
- D2: the mod reads only `harness status --json --all` (contract version 1). A version other than 1, a failed run or bad output draws a dim `harness-workers: <reason>` row; nothing breaks silently.
- D3: the current step comes from STEP markers the workers write; the mod shows `step` as is and never marks a stale step as certain.
- D4: the mod lives in this repository so that it cannot drift from the command: `tests/mod.test.sh` runs a contract test of its parser against `tests/fixtures/status-v1.json`, the file `tests/dash.test.sh` compares the real command with.
- D5: installation is the user's `/plugin marketplace add <checkout>` and `/plugin install harness-workers@my-claude-harness`; `install.sh` does not edit plugin settings.

**Amendment 2026-11-30 (#338).** Decisions of the user, on top of D1 (the original text stays above):
- Each worker row has its own toggle (D1 had one toggle); only one item is expanded at a time. The stored `expandedKeys` keeps the first key of an older multi-key value. The history row and one run inside it may be open together.
- The 60 s linger is removed: a finished worker leaves the running list at the next poll. It is not lost: the poll also asks `--recent 3`, and the last runs within 2 h show in one trailing history row (`▸ 최근 N건`, newest first, per-run step lists). History is the lowest layout tier; the band stays at 8 rows. (Superseded by the #356 amendment: the band is one line, no row tiers, no 8-row cap; the history lives in the pane.) The toast and failure notification still fire once per exit.
- A missing or malformed `recent` means no history. History items are not matched to running folders (#345): `folder` is shown as the status gives it.

**Amendment 2026-11-30 (#356).** Supersedes #337's D1 (per-worker toggles, no summary line) and the #338 decision "one item expanded at a time"; the #338 history and linger decisions stay.
- The band is always one summary line without any button: `● 3 running · impl #341 4/9 · anl 1/4 · rev 1/4 · 최근 2 · /workers`. When it is too narrow, `최근 N` goes first, then the hint, then trailing workers fold into `+N`. Nothing running and no recent run: no line. *(Superseded in part by #369: the band has no `최근 N` and draws no line whenever nothing runs, recent runs or not; the hint is dropped first when narrow.)*
- Step lists, `지시`, the current action, and each run's exit code and verify result live in a `/workers` pane (list with hotkeys 1-9, detail view, `b` back, `q` close), after agent-radar's `/radar`. The pane's open state is not stored.
- Reason: the summary line replaces the worker rows, so "a summary row always adds one more line" (the reason #337 rejected it) no longer holds; the user chose the agent-radar pane on 2026-11-30.
- Removed: the per-worker toggle, the `최근 N건` toggle, the `expandedKeys` atom, the expanded-band row tiers and the 8-row cap. The data source, poll interval and toasts are unchanged.

**Amendment 2026-11-30 (#369).** Supersedes the #356 band form `… · 최근 2 · /workers`, the rule "`최근 N` goes first" and the idle rule "no line only when nothing runs and no recent run".
- Idle draws no band, also when recent runs exist. The band is `● N running · … · /workers` and `최근 N` is gone from it.
- When narrow, the hint is dropped first, then trailing workers fold into `+N`, then the head alone, then the end is cut with `…`.
- Unchanged: the `/workers` pane (recent runs are listed there), toasts, notifications, poll intervals and `--recent 3`.

**Removed in exchange.** The Ghostty and Terminal.app backends of `harness open-watch` (0 of 13 uses; amendment in 0013). PR #315 (46a2c4a) removed them in exchange for this mod; nothing else was removed here. 2026-11-30 (#341): `harness watch`, `harness open-watch`, the `/watch` skill and the viewer frame code (`hl_dash_frame`, `dash_watch`) were removed too: the band and its history row replace the live dashboard (superseded by the #356 amendment: the band line and the `/workers` pane replace it, there is no history row). The usage numbers above (6 %, 208, 74, 13) come from the analysis of 2026-11-27 of `progress.jsonl` and the conductor transcripts, made for issue #305.

**Rejected alternatives.**
- `statusLine`: edits a user setting (one line) and is unconfirmed outside the terminal.
- Auto-opened pane per ask: clutter at 36 % overlap; herdr or tmux only.
- A browser page: a server to run for one viewer.
- A separate repository: the mod and the status contract would drift.

**Status.** Active.

**Consequences.**
- The mod depends on a young Claude Code mod API (checked against 2.1.332; the minimum version is stated in its README). An API change breaks the band, not the harness.
- The step list is only as good as the workers' marker adherence; without markers the band shows the `now` text.
- A change to a field the mod reads fails `tests/mod.test.sh` (field list `hooks/fields.txt`) before commit. The list proves a path exists in the golden, not that the parser reads it.
- Not verified on screen by the implementer; the user checks it.
