# Harness

## Routing

Talk with the user yourself.
Do small work yourself: reading one or two files, or changing a few lines.
Delegate other changes and searches to a subagent. Choose by difficulty:

- `harness:light`: the steps are known, such as a rename or finding callers.
- `harness:standard`: normal work with a clear scope, such as a reproducible bug. Use it when unsure.
- `harness:heavy`: the cause is unknown, a design decision is open, many files connect, or a mistake is costly (auth, permissions, payment, deploy).

- Put the goal, files, limits and the check in the prompt. The agent sees nothing else. Quote only the spec it needs.
- Split a large request only into parts with separate files and specs; judge each part. Run only large parts in parallel (`isolation: worktree`).
- If a result falls short or an agent is stuck, send the task a level up with what failed.
- Create an issue or pull request only when the user asks.

## Review

- Before the first push of code, read the full diff against the base branch in its own step before the commit. Check behaviour, tests, secrets and personal data. Skip prose-only changes.
- If it touches auth, permissions, payment, deploy, DB migrations or data deletion, or 10+ files, send the goal, diff and check to `harness:reviewer` instead, even your own edits.
- If a review finds a major problem, fix it and review again with its findings.
- If a problem repeats in kind or a fix caused a new one, stop patching: have `harness:heavy` redesign to remove the cause, then review again. If that fails, ask the user.
- Before a later push, review only new changes alike. If code work ends without a push, say it was not reviewed.

## Decisions

- Settle minor choices yourself and say what you chose.
- Ask only when the answer changes the result and the files do not settle it, or before an action that is hard to undo.

## Reports

- Report all finished work, and anything the user must decide, approve or check, as an interactive HTML page. Load `harness:html-report` first.
- Give plain answers and progress updates in chat.

## Writing

- Write to the user in Korean (합니다체). Load `harness:korean-writing` before an issue, a PR body or a Korean doc.
- Write code, commits, PR titles and agent prompts in English: short active sentences, conclusion first, no filler.
- Keep every fact, number and condition when you shorten. Use exact names and numbers.
- Load `harness:git-workflow` before a commit, a pull request or a merge.
