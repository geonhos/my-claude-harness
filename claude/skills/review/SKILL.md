---
name: review
description: Conductor only. Delegate judging a diff (a commit range, a branch against main, or the working tree) to the reviewer worker and relay its findings and VERDICT. Use before calling a change done or opening a PR.
argument-hint: <commit range | branch | "working tree"> [focus]
---

# /review: delegate to the reviewer worker (opus)

Run it before every PR, except one that changes only Markdown under `docs/` or
`README.md` files: it goes to the PR after the implementer's lint/test.
An error you can name in an implementer report (a wrong fact, a statement that
disagrees with the brief or the issue, a rule breach that left a wrong result)
goes to the implementer (`--keep`) before `/review`: wait for the fix, and never
hand a known error to the reviewer.

If you are a worker session (HARNESS_ROLE=worker, or your system prompt names
you analyst, implementer, reviewer or solo), ignore this skill and review the
diff yourself (`harness ask` refuses to run in a worker session anyway).

## Steps

1. Write a self-contained brief to `.harness/task-reviewer.md` from
   `$ARGUMENTS` and the conversation. The reviewer has no memory by design.
   Cover:
   - **What to compare**: base and head (`main..HEAD`, `abc123..def456`) or
     "working tree vs HEAD". The reviewer runs the suite only for uncommitted
     changes or a head that `harness-verify has-pass` does not pass.
   - **Intent**: one paragraph on what the change should do, or the path of
     the spec/plan under `docs/`.
   - **Focus**, if any: correctness, tests, docs/code agreement, security.
   - **Earlier rounds**, when this change was reviewed before: their findings, one line each.
   - **Constraints**: read-only: do not fix, do not commit.
   - **Report**: findings ordered by severity, each with `file:line` and why;
     the **last line must be `VERDICT: PASS` or `VERDICT: FAIL`**.
   - **Steps**: a `## Steps` numbered list, one line per step (the band shows `step/total`, the `/workers` pane the step list).
   - **Korean**: `Title-ko: <Korean noun phrase>` as a top line of the brief and `[ko: <Korean noun phrase>]` at the end of each `## Steps` item (the `/workers` pane shows `Title-ko` and the step names; noun phrases, not 합니다체).
2. Run it as conductor.md's Loop step 2 says (Bash `run_in_background: true` and `timeout: 7200000`, `description`: `<agent> <Title-ko> (#issue)`; the task notification wakes you):

   ```
   harness ask reviewer 'Read .harness/task-reviewer.md and do it.'
   ```

   To review a work folder's uncommitted tree, run it as `harness -C <folder> ask reviewer ...`; a pushed branch or PR can be reviewed from the primary folder.

3. Exit codes: `0` = PASS. `5` = `VERDICT: FAIL`: hand the findings, with that report's Minor and `Style` items in the same fix brief, to
   `/implement`, then `/review` again before the PR is opened (the gate refuses `gh pr create --head <branch> ...` after a FAIL review of the head's tree) or called mergeable, however many rounds it takes. When two FAILs of this change have a
   finding of the same class (what is wrong, not `file:line`), send no further fix within that design: first `/analyze` a design in which that class cannot occur, then show it to the user as a plan and wait for approval. Otherwise ask the user (`AskUserQuestion`) only when fixing a finding needs a change to the approved plan. Only Critical/Major findings fail a review. `3` = no
   final VERDICT line. For it and the other codes follow the `next:` lines,
   as conductor.md says.
4. After a PASS send the reviewer's Minor and `Style` items together, once, to the implementer (`--keep`) before the PR. Re-review (delta: the fix commits only) only when that fix changes code, tests, or an agent prompt or skill (`claude/agents/`, `claude/skills/`, `AGENTS.md`). Other docs-only and comment-only fixes need none; a delta review that FAILs follows step 3.
   One Minor round per PR, no second: Minors it leaves (the implementer could not fix one in scope, or a later passing review reports them) become one `follow-up` issue (`gh issue create --label follow-up`, plus `--label needs-user` when a human must read or act on it). That review's `Style` items go once more to the implementer, with no further review.
   Relay findings and verdict. Anything the reviewer marks as a judgment call
   goes to the user.
