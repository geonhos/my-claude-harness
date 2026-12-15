# my-claude-harness

A conductor/worker harness for Claude Code. The default session is the conductor: it cannot read
or edit source and delegates through `harness ask` (`/analyze`, `/implement`, `/review`) to
analyst / implementer / reviewer workers, detached headless sessions (`claude -p`,
`HARNESS_ROLE=worker`, full tools), and reads only their reports. `install.sh` symlinks everything
into `~/.claude` and `~/.local/bin`.

<!-- harness:rules begin -->
## Working rules
- A risky change is one whose mistake is costly or silent: code that decides permission or access (a gate, a hook, a permission rule, and the parsing of the commands or paths it decides on), code that decides whether work may go on (a verify or test gate), code that deletes user data or rewrites git history, and deploy or release steps. A repository's own rules may name more.
<!-- harness:rules end -->

## Harness rules
- Issues: open one only by the conductor's rule (`claude/agents/conductor.md`, "How to work"). This overrides `git:git-workflow`'s "every requested change has an issue" and its `follow-up` and `needs-user` labels. Branches: `<type>/<issue#>-<slug>` when an issue exists.
- No new mode or mechanism without removing one; a mechanism with no reader for two weeks is removed. Run `harness metrics` before proposing harness changes.
- Tests: `./install.sh --test` runs every suite in parallel (~70 s); all must pass before a push. Workers run only the affected suite(s) while iterating; an implementer runs `harness-verify run` before `git push`, and CI runs `./install.sh --test` as the `suite` check on every PR (decision 0024). Never run suites in a serial loop: run the affected suite(s) singly or `./install.sh --test` once.
- Base runs: a worktree at HEAD, then `git checkout <base> -- bin lib claude` in it.
- `./install.sh --test` includes worktree-guard: a worktree registered under a temp directory while it runs fails it, from any checkout of the repository. Do not remove one you did not create; wait and rerun once (wiki: `base-worktree-during-suite`).
- Shell: BSD vs GNU `stat`/`date`: see the wiki troubleshooting pages.

## Wiki
Lives in `docs/wiki/`. **Read `docs/wiki/index.md` before working; open a page only when it is
relevant.** Do not record what can be derived from code (structure, signatures, git
history); record traps, reasons and decisions the code does not show.

- `harness wiki-lint` checks the wiki schema in the tests. It does not check page content.
  A `troubleshooting/` page covers one trap: symptom, cause, fix, evidence. A `how-to/` page holds a procedure.
  A `decisions/NNNN-*.md` page holds context, decision, status and consequences. `log.md` is append-only, one line per change.
  Write each `index.md` line as `- [title](path): hook (status, updated)`; `wiki-lint` does not check the text after the link.
- Decisions are kept forever (superseded ones keep a banner); a troubleshooting page is deleted
  when its trap's code is gone, recorded in `log.md`.
- A new or edited line in a `decisions/` page cites its source (a PR, an issue or a comment URL) and
  states no who/date attribution; a decision made in chat is first written as a PR or issue comment,
  and that comment is cited. Existing pages stay as they are.
- Promotion ladder: 1 lesson comment on the `wiki inbox` issue (unreviewed lesson with evidence; legacy per-Note `wiki` issues stay open until the 0020 migration: triage them with the inbox) → 2 wiki page, through
  a triage PR that references the inbox without `Fixes` → 3 (after 2+ recurrences) `AGENTS.md` for cross-agent rules; for
  Claude-specific ones `.claude/rules/` or one line in an agent prompt → 4 `SKILL.md` for a
  repeated procedure → 5 hook or test for a rule that must always hold. Promotions (steps 2-5)
  happen only through a human-approved PR.

## Claude Code
Claude Code (>= 2.1.277) reads this file only while no `CLAUDE.md`, `.claude/CLAUDE.md` or
`CLAUDE.local.md` exists here or above; do not create one (wiki: `agents-md-ignored-when-claude-md-exists`).
- `conductor-gate` restricts the conductor's shell and edits; the SessionStart hook
  `conductor-resume` injects `.harness/progress.md` and the active wiki lines into the conductor
  only. Workers and non-Claude agents get no injection.
- A worker is done when its process exits (`.harness/asks/<role>.exit.json`); the implementer's
  Stop hook first runs `harness-verify` lint/tests, unless a pass is already recorded for the same tree.
