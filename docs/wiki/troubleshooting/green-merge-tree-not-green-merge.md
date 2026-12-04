---
type: troubleshooting
status: active
updated: 2026-12-04
sources: [ask 1796024004-90813-27409, "#412", 5f93a8c, tests/install.test.sh, .github/workflows/ci.yml, "https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs"]
verified_by: human (review of the #335 branch at 5f93a8c, merged-tree suite run)
---
# A green merge-tree is not a green merge

**Symptom.** A branch with a clean `git merge-tree` and a green suite fails on main after the merge.

**Cause.** Main added a lint-style grep test that the branch's new text breaks without any textual conflict. #412 added `tests/install.test.sh` "one placeholder name <agent> in conductor.md and skills"; the #335 branch (head 5f93a8c) wrote `<worker>` at `claude/agents/conductor.md:159`.

**Fix.** Before calling a branch merge-ready, run the suites on the merged tree: `git merge-tree --write-tree`, then `git commit-tree`, then a detached worktree of that commit as a sibling of the repo, never under `mktemp` (`base-worktree-during-suite.md`). CI's `pull_request` run (`.github/workflows/ci.yml`) tests the merge with main only as of the event that started it: a re-run reuses that event's `GITHUB_SHA`, so when main moves afterwards, push again (for example after merging main into the branch) before merging.

**Evidence.** Reviewer ask 1796024004-90813-27409: `git merge-tree` reported no conflict, and the merged tree failed `tests/install.test.sh` on exactly that check (355 passed, 1 failed).
