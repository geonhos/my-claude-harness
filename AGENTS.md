# my-claude-harness

A conductor/worker harness for Claude Code. The default session is the conductor: it cannot read
or edit source and delegates through `harness ask` (`/analyze`, `/implement`, `/review`) to
analyst / implementer / reviewer workers, detached headless sessions (`claude -p`,
`HARNESS_ROLE=worker`, full tools), and reads only their reports. `install.sh` symlinks everything
into `~/.claude` and `~/.local/bin`.

<!-- harness:rules begin -->
## Working rules
- Language and style: text for people (chat, issues, PR bodies, README.md) in Korean, 합니다체, following the `korean-writing` skill (`~/.claude/skills/korean-writing/SKILL.md`); machine-facing text (code, commits, PR titles in conventional-commit form, agent prompts, briefs, worker reports, wiki) in English.
- In a PR body, `## Summary`, `## Test plan` and `Fixes #N` stay English.
- No AI stock phrases or filler; plain sentences: fact, conclusion, evidence.
- Every task the user asks for (chat request or user-filed issue) has a GitHub issue (no kind label; `Fixes #N`).
- Review Minor and Style items are fixed in the same PR (after a FAIL with the findings, after the PASS in one Minor round).
- A harness-found item that the PR cannot absorb becomes an issue labelled `follow-up`, at once: flake records, out-of-scope bugs, reminders, Minors left after the Minor round, and items that wait for the user (a deferred decision, a needed user action).
- An issue a human must read or act on carries `needs-user`: a bug that blocks work, a needed user action, or a decision waiting for a date or event; a harness-found one keeps `follow-up` too, and a task issue may carry it while it waits for the user. A decision that blocks the work is asked, not filed.
- A lesson from a report's `## Notes` belongs in a comment on the one open `wiki inbox` issue, not in an issue of its own.
- Branch `feat|fix|docs/<issue#>-<slug>`; conventional commits; PR body Summary / Test plan / `Fixes #N` (a PR that does not close its issue, a stage of staged work, writes `Refs #N`); squash merge; the user merges, or tells the conductor to.
- A risky change is one whose mistake is costly or silent: code that decides permission or access (a gate, a hook, a permission rule, and the parsing of the commands or paths it decides on), code that decides whether work may go on (a verify or test gate), code that deletes user data or rewrites git history, and deploy or release steps. A repository's own rules may name more.
<!-- harness:rules end -->

## Harness rules
- No new mode or mechanism without removing one; a mechanism with no reader for two weeks is removed. Run `harness metrics` before proposing harness changes.
- Prompts and skills (`claude/agents/`, `claude/skills/`, `AGENTS.md`) are this harness's behaviour: a change to them is a big task.
- `bin/harness` sources `lib/` eagerly from an explicit list (wiki: `in-place-edit-breaks-running-scripts`).
- Tests: `./install.sh --test` runs every suite in parallel (~70 s); all must pass before a push. Workers run only the affected suite(s) while iterating; an implementer runs `harness-verify run` before `git push`, and CI runs `./install.sh --test` as the `suite` check on every PR (decision 0024). Never run suites in a serial loop: run the affected suite(s) singly or `./install.sh --test` once.
- Base runs: a worktree at HEAD, then `git checkout <base> -- bin lib claude` in it.
- `./install.sh --test` includes worktree-guard: a worktree registered under a temp directory while it runs fails it, from any checkout of the repository. Do not remove one you did not create; wait and rerun once (wiki: `base-worktree-during-suite`).
- Shell: scripts must run on macOS default bash 3.2: no `declare -A`, `mapfile` or `${var^^}`; use awk for maps. BSD vs GNU `stat`/`date`: see the wiki troubleshooting pages.

## Wiki
Lives in `docs/wiki/`. **Read `docs/wiki/index.md` before working; open a page only when it is
relevant.** Do not record what can be derived from code (structure, signatures, git
history); record traps, reasons and decisions the code does not show.

- Page types: `troubleshooting/` (symptom, cause, fix, evidence; one trap per page), `how-to/`
  (procedures), `decisions/NNNN-*.md` (context, decision, status, consequences); `log.md` is
  append-only, one line per change.
- Frontmatter keys (required): `type: troubleshooting|decision|how-to`, `status: draft|active|stale|superseded`,
  `updated: YYYY-MM-DD`, `sources: [ask-id | commit | file:line | url]`, `verified_by: <test name | command | human>`.
- One index line per page: `- [title](path): hook (status, updated)`. Index ≤80 lines, pages ≤150;
  `harness wiki-lint` checks all of this in the tests.
- Decisions are kept forever (superseded ones keep a banner); a troubleshooting page is deleted
  when its trap's code is gone, recorded in `log.md`.
- A new or edited line in a `decisions/` page cites its source (issue number or comment URL) and
  states no who/date attribution; a decision made in chat is first written as an issue comment,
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
  only. Workers and non-Claude agents get no injection: they must read `docs/wiki/index.md` themselves.
- A worker is done when its process exits (`.harness/asks/<role>.exit.json`); the implementer's
  Stop hook first runs `harness-verify` lint/tests, unless a pass is already recorded for the same tree.
