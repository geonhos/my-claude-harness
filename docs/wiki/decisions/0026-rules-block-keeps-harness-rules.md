---
type: decision
status: active
updated: 2026-12-15
sources: ["#530", "https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7508802268", "https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7509058368", claude/agents/implementer.md, "https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983", "https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825", "https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474761454", claude/templates/agents-rules.md, claude/agents/conductor.md, bin/harness, lib/harness-lane.sh, tests/install.test.sh, "#552", "https://github.com/geonhos/my-claude-harness/issues/552#issuecomment-7653768133", "#559"]
verified_by: tests/install.test.sh (rules block equals the template and carries no plugin-covered rules); tests/harness.test.sh (init labels: the two descriptions)
---
# 0026: the rules block keeps only harness rules; git and language rules come from the guidance plugins

> Superseded in part by [0028](0028-issues-for-what-the-user-reads.md) (#559): `AGENTS.md` overrides the `git` plugin's issue-per-change rule and its two labels here, and the conductor prompt files no `follow-up` issue (#559). The rules block, the branch form and `HARNESS_LABELS` stand (#559).

**Context.** The plugins `ko`, `en` and `git` of `geonhos/my-agent-guidance` cover five of the eight rules in the harness rules block (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)). Those five are the language rule, the issue per task, `follow-up`, `needs-user`, and branch, commit, PR and merge (#530). A repository with the plugins enabled therefore read the same rules twice (#530).

**Decision.**
- The rules block and the template keep three rules: the Minor round, the `wiki inbox` comment and the definition of a risky change (#530, [answers](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825)).
- Git and language rules come from the guidance plugins; the language line (P2 of 0025) leaves the block (#530, [answers](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825)).
- A repository without the plugins gets no replacement line, warning or check from the harness; `README.md` and `docs/reference.md` say what to install (#530, [answers](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825)).
- The harness code keeps the branch form `feat|fix|docs/<issue#>-` (`lib/harness-lane.sh`) and creates the labels `follow-up` and `needs-user` (`bin/harness`, `HARNESS_LABELS`) (#530).
- The `git` plugin uses the same branch form and label names. A change on either side needs the other side matched; the change to match is made in this repository (#530).
- The conductor prompt states itself what becomes a `follow-up` issue and what `needs-user` marks, because it files both labels (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- The git-safety line leaves `claude/agents/implementer.md`. The `git-workflow` skill says to stage named files and never to rewrite published history. The prompt still says never to discard changes the worker did not make (#525, [plan](https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7508802268)). The removed line covered all history; the difference is accepted, and a local `commit --amend` or `rebase` before the push is allowed (#525, [answer](https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7509058368)).

**Status.** Active. Supersedes the language-line part (P2) of 0025; the rest of 0025 stands (#530).
Superseded in part by #552: of the three rules, the block and the template keep only the definition of a risky change (#552, [decisions](https://github.com/geonhos/my-claude-harness/issues/552#issuecomment-7653768133)).
Also superseded by #552: the conductor prompt no longer states what `needs-user` marks (#552, [decisions](https://github.com/geonhos/my-claude-harness/issues/552#issuecomment-7653768133)).

**Consequences.**
- A repository without the plugins has no git or language rules in its `AGENTS.md` (#530, [answers](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825)).
- Agents other than Claude Code that read `AGENTS.md` lose these rules, because the plugins reach Claude Code only (#530, [answers](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474749825)).
- The sentence "machine-facing text is English" now sits in the `en` skill, which loads on demand; the `en` hook lists the kinds of English text (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- The descriptions of `follow-up` and `needs-user` in `HARNESS_LABELS` equal the `git` plugin's setup text. A change on either side needs the other side matched (#530, [label change](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474761454)).
- Neither side uses `--force`, so a label that already exists keeps its old description (#530, [label change](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474761454)).
- No test spans both repositories, so a mismatch in the branch form, a label name or a label description shows up only in use (#530, [label change](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474761454), [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- Another repository gets the short block at its next `harness init` (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- Rollback: restore the five lines in `claude/templates/agents-rules.md` and `AGENTS.md` from the squash commit's parent, with their test checks (#530).

**Rejected options.**
- One generic pointer line in the block: noise where the plugins are enabled (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- A warning from `harness init`, or a block that depends on the plugins: harness code would read plugin names, against 0025 (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
- A `doctor` check: no `doctor` command exists, so it would be a new mechanism (#530, [plan](https://github.com/geonhos/my-claude-harness/issues/530#issuecomment-7474656983)).
