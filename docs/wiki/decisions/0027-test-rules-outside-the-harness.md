---
type: decision
status: active
updated: 2026-12-16
sources: ["#560", "https://github.com/geonhos/my-claude-harness/issues/560#issuecomment-7760983817", "#532", "https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848", "https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621", claude/agents/implementer.md, claude/agents/conductor.md, tests/install.test.sh]
verified_by: tests/install.test.sh (moved test clauses absent from the agent prompts; harness-verify exception and risky-change fail standard present)
---
# 0027: the testing plugin owns how to write and select tests; the harness keeps process steps

**Context.** The plugin `testing` of `geonhos/my-agent-guidance` has rules on writing, selecting and running tests, which the implementer prompt also covered (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)). Its SessionStart hook says that instructions the repository itself sets win where they differ (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)). 0025 had moved the writing rules out of the harness in the same way (#532).

**Decision.**
- The harness keeps process steps; the `testing` plugin owns how to write and select tests (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- The implementer prompt drops three clauses: run the relevant tests and lint before reporting, add or update tests, and which suites to run (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- The implementer still says in the report how each new test failed once (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- A fail on the old code, or for a guard with the guarded code removed, is required for a risky change only (#532, [answers](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621)).
- Other changes follow rule 7 of the `testing` skill (#532, [answers](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621)).
- The implementer still passes its tests before a commit, with the `harness-verify run` exception (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- `harness-verify run`, the Stop hook, and the reviewer's `has-pass`, base and mutant runs stay (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
  - [0024](0024-suite-check-in-ci.md) partly replaces this: the implementer no longer runs `harness-verify run` before a push, and the reviewer runs no full suite ([source](https://github.com/geonhos/my-claude-harness/issues/560#issuecomment-7760983817), #560).
- The reviewer severities do not change; a plugin item that no harness severity names stays Minor (#532, [answers](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621)).
- The conductor prompt drops the `flake` title and recurrence sentence; the `git` skill keeps that rule (#532, [answers](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621)).
- `tests/install.test.sh` checks that the moved clauses are absent and that the kept process clauses are present (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).

**Status.** Active. Extends the principle of [0025](0025-writing-guidance-outside-the-harness.md) to tests (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).

**Consequences.**
- Without the `testing` plugin, an implementer gets no instruction to add or update tests for changed behaviour (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)). The reviewer still reports a missing test as Major (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- Without it, a repository whose `AGENTS.md` names no tests gives the implementer no rule for which tests to run (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- Without it, no rule says that a new test of a non-risky change must fail once (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)). The report line still asks how each new test failed (#532).
- Without it, a repository with no verify config gets no instruction to run lint (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- Rule 7 accepts a fail against a deliberately wrong expected value, and an agent sees the rule only after it loads the skill (#532, [plan](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506057848)).
- The `flake` title rule of [0020](0020-issue-kinds.md) now lives in the `git` skill only; the rule itself stands (#532, [answers](https://github.com/geonhos/my-claude-harness/issues/532#issuecomment-7506268621)).
- A conductor without the `git` plugin has no `flake` title or recurrence rule, so duplicate flake issues are possible (#532).
- Rollback: restore the clauses in `claude/agents/implementer.md` and `claude/agents/conductor.md` from the squash commit's parent (#532). Also remove the checks that this change adds at `tests/install.test.sh:307-312`, or the suite fails (#532).
