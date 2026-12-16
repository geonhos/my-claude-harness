---
type: decision
status: active
updated: 2026-12-16
sources: ["#559", "https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053", claude/agents/conductor.md, claude/agents/implementer.md, claude/agents/reviewer.md, lib/harness-lane.sh]
verified_by: human
---
# 0028: issues only for what the user must read; fewer worker runs per change

**Context.** The plan on #559 counts 2026-12-01 to 2026-12-15. It reports 331 worker runs for 55 merged PRs and 3.14 implementer runs per work folder (#559). The harness created 73 issues, and 35 were `follow-up` (#559). It has two goals: fewer worker runs, and issues only for what the user must read (#559). The classification of Minor rounds and PRs was done by hand and may be off by 1 or 2 (#559).

**Decision.** The plan and these choices are approved ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)).

Issues:
1. The conductor opens an issue only when the user must decide, approve or act and cannot be asked now (#559, [approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)). The user cannot be asked now when `AskUserQuestion` is unavailable. The cases are:
   - a plan that waits for approval (#559);
   - a decision that waits for a date or event (#559);
   - an action only the user can do (#559).
2. A task needs no issue; an existing issue is linked (#559).
3. A plan that needs approval goes in an issue; one that needs none goes in the PR body (#559). Answers go in one comment on the task's issue, or in the PR body (#559).
4. An item that a PR cannot absorb is one line in the primary folder's `.harness/backlog.md`; a flake that recurs adds a count (#559). A done line is deleted (#559).
5. The rules drop the labels `follow-up` and `needs-user` and the 14-day close (#559). Open tasks are `gh issue list`, the backlog and `harness lane ls`; `wiki` issues belong to triage (#559).
6. `harness lane` accepts only an issue number, so a code change with no issue still gets one for its work folder (#559). A later step of the plan adds a slug form (#559).
7. `AGENTS.md` overrides the `git` plugin's issue-per-change rule and both labels in this repository ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559).

Worker runs:
8. After a PASS of a change that is not risky, the conductor opens the PR and writes Minor and `Style` items to the backlog ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559). A risky change keeps the Minor round (#559).
9. Only a change to Markdown under `docs/` or to `README.md` files skips `/review` ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)). Tests-only changes and small fixes are reviewed ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)).
10. Before each push of the task branch the implementer brings the default branch into it; a pushed branch is merged, never rebased ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559).
11. A wording finding in a document outside prompt files is Minor; a wrong fact keeps its rating ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559).
12. The conductor asks for the merge in the report that says a PR is ready ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559).
13. Before a third fix round after a review FAIL on one change, the conductor asks the user ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053), #559). The Minor round and a failing-check fix do not count: not counting them is a choice made in the implementation, not a cited decision. Rule 4 of [0023](0023-minors-in-the-same-pr.md) stays (#559).

Sources in decision pages:
14. A new or edited line may cite a PR; a decision made in chat is first written as a PR or issue comment (#559).

**Status.** Active. Supersedes parts of [0017](0017-questions-asked-together.md), [0020](0020-issue-kinds.md), [0023](0023-minors-in-the-same-pr.md) and [0026](0026-rules-block-keeps-harness-rules.md); each page names the part (#559). [0024](0024-suite-check-in-ci.md) is unchanged ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)).

**Consequences.**
- The backlog exists on one machine and has no history; deleting the primary folder loses it (#559).
- The Minor and `Style` items of a PASS on a change that is not risky are not fixed in that PR (#559).
- The conductor decides what is risky; in doubt it treats the change as risky (#559).
- These are prompt rules; no program checks them (`claude/agents/conductor.md`, #559).
- `harness init` still creates both labels, and lessons still go to the `wiki inbox` issue; later steps of the plan change code (#559).
- Undo: revert the squash commit of this change; backlog lines stay in the file (#559).

**Rejected options.**
- Running `suite` only after the merge: 2 of 34 PR runs failed on real defects that local verify missed (#559).
- Skipping `/review` for tests-only changes: both reviews of such changes found real defects (#559).
- Removing the Minor round for every change: one of the 3 delta-review FAILs was on a risky change (#559).
- Changing or disabling the `git` plugin: the `AGENTS.md` line was chosen ([approval](https://github.com/geonhos/my-claude-harness/issues/559#issuecomment-7723469053)).
