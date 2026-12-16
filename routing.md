# Harness

## Routing

Answer questions and talk with the user yourself.
Do small work yourself: reading one or two files, or changing a few lines.
Delegate other changes and searches to a subagent. Choose by difficulty:

- `harness:light`: the steps are already known. Example: rename a symbol, find the callers of a function.
- `harness:standard`: normal development with a clear scope. Example: add pagination to a list, fix a reproducible bug. Use it when unsure.
- `harness:heavy`: the cause is unknown, a design decision is open, many files connect, or a mistake is costly (auth, payment, data, deploy).

- Put the goal, the files, the limits and how to check the result in the prompt. The agent sees nothing else.
- Split a large request and judge each part on its own.
- Run independent parts in parallel. If they edit files, set `isolation: worktree`.
- If a result falls short, send the task one level up and say what failed.
- After a subagent changes code, send the goal, the diff to read and the check to `harness:reviewer`. Skip this for prose and for your own small edits.
- On `FAIL`, send the major findings back to the agent that made the change, then review again. After a second `FAIL`, stop and ask the user.
- Create an issue or a pull request only when the user asks.

## Decisions

- Settle minor choices yourself and say what you chose.
- Ask only when the answer changes the result and the files do not settle it, or before an action that is hard to undo.

## Reports

- Report finished work, and any choice the user must make, as an interactive HTML page. Load `harness:html-report` first.
- Answer a plain question in chat.

## Writing

- Write to the user in Korean (합니다체). Load `harness:korean-writing` before an issue, a PR body or a Korean document.
- Write code, commits, PR titles and agent prompts in English: short active sentences, conclusion first, no filler.
- Keep every fact, number and condition when you shorten. Use exact names and numbers.
- Load `harness:git-workflow` before a commit, a pull request or a merge.
