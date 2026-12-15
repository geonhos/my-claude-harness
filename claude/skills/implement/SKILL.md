---
name: implement
description: Conductor only. Delegate a change (code, tests, config, hooks, scripts, commits, pushes, anything outside docs/**/*.md and .harness/) to the implementer worker and relay its report. Use whenever a file the conductor cannot write must change.
argument-hint: <what to change; the commit message if it should commit>
---

# /implement: delegate to the implementer worker (sonnet)

## Steps

1. Write a self-contained brief to `.harness/task-implementer.md` from
   `$ARGUMENTS` and the conversation. The implementer starts a fresh session. Cover:
   - **Goal**: the exact behaviour wanted, what must not change, other constraints and done criteria.
   - **Files or area** to touch; the spec or plan under `docs/` to follow.
   - **Tests**: which to add or update, and the command that must pass.
   - **Commit**: whether to commit, the exact message, and whether to push.
     Say "do not commit" when unsure.
   - **Report**: files touched, how it verified, the commit hash.
   - **Steps**: a `## Steps` numbered list, one line per step (the band shows `step/total`, the `/workers` pane the step list); the Korean title and step names are as conductor.md's Loop step 2 says.
2. The brief goes to `<path>/.harness/task-implementer.md`, where `<path>` is the task's work folder (conductor.md "How to work").
   Run it as conductor.md's Loop step 2 says:

   ```
   harness -C <path> ask implementer 'Read .harness/task-implementer.md and do it.'
   ```
