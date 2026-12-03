---
type: decision
status: active
updated: 2026-12-03
sources: ["#413", "#426", "#459", "https://code.claude.com/docs/en/permissions", "https://code.claude.com/docs/en/hooks-guide", "https://code.claude.com/docs/en/sandboxing", "https://code.claude.com/docs/en/best-practices", "https://code.claude.com/docs/en/permission-modes", "https://www.anthropic.com/engineering/claude-code-auto-mode", "https://www.anthropic.com/engineering/claude-code-sandboxing", "https://github.com/trailofbits/claude-code-config", "https://simonwillison.net/2025/Oct/22/living-dangerously-with-claude/", "bin/harness:check_hook_files", "claude/hooks/conductor-gate.sh:gh_segment_ok"]
verified_by: tests/harness.test.sh (gate-off refusal, init rules, old-rules warning), tests/gate.test.sh (merge --admin), tests/install.test.sh (conductor merge rule)
---
# 0021: irreversible actions are enforced by a mechanism

**Context.** The #413 audit found: on 2026-11-27, 2 conductor calls ran ungated because settings pointed at a missing `conductor-gate.sh` (Claude Code treats a hook that cannot run as a non-blocking error); 42 merges by the conductor, of which about 5 came after a FAIL review (upper-bound estimate, from log timing); deny rules (0014) covered 2 of the 6 destructive git forms (`reset --hard` and `push --force`; not `checkout .`, `restore .`, `stash drop/clear`, remote delete). The prompt said "Never merge", and the conductor merged anyway.

**Criterion** (Anthropic, best-practices and auto-mode posts): an action that is destructive, hard to reverse, or visible to others is enforced by a mechanism (deny rule, ask rule, gate deny, sandbox). Prompt prose and the auto-mode classifier do not count.

**Scope.**
- Enforced: gate-off start (exactly: `harness ask` refuses when a hook command that is a plain path, absolute or starting with `~/`, `$HOME/`, `${HOME}/` or `$CLAUDE_PROJECT_DIR/` with arguments allowed, names `conductor-gate` and points at a missing or unreadable file; `install.sh` writes an unquoted absolute path, which is covered), merge, `--admin`, discarding the working tree (`git checkout .`, `git restore .`, `git stash drop|clear`), remote branch delete (`--delete`, `-d`, `:ref`), forced update by a `+ref` that follows the repository argument, as in `git push origin +HEAD:main` (a force-push form, not a delete, #426), reading credential files.
- Not enforced: the `git -C <dir>` form of any rule (e.g. `git -C <dir> push --delete …`), absolute `git` paths (`/usr/bin/git push --force`), `git checkout HEAD -- .`, `git restore --source=HEAD --worktree .`, combined short flags (`git push -ud origin x` matches neither `-d` rule), `git branch -D`, `rm -rf`, release and tag pushes, `sh -c`/`cat` forms of any rule, review-keyed merge checks.
- Gate-off limits (not refused): the gate entry removed from settings; a quoted path; `bash /path/gate.sh`; an env prefix; a relative path; invalid settings JSON (jq output is ignored); user settings under `CLAUDE_CONFIG_DIR` (only `$HOME/.claude/settings.json` is read).

**Decision.**
- D1 gate-off: `harness ask` (in `require_checkout`) reads the hook commands of `~/.claude/settings.json`, the repo `settings.json` and `settings.local.json`. A missing or unreadable `conductor-gate` script refuses the ask (exit 1, nothing started); any other missing hook is one warning. Non-path commands are skipped; no hooks at all is no refusal (not a harness setup). `HOME` is honoured.
- D2 merge: ask rule `Bash(gh pr merge*)` makes every merge a user confirmation; the gate denies `gh pr merge --admin` (`--admin=…` too), beside the existing `-d`. The conductor may merge only when the user said so in this conversation, with `--squash`, never after a FAIL review or, for a big task, without a review. "The user merges" in AGENTS.md means the user, or the conductor on the user's word.
- D2 change: the review requirement is no longer "for a big task"; every PR needs a review except one that changes only Markdown under `docs/` or `README.md` files. Source is issue #459: the user's request of 2026-12-03 that small code PRs be reviewed; the docs/README-Markdown exception is the issue's plan.
- D3 deny rules: fourteen added after the nine of 0014 (twelve at first, then `Bash(git push -d*)` and `Bash(git push * -d*)` after review; `-d` needs a space before it, so a branch named `feat/x-d` passes, probed). Probed with `claude -p` (fake `git` logging argv, `--setting-sources local`, haiku): each Bash pattern blocks its target and lets `git checkout -- <file>`, `git push -u origin feat/x`, `git push origin HEAD:refs/heads/x` and `feat/x:feat/x` through. A trailing `:*` is Claude Code's legacy prefix syntax and never matched, so the delete form is `Bash(git push * :**)`. The review probed the `Read` rules with real claude 2.1.332: reads of `~/.npmrc`, `~/.git-credentials`, `~/.gnupg/x` and `~/.config/gh/x` were denied, a control path was not. Unverified: whether `~` in a Read rule follows `$HOME`.
- D3 finding (#426): no rule was added for a leading `+ref` as the first argument of `git push`. git takes the first non-option argument of `push` as the repository, so that is not a forced update. Probe with git 2.50.1: `git push +main` failed with "'+main' does not appear to be a git repository", `git push +HEAD:main` with "transport 'ssh' not allowed" (read as an ssh address), and the control `git push origin +HEAD:main` force-updated the branch.
- A 14-day scan of worker stream logs found hits only for `*--delete*` (one manual remote cleanup, now covered by `lane rm`) and none for the other new patterns; conductor transcripts were not scanned.
- `lane rm` deletes the remote branch inside `harness`, not as a Bash tool call, so the rules do not touch it.

**Status.** Active. Amends 0014 (rule set); 0012 (gate) unchanged apart from `--admin`.

**Consequences.**
- Not a security boundary: Bash patterns stop the usual invocation, not `sh -c`, `git -C` or Bash `cat ~/.npmrc`. The command-text-independent option is the sandbox (see sandboxing docs); deferred to its own issue.
- Deferred: a merge check keyed on the last review (`target_branch`/`target_head`) → #324 stage 3. GitHub branch protection on `main` is the user's setting, not the harness's.
- Checkouts initialised before #413 get the "run 'harness init' again" warning; init adds only the missing rules.
- Removing a rule means a conductor or worker can run that command with no stop; `Read(~/.npmrc)` etc. also block the user's own sessions in that checkout.
