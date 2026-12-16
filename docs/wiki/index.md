# Wiki index

Read this first. Open a page only when it is relevant. `harness wiki-lint` checks the schema; page content and promotion rules: the Wiki section of `AGENTS.md`. Lessons belong in comments on the `wiki inbox` issue (0020). Lessons go stale fast: check `git log` for a fix before promoting one. A `file:line` cited from an unmerged reviewed branch moves when it merges, so `git fetch origin` and recheck each one on `origin/main`.

## Troubleshooting: ask completion and timeouts
- [ask --timeout is ms](troubleshooting/ask-timeout-is-milliseconds.md): `--timeout 1200` = 1.2s, in tests too (`007` = 7 ms); defaults are role-aware (active, 2026-11-27)
- [Serial suite loop](troubleshooting/serial-suite-loop.md): workers looping over suites cost 5x the parallel run; run singly or `./install.sh --test` once (active, 2026-12-16)
- [.harness root lookup](troubleshooting/harness-root-lookup.md): hook finds root by nearest `.harness/asks/`; one definition in lib/harness-root.sh; probe the gate from a checkout (active, 2026-11-16)
- [Docs-only skip scope](troubleshooting/docs-only-asks-skip-the-suite.md): Stop hook skips the suite only for `docs/`/`.harness/`; wiki runs wiki-lint only (active, 2026-11-03)

## Troubleshooting: workers and env
- [AGENTS.md is ignored when a CLAUDE.md exists](troubleshooting/agents-md-ignored-when-claude-md-exists.md): no CLAUDE.md on purpose; CLAUDE.md, .claude/CLAUDE.md or CLAUDE.local.md hides AGENTS.md unless it imports it; init warns (active, 2026-11-26)
- [Live gate edit](troubleshooting/live-gate-edit.md): a syntax error denies everything, other gate failures fail open silently; bash -n + suite before each save; probes fail on runtime-error stderr; replay real conductor calls; git/gh flags are an allowlist, read as git and pflag do (active, 2026-12-11)
- [In-place edit breaks running scripts](troubleshooting/in-place-edit-breaks-running-scripts.md): bin/ is live; bodies are brace-wrapped, edit via new inode; lib/ is safe while sourced eagerly; the loader lint is textual (active, 2026-12-04)
- [cd "$VAR" deny false hit](troubleshooting/cd-var-deny-rule-false-hit.md): after an unresolvable cd, Claude Code tests relative reads against ~/.ssh/** rules; use absolute paths or git -C (active, 2026-12-13)
- [Mod host UI defaults](troubleshooting/mod-host-ui-defaults.md): AbovePrompt is asked once per plugin, ordering is an `AbovePromptList` job; pane `Text` wraps, so a one-row cut is `truncate` (active, 2026-11-30)
- [Doc rewrite moves scope](troubleshooting/doc-rewrite-moves-scope.md): a compressed list's shared qualifier, a moved citation, an audit's copied suggestion, an unrun row or flag, a rule stated before its code, a moved rule's catch-all, a paraphrased brief or a rule moved into a plugin states what the source never said; check each sentence against code (active, 2026-12-15)
- [Rule copies drift](troubleshooting/rule-copies-drift.md): a rule in N files, a printed copy of a prompt rule, or a closed path list drifts; one canonical copy, a needed copy with a sync test, classes by property; a deny message that is the only copy stays complete (active, 2026-12-15)

## Troubleshooting: conductor
- [zsh extendedglob in gate revs](troubleshooting/zsh-extendedglob-in-gate-revs.md): `^` in a git show rev globs to file names; gate denies `^`, allows only `~N` with --stat; outside git show quote `'HEAD~1'` (active, 2026-12-08)
- [Conductor shell: one command](troubleshooting/conductor-shell-one-command.md): exactly one simple command: no `;`, `&&`, `|`, redirects (active, 2026-10-28)

## Troubleshooting: shell portability and tests
- [GNU stat -f](troubleshooting/gnu-stat-f.md): use `-nt`/`-ot` or `stat -c %Y` first (active, 2026-11-26)
- [bash signals and job control](troubleshooting/bash-signals-job-control.md): bg jobs ignore INT; `set -m` hands tty signals to children; a stopped child that traps TERM acts on it only after CONT (active, 2026-12-04)
- [Suite helpers outlive their run](troubleshooting/suite-helpers-outlive-their-run.md): a killed watchdog's sleep holds a piped stdout, job notices leak, "$dir/.." cleanup paths stop resolving; redirect, trap, resolve early (active, 2026-12-04)
- [zsh does not split $VAR](troubleshooting/zsh-no-word-split.md): under the zsh Bash tool an unquoted `$S` with spaces is one argument; pass words separately and print what each run got (active, 2026-11-27)
- [Global gitignore masks ignore gaps](troubleshooting/global-gitignore-masks-ignore-gaps.md): this machine's ~/.config/git/ignore hides missing excludes and its git config hides a clean runner's `git init` default; check with core.excludesFile=/dev/null, or an empty HOME and GIT_CONFIG_NOSYSTEM=1 (active, 2026-12-07)
- [Temp worktree fails worktree-guard](troubleshooting/base-worktree-during-suite.md): the guard is per repo, so any session's temp worktree (not only your own base) fails every running suite; remove only yours, else wait and rerun once; absolute path for worktree add (active, 2026-12-16)
- [Tests inherit worker env](troubleshooting/tests-inherit-worker-env.md): suites run by a worker see `HARNESS_ROLE=worker`; unset it (active, 2026-12-15)
- [verify run needs main or master](troubleshooting/verify-run-needs-main-ref.md): a bare run diffs against main, else master; neither → exit 2, no pass; fixtures create main at HEAD (active, 2026-12-04)
- [Half-assertion tests](troubleshooting/half-assertion-tests.md): `check [ a ] && [ b ]` asserts only a; prove fixes with a mutant; take expected values and inputs from outside the code under test; repeat items in every source a dedupe merges; count rows, not the tail row; `>/dev/null` hides the FAIL line; `check … | grep` and checks a test copy skips assert nothing; stale fakes on every read; test state, not the view; a probe that lost its stub PATH passes unless stderr is collected (active, 2026-12-15)
- [Two-dot diff after base moves](troubleshooting/two-dot-diff-after-base-moves.md): `git diff <base>` shows base's new commits as reverts; use `<base>...HEAD` (active, 2026-11-30)
- [Green merge-tree is not a green merge](troubleshooting/green-merge-tree-not-green-merge.md): main's new grep test can fail a branch with no conflict; run suites on the merged tree; after main moves, push again for a new CI run (active, 2026-12-04)
- [gh search index lag](troubleshooting/gh-search-index-lag.md): `gh issue list --label/--search` can miss an issue created seconds ago; use `gh issue view <n>` for a read after a write (active, 2026-11-30)
- [wiki-lint dangling sources](troubleshooting/wiki-lint-dangling-sources.md): lint checks only non-empty `sources`; grep the slug before deleting a suite or page (active, 2026-11-26)
- [No-edits brief skips report](troubleshooting/no-edits-brief-skips-report.md): say "no source edits (report still required)" or the worker may skip it (a Stop-hook report gate now blocks that at most twice per ask, unless `[no-report]` opts out) (active, 2026-12-15)

## How-to
- [Transcript forensics](how-to/transcript-forensics.md): real Stop-hook time, did /clear run, what a worker was given, denied calls, lane transcripts, advisor runs, --keep cost rows, known model noise (active, 2026-12-04)
- [Headless probes](how-to/headless-probes.md): neutral --agents agent for permission probes; clean, cheap claude -p generation call; one real call to see how the CLI parses a flag; `CLAUDE_CODE_SIMPLE=1` reproduces bare mode with no API call (active, 2026-12-08)
- [Release](how-to/release.md): semver from v3.0.0, tag is the version, Korean release note, who runs git tag / gh release (active, 2026-12-03)
- [Move the checkout](how-to/move-checkout.md): quit sessions, `mv`, `./install.sh`, carry `~/.claude/projects/<encoded>` and trust, `git worktree repair` for lanes (active, 2026-11-27)
- [Per-issue work folders](how-to/work-folders.md): lane <issue#>/ls/rm, -C parallel asks, lane_setup, progress mirroring, agent memory per folder, risks (active, 2026-12-08)

## Decisions
- [0001 Keep herdr panes](decisions/0001-keep-herdr-panes-despite-subagent-model.md): subagent model works; panes kept; superseded by 0011 (superseded, 2026-11-01)
- [0002 Stop-hook completion](decisions/0002-completion-by-stop-hook-marker.md): pane marker; superseded by exit.json (superseded, 2026-11-02)
- [0003 Pane lifecycle](decisions/0003-pane-lifecycle-defaults.md): pane idle TTL and close rules; removed (superseded, 2026-11-02)
- [0004 Failure-only retros](decisions/0004-failure-only-batched-retros.md): removed in prune step 4 (superseded, 2026-11-02)
- [0005 Gate only inside herdr](decisions/0005-gate-only-inside-herdr.md): step 1 (HERDR_ENV) and the global conductor superseded, steps 2-3 scoped by 0010; agent_type keys the gate; 0012 supersedes the 4b consequence (active, 2026-11-26)
- [0006 Keep implementer pane](decisions/0006-keep-implementer-pane.md): implementer pane kept; no panes remain (superseded, 2026-11-02)
- [0007 Headless runner pilot](decisions/0007-headless-runner-pilot.md): `claude -p` detached; completion = exit file; `runner` key removed in step 3 (active, 2026-11-30)
- [0008 Worktree per ask](decisions/0008-worktree-per-ask.md): removed in prune step 4 (superseded, 2026-11-02)
- [0009 Headless implementer](decisions/0009-headless-implementer.md): headless implementer: all roles pinned to auto, exit 2 on denials, auto-resume removed (#72), 90 min cap (active, 2026-11-26)
- [0010 Harness acts only in a checkout](decisions/0010-herdr-optional-gate-by-checkout.md): gate/resume key on .harness/asks (made by `harness init`); per-repo conductor agent; no HERDR_ENV switch; `harness wait`; doctor and `--worktree` removed in step 4; verify pass records under the git common dir (review verdicts removed by 0024) (active, 2026-12-02)
- [0011 One runner: headless](decisions/0011-single-runner-headless.md): headless is the only runner; herdr viewer removed by 0013; prune plan steps 1-7 done (active, 2026-11-30)
- [0012 Gate shrink](decisions/0012-gate-shrink.md): gate kept and trimmed to observed use (552 → 513 lines); permissions-rules and native-subagent options rejected (active, 2026-12-11)
- [0013 Remove herdr](decisions/0013-remove-herdr.md): herdr removed from runner/gate/install; watch, `open-watch` and `/watch` removed in #341 (band is the live view, 0019) (active, 2026-11-30)
- [0014 init writes deny rules](decisions/0014-init-writes-deny-rules.md): `harness init` adds worker deny rules (extended by 0021) to settings.local.json; ask warns when missing; seatbelt, not a sandbox; `denied[]` partial-list note resolved; #316 adds allow/ask rules for harness (active, 2026-12-15)
- [0015 Korean writing rules](decisions/0015-korean-writing-rules.md): Korean for the user written directly, no STE-style drafting; where the rules live superseded by 0025 (active, 2026-12-07)
- [0016 init writes AGENTS.md rules](decisions/0016-init-writes-agents-rules.md): `harness init` owns a marker block in AGENTS.md; lane never gets a git-visible change; CLAUDE.md only warned about (active, 2026-11-26)
- [0017 questions asked together](decisions/0017-questions-asked-together.md): conductor collects decisions and asks them in one `AskUserQuestion` call (up to 4); no board, no `needs-decision` label; with no issue, answers go in the PR body (0028) (active, 2026-12-15)
- [0018 Conductor auto-compact window](decisions/0018-conductor-autocompact-window.md): `harness init` writes `autoCompactWindow: 400000` next to `agent`; conductor prompt suggests `/clear` when a PR ends; workers keep 160000 (active, 2026-12-04)
- [0019 Worker progress mod](decisions/0019-worker-progress-mod.md): `mods/harness-workers` draws a one-line summary of running workers (none when idle) above the conductor prompt and a `/workers` pane from `status --json --all`; contract-tested against the golden; installed via `/plugin` (active, 2026-11-30)
- [0020 Issue kinds](decisions/0020-issue-kinds.md): lesson is a comment on the never-closed `wiki inbox`, triage by checkpoint comment; task and follow-up issue rules superseded by 0028 (active, 2026-12-15)
- [0021 irreversible actions](decisions/0021-irreversible-actions.md): gate-off refuses `harness ask`, merge ask rule + `--admin` deny, more deny rules; not a security boundary, sandbox deferred (active, 2026-12-11)
- [0022 push check in a git hook](decisions/0022-push-check-in-git-hook.md): per-process `core.hooksPath` and `pre-push`; replaced by CI in 0024 (superseded, 2026-12-04)
- [0023 Minors in the same PR](decisions/0023-minors-in-the-same-pr.md): two same-class FAILs → `/analyze` another design; the Minor round is for risky changes only and `needs-user`/`follow-up` are gone (0028) (active, 2026-12-15)
- [0024 suite check in CI](decisions/0024-suite-check-in-ci.md): GitHub Actions `suite` job on PRs and `main`; pre-push, pushguard, PR gate check and review verdicts removed; pass records and `has-pass` stay; implementer push run and reviewer full run dropped (active, 2026-12-16)
- [0025 Writing guidance outside the harness](decisions/0025-writing-guidance-outside-the-harness.md): rules live in a guidance plugin; prompts carry one generic pointer, else plain text in the user's language; contracts (Title-ko, Style, VERDICT) stay; language line (P2) superseded by 0026 (active, 2026-12-07)
- [0026 Rules block keeps harness rules](decisions/0026-rules-block-keeps-harness-rules.md): block keeps only the risky-change definition (#552); git/language rules come from guidance plugins, with the issue-rule and label override of 0028 (active, 2026-12-15)
- [0027 Test rules outside the harness](decisions/0027-test-rules-outside-the-harness.md): the `testing` plugin owns how to write and select tests; the harness keeps process steps; old-code fail standard for a risky change only; `flake` title rule now in the `git` skill; 0024 drops the implementer push run and the reviewer full run (active, 2026-12-16)
- [0028 Issues for what the user reads](decisions/0028-issues-for-what-the-user-reads.md): no issue per task, leftovers in `.harness/backlog.md`; Minor round for risky changes only; only a PR that changes just `docs/` Markdown or `README.md` skips review; a third FAIL fix round asks the user (active, 2026-12-16)
