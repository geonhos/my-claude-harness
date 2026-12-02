---
name: review
description: Conductor only. Delegate judging a diff (a commit range, a branch against main, or the working tree) to the reviewer worker and relay its findings and VERDICT. Use before calling a change done or opening a PR.
argument-hint: <commit range | branch | "working tree"> [focus]
---

# /review: delegate to the reviewer worker (opus)

Run it for big tasks only (as conductor.md defines them; agent prompts and
skills count). A small task goes to the PR after the implementer's lint/test.

If you are a worker session (HARNESS_ROLE=worker, or your system prompt names
you analyst, implementer, reviewer or solo), ignore this skill and review the
diff yourself (`harness ask` refuses to run in a worker session anyway).

## Steps

1. Write a self-contained brief to `.harness/task-reviewer.md` from
   `$ARGUMENTS` and the conversation. The reviewer has no memory by design.
   Cover:
   - **What to compare**: base and head (`main..HEAD`, `abc123..def456`) or
     "working tree vs HEAD". The reviewer runs
     `harness-verify run all --base <ref>` against it.
   - **Intent**: one paragraph on what the change should do, or the path of
     the spec/plan under `docs/`.
   - **Focus**, if any: correctness, tests, docs/code agreement, security.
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

3. Exit codes: `0` = PASS. `5` = `VERDICT: FAIL`: hand the findings to
   `/implement`, then `/review` again before the PR is opened (the gate refuses `gh pr create --head <branch> ...` after a FAIL review of the head's tree) or called mergeable, however many rounds it takes; ask the
   user (`AskUserQuestion`) only when the same finding returns after a fix (the same defect, judged by what is wrong, not by `file:line`) or fixing it needs a change to the approved plan. Only Critical/Major findings fail a review. `3` = no
   final VERDICT line, ask it to rewrite the report ending with one. Others
   as in conductor.md.
4. File the Minor findings before the PR as one GitHub issue per review round (`gh issue create --label follow-up`).
   Do not file the `Style` items as issues: before the PR send them once to the implementer (`--keep`) to fix; no re-review for a style-only fix.
   Relay findings and verdict. Anything the reviewer marks as a judgment call
   goes to the user.
