---
name: debugging
description: Rules for finding the cause of a bug. Load it when a test fails for an unknown reason, when a command, build or configuration fails, or when code behaves unexpectedly. Load it before you change anything to fix the failure.
---

# Debugging

Use these rules to find a cause before you fix it. They apply to a failing test, a failing command, a build or configuration error and unexpected behaviour.
Source: obra/superpowers 5.1.0 `systematic-debugging` (MIT), shortened and reworded; license notice: `NOTICE` at the plugin root. If the repository's own instructions or your agent role's instructions set a different rule, follow those instructions.

## Find the cause
1. Do not change code or configuration to fix a failure until you can name its cause.
2. Read the whole error output: the message, the stack trace, the line numbers and the exit code.
3. Reproduce the failure with one command. If it does not reproduce, collect more data (logs, inputs, environment); do not guess.
4. Check what changed since it last worked: `git diff`, `git log`, dependency versions, configuration and environment variables.
5. If the failure crosses more than one component, log what enters and leaves each boundary. Run once and find the layer where the value goes wrong.
6. Trace a wrong value back to where it is first made wrong. Fix it there, not where it shows.
7. Compare with a case that works: the same code elsewhere in the repository, or the reference documentation. List every difference.

## Test one hypothesis at a time
8. State one hypothesis: "X fails because Y". Make the smallest change that tests it; change one thing at a time.
9. If the change does not confirm the hypothesis, undo it and form a new one. Do not stack a second fix on the first.
10. If you do not understand something, say so in your report.

## Fix and stop
11. Fix the cause with one change. Write a test that fails on the bug first (`harness:test-writing` rule 7). If no test can cover it, name the command that shows the failure.
12. After three failed fixes, stop. Report what you tried, what each attempt showed, and why the design may be the cause.
13. If you cannot find the cause, report what you checked and what you ruled out.
