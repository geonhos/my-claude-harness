---
type: decision
status: active
updated: 2026-12-15
sources: ["#384", "#383", "#398", "eec0ea6", "#498", "#538", "#552", "#559"]
verified_by: "tests/harness.test.sh (init labels: the three are created)"
---
# 0020: three issue kinds: task, follow-up, lesson

> Superseded in part by [0028](0028-issues-for-what-the-user-reads.md) (#559): a task needs no issue, and the follow-up kind, its 14-day close and the task-list query are gone (#559). The lesson comment and its triage stand (#559).

**Context.** On 2026-11-30 the repo had 53 open issues: 33 labelled `wiki`. 21 conductor-filed issues were labelled `follow-up`: 8 review Minors, 3 flake records, 8 follow-ups and 2 reminders (design §7). Of 84 closed `wiki` issues, 46 never became wiki content. One `wiki` issue was filed per report Note, with no scheduled reader, and #383 showed the same Note filed twice. The task list was buried under items nobody had asked for.

**Decision.** Decide the kind when the item is created; the first match wins.
1. Text from a worker report's `## Notes` is a **lesson**: a comment on the one open issue titled exactly `wiki inbox` (label `wiki`). The inbox is never closed. `harness` files it; nobody files a lesson by hand as its own issue.
2. The user asked for it: a **task**, an issue with no kind label. It closes when its PR merges (`Fixes #N`).
3. Anything else the harness finds (review Minor, follow-up, flake record, open question, reminder; list narrowed by [0023](0023-minors-in-the-same-pr.md) to what a PR cannot absorb: flake records, out-of-scope bugs, reminders, left-over Minors, items that wait for the user): a **follow-up**, an issue labelled `follow-up`. A fix PR closes it; the conductor closes it as not planned with a one-line reason when it has had no comment or PR for 14 days (0023: not an issue that carries `needs-user`). Review Minors: one issue per review round (superseded by 0023: Minors are fixed in the same PR). A flake record is a follow-up with `flake` in the title; a recurrence is a comment on the same issue.

Lesson triage:
- A triage PR adds or extends wiki pages and references the inbox without `Fixes`. The triager then posts `triaged YYYY-MM-DD: promoted …, dropped …` on the inbox.
- The conductor opens a triage task when the newest checkpoint is 7 or more days old, or 20 or more lessons are untriaged (comments after the newest checkpoint). K = lesson comments after the newest comment that starts with `triaged ` (`recurred:` lines do not count); D = whole days since that checkpoint, or since the inbox was created when there is none. `harness` prints `wiki: inbox #N: M lesson(s) added, R recurred (K untriaged, D days since triage)` after it files Notes.
- A repeated lesson is a `recurred: <title> (<ask-id>)` comment. `1 + recurred lines` is the recurrence count for ladder step 3 in `AGENTS.md`.
- At about 90 comments the triager opens `wiki inbox (2)`, carries undecided lessons forward in one comment and renames the old issue.
- Task list: `gh issue list --search "-label:wiki -label:follow-up"`.

**Status.** Active. `claude/agents/conductor.md` states the follow-up rules and the lesson triage. The `AGENTS.md` rules block and its template no longer repeat the lesson rule (#552). The code landed in #398. `queue_learned` in `bin/harness` posts each evidence-backed Notes bullet as a comment on the `wiki inbox` issue. It dedupes the bullets, and repeats become `recurred:` lines. `AGENTS.md` ladder step 1, `docs/wiki/index.md:3` and `README.md` state the same.

**Consequences.**
- Prompt text changed in `AGENTS.md` (and its template), `claude/agents/conductor.md`, `claude/agents/reviewer.md`, `claude/skills/review/SKILL.md`; no test checks the `--label follow-up` wording (#498).
- The `needs-decision` label (0017: nothing reads it) is to be deleted on GitHub by the user.
- Existing `wiki` and unlabelled conductor-filed issues are relabelled or moved in a later migration, not by this page.
- Undo: restore the previous wording from the commit that adds this page.
- The `wiki` label gate in `queue_learned` replaces the `docs/wiki` gate of #244 (#538). A repository with the `wiki` label now gets a `wiki inbox` issue when a report has a lesson, even without `docs/wiki/` (#538). `harness init` creates the label when gh, a remote and auth are available (#538).

**Rejected options.**
- Labels only (`follow-up` on conductor items, `wiki` stays): leaves 33 lesson issues in the open list and the duplicate trap of #383.
- Lessons in a ledger file: `.harness/` is gitignored and per lane, so Notes are lost at `lane rm`; a tracked file conflicts with lanes.
- Minors as a checklist comment on the task issue: the task closes on merge and the Minors vanish; all 15 closed Minor issues were fixed by later PRs.
- Sub-issues still clutter the list; issue types need an organization (this repo is user-owned); Discussions are off and not in the gate allowlist; a second repo splits search and PR links.
