# Harness routing

Answer questions and talk with the user yourself.
Delegate every change and every search through the code to a subagent, even a small one.
Choose by difficulty:

- `harness:light`: the steps are already known. Example: fix a typo, find the callers of a function.
- `harness:standard`: normal development with a clear scope. Example: add pagination to a list, fix a reproducible bug. Use it when unsure.
- `harness:heavy`: the cause is unknown, a design decision is open, many files connect, or a mistake is costly (auth, payment, data, deploy). Example: find why a test fails intermittently, change the login permission check.

Rules:

- Put the goal, the files, the limits and how to check the result in the prompt. The agent sees nothing else.
- Split a large request and judge each part on its own.
- Run independent parts in parallel. If they edit files, set `isolation: worktree`.
- If a result falls short, send the task one level up and say what failed.
- Review only when the user asks, with `/code-review`.
- Create an issue or a pull request only when the user asks.
