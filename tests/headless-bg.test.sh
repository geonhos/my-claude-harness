#!/bin/bash
# Headless background runs: harness ask starts harness-run detached in the background. Run: /bin/bash tests/headless-bg.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
probe_stderr
HRUN_START_S=10
RUNPIDS=$(mktemp)
trap 'killpids "$RUNPIDS"; rm -f "$RUNPIDS"; cd / && for d in $WORKS; do rm -rf "$d"; done' EXIT

bsetup() {
  setup
  export FAKE_CLAUDE_MODE=success
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# analyst report\nstatus: done\n' > $WORK/.harness/reports/analyst.md"
}
# note_run — remember the runner of the current ask for the EXIT trap; sets RID RPID
note_run() {
  local i=0
  while [ $i -lt 100 ] && [ ! -s .harness/asks/analyst.pid ]; do sleep 0.1; i=$((i + 1)); done
  RID=$(awk 'NR == 1 { print $1 }' .harness/asks/analyst.pid 2>/dev/null); RPID=$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid 2>/dev/null)
  [ -z "$RPID" ] || echo "$RPID" >> "$RUNPIDS"
}

# 1. bg success
bsetup
hrun ask analyst "q1"
check "bg success: rc 0" [ "$RC" -eq 0 ]
check "bg success: report printed" grep -q "analyst report" <<<"$OUT"
check "bg success: .stream written" grep -q "^[^ ]* .*\.jsonl$" .harness/asks/analyst.stream
check "bg success: exit.json rc 0" jqt '.rc == 0' .harness/asks/analyst.exit.json
check "bg success: runner log kept under .harness" [ -e .harness/asks/analyst.runner.log ]
hrun status
check "status after a run: idle" grep -Eq "^analyst +idle +hl" <<<"$OUT"

# 2. detachment + 3. environment
bsetup
export FAKE_CLAUDE_MODE=slow30 FAKE_ENV_DUMP="$WORK/env.dump"
MYPG=$(ps -o pgid= -p $$ | tr -d ' ')
( env -u HARNESS_ROLE CLAUDECODE=1 CLAUDE_CODE_AGENT=conductor CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_EFFORT_LEVEL=low \
    HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 \
    PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" /bin/bash "$HARNESS" ask analyst "q2" >"$WORK/ask.out" 2>&1 ) &
ASKPID=$!
note_run
check "detached: runner pid known" [ -n "$RPID" ]
PP=$(ps -o ppid= -p "$RPID" | tr -d ' '); PG=$(ps -o pgid= -p "$RPID" | tr -d ' ')
check "detached: runner ppid is 1" [ "$PP" = 1 ]
ok=0; [ -n "$PG" ] && [ "$PG" != "$MYPG" ] && ok=1
check "detached: runner pgid differs from the test shell" [ "$ok" = 1 ]
check "detached: runner leads its own session (pgid == pid)" [ "$PG" = "$RPID" ]
echo "detach evidence: runner pid $RPID ppid $PP pgid $PG (test shell pgid $MYPG)" >&2
wait "$ASKPID"
check "detached: ask rc 0" [ "$?" -eq 0 ]
OUT=$(cat "$WORK/ask.out"); probe_err "$OUT"
check "env: dump written" [ -s "$WORK/env.dump" ]
check "env: no CLAUDECODE" not_grep "^CLAUDECODE=" "$WORK/env.dump"
check "env: no CLAUDE_CODE_AGENT" not_grep "^CLAUDE_CODE_AGENT=" "$WORK/env.dump"
check "env: no CLAUDE_CODE_ENTRYPOINT" not_grep "^CLAUDE_CODE_ENTRYPOINT=" "$WORK/env.dump"
check "env: no CLAUDE_CODE_EFFORT_LEVEL (#440)" not_grep "^CLAUDE_CODE_EFFORT_LEVEL=" "$WORK/env.dump"
check "env: HARNESS_ROLE=worker" grep -qx "HARNESS_ROLE=worker" "$WORK/env.dump"
check "env: PATH passes through" grep -q "^PATH=" "$WORK/env.dump"
unset FAKE_ENV_DUMP

# 6. status while running + 7. close refused / --force kills
bsetup
export FAKE_CLAUDE_MODE=hang
HRUN_ALARM_S=8 hrun ask analyst "q6" --timeout 3000
check "hang: ask times out with exit 4" [ "$RC" -eq 4 ]
note_run
hrun status
check "status while running" grep -Eq "^analyst +running +hl" <<<"$OUT"
hrun close analyst
check "close without --force refused (4)" [ "$RC" -eq 4 ]
check "close refused: run still alive" [ -n "$(live_runs "$RID")" ]
hrun close analyst --force
check "close --force rc 0" [ "$RC" -eq 0 ]
wait_no_runs "$RID"
check "close --force: no run left" [ -z "$(live_runs "$RID")" ]
check "close --force: exit.json killed signal" jqt '.killed == "signal"' .harness/asks/analyst.exit.json
hrun status
check "status after close: -" grep -Eq "^analyst +-$" <<<"$OUT"
check "close --force logged" grep -q '"event":"close".*"reason":"force_kill"' .harness/progress.jsonl

# 8. an interrupted ask leaves the run alive; a later report collects it
bsetup
export FAKE_CLAUDE_MODE=slow40
env -u HARNESS_ROLE HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 \
    PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" /bin/bash "$HARNESS" ask analyst "q8" >"$WORK/ask.out" 2>&1 &
ASKPID=$!   # the harness ask itself (no wrapper subshell): TERM reaches it
note_run
kill -TERM "$ASKPID" 2>/dev/null; wait "$ASKPID" 2>/dev/null
probe_err "$(cat "$WORK/ask.out")"
check "interrupted: the ask died before collecting" not_grep "analyst report" "$WORK/ask.out"
check "interrupted: run survives the ask" [ -n "$(live_runs "$RID")" ]
i=0; while [ $i -lt 100 ] && [ ! -f .harness/asks/analyst.exit.json ]; do sleep 0.1; i=$((i + 1)); done
hrun report analyst
check "interrupted: report collects it" grep -q "analyst report" <<<"$OUT"
check "interrupted: report rc 0" [ "$RC" -eq 0 ]

# no-perl fallback launcher still runs the ask
bsetup
export FAKE_ENV_DUMP="$WORK/env.noperl"
CLAUDE_CODE_EFFORT_LEVEL=low HARNESS_HL_NO_PERL=1 hrun ask analyst "q12"
unset FAKE_ENV_DUMP
check "no perl: rc 0" [ "$RC" -eq 0 ]
check "no perl: report printed" grep -q "analyst report" <<<"$OUT"
check "no perl: env dump written" [ -s "$WORK/env.noperl" ]
check "no perl: no CLAUDE_CODE_EFFORT_LEVEL (#440)" not_grep "^CLAUDE_CODE_EFFORT_LEVEL=" "$WORK/env.noperl"

# 13. harness wait: 0 after completion, 4 on timeout, 3 when the runner is SIGKILLed; it never collects
bsetup
hrun ask analyst "q13a"
check "wait: setup ask ok" [ "$RC" -eq 0 ]
hrun wait analyst
check "wait done: rc 0" [ "$RC" -eq 0 ]
check "wait done: one line, collect hint" bash -c '[ "$1" = "done; collect: harness report analyst" ]' _ "$OUT"
hrun wait analyst
check "wait is idempotent: rc 0 again" [ "$RC" -eq 0 ]
check "wait does not collect (report untouched)" [ -f .harness/reports/analyst.md ]
hrun wait nosuchthing
check "wait: unknown target rc 1" [ "$RC" -eq 1 ]
bsetup
for tv in 0 00 000; do
  hrun wait analyst --timeout $tv
  check "wait --timeout $tv: rejected (rc 1), says it needs a number" bash -c '[ "$1" = 1 ] && grep -q "needs a" <<<"$2"' _ "$RC" "$OUT"
done
hrun wait analyst --timeout 08
check "wait --timeout 08: accepted (no ask: rc 3, not a usage error)" [ "$RC" -eq 3 ]
bsetup
hrun wait analyst
check "wait: no ask rc 3" [ "$RC" -eq 3 ]
export FAKE_CLAUDE_MODE=slow100
hrun ask analyst "q13b" --timeout 1000
check "wait: slow ask left running (4)" [ "$RC" -eq 4 ]
note_run
hrun wait analyst --timeout 500
check "wait --timeout 500: rc 4 while running" [ "$RC" -eq 4 ]
check "wait timeout names the way on" grep -q "still running" <<<"$OUT"
hrun wait analyst --timeout 08
check "wait --timeout 08 on a live run: timeout rc 4, no octal error (#257)" bash -c '[ "$1" = 4 ] && grep -q "still running" <<<"$2" && ! grep -q "value too great" <<<"$2"' _ "$RC" "$OUT"
hrun wait analyst --timeout 9999999999999
check "wait --timeout 13 digits: rejected (rc 1)" bash -c '[ "$1" = 1 ] && grep -q "needs a" <<<"$2"' _ "$RC" "$OUT"
hrun wait analyst --timeout 000000000000500
check "wait --timeout 500 with leading zeros past 12 characters: accepted (rc 4)" [ "$RC" -eq 4 ]
hrun report analyst
check "report while running: exit 4, says how to wait" bash -c '[ "$1" = 4 ] && grep -q "still running (.*s); harness wait analyst blocks until done" <<<"$2"' _ "$RC" "$OUT"
hrun wait analyst
check "wait blocks until the run ends: rc 0" [ "$RC" -eq 0 ]
wait_no_runs "$RID"
bsetup
export FAKE_CLAUDE_MODE=hang
hrun ask analyst "q13c" --timeout 1000
check "wait kill: hung ask left running (4)" [ "$RC" -eq 4 ]
note_run
kill -KILL "$RPID" 2>/dev/null
hrun wait analyst --timeout 30000
check "wait after kill -KILL of the runner: rc 3" [ "$RC" -eq 3 ]
wait_no_runs "$RID"
for p in $(cat "$FAKE_DIR/claude.pids" 2>/dev/null); do kill "$p" 2>/dev/null; done

# 15. sleep-aware deadline: pure helper, injected timestamps
HL_SRC=$(sed -n '/^hl_clock_gap() {/,/^}/p;/^hl_deadline_bump() {/,/^}/p' "$HERE/../lib/harness-headless.sh")
gapchk() { /bin/bash -c "$HL_SRC"'
  [ "$(hl_clock_gap 100 102 2)" = 0 ] || exit 1
  [ "$(hl_clock_gap 100 115 2)" = 0 ] || exit 2
  [ "$(hl_clock_gap 100 116 2)" = 16 ] || exit 3
  [ "$(hl_clock_gap 100 1000 2)" = 900 ] || exit 4
  [ "$(hl_deadline_bump 100 102 2 500 2>&1)" = 500 ] || exit 5
  [ "$(hl_deadline_bump 100 1000 2 1500 2>/dev/null)" = 2400 ] || exit 6
  hl_deadline_bump 100 1000 2 1500 2>&1 >/dev/null | grep -q "clock jumped 900s (sleep?); deadline extended" || exit 7
  [ "$(hl_deadline_bump 100 1000 2 1500 300 1500 2>/dev/null)" = 1800 ] || exit 8
  [ "$(hl_deadline_bump 100 1000 2 2400 500 1500 2>/dev/null)" = 2500 ] || exit 9
  [ "$(hl_deadline_bump 100 1000 2 2100 300 1500 2>/dev/null)" = 2100 ] || exit 10
  hl_deadline_bump 100 1000 2 1500 300 1500 2>&1 >/dev/null | grep -q "clock jumped 300s" || exit 11
  exit 0'; }
gapchk; grc=$?
OUT="gap helper rc $grc"
check "clock gap: below threshold no extension, above extends by the gap, one stderr line" [ "$grc" -eq 0 ]

check_probe_stderr
echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
