---
name: analyze
description: Conductor only. Delegate a read-only investigation (unknown code, design questions, plans, "what/why/where") to the analyst worker and relay its report. Use when the answer needs source code read but not changed.
argument-hint: <what to find out, and what decision it feeds>
---

# /analyze: delegate to the analyst worker (opus)

## Steps

1. Write a self-contained brief to `.harness/task-analyst.md` from
   `$ARGUMENTS` and the conversation. The analyst has no other context. Cover:
   - **Goal**: the question to answer and the decision it feeds.
   - **Area**: files, directories or symbols to start from, if known.
   - **Constraints**: read-only: do not modify files, do not commit.
   - **Done criteria**: what the report must contain: file paths with line
     ranges, current behaviour, options with trade-offs when asked.
   - **Steps**: a `## Steps` numbered list, one line per step (the band shows `step/total`, the `/workers` pane the step list); the Korean title and step names are as conductor.md's Loop step 2 says.
2. Run it from the primary folder, as conductor.md's Loop step 2 says:

   ```
   harness ask analyst 'Read .harness/task-analyst.md and do it.'
   ```
3. Read any `.harness/*-detail.md` the report points at yourself (the gate allows `.harness/`).
