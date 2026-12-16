---
type: troubleshooting
status: active
updated: 2026-12-16
sources: [ask 1793276439, 20261029-085439-implementer.jsonl, ask 1795055465-13759-24283, "#170", "#446", "#483", "#532"]
verified_by: serial vs parallel timing in .harness/time-budget-detail.md
---
# Workers looping over test suites serially

**Symptom.** An implementer ask runs ~30 min (2019 s) and 54 % of it (3 loops, 338/378/376 s) is test execution. The follow-up fix ask spent 349 of 457 s the same way.

**Cause.** The implementer prompt forbade only the literal `./install.sh --test`. A `for t in ...; do bash tests/$t.test.sh; done` over 9-12 suites got around it and runs everything serially (~350 s) where the parallel run takes ~70 s. The Stop hook then runs the full set anyway.

**Fix.** While iterating run only the affected suites, singly, and never loop over suites. `AGENTS.md` Harness rules states it for this repository (else `./install.sh --test` once, parallel). The `testing` plugin owns the selection of tests (rule 13: only the tests that cover the change). Its hook says that the repository's own instructions win where they differ ([0027](../decisions/0027-test-rules-outside-the-harness.md)). `reviewer.md` forbids a loop (#498). Keep "Pass the tests you ran while iterating before you commit" in the implementer prompt (claude/agents/implementer.md:50-52). The Stop hook gate runs after the commit and push, so that line is the only thing that orders tests before a commit. Its one exception (#446) applies only when the instruction has a `harness-verify run` come next on the clean tree: the commit precedes that run, and the Stop hook and the reviewer (`harness-verify has-pass`) reuse its pass record. The implementer no longer runs it before a push by default ([0024](../decisions/0024-suite-check-in-ci.md)). A #167 draft dropped it and its own implementer ran the last suite, `git commit` and `git push` in one Bash call (stream 20261119-112158-implementer.jsonl); review restored it.

**Evidence.** analyst ask 1793276439; `.harness/time-budget-detail.md` sections 1-3 (per-ask budget, long Bash calls, per-suite serial wall time).
