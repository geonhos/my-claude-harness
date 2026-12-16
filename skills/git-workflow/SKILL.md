---
name: git-workflow
description: "Git and GitHub workflow: branch names, commit messages, pull requests and merging. Load before creating a branch, a commit, a pull request or an issue, and before merging."
---

# Git and GitHub workflow

If the repository's own instructions (AGENTS.md, CONTRIBUTING.md, a pull request template) set a different rule, follow them.
Sources: Conventional Commits 1.0.0, Chris Beams "How to Write a Git Commit Message", GitHub Docs "Linking a pull request to an issue".

## Language
- Commit messages, branch names and pull request titles are English.
- Issue and pull request bodies are for people. Use the language of the repository's writing guidance, else the requester's.
- Fixed tokens stay as they are: `## Summary`, `## Test plan`, `Fixes #N`, `Refs #N`, code.

## Secrets
- Redact logs and command output before you put them in an issue, a pull request, a comment or a commit message. Write `<redacted>` for each secret value.
- Quote a secret by its name, never its value: "`DATABASE_URL` is empty".
- If a secret value is already published, tell the user at once. The secret must be revoked and issued again.

## Branches
- Name: `<type>/<slug>`, or `<type>/<issue#>-<slug>` when an issue exists. Types: `feat`, `fix`, `docs`.
- Branch from the up-to-date default branch.
- Push with an explicit target: `git push -u origin <branch>`. Then run `git ls-remote origin <branch>` and check that it shows your `HEAD` commit. Exit code 0 alone does not prove the push.

## Commits
- Format: `<type>(<scope>)?: <subject>`. Types: `feat`, `fix`, `docs`, `test`, `refactor`, `chore`, `perf`. Add `!` after the type for a breaking change.
- Subject: imperative, lowercase after the colon, no final period, at most 72 characters.
- Body (optional): why, not how. Wrap at 72 characters.
- Stage named files, not `git add -A`.
- Never rewrite published history. Never discard changes you did not make.

## Pull requests
- Title: the Conventional Commit subject of the change.
- Body:

  ```text
  ## Summary
  <what changed and why; what is left out and why>

  ## Test plan
  - <command → result>
  ```

- Add `Fixes #N` when the merge completes the issue, or `Refs #N` when it does not. Add either line only when an issue exists.
- Create an issue only when the user asks.
- Squash merge only when a person says so in the current conversation.
- Never bypass branch protection (`--admin`). Never merge with a failing or pending check.
