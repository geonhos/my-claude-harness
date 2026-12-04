---
type: troubleshooting
status: active
updated: 2026-12-04
sources: [ask 1796256863-63274-27876, ask 1796260532-30881-28905, ask 1796261865-38407-2702, ask 1796262768-13885-9531, ask 1796219333-64215-23342, ask 1796264818-91182-395, d5e03fe, 6b13a52, 168f194, 85b642a, "#418", "#446", tests/install.test.sh:401-439, tests/harness-lib.sh]
verified_by: "tests/install.test.sh (watchdog: releases a captured stdout; cancel leaves no sleep behind; armed watchdog)"
---
# Suite helpers outlive their run

**Symptom.** A suite run through a pipe takes 50+ s instead of about 19 s; "Killed: 9" lines appear in the output; `$TMPDIR` fills with `lane-rc-*` and `lane-lb-*` dirs, and a reused PID fails a suite.

**Cause.**
1. A watchdog `( sleep N; kill … ) &` that is killed by pid orphans its `sleep`, which holds the piped stdout open for N s (one clone timing: 19 s direct, 53 s piped).
2. A check that only cancels the watchdog cannot see a missing output redirect, because the TERM trap removes the `sleep` anyway.
3. A non-interactive bash prints a job notice when a background job dies from a signal; `2>/dev/null` on `wait` alone does not hide it.
4. A cleanup list holding `"$dir/../x"` stops resolving once the EXIT trap has removed `$dir` first (`tests/dash.test.sh` lane-rc and lane-lb leaked 340 and 596 dirs).

**Fix.** Redirect the watchdog's output and kill its `sleep` from a TERM trap (`watchdog`, `tests/install.test.sh:401-415`). Test it while it is still armed (`tests/install.test.sh:429-433`). Wrap the poll, kill and `wait` in `{ …; } 2>/dev/null` (`tests/install.test.sh:435-438`); the group still sets `$?`. Resolve cleanup paths when they are created.

**Evidence.** d5e03fe (55 s to 19 s), 6b13a52, 168f194, 85b642a; issues #418, #446.
