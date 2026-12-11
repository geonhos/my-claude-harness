---
type: troubleshooting
status: active
updated: 2026-12-08
sources: [ask 1793322003-39187-11720, lib/harness-headless.sh:211-214, claude/agents/implementer.md:80, bin/harness-verify:408-428, 09b3401, ask 1796705212-79298-24594]
verified_by: ask 1793322003-39187-11720 (no check; wording trap)
---
# A "no file edits" brief makes the implementer skip the report

**Symptom.** A git-housekeeping ask (cherry-pick, push, branch delete) finished the work in 18 s, then exited 3 with "finished without a report". The worker's last reply said the reply was the report.

**Cause.** The brief said "Git housekeeping only, no file edits". The worker read it as also forbidding the mandatory report file. At the time the Stop hook did not require a report; only the runner caught the missing one (exit 3, now `lib/harness-headless.sh:211-214`). Since 09b3401 `report_gate` (`bin/harness-verify:408-428`) blocks the Stop at most twice per ask until a fresh report exists, unless the brief opts out with the `[no-report]` marker. A similar brief in an earlier ask did get a report, so it is a judgment slip that wording can trigger, not a harness bug.

**Fix.** Briefs that forbid edits say "no source edits (report still required)". The report gate now backs this up; no prompt line makes the report contract (`claude/agents/implementer.md:80`) override brief wording.

**Evidence.** Ask 1793322003-39187-11720.
