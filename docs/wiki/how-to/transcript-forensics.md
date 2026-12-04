---
type: how-to
status: active
updated: 2026-12-04
sources: ["#409", ask 1796021201-49803-31481, ask 1792626580-18511-31125, ask 1792714556-77884-26975, ask 1792674245-84806-615, ask 1793073010-64174-28688, "#74", "#75", "#76", bin/harness:120, ask 1793882024-36166-5476, ask 1793924540-67435-2319, ask 1794458645-18563-14584, ask 1795054725-54641-27030, "#172", "#198", ask 1796111200-21022-25691, ask 1796197104-78109-14027, ask 1796260671-80720-131, ask 1796268360-87901-11587, bin/harness-run:156, lib/harness-metrics.sh:112, 52927be]
verified_by: human (sessions 942b8f0b, c1c1bb80, fdd6bd08, 2298d3e1, 7d18f6cb, ed0cffdb, b6d30061, 6c68abf3, 22eaedd4, 7a69d89a, d28b57f2, f71692bc)
---
# Reading worker transcripts to diagnose an ask

Transcripts: `~/.claude/projects/<cwd-slug>/<session>.jsonl`.

- **Stop-hook time.** The screen's "running Stop hook · Nm Ns" counts the whole turn. Use the `stop_hook_summary` entry's `durationMs` (942b8f0b: screen 10 m, hook 189.9 s). Its `cwd` also shows where the hook ran (see [harness root lookup](../troubleshooting/harness-root-lookup.md)).
- **Did /clear run?** A `continued-in` link does not show it: it marks that the session moved to a new transcript, also with no `/clear` (b6d30061.jsonl:668 → 6c68abf3). Such a new file copies the old history, old `session_id` included. A `/clear` shows as a `<command-name>/clear</command-name>` entry stamped at the new file's start (22eaedd4.jsonl:10); one copied from older history does not count, and the old `session_id` alone proves nothing (22eaedd4 has it too, with no copied history). None of 18 `/clear`-started transcripts here was a `continued-in` target (2026-12-03). A lone `file-history-snapshot` at send time = submitted but not cleared.
- **`exit code -1` after such a move?** Background tasks still running are carried over: their output files in the new session's tasks dir are symlinks, they notify exit -1 and end `[process exited while detached; exit code unknown]` (6c68abf3). That is not the ask's result (both asks there finished); read `harness report <role>`.
- **Ask to PR round.** Ask-ids are `<epoch>-<pid>-<rand>` (`lib/harness-headless.sh:260`), so map an ask to its PR round by merge time. Exception: PRs #13–#16 merged within seconds of each other (merge ct 1792625055–1792625096), so the epoch cannot separate them.
- **Ask-id to files.** Since #198 `grep -l <ask-id> .harness/log/*.md` finds the archive and `jq 'select(.ask_id=="<id>")' .harness/progress.jsonl` the row. For older ids `date -r <epoch> +%Y%m%d-%H%M%S` (BSD; GNU `date -d @<epoch>`) is the stream log stamp `.harness/log/<stamp>-<role>.jsonl.gz`. Logs older than 14 days are deleted (`bin/harness:199-202`).
- **What was the worker given?** `harness` copies the instruction into `.harness/log/<stamp>-<role>.md` under `## Instruction`, and a referenced `.harness/task-*.md` under `## Brief (<path>)`, also for asks with no stream jsonl. The full system prompt and starting context are in the transcript's `prompt_snapshot` entry. Transcripts are pruned over time (session 8aec12d1, cited 2026-11-06, was gone by 2026-11-16).
- **Lost report?** Asks before 2026-11-05 have no `.harness/log` copy. Take the session id from `.harness/progress.jsonl` `.session`, open `<session>.jsonl` and copy the input of the Write/Bash tool call that writes `.harness/reports/<role>.md` (sessions 9a862e52, c96587fc). Later reports are in `.harness/log/<stamp>-<role>.md`.
- **Denied tool call?** `exit.json` `denied[]` keeps the first line of the input cut to 120 chars (`bin/harness-run:156,160`). The full call is in the session jsonl: a tool_result starting "Permission for this command was denied by a built-in Claude Code safety check"; find the input by that result's `tool_use_id` (session 7a69d89a, `toolu_01D7k…`).
- **Lane transcripts.** After `lane rm` the lane's briefs and reports survive as Read results of `task-<role>.md` in `~/.claude/projects/-…-<lane-folder>/<session>.jsonl` (d28b57f2 for #324 s3, f71692bc for #441).
- **Did the advisor run?** Its result is `advisor_redacted_result` (encrypted) in stream-json; only `usage.iterations[type=advisor_message]` and `modelUsage` show the call (`.harness/log/20261123-102109-reviewer.jsonl.gz`).

## Progress fields kept for reading
`instr`, `ctx_before`, `ctx_after` and `report_sha` are written to every `.harness/progress.jsonl` row but no code reads them back; they are kept for forensics (the #246 investigation used `instr` and the ctx values), so the "no reader for two weeks" rule does not apply to them (user decision 2026-11-26, #257).

`cost_usd` of a `--keep` (resumed) row is the session total so far, not that run's cost; sum costs only through `harness metrics` (`lib/harness-metrics.sh:112`, 52927be).

## Known noise (not a bug)
- sonnet-5-5 workers call a lowercase `bash` tool ~1.6% of the time (9/564) and recover at once; opus 0/987. Do not chase it as a config bug.
- Headless workers have no TodoWrite tool (init `tools`, CLI 2.1.318–2.1.325; 0 calls in 93 streams). Do not build viewer features on it.
