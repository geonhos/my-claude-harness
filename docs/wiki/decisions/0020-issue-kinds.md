---
type: decision
status: active
updated: 2026-11-30
sources: ["#384", "#383"]
verified_by: tests/install.test.sh
---
# 0020: three issue kinds: task, follow-up, lesson

**Context.** On 2026-11-30 the repo had 53 open issues: 33 labelled `wiki`, about 17 filed by the conductor (review Minors, flake records, follow-ups, reminders) and about 3 tasks the user asked for (design §1, the count before triage). The migration labels 21 issues `follow-up` (design §7): it includes 2 reminders and items first counted as tasks, so the two numbers differ. Of 84 closed `wiki` issues, 46 never became wiki content. One `wiki` issue was filed per report Note, with no scheduled reader, and #383 showed the same Note filed twice. The task list was buried under items nobody had asked for.

**Decision.** Decide the kind when the item is created; the first match wins.
1. Text from a worker report's `## Notes` is a **lesson**: a comment on the one open issue titled exactly `wiki inbox` (label `wiki`). The inbox is never closed. `harness` files it; nobody files a lesson by hand as its own issue.
2. The user asked for it: a **task**, an issue with no kind label. It closes when its PR merges (`Fixes #N`).
3. Anything else the harness finds (review Minor, follow-up, flake record, open question, reminder): a **follow-up**, an issue labelled `follow-up`. A fix PR closes it; the conductor closes it as not planned with a one-line reason when it has had no comment or PR for 14 days. Review Minors: one issue per review round. A flake record is a follow-up with `flake` in the title; a recurrence is a comment on the same issue.

Lesson triage:
- A triage PR adds or extends wiki pages and references the inbox without `Fixes`. The triager then posts `triaged YYYY-MM-DD: promoted …, dropped …` on the inbox.
- The conductor opens a triage task when the newest checkpoint is 7 or more days old, or 20 or more lessons are untriaged (comments after the newest checkpoint). K = lesson comments after the newest comment that starts with `triaged ` (`recurred:` lines do not count); D = whole days since that checkpoint, or since the inbox was created when there is none. The code change prints `wiki: inbox #N: M lesson(s) added, R recurred (K untriaged, D days since triage)`; until then the conductor reads the inbox with `gh issue view <inbox> --json comments`.
- A repeated lesson is a `recurred: <title> (<ask-id>)` comment. `1 + recurred lines` is the recurrence count for ladder step 3 in `AGENTS.md`.
- At about 90 comments the triager opens `wiki inbox (2)`, carries undecided lessons forward in one comment and renames the old issue.
- Task list: `gh issue list --search "-label:wiki -label:follow-up"`.

**Status.** Active. The prompts, skill and docs state this rule; `bin/harness` still files one `wiki`-label issue per Note until the code change (#383) lands, so until then triage those issues too. `AGENTS.md` ladder step 1 and `docs/wiki/index.md` say so; the #383 PR deletes that clause.

**Consequences.**
- Prompt text changed in `AGENTS.md` (and its template), `claude/agents/conductor.md`, `claude/agents/reviewer.md`, `claude/skills/review/SKILL.md`; `tests/install.test.sh` checks the `--label follow-up` wording.
- The `needs-decision` label (0017: nothing reads it) is to be deleted on GitHub by the user.
- Existing `wiki` and unlabelled conductor-filed issues are relabelled or moved in a later migration, not by this page.
- Undo: restore the previous wording from the commit that adds this page.

**Rejected options.**
- Labels only (`follow-up` on conductor items, `wiki` stays): leaves 33 lesson issues in the open list and the duplicate trap of #383.
- Lessons in a ledger file: `.harness/` is gitignored and per lane, so Notes are lost at `lane rm`; a tracked file conflicts with lanes.
- Minors as a checklist comment on the task issue: the task closes on merge and the Minors vanish; all 15 closed Minor issues were fixed by later PRs.
- Sub-issues still clutter the list; issue types need an organization (this repo is user-owned); Discussions are off and not in the gate allowlist; a second repo splits search and PR links.
