# AGENTS.md

This repository is one small Claude Code plugin, `harness`, and its own marketplace (`source: "./"`).
The main session picks a subagent (`light`, `standard`, `heavy`) by difficulty. A stuck `standard` agent asks `heavy` for advice; a stuck `light` agent stops and reports. Before the first push the main session reads the diff itself and sends a large or costly change to `reviewer`.
`routing.md` goes into every session, so keep it under 2.5 KB. Subagents do not receive it, so rules for code belong in `agents/`.
Skills in `skills/` load on demand. Their sources are credited in `NOTICE`.
The plugin blocks nothing and checks nothing.

- The check is `claude plugin validate .`.
- Add no test suite, gate or script unless the user asks for one.
- Write `README.md` in Korean (합니다체). Write everything else in English.
- Refer to a skill as `harness:<name>`.
- The previous harness is at tag `legacy`.
