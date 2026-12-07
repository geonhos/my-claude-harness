---
type: decision
status: active
updated: 2026-12-07
sources: ["#525", "https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7467814903", "https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7468349623", claude/templates/agents-rules.md, claude/agents/conductor.md, tests/install.test.sh]
verified_by: tests/install.test.sh (moved writing rules absent; pointer present in four prompts; harness-terms line present in four prompts)
---
# 0025: writing guidance lives in a plugin outside the harness; the harness carries a generic pointer

> Superseded in part by [0026](0026-rules-block-keeps-harness-rules.md) (#530): the rules block and the template no longer carry the language line (P2), and its test check is gone. The rest below stands.

**Context.** The Korean writing rules (0015) sat in this repository: 17 lines in the conductor prompt, three lines in the rules block, the Style criteria in the reviewer prompt and the 90-line `korean-writing` skill. The harness is a process tool: the writing rules are managed separately, and the harness refers to them without naming them ([comment](https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7467814903), #525). Other repositories also held stale copies of the rules block (#525).

**Decision.**
- The rules live in the plugin `ko` of the guidance repository `geonhos/my-agent-guidance`: the skill `ko:korean-writing` and a SessionStart hook that carries the short form into every role ([plan](https://github.com/geonhos/my-claude-harness/issues/525#issuecomment-7468349623), #525).
- The conductor, analyst, implementer and reviewer prompts carry one pointer line (P1) that names no plugin or skill: load each listed writing-guidance skill whose description names the kind of text, else write plainly in the user's language. It covers writing and reviewing, so a reviewer loads the criteria before it reports Style (#525).
- The rules block and the template carry one language line (P2): machine-facing text is English; text for people follows the writing guidance enabled for the repository, else the user's language (#525).
- The harness keeps what its code or the review loop reads: `Title-ko` and `[ko: ]`, the Korean Bash `description` shown in `/workers`, the `## Style` section with `Style: <n> items`, `VERDICT:`, `reviewed:`, and English machine tokens. With no writing guidance listed, the reviewer writes no `## Style` section (#525).
- The harness keeps its own vocabulary line, because the plugin is generic and must not know the harness: harness terms (conductor, worker, analyst, implementer, reviewer, gate, brief, work folder) stay untranslated in any language. It sits in the prompt of every role whose output people read: conductor, analyst, implementer and reviewer (#525).
- Deleted: `claude/skills/korean-writing/` (install.sh prunes the stale link, #354), the conductor's Korean section, the rules-block lines on PR headings and stock phrases, and the implementer's fallback that read the skill by path (#525).
- No harness code reads the plugin. `tests/install.test.sh` pins both sides: no moved rule marker in the prompts, the template or the skills, and the pointer lines present (#525).

**Status.** Active. Supersedes the location part of 0015 (rules in the conductor prompt, the `korean-writing` skill); its evidence and its other choices stand (#525).

**Consequences.**
- The scope of "no AI stock phrases or filler" shrank on purpose: the rules block applied it to all text, the plugin covers text people read. Worker reports and commits are machine-facing and out of that scope (#525).
- A machine without the plugin loses the Korean rules and writes plainly in the user's language; no error, no Style section (#525).
- The plugin must be enabled where workers run. A lane does not inherit a primary's `settings.local.json`, so enable it at user scope or in the repository's committed settings (#525).
- Guidance repository names and the skill description trigger ("issue, PR body, Korean document") are an interface; the pointer finds skills by description, not by name (#525).
- The 0015 gate rule holds: guidance arrives as a skill or hook output, never as a file read outside the working directory (#525).
- Rollback: restore `claude/skills/korean-writing/` and the removed prompt text from the squash commit's parent (#525).
