---
type: how-to
status: active
updated: 2026-12-08
sources: [ask 1795053727-6527-491, ask 1795069451-73146-26789, "#164", "#182", .harness/perm-pin-experiment-detail.md, .harness/169-experiment/gen.sh, ask 1796025379-58857-31597, "#316", ask 1796435592-92823-18280]
verified_by: human (read both scripts and logs; CLAUDE_CODE_SIMPLE probe rerun on 2.1.339)
---
# Probing Claude Code headlessly: permissions and clean generation calls

**Permission probes.** Do not use `--agent analyst` or any other harness role: its prompt makes it refuse writes outside `.harness/` by itself, which hides what the permission layer does (first run of perm-pin-experiment-detail.md). Define a neutral agent with `--agents '{"p":{...}}' --agent p` whose body holds only the rule under test. The deny-bypass runs used implementer.md with one line swapped.

**Clean generation call.** From a fresh `mktemp -d` cwd (no AGENTS.md, no project settings, no memory):
`claude -p --tools "" --setting-sources "" --no-session-persistence --disable-slash-commands --output-format json < prompt`. Read the cost from the JSON `total_cost_usd`.

**Cost.** On fable a 1-6k-token Korean output cost about 0.14-0.38 USD (24 calls, 6.10 USD in total, 169-experiment gen.sh). The permission-probe runs on haiku cost 0.14 USD in total. Set a budget before running a matrix.

**Timeout.** macOS has no `timeout`; use `perl -e 'alarm N; exec @ARGV' claude ...`.

**Transcripts.** Without `--no-session-persistence` a probe writes a transcript under the real `~/.claude/projects`.

**Real CLI parsing.** A test that pins argv with a fake claude cannot show how the real CLI splits a flag value such as `--disallowedTools`; settle it with one real call (a fake helper binary on PATH that logs its argv, `--setting-sources local`, haiku, about 0.004 USD; #316 review).

**Bare-mode reproduction.** `CLAUDE_CODE_SIMPLE=1 claude -p --agent <role>` reproduces bare-by-default with no flag and no API cost. It fails at `--agent` resolution, before any model call (2.1.337; rechecked on 2.1.339).
