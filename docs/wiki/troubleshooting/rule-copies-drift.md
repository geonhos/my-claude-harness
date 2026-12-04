---
type: troubleshooting
status: active
updated: 2026-12-04
sources: [ask 1796255625-91649-10241, ask 1796270980-61814-16569, ask 1796284741-25521-30081, 4a25268, tests/install.test.sh, "#441", "#460", claude/agents/conductor.md:151, claude/agents/reviewer.md:42, f485f43, e0716ac]
verified_by: tests/install.test.sh (prompt pins)
---
# Rule copies drift

**Symptom.** One rule says different things in different files, and a review FAILs on a copy nobody edited.

**Cause.** Three shapes:
1. A rule repeated in several prompt or doc files drifts unless every copy is pinned by a test. #441 round 1 (4a25268) FAILed on it; round 2 pinned 3 of 7 copies.
2. Text a program prints drifts from the prompt that states the same rule. Before #460 the exit 3 max-turns line printed `--keep` and `claude/agents/conductor.md` omitted it; the exit 4 line printed "collect: harness report" while the prompt said `harness wait` first.
3. A scope given as a closed list of paths leaves a folder out. At e0716ac `claude/agents/reviewer.md` defined text a program prints as a string in `bin/`, `lib/`, `claude/hooks/`, `mods/` or `install.sh`, without `git-hooks/`; f485f43 turned the list into examples.

**Fix.** Keep one canonical copy and point to it (since #460 the conductor follows the printed `next:` lines, `claude/agents/conductor.md:151`), or pin the shared sentence in every copy, one test per sentence. Define a class by a property and give paths as examples ("such as", `claude/agents/reviewer.md:42` and `:45`).

**Evidence.** Asks 1796255625-91649-10241, 1796270980-61814-16569 (#460 analysis), 1796284741-25521-30081.
