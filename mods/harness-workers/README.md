# harness-workers

A Claude Code mod that shows the progress of harness workers above the prompt of the conductor
session, without typing anything. It reads only `harness status --json --all --recent 3` (status
contract version 1, `docs/reference.md`; goldens `tests/fixtures/status-v1.json` and `status-v1-recent.json`).

```
 ▸ ● implementer #305  4m12s · 2/7 Add failing tests
 ▸ ● analyst     main  1m03s · → Read lib/harness-dash.sh
 ▸ ● reviewer    #301  3m40s · → Check the diff
 ▸ 최근 3건
```

- Narrow terminals: no line wraps. Order is fixed, least important last: collapsed = symbol, role, `n/N`,
  elapsed, step (or action), folder tag; expanded header = symbol, role, folder tag, elapsed, turns, ctx.
  Elapsed comes before the step, so a cut (`…`, by display width, Korean = 2 cells) eats the end of the
  step. The aligned form with full role names is used while every head line fits `columns`. As soon as one
  head line does not fit, all heads use the compact form: one space between fields, roles shortened
  (`impl`, `anl`, `rev`). If a compact head still does not fit, parts go in this order: ctx, then turns,
  then the folder tag (`main` or any other name; a `#N` tag stays), and last the end of the line is cut
  with `…`. `NARROW_COLS` (60) only sets the indent of the action line under the current step: 6 at
  60 columns or more, 2 below. Example at 40 columns: `● impl #331 4m12s 2/4 실패하는 테스트 …`.

- One row per running worker (`●`), across all work folders. A worker that exited or died leaves the list
  at the next poll (there is no 60 s linger): its exit shows as a toast (a native notification when it
  failed) and as a run in the history row. Nothing is drawn when there is no running worker and no recent run.
- Each worker row has its own `▸`/`▾` button at the left; it expands only that worker's step list
  (done `✓`, current `▸` with the `now` text, pending `·`). Only one item is open at a time: opening a
  worker, the history row or a history run closes the others (the history row and one run inside it may be
  open together). A stored value with several keys keeps the first. The toggle belongs to the role in that
  work folder (key `path|role`); it is forgotten at the first poll that no longer lists the worker, so a
  new ask by the same role in the same folder keeps it open only if it is running again by that poll. The band is at most 8 rows (also when the host
  allows more). When the rows do not fit, rows go in this priority, each tier over all workers in order: header,
  current step, `지시`, action line, then the other steps nearest the current one; the history row and its
  rows are the lowest tier. Both headers of two workers
  show before any `지시` line (`maxRows` 3: first header, its current step, second header). Whenever a worker is hidden and
  `maxRows` is at least 2, the last row is `+N more`; with `maxRows` 1 only the first header is drawn.
- History: the last element of the band is `▸ 최근 N건` (N ≤ 3) while at least one of the runs in `recent` has
  a `ts` within the last 2 h. Opening it shows one header per run, newest first:
  `✓ reviewer main 3m40s · exit 0 · verify pass` (`✓` exit 0, `✗` otherwise; `verify` only when present).
  A run's own button shows its steps (Korean names, `✓` up to the reached `step`, `·` after; no list when
  `steps` is empty). `folder` is shown as the status gives it. A missing or malformed `recent` means no history,
  never an error row.
- Korean text comes from the brief the conductor writes (both optional, English names and no instruction
  line without them): a `Title-ko: <Korean one-liner>` line above the first `## ` heading, and a
  `[ko: <Korean step name>]` suffix at the end of a `## Steps` item. The expanded band draws
  `지시: <title>` under the header (it counts toward `maxRows`); step names use the Korean name, else
  the English text, collapsed and expanded. The current action (`→ …`) stays English and sits under the
  current step. They reach the mod as `title_ko` and `steps[].ko` of `harness status --json` (additive,
  `version` stays 1; `null` when absent). The `[ko: …]` suffix is cut from `steps[].text`.
- A toast on every worker exit; a native notification only when it failed (rc ≠ 0, dead, verify fail).
- If the status format is not version 1, `harness status` fails or times out, one dim row
  `harness-workers: <reason>` is drawn and polling continues slowly.
- It does nothing when the session is not inside a harness checkout (no `.harness/asks` in the cwd or an
  ancestor up to the git root), or when `HARNESS_ROLE=worker`.
- Polling: every 3 s while a worker runs, every 30 s otherwise, one loop and one run at a time (a
  run that a session end or reload leaves behind can overlap the next loop's first run); a 1 s clock
  tick only while a worker runs. It draws only: it never writes a file or puts text into the conversation.

## Known limits

- After a hot reload of the mod (a changed module while a session runs) the new copy starts its own loop
  at once, and the old copy's loop runs on until the old copy unloads (the host documents `clock.after`
  loops as running on). For that overlap you may see a duplicate toast. The API gives the old copy no
  unload signal, so nothing retires it earlier.
- A session started outside a checkout polls only after a `/clear` or resume; a `cd` inside the session does not start it.
- A failed start (the environment, the cwd or the file check throws) is shown as
  `harness-workers: start gate failed: <message>` and retried every 30 s; it needs no `/clear`.

## Install

Add the marketplace from the **primary** checkout, the folder where `./install.sh` was run, not from a
lane folder (`harness lane`): a folder marketplace is read live from that folder, and `harness lane rm`
deletes lane folders.

```
/plugin marketplace add ~/workspace/my-claude-harness
/plugin install harness-workers@my-claude-harness
```

Uninstall: `/plugin uninstall harness-workers@my-claude-harness`, then
`/plugin marketplace remove my-claude-harness`.

## Minimum version

Claude Code 2.1.332: the mod API (`ui.render` on `AbovePrompt` with `bodyColumns`, `$.clock.after/every`,
`$.process.run`, `$.ui.toast/notify`, `$.session.cwd`, `$.fs.exists`, `$.env.get`) was checked against
the types of that release; earlier releases were not tried. The harness itself supports >= 2.1.277.

## Tests

`bash tests/mod.test.sh` from the repository root (also part of `./install.sh --test`). The manifest and
field-path checks always run; `claude plugin validate` and the unit and contract tests run only when the
real `claude` binary is found and is at least 2.1.332.

## Troubleshooting

- Nothing appears: no worker is running and no run finished within 2 h, or the session is not in a harness checkout.
- `harness-workers: harness status did not run`: `harness` is neither on PATH nor in `~/.local/bin`; run `./install.sh`.
- `harness-workers: status format v2 is not supported`: update the mod from the checkout.
