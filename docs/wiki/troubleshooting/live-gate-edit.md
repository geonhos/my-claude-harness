---
type: troubleshooting
status: active
updated: 2026-12-07
sources: [ask 1793148917-30280-32482, commit 4d9b627, claude/hooks/conductor-gate.sh, decisions/0005-gate-only-inside-herdr.md, "#141", "#154", "#188", decisions/0015-korean-writing-rules.md, ask 1796186075-76095-11009, ask 1796191187-14151-5210, ask 1796191328-65190-22756, ask 1796191698-96066-1376, 1ac71c8, 437d261, claude/hooks/conductor-gate.sh (gh_segment_ok), "#443"]
verified_by: tests/gate.test.sh
---
# A gate edit locks the conductor out, or silently opens it

**Symptom.** Right after a worker edits `claude/hooks/conductor-gate.sh`, every conductor tool call is denied, including `harness` and `cat .harness/...`, with no useful message.

**Cause.** The gate is live: `~/.claude/settings.json` points at the repo file, and only exit 2 blocks a call. A bash syntax error exits 2, so it denies everything. Every other failure fails open silently: exit 1, a crash such as an unbound variable under `set -u`, a missing script (127) and a timeout all let the tool call run, because the hook is registered without `onFailure: "block"` (probe on #141, Claude Code 2.1.326; not added, the gate stays registered globally). An unescaped `$(` inside a double-quoted message string was enough (commit 4d9b627 fixed it). An unescaped backtick pair in such a message runs a command substitution on every call: in 1ac71c8 it printed `line 70: branch` to stderr while the JSON decision stayed right, so probes that read only the decision passed (fixed in 437d261; the message is gone since #491, the trap is not).

**Fix.** A broken gate may also stop gating without any message, so the suite matters as much as `bash -n`. Treat the gate like `bin/`: edit through a new inode (Edit tool or tmp + mv), run `bash -n` and `bash tests/gate.test.sh` before every save, and escape `\$(` and backticks in message strings. If the conductor is already locked out, fix the file from a worker pane; the conductor needs no restart. Reference env vars as `${VAR:-}`: under `set -u` an unset one (HOME in a dropped #169 gate exception, decision 0015) exits 1 with no output, which is allow. A gate test or probe asserts empty stderr and compares the reason with a literal, not only the decision.

**Flag parsing.** A gate parser that mirrors gh (`gh_segment_ok` in `claude/hooks/conductor-gate.sh`) must read pflag clusters (`-dF x`) and treat the word after a value flag as a value (`--title -dx`), or else err on the deny side. For `pr merge|close` the current code denies any single-dash word containing `d` (the `-*d*` case in the quote-stripped loop of `gh_segment_ok`), so a value there can only cause a false deny, never an allow.
