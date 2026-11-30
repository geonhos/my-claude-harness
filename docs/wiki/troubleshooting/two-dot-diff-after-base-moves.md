---
type: troubleshooting
status: active
updated: 2026-11-30
sources: ["#375", ask 1796013105-4345-26355]
verified_by: reviewer ask 1796013105-4345-26355 (compared the two diffs in that review)
---
# Two-dot diff after the base moves: base's new commits look like reverts

**Symptom.** A review of a branch lists files the branch never touched, shown as reverts of recent work.

**Cause.** When base has moved past the merge-base, two-dot `git diff <base>` compares the base tip with HEAD, so base's new commits appear as reverted. In the review that found it, base commit 390891f (#374) was newer than the merge-base 9fe31bc.

**Fix.** Before calling such a change a finding, run `git diff <base>...HEAD --name-only` (three dots: changes since the merge-base). Only files on that list belong to the branch.

**Evidence.** Reviewer ask 1796013105-4345-26355, issue #375.
