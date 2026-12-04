---
type: troubleshooting
status: active
updated: 2026-12-04
sources: [ask 1796340032-52843-17135, ask 1796340517-39435-20577, ask 1796268960-87576-2995, da4d898, cb29e11, bin/harness-verify:316-323]
verified_by: human (read bin/harness-verify cmd_run)
---
# harness-verify run needs main or master

**Symptom.** `harness-verify run` exits 2 with "base ref 'master' does not resolve (use --base <ref>)" and records no pass.

**Cause.** In a git repo a bare `run` diffs against `main`, else `master` (`bin/harness-verify:316-323`). A repo or fixture with neither (a test repo after `git init` on another default branch, a project whose default branch is `develop`) has no merge-base.

**Fix.** In a fixture, create `main` (or `master`) at HEAD before a bare `run`, so the merge-base, and with it the lint file set, stays HEAD. In a real repo pass `--base <ref>`; such a run records no pass, because from the command line only `run all` without `--base` records one (`bin/harness-verify:342`, da4d898, #479).

A fixture that needs a workaround to get through the code points at the same dead end for users: cb29e11 added a dummy `main` and deleted it again just to get a record.

**Evidence.** Asks 1796340032-52843-17135 and 1796340517-39435-20577 (`pr_fixture` in `tests/gate.test.sh` at da4d898), 1796268960-87576-2995 (cb29e11). The fixture was removed later, with the check it served.
