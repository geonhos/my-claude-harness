---
type: decision
status: active
updated: 2026-12-03
sources: ["#441", "#435", "127c1ab", "00e9ff7", "e654605"]
verified_by: tests/install.test.sh
---
# 0023: Minors are fixed in the same PR; `needs-user`; another design after two same-class FAILs

**Context.** Every review round filed one `follow-up` issue for its Minors (0020), so the issue list filled with items the user never reads. Analyst count of 2026-12-02, issues since 2026-11-01:
- 47 `follow-up` issues: 23 review Minors, 5 flake records, 19 other.
- 28 were closed by a PR and 16 were open; Minors took a median 2.2 days to close.
- In the week 11-26..12-02 the harness created 35 follow-ups, 19 of them review Minors.
- Of the 16 open, 2 needed the user.

**Decision.** (user, 2026-12-02)
1. After a review PASS the conductor sends the reviewer's Minor and Style items together, once, to the implementer (`--keep`). A re-review (delta: the fix commits only) runs only when that fix changes code, tests, or an agent prompt or skill (`claude/agents/`, `claude/skills/`, `AGENTS.md`); other docs-only and comment-only fixes need none. A delta review that FAILs follows the normal FAIL rule. In a FAIL round the Minor and Style items go to the implementer with the Critical/Major findings, in the same fix brief. There is one Minor round per PR. Minors it does not absorb (not fixable in scope, or reported by a later passing review) become one `follow-up` issue; that review's Style items go once more to the implementer with no further review.
2. `follow-up` is for an item the harness found that the PR cannot absorb: flake records, out-of-scope bugs, reminders, the left-over Minors of rule 1, and items that wait for the user (a deferred decision, a needed user action). No longer filed: review Minors per round, and open questions that block the work (asked with `AskUserQuestion`).
3. `needs-user` marks an issue a human must read or act on: a bug that blocks work, a needed user action (machine setting, re-running `harness init`, deleting something on GitHub), or a decision that does not block the work now and waits for a date or event. A harness-found one carries both `follow-up` and `needs-user`, so it stays out of the open-task query `-label:wiki -label:follow-up`. A task issue (no kind label) may carry `needs-user` while it waits for the user. The user reads `gh issue list --label needs-user` and need not read other follow-ups. The conductor removes the label once the user has answered or acted. A decision that blocks the work is still asked with `AskUserQuestion` (0017). The 14-day not-planned close of 0020 rule 3 skips issues that carry `needs-user`.
4. When the review of one change FAILs twice with a finding of the same class (what is wrong, not `file:line`), the conductor sends no further fix within that design: it runs `/analyze` for a design in which that class cannot occur, shows it as a plan and waits for approval. This replaces "ask the user when the same finding returns after its fix"; asking when a fix changes the approved plan stays.
5. A brief that names the advisor wins, in a fix round too; without that, the implementer does not call the advisor in a fix round.

Evidence for rule 4: in #435 the push gate read Bash command text, and its review FAILed three times (`127c1ab`, `00e9ff7`, `e654605`) for the same reason: a command form its own interpretation did not cover. The git `pre-push` hook design ([0022](0022-push-check-in-git-hook.md)) came only after the user asked for another approach.

`needs-user` is not the `needs-decision` label that [0017](0017-questions-asked-together.md) removed: `needs-decision` had no reader; on 2026-12-02 the user asked for a label that marks what a human must read, named `needs-user`, and reads that list. 0017 still holds for a question about the work in hand (asked together, at the latest before the PR or the final report); `needs-user` is for an item not tied to the current PR that waits for a date, an event or a user action.

Unchanged: the reviewer's verdict criteria, no PR after a FAIL, plan approval before a design change.

**Status.** Active. Narrows rule 3 of [0020](0020-issue-kinds.md): its lead list (what becomes a follow-up) is replaced by rule 2 here, its clause "Review Minors: one issue per review round" by rule 1, and its 14-day close now skips `needs-user` issues. The rest of 0020 stands.

**Consequences.**
- Removed: the "one issue per review round" filing. Style and Minor share one path; Style items go alone only after a later passing review.
- A Minor fix that touches code, tests, a prompt or a skill costs one more implementer call and one delta review.
- Prompt text changed in `AGENTS.md` (and its template), `claude/agents/conductor.md`, `claude/agents/implementer.md`, `claude/agents/reviewer.md`, `claude/skills/review/SKILL.md` and `README.md`. The review brief now lists the findings of earlier rounds, so the reviewer can name a repeated class.
- The `needs-user` label was created on GitHub for this repository. The change adds no code that creates it elsewhere.
- Undo: restore the previous wording from the commit that adds this page.

**Rejected options.**
- One `follow-up inbox` issue: items cannot be closed one by one and get no PR link.
- A local file: `.harness/` is per work folder and lost at `lane rm`.
- Not recording bugs: loses real defects such as #435 and #426.
