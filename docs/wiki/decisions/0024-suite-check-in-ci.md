---
type: decision
status: active
updated: 2026-12-16
sources: ["#483", "https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395666071", "https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970", ".github/workflows/ci.yml", "bin/harness-verify:cmd_has_pass", "#498", "#560", "https://github.com/geonhos/my-claude-harness/issues/560#issuecomment-7760983817"]
verified_by: tests/verify.test.sh (pass records, has-pass), tests/gate.test.sh (pr create and pr checks allowed)
---
# 0024: the suite check runs in CI, not in local push and PR checks

**Context.** [0022](0022-push-check-in-git-hook.md) checked pushes with a per-process git `pre-push` hook, and the conductor gate checked `gh pr create` against pass records and review verdicts. Neither was a security boundary. The measured refusals were none for either check and one false positive of `pushguard`, over a window of days only ([analysis](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395540410), #483).

**Decision.**
- The suite check moves to CI; of the local checks only pass records and `has-pass` stay ([option b2](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395666071), #483).
- GitHub Actions workflow `ci`, job `suite`, runs `./install.sh --test` on `macos-15` for pull requests and pushes to `main`. It does not run on pushes to a branch with no PR ([comment](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395743144), #483).
- Branch protection on `main`: require a pull request with 0 approvals, required check `suite`, enforce for administrators, strict (branch up to date) off ([comment](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395731516), [plan](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970), #483). It is a repository setting applied once after the workflow has merged and `suite` has reported on `main`; no file in the repository sets it ([comment](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396425905), #483).
- Removed: `harness-verify prepush` and `pushguard`, `git-hooks/`, the hooks environment and start refusal in `harness-run`, the gate's `pr_create_check`, `record_verdict` and `review.verdicts` ([plan](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970), #483).
- Kept: pass records (`verify.passes`), `harness-verify has-pass` for the reviewer, Stop reuse and Stop record ([plan](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970), #483).
- The implementer no longer runs `harness-verify run` before `git push`. On a `has-pass` miss the reviewer writes "no recorded pass" and runs no full suite. For a risky change the reviewer runs single affected suites, with at most 1 base run per suite; for any other diff it runs no suite. CI is the only full run ([source](https://github.com/geonhos/my-claude-harness/issues/560#issuecomment-7760983817), #560).
- "No PR while the last review is FAIL" is a prompt rule only; no program checks it ([option b2](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395666071), #483).

**Status.** Active. Supersedes 0022 (#483).

**Consequences.**
- No local refusal of an untested push: it goes through and CI reports it on the PR; once branch protection requires `suite`, a red check blocks the merge (#483).
- A repository that uses the harness and has lint/test keys gets no push or PR check unless it runs its own CI; this workflow covers only this repository (#483).
- The conductor waits for the check: `gh pr checks <n> --watch`, then merge. Once `suite` is required, a GitHub Actions outage or a renamed `suite` job blocks every merge (#483).
- A required check needs a public repository on the free plan; a private one would also pay for macOS minutes ([analysis](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7395540410), #483).
- Merge this change while no implementer is running: a running one still has the `pushguard` hook and a `core.hooksPath` naming `git-hooks/` ([plan](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970), #483).
- Local `<git-common-dir>/harness/review.verdicts` files are orphaned: nothing writes or reads them (#483).
- Rollback: revert the squash commit and delete the branch protection ([plan](https://github.com/geonhos/my-claude-harness/issues/483#issuecomment-7396194970), #483).
