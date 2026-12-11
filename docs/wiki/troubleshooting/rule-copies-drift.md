---
type: troubleshooting
status: active
updated: 2026-12-08
sources: [ask 1796255625-91649-10241, ask 1796270980-61814-16569, ask 1796284741-25521-30081, 4a25268, tests/install.test.sh, "#441", "#460", "#498", claude/agents/conductor.md:151, claude/agents/reviewer.md:72, f485f43, e0716ac, ask 1796435319-5280-8167, claude/agents/conductor.md:171]
verified_by: tests/install.test.sh (AGENTS.md rules block equals the template), tests/dash.test.sh (the step token each agent names is read)
---
# Rule copies drift

**Symptom.** One rule says different things in different files, and a review FAILs on a copy nobody edited.

**Cause.** Three shapes:
1. A rule repeated in several prompt or doc files drifts. #441 round 1 (4a25268) FAILed on it; round 2 pinned 3 of 7 copies.
2. Text a program prints drifts from the prompt that states the same rule. Before #460 the exit 3 max-turns line printed `--keep` and `claude/agents/conductor.md` omitted it; the exit 4 line printed "collect: harness report" while the prompt said `harness wait` first.
3. A scope given as a closed list of paths leaves a folder out. At e0716ac `claude/agents/reviewer.md` defined text a program prints as a string in `bin/`, `lib/`, `claude/hooks/`, `mods/` or `install.sh`, without `git-hooks/`; f485f43 turned the list into examples.

**Fix.** Keep one canonical copy and point to it (since #460 the conductor follows the printed `next:` lines, `claude/agents/conductor.md:151`). Do not pin a sentence in each copy: such a test checks characters, not behaviour (#498). A copy that has to exist goes with one test that compares it with its source (`tests/install.test.sh` compares the rules block in `AGENTS.md` with `claude/templates/agents-rules.md`). Where a program reads the text, test that behaviour (`tests/dash.test.sh` feeds the step token each agent prompt names to the parser). Define a class by a property and give paths as examples ("such as", `claude/agents/reviewer.md:72` and `:73`).
When a program's message is the only copy, keep it complete. The conductor-gate deny reasons are the conductor's only list of allowed paths (`claude/agents/conductor.md:171`). Shortening one removes that fact.

**Evidence.** Asks 1796255625-91649-10241, 1796270980-61814-16569 (#460 analysis), 1796284741-25521-30081.
