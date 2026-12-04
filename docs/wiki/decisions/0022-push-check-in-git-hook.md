---
type: decision
status: superseded
updated: 2026-12-04
sources: ["#435", "#324", "git-hooks/pre-push", "git-hooks/_delegate", "bin/harness-verify:cmd_prepush", "bin/harness-run"]
verified_by: tests/verify.test.sh (pre-push and pushguard blocks), tests/headless-implementer.test.sh (env)
---
> Superseded by [0024](0024-suite-check-in-ci.md) (#483): the suite check runs in CI; `git-hooks/`, `prepush` and `pushguard` are removed.
# 0022: the push check runs in a git pre-push hook, not on command text

**Context.** `harness-verify pushgate` (#324 stage 2) was a PreToolUse hook that read the Bash command to find `git push` and the refs it would send. Three review rounds of follow-up fixes (branch `fix/435-324-2-minor-pass-differs-stash`) still left spellings it misread or did not see. Only git knows what is pushed.

**Decision.**
- `harness-run` gives the implementer, and only the implementer, a `core.hooksPath` entry through `GIT_CONFIG_COUNT`/`KEY_n`/`VALUE_n`, appended after any existing entries, plus `HARNESS_VERIFY_ROOT`. Nothing is written into the repository or any git config file.
- The implementer is not started (exit.json rc 1, reason in `<role>.err`, so `harness ask` prints it and exits 1) when `GIT_CONFIG_COUNT` is not a number, `git-hooks/pre-push` is missing or not executable, `git-hooks/` differs from the harness checkout's HEAD, or the git comparison itself fails. In that comparison ignored files count, dotfiles directly in `git-hooks/` do not (git runs no hook named `.*`, and Finder writes `.DS_Store`), and a harness directory with no `.git` skips it. The earlier warning went only to `<role>.runner.log`, which `harness ask` does not print.
- `git-hooks/pre-push` asks `harness-verify prepush`, which needs a pass record for `<sha>^{tree}` of every pushed ref line. Once gated, an internal error refuses.
- A `core.hooksPath` entry replaces the repository's whole hooks directory, so every other hook name is a symlink to `git-hooks/_delegate`, which resolves the repository's own directory with the harness entry renamed and execs the same-named hook.
- `harness-verify pushguard` denies a command containing both `push` and `--no-veri`. It is the only check left on command text, a plain substring test; do not add parsing to it.

**Status.** Active. Replaces the pushgate hook of #324 stage 2.

**Consequences.**
- Not a security boundary. Past the hook: `git -c core.hooksPath=…`, `GIT_CONFIG_COUNT=0`, `env -u`/`env -i`, `GIT_CONFIG_PARAMETERS`, `git send-pack`, GitHub API writes, non-git clients, git older than 2.31, `--no-verify` written into a script or alias file, a missing `jq`.
- Inside the implementer's environment `git rev-parse --git-path hooks` names the harness `git-hooks/`. A hook installer that writes there changes the harness checkout (through the symlinks, `_delegate` itself), not the repository. The running ask does not notice; the next implementer start is refused.
- Editing a file under `git-hooks/` in the installed checkout stops implementer asks until it is committed or restored. Suites run `harness-run` from a copy without `.git` for this reason (`tests/harness-lib.sh`, `RUN_ROOT`).
- A clone of a repository whose verify config is only in the gitignored `.harness/verify.local.json` has no config, counts as unconfigured, and its pushes are allowed.
- `--no-verify` assembled inside one Bash command (`f=--no; git push $f-verify`, `"--no-""verify"`) is not denied by `pushguard`.
- A hook name with no link in `git-hooks/` (a name git adds later, the git-p4 `p4-*` hooks) is not handed to the repository's hook under the implementer environment.
- Do not remove or rename the entry of another harness checkout by hand: two live entries would hand each hook to each other. `harness-run` and `_delegate` switch the inherited ones off.
- `git init` runs `reference-transaction` before the new directory is a repository (git 2.50.1); the delegate exits 0 there instead of failing the init.
- The hooks come from the checkout `harness-run` was installed from, so every implementer git command with a hook starts one more shell.
