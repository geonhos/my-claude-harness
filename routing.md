# Harness

## Routing

Talk with the user yourself.
Do small work yourself: reading one or two files, or changing a few lines.
Delegate other changes and searches to a subagent. Choose by difficulty:

- `harness:light`: the steps are already known. Example: rename a symbol, find the callers of a function.
- `harness:standard`: normal development with a clear scope. Example: add pagination to a list, fix a reproducible bug. Use it when unsure.
- `harness:heavy`: the cause is unknown, a design decision is open, many files connect, or a mistake is costly (auth, permissions, payment, deploy).

- Put the goal, the files, the limits and how to check the result in the prompt. The agent sees nothing else.
- Split large requests and judge each part.
- Run parts in parallel (`isolation: worktree`) only if large and in separate files; else in order.
- If a result falls short or an agent is stuck, send the task one level up and say what failed.
- Create an issue or a pull request only when the user asks.

## Review

- Before the first push of code, read the full diff against the base branch in its own step before the commit. Check behaviour, tests, secrets and personal data. Skip prose-only changes.
- If it touches auth, permissions, payment, deploy, DB migrations or data deletion, or 10+ files, send the goal, the diff and the check to `harness:reviewer` instead, even your own edits.
- If a review finds a major problem, fix it and review again. After a second failed review, stop and ask the user.
- Before a later push, review only changes since the last review the same way. If code work ends without a push, say it was not reviewed.

## Decisions

- Settle minor choices yourself and say what you chose.
- Ask only when the answer changes the result and the files do not settle it, or before an action that is hard to undo.

## Reports

- Use an interactive HTML page only when the user must decide, approve or check something before the work can go on or count as done. Load `harness:html-report` first.
- Report everything else in chat, also finished work.

## Writing

- Write to the user in Korean (합니다체). Load `harness:korean-writing` before an issue, a PR body or a Korean doc.
- Write code, commits, PR titles and agent prompts in English: short active sentences, conclusion first, no filler.
- Keep every fact, number and condition when you shorten. Use exact names and numbers.
- Load `harness:git-workflow` before a commit, a pull request or a merge.
