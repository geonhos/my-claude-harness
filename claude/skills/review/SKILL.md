---
name: review
description: Conductor only. Delegate judging a diff (a commit range, a branch against main, or the working tree) to the reviewer worker and relay its findings and VERDICT. Use before calling a change done or opening a PR.
argument-hint: <commit range | branch | "working tree"> [focus]
---

# /review: delegate to the reviewer worker (opus)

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
   - **Earlier rounds**, when this change was reviewed before: their Critical/Major findings, one line each, and the last reviewed head (the delta base); ask the reviewer to confirm each finding is fixed.
   - **Constraints**: read-only: do not fix, do not commit.
   - **Report**: findings ordered by severity, each with `file:line` and why;
     the **last line must be `VERDICT: PASS` or `VERDICT: FAIL`**.
   - **Steps**: a `## Steps` numbered list, one line per step (the band shows `step/total`, the `/workers` pane the step list); the Korean title and step names are as conductor.md's Loop step 2 says.
2. Run it as conductor.md's Loop step 2 says:

   ```
   harness ask reviewer 'Read .harness/task-reviewer.md and do it.'
   ```

   To review a work folder's uncommitted tree, run it as `harness -C <folder> ask reviewer ...`; a pushed branch or PR can be reviewed from the primary folder.

3. Exit codes: `0` = PASS, `5` = `VERDICT: FAIL`, `3` = no final VERDICT line. What follows each is in
   conductor.md: "How to work" for PASS and FAIL, "Exit codes from `harness ask`" for the rest.
4. Relay findings and verdict. Anything the reviewer marks as a judgment call
   goes to the user.
