# AGENTS.md

This repository is one small Claude Code plugin, `harness`, and its own marketplace (`source: "./"`).
The main session picks a subagent (`light`, `standard`, `heavy`) by difficulty. `routing.md` carries the rules.
The plugin blocks nothing and checks nothing.

- The check is `claude plugin validate .`.
- Add no test suite, gate or script unless the user asks for one.
- Write `README.md` in Korean (합니다체). Write everything else in English.
- The previous harness is at tag `legacy`.
