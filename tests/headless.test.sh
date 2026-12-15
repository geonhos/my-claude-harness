#!/bin/bash
# Headless runner (decision 0007): bin/harness ask/report/close with runner=headless against
# tests/fake-claude. Run: /bin/bash tests/headless.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
probe_stderr
# Expected in runner.log: a kill can reach the hanging fake claude before it sets its TERM trap (a loaded machine,
# a 1 s max_s). The signal then ends it, and bash in harness-run reports it.
PROBE_LOG_SKIP='bin/harness-run: line [0-9]+: +[0-9]+ Terminated: 15 +claude -p '

hsetup() {
  setup
  :
  export FAKE_CLAUDE_MODE=success
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# analyst report\nstatus: done\n' > $WORK/.harness/reports/analyst.md"
}
claude_runs() { grep -c '^claude: ' "$FAKE_LOG"; }

# 1. success
hsetup
hrun ask analyst "q1"
check "success: rc 0" [ "$RC" -eq 0 ]
check "success: report printed" grep -q "analyst report" <<<"$OUT"
check "success: no agent start" not_logged "agent start"
check "success: claude -p stream-json" logged "--output-format stream-json"
check "success: instruction on stdin" logged "claude stdin: q1"
check "success: progress runner" jqt '.runner == "headless" and .exit == 0 and .turns == 3 and (.cost_usd > 0.01)' <<<"$(lastprog)"
sl=$(lastprog | jq -r '.stream_log // empty')
check "success: stream_log exists" test -f "${sl:-/nonexistent}"
check "success: exit.json for the ask" grep -q "\"ask_id\":\"$(cut -d' ' -f1 .harness/asks/analyst.current)\"" .harness/asks/analyst.exit.json
aid=$(cut -d' ' -f1 .harness/asks/analyst.current)
check "success: progress row carries the ask_id" jqt ".ask_id == \"$aid\"" <<<"$(lastprog)"
check "success: archived log names the ask_id" grep -qF "ask $aid," "$(ls -t .harness/log/*-analyst.md | head -n 1)"

# 2. reviewer verdicts
hsetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nVERDICT: FAIL\n' > $WORK/.harness/reports/reviewer.md"
hrun ask reviewer "q"
check "reviewer FAIL: rc 5" [ "$RC" -eq 5 ]
hsetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nno verdict\n' > $WORK/.harness/reports/reviewer.md"
hrun ask reviewer "q"
check "reviewer no verdict: rc 3" [ "$RC" -eq 3 ]

# 3. failures without a report -> 3
hsetup; export FAKE_CLAUDE_MODE=noreport
hrun ask analyst "q"
check "noreport: rc 3" [ "$RC" -eq 3 ]
check "noreport: says no report" grep -q "without a report" <<<"$OUT"
hsetup; export FAKE_CLAUDE_MODE=error
hrun ask analyst "q"
check "error: rc 3" [ "$RC" -eq 3 ]
check "error: names the result" grep -q "error_during_execution" <<<"$OUT"
hsetup; export FAKE_CLAUDE_MODE=maxturns
hrun ask analyst "q"
check "maxturns: rc 3" [ "$RC" -eq 3 ]
check "maxturns: --keep hint" grep -q -- "--keep" <<<"$OUT"

# 4. hang + close --force
hsetup; export FAKE_CLAUDE_MODE=hang
# NOCUR (here and below, #548): a run that outlives `close` makes lib/ print "line N: .harness/asks/<role>.current:
# No such file or directory" (`< FILE 2>/dev/null` in hl_alive and dash_step_fields). Remove with #554.
NOCUR=': line [0-9]+: \.harness/asks/analyst\.current: No such file or directory$'
( PROBE_SKIP="$NOCUR" hrun ask analyst "q" --timeout 60000; echo "$RC" > "$WORK/ask.rc"; echo "$OUT" > "$WORK/ask.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && [ ! -f .harness/asks/analyst.pid ]; do sleep 0.2; i=$((i + 1)); done
hrun close analyst
check "close live run: rc 4" [ "$RC" -eq 4 ]
check "close live run: says a run is in progress" grep -qF 'has a run in progress' <<<"$OUT"
check "close live run: says what --force does" grep -qF 'use --force to kill it' <<<"$OUT"
hrun close analyst --force
check "close --force: rc 0" [ "$RC" -eq 0 ]
wait "$bg"
check "close --force: running ask returned 3" [ "$(cat "$WORK/ask.rc")" -eq 3 ]
check "close --force: killed signal" jqt '.killed == "signal"' .harness/asks/analyst.exit.json
sleep 0.3
check "close --force: no leftover fake claude" not kill -0 "$(cat "$FAKE_DIR/claude.pid")"
check "close --force: logged force_kill" grep -q force_kill .harness/progress.jsonl
hrun close analyst
check "close idle role: rc 1" [ "$RC" -eq 1 ]
check "close idle role: says not running" grep -qF 'analyst is not running' <<<"$OUT"

# 5. slow run: ask times out (4), report collects later
hsetup; export FAKE_CLAUDE_MODE=slow30
hrun ask analyst "q" --timeout 1000
check "slow: rc 4" [ "$RC" -eq 4 ]
check "slow: still running message" grep -q "still running" <<<"$OUT"
hrun report analyst
check "report while running: rc 4" [ "$RC" -eq 4 ]
i=0; while [ $i -lt 50 ] && [ ! -f .harness/asks/analyst.exit.json ]; do sleep 0.2; i=$((i + 1)); done
hrun report analyst
check "report after finish: rc 0" [ "$RC" -eq 0 ]
check "report after finish: report printed" grep -q "analyst report" <<<"$OUT"

# 6. second ask while running -> 4, no second run
hsetup; export FAKE_CLAUDE_MODE=slow30
hrun ask analyst "q" --timeout 500
n=$(claude_runs)
hrun ask analyst "q2" --timeout 500
check "busy: rc 4" [ "$RC" -eq 4 ]
check "busy: no second run" [ "$(claude_runs)" -eq "$n" ]
sleep 4

# 7. fresh by default, --keep resumes
hsetup
hrun ask analyst "a"
hrun ask analyst "b"
check "fresh: no --resume" not_logged "--resume"
hrun ask analyst "c" --keep
check "keep: --resume sess-2 (the previous run)" logged "--resume sess-2"
check "keep: progress resume true" jqt '.resume == true' <<<"$(lastprog)"
hsetup
hrun ask analyst "a" --keep
check "keep w/o session: note" grep -q "no previous session" <<<"$OUT"
check "keep w/o session: fresh" not_logged "--resume"

# 7b. role default effort (#440): reviewer and implementer run at high, analyst at the model default
for r in reviewer implementer; do
  hsetup
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nstatus: done\nVERDICT: PASS\n' > $WORK/.harness/reports/$r.md"
  hrun ask "$r" "a"
  check "effort: $r run carries --effort high" logged "--effort high"
  : > "$FAKE_LOG"
  hrun ask "$r" "b" --keep
  check "effort: $r --keep resumes" logged "--resume "
  check "effort: $r --keep carries --effort high" logged "--effort high"
done
hsetup
hrun ask analyst "a"
check "effort: analyst ran" logged "--agent analyst"
check "effort: analyst carries no --effort" not_logged "--effort"

# 9. watchdog
hsetup; export FAKE_CLAUDE_MODE=hang HARNESS_HL_MAX_S=1
hrun ask analyst "q" --timeout 30000
check "watchdog: rc 3" [ "$RC" -eq 3 ]
check "watchdog: killed:watchdog" jqt '.killed == "watchdog"' .harness/asks/analyst.exit.json
unset HARNESS_HL_MAX_S

# 10. harness-run refuses without HARNESS_ROLE=worker
hsetup
OUT=$(probe_split env -u HARNESS_ROLE PATH="$HERE/../bin:$PATH" /bin/bash "$HERE/../bin/harness-run" analyst x .); RC=$?
check "harness-run: refuses non-worker" [ "$RC" -ne 0 ]

# 11. harness-view golden output
hsetup
OUT=$(printf '%s\n' \
  '{"type":"system","subtype":"init","model":"m1","permissionMode":"auto","cwd":"/r","session_id":"abcdef12345"}' \
  '{"type":"assistant","message":{"content":[{"type":"text","text":"hello"},{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}' \
  '{"type":"result","subtype":"success","is_error":false,"num_turns":2,"duration_ms":2000,"total_cost_usd":0.5,"permission_denials":[]}' \
  | NO_COLOR=1 "$HERE/../bin/harness-view" 2>&1)
check "view: init line" grep -q "▶ m1" <<<"$OUT"
check "view: text" grep -q "hello" <<<"$OUT"
check "view: tool" grep -q "→ Bash" <<<"$OUT"
check "view: result" grep -q "■ success" <<<"$OUT"
OUT=$(printf 'junk\n{"type":"x"}\n' | NO_COLOR=1 "$HERE/../bin/harness-view" 2>&1); RC=$?
check "view: tolerates junk" [ "$RC" -eq 0 ]

# 12. claude does not start
hsetup; export FAKE_CLAUDE_MODE=nostart
hrun ask analyst "q"
check "nostart: rc 1" [ "$RC" -eq 1 ]

# 13. default config
setup
export FAKE_CLAUDE_MODE=success
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# analyst report\nstatus: done\n' > $WORK/.harness/reports/analyst.md"
hrun ask analyst "q"
check "default: headless rc 0" [ "$RC" -eq 0 ]
check "default: no agent start" not_logged "agent start"
check "default: no config.json is created (#257)" [ ! -e .harness/config.json ]
# 14. permission mode other than auto: warning; ## Run line in the ask log
hsetup; export FAKE_PERM=default
hrun ask analyst "q"
check "perm: warning printed" grep -qi "warning.*permission.*default" <<<"$OUT"
unset FAKE_PERM
hsetup
hrun ask analyst "q"
check "perm auto: no warning" not_grep "permission mode" <(printf '%s' "$OUT")
logf=$(ls .harness/log/*-analyst.md | head -n 1)
check "run line: section in the log" grep -q '^## Run' "$logf"
check "run line: result turns cost stream" grep -Eq 'result success.*turns 3.*cost.*0\.01.*stream .*\.jsonl' "$logf"

# 14b. plugin record and Stop hook (#539): exit.json keys, progress row, three stderr lines
# hsplit ARGS... -> OUT (stdout), ERR (stderr), RC: hrun, with the two streams apart
hsplit() {
  OUT=$(HOME="$FAKE_HOME" HARNESS_HL_START_S=5 PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" perl -e 'alarm(60);exec(@ARGV)' \
    env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@" 2>"$WORK/hsplit.err")
  RC=$?
  ERR=$(cat "$WORK/hsplit.err")
  probe_err "$ERR"
}
# no_notes — neither stream carries one of the three lines
no_notes() { ! grep -Eq 'ran without plugin|plugin load error|without its Stop hook' <<<"$OUT$ERR"; }
EJ=.harness/asks/analyst.exit.json
P1='{"name":"p1","path":"/x"}'
P2='{"name":"p2","path":"/y"}'
P3='{"name":"p3","path":"/z"}'
STOPW="harness: warning: analyst's run ended without its Stop hook; hooks did not run, so the report gate and implementer verify were skipped (bare mode?)"
NOTE="harness: note: analyst ran without plugin(s) present in its last run:"

# T1 plugins, no error
hsetup; export FAKE_PLUGINS="[$P1]"
hsplit ask analyst "q"
check "plugins: rc 0" [ "$RC" -eq 0 ]
check "plugins: exit.json names them, no errors" jqt '.plugins == ["p1"] and .plugin_errors == []' "$EJ"
check "plugins: no note or warning" no_notes
# T2 no plugins
hsetup; export FAKE_PLUGINS='[]'
hsplit ask analyst "q"
check "no plugins: rc 0" [ "$RC" -eq 0 ]
check "no plugins: report relayed" grep -q "analyst report" <<<"$OUT"
check "no plugins: both keys are []" jqt '.plugins == [] and .plugin_errors == []' "$EJ"
check "no plugins: no note or warning" no_notes

# T3 load errors: first line only, 120 characters, path dropped, entries joined
long=$(printf '%0130d' 0); cut=$(printf '%0120d' 0)
hsetup; export FAKE_PLUGINS="[$P1]"
export FAKE_PLUGIN_ERRORS='[{"plugin":"p1","type":"t1","message":"m1\nsecond","path":"/x"},{"plugin":"p2","type":"t2","message":"'"$long"'"}]'
hsplit ask analyst "q"
check "load error: rc 0" [ "$RC" -eq 0 ]
check "load error: report relayed" grep -q "analyst report" <<<"$OUT"
check "load error: exit.json entries" jqt --arg cut "$cut" '.plugin_errors == [{plugin: "p1", type: "t1", message: "m1"}, {plugin: "p2", type: "t2", message: $cut}]' "$EJ"
check "load error: the warning line, on stderr" grep -qxF "harness: warning: analyst ran with 2 plugin load error(s): p1 (t1): m1; p2 (t2): $cut" <<<"$ERR"
check "load error: not on stdout" not_grep "plugin load error" <<<"$OUT"
check "load error: second line nowhere" not_grep "second" <<<"$OUT$ERR"
unset FAKE_PLUGIN_ERRORS

# T3b a value that is not an array counts as empty; the rest of exit.json stays
hsetup; export FAKE_PLUGINS='"oops"' FAKE_PLUGIN_ERRORS='"oops"'
hsplit ask analyst "q"
check "non-array: rc 0" [ "$RC" -eq 0 ]
check "non-array: report relayed" grep -q "analyst report" <<<"$OUT"
check "non-array: exit.json keeps result and session, both keys []" jqt '.result == "success" and .session_id == "sess-1" and .plugins == [] and .plugin_errors == []' "$EJ"
unset FAKE_PLUGINS FAKE_PLUGIN_ERRORS

# T4 a dropped plugin is named once; other roles, mirrored lane rows, rows without a list and junk are not "the last run"
hsetup; export FAKE_PLUGINS="[$P1,$P2]"
hsplit ask analyst "a1"
check "drop: first run is silent" no_notes
check "drop: progress row of ask 1 has plugins" jqt '.plugins == ["p1","p2"]' <<<"$(lastprog)"
printf '%s\n' '{"agent":"analyst","lane":"9","plugins":["p1","p9"]}' '{"agent":"analyst","plugins":null}' \
  '{"agent":"reviewer","plugins":["p1","p8"]}' 'not json' >> .harness/progress.jsonl
export FAKE_PLUGINS="[$P1]"
hsplit ask analyst "a2"
check "drop: rc 0" [ "$RC" -eq 0 ]
check "drop: report relayed" grep -q "analyst report" <<<"$OUT"
check "drop: the note names p2, on stderr" grep -qxF "$NOTE p2" <<<"$ERR"
check "drop: not on stdout" not_grep "ran without plugin" <<<"$OUT"
check "drop: progress row of ask 2 has plugins" jqt '.plugins == ["p1"]' <<<"$(lastprog)"
export FAKE_PLUGINS="[$P1,$P2,$P3]"
hsplit ask analyst "a3"
check "drop: a set that only grows is silent" no_notes
check "drop: progress row of ask 3 has plugins" jqt '.plugins == ["p1","p2","p3"]' <<<"$(lastprog)"
export FAKE_PLUGINS="[$P1]"
hsplit ask analyst "a4"
check "drop: two names joined" grep -qxF "$NOTE p2, p3" <<<"$ERR"

# T5 no init event: both keys null and no note, although the previous run had a plugin
hsetup; export FAKE_PLUGINS="[$P1]"
hsplit ask analyst "ok"
export FAKE_CLAUDE_MODE=nostart
hsplit ask analyst "q"
check "no init: not-started rc 1" [ "$RC" -eq 1 ]
check "no init: exit.json is this ask's" grep -q "\"ask_id\":\"$(cut -d' ' -f1 .harness/asks/analyst.current)\"" "$EJ"
check "no init: both keys present and null" jqt '.rc == 127 and has("plugins") and .plugins == null and has("plugin_errors") and .plugin_errors == null' "$EJ"
check "no init: no note or warning" no_notes
unset FAKE_PLUGINS

# T6 a successful run without a Stop hook event
hsetup; export FAKE_NO_STOP_HOOK=1
hsplit ask analyst "q"
check "no Stop hook: rc 0" [ "$RC" -eq 0 ]
check "no Stop hook: report relayed" grep -q "analyst report" <<<"$OUT"
check "no Stop hook: the warning line, on stderr" grep -qxF "$STOPW" <<<"$ERR"
check "no Stop hook: not on stdout" not_grep "without its Stop hook" <<<"$OUT"
hsetup; export FAKE_CLAUDE_MODE=error
hsplit ask analyst "q"
check "no Stop hook, error result: stop_hook false" jqt '.stop_hook == false and .result == "error_during_execution"' "$EJ"
check "no Stop hook, error result: no warning" no_notes
unset FAKE_NO_STOP_HOOK
hsetup
hsplit ask analyst "q"
check "Stop hook ran: no warning" no_notes

# 15. a run that dies before init: no stale session id suggested; --keep falls back explicitly
hsetup
hrun ask analyst "first"
check "stale sid: first run wrote sess-1" [ "$(cat .harness/asks/analyst.session)" = sess-1 ]
export FAKE_CLAUDE_MODE=hangpre
( hrun ask analyst "second" --timeout 60000; echo "$OUT" > "$WORK/ask2.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
check "stale sid: cleared at ask start" [ ! -s .harness/asks/analyst.session ]
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
wait "$bg"
OUT=$(cat "$WORK/ask2.out")
check "stale sid: run gone reported" grep -q "gone without a result" <<<"$OUT"
check "stale sid: old session not suggested" not_grep "sess-1" <(printf '%s' "$OUT")
export FAKE_CLAUDE_MODE=success
hrun ask analyst "third" --keep
check "stale sid: --keep resumes the last successful session" logged "--resume sess-1"
check "stale sid: --keep says where it came from" grep -q "progress.jsonl" <<<"$OUT"

# 15b. --keep fallback: last *successful* session only; a close is a boundary
hsetup
hrun ask analyst "ok"
check "keep ok: first run sess-1" [ "$(cat .harness/asks/analyst.session)" = sess-1 ]
export FAKE_CLAUDE_MODE=error
hrun ask analyst "bad"
check "keep ok: failed run got sess-2" [ "$(cat .harness/asks/analyst.session)" = sess-2 ]
export FAKE_CLAUDE_MODE=hangpre
( hrun ask analyst "dies" --timeout 60000; echo "$OUT" > "$WORK/ask3.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
wait "$bg"
export FAKE_CLAUDE_MODE=success
hrun ask analyst "keep" --keep
check "keep ok: resumes the last successful session, not the failed one" logged "--resume sess-1"
check "keep ok: not the failed session" not_logged "--resume sess-2"
check "keep ok: note says successful" grep -q "last successful" <<<"$OUT"

hsetup
hrun ask analyst "ok"
export FAKE_CLAUDE_MODE=hangpre
( hrun ask analyst "dies" --timeout 60000 ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
wait "$bg"
export FAKE_CLAUDE_MODE=success
hrun close analyst
PROBE_SKIP="$NOCUR" hrun ask analyst "after close" --keep   # stale pid, no .current: hl_alive noise, as above
check "keep close: no resume across a close" not_logged "--resume"
check "keep close: says a close ended it" grep -q "closed" <<<"$OUT"
check "keep close: runs fresh" grep -q "running fresh" <<<"$OUT"

# 15b2. lane rows (mirrored from work folders) are not this checkout's sessions: --keep skips them
hsetup
cat > .harness/progress.jsonl <<'EOF2'
{"ts":"2026-11-01T10:00:00Z","agent":"analyst","runner":"headless","result":"success","session":"PRIM-1","exit":0}
{"ts":"2026-11-01T11:00:00Z","agent":"analyst","runner":"headless","result":"success","session":"LANE-9","exit":0,"lane":"9"}
{"ts":"2026-11-01T12:00:00Z","event":"close","role":"analyst","reason":"after_ask","lane":"9"}
EOF2
hrun ask analyst "keep" --keep
check "keep lane rows: resumes the primary session" logged "--resume PRIM-1"
check "keep lane rows: never a lane session" not_logged "--resume LANE-9"
check "keep lane rows: a lane close is not a boundary" not_grep "closed" <<<"$OUT"

# 15c. close ends the conversation: --keep after a close of a healthy idle worker runs fresh
hsetup
hrun ask analyst "ok"
check "keep healthy close: ask rc 0 (142 = the alarm killed a slow ask before it stamped the report)" [ "$RC" -eq 0 ]
check "keep healthy close: session recorded" [ "$(cat .harness/asks/analyst.session)" = sess-1 ]
hrun close analyst
check "keep healthy close: session file removed by close" [ ! -e .harness/asks/analyst.session ]
check "close event carries no ask_id" bash -c 'grep "\"event\":\"close\"" .harness/progress.jsonl | tail -n 1 | jq -e "has(\"ask_id\") | not" >/dev/null'
hrun ask analyst "after" --keep
check "keep healthy close: no resume" not_logged "--resume"
check "keep healthy close: note" grep -q "running fresh" <<<"$OUT"

# 16. watchdog does not outlive an killed harness-run
hsetup; export FAKE_CLAUDE_MODE=hang HARNESS_HL_MAX_S=4
( hrun ask analyst "q" --timeout 60000 ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
rid=$(awk 'NR == 1 { print $1 }' .harness/asks/analyst.pid)
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
sleep 2.5
wait_no_runs "$rid"
check "watchdog orphan: gone once harness-run is" [ -z "$(live_runs "$rid")" ]
for p in $(live_runs "$rid"); do kill "$p" 2>/dev/null; done
wait "$bg"
unset HARNESS_HL_MAX_S

# 16b. a SIGKILLed harness-run leaves claude (ppid 1): the watchdog must reap it, by run identity
hsetup; export FAKE_CLAUDE_MODE=hang HARNESS_HL_MAX_S=600
( hrun ask analyst "q" --timeout 60000 ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
i=0; while [ $i -lt 50 ] && ! [ -s "$FAKE_DIR/claude.pid" ]; do sleep 0.2; i=$((i + 1)); done
rid=$(awk 'NR == 1 { print $1 }' .harness/asks/analyst.pid)
cpid=$(cat "$FAKE_DIR/claude.pid")
check "orphan: claude running before the kill" kill -0 "$cpid"
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
i=0; while [ $i -lt 40 ] && kill -0 "$cpid" 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
check "orphan: claude reaped after harness-run was SIGKILLed" not kill -0 "$cpid"
wait_no_runs "$rid"
check "orphan: no harness-run process left" [ -z "$(live_runs "$rid")" ]
for p in $(live_runs "$rid"); do kill "$p" 2>/dev/null; done
kill "$cpid" 2>/dev/null
wait "$bg"
unset HARNESS_HL_MAX_S

# 16c. direct runs: zombie runner, TERM-proof claude, foreign process, live-script safety
hdirect() { # hdirect MODE MAX_S -> starts harness-run under a parent that never reaps it; sets RID RPID
  FAKE_CLAUDE_MODE=$1
  mkdir -p .harness/asks
  printf 'x\n' > .harness/asks/analyst.prompt; printf 'resume=\nmax_s=%s\n' "$2" > .harness/asks/analyst.run
  rm -f "$FAKE_DIR/claude.pids"
  # perl forks the runner and then sleeps without wait(): a SIGKILLed runner stays a zombie
  HARNESS_ROLE=worker FAKE_CLAUDE_MODE=$1 PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" \
    perl -e 'unless (fork) { open STDOUT, ">/dev/null"; exec @ARGV } sleep 12' \
    /bin/bash "${HR_BIN:-$HERE/../bin/harness-run}" analyst RUN-$$-$1 "$PWD" 2>>"$PROBE_ERR" &
  i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
  i=0; while [ $i -lt 50 ] && ! [ -s "$FAKE_DIR/claude.pids" ]; do sleep 0.1; i=$((i + 1)); done
  RID=$(awk 'NR == 1 { print $1 }' .harness/asks/analyst.pid); RPID=$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)
  CPID=$(sed -n 1p "$FAKE_DIR/claude.pids")
}
# a foreign process in its own process group, started before the reap
hsetup
( set -m; sleep 300 & echo $! > "$WORK/foreign.pid"; wait ) 2>/dev/null &
fbg=$!
sleep 0.3
hdirect hang 600
kill -9 "$RPID"
sleep 1
ps -o stat= -p "$RPID" 2>/dev/null | grep -q '^Z' && zomb=1 || zomb=0
check "zombie: the SIGKILLed runner is a zombie (parent does not reap)" [ "$zomb" = 1 ]
i=0; while [ $i -lt 60 ] && kill -0 "$CPID" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
check "zombie: claude reaped though kill -0 on the runner succeeds" not kill -0 "$CPID"
check "foreign: a process without the run identity survives the reap" kill -0 "$(cat "$WORK/foreign.pid")"
kill "$(cat "$WORK/foreign.pid")" 2>/dev/null; wait "$fbg" 2>/dev/null

hsetup
hdirect hangterm 600
check "term-proof: claude running" kill -0 "$CPID"
kill -9 "$RPID"
sleep 1.5
check "term-proof: still alive during the TERM grace" kill -0 "$CPID"
i=0; while [ $i -lt 80 ] && kill -0 "$CPID" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
check "term-proof: KILLed after the grace" not kill -0 "$CPID"

# 16d. the group reap guard: a live process group WITHOUT the run's identity is left alone
# (models a recycled pgid: the pipeline's group exists but none of its members is this run's)
hsetup
hdirect hang 600
PG=$(awk 'NR == 1 { print $3 }' .harness/asks/analyst.pid)
WD=""   # the watchdog subshell: a child of the runner that is not the pipeline and carries the run's argv
for c in $(pgrep -P "$RPID"); do
  [ "$c" != "$PG" ] && ps -o command= -p "$c" 2>/dev/null | grep -q "harness-run analyst $RID " && WD=$c
done
identity_members() { ps -ax -o pid= -o pgid= -o command= | awk -v g="$PG" -v a="harness-run analyst $RID " -v b="hrun-id=analyst:$RID" -v b2="hrid=analyst:$RID" '$2 == g && (index($0, a) || index($0, b2)) { print $1 }'; }
check "guard: premise, claude is in the run's group" [ "$(ps -o pgid= -p "$CPID" | tr -d ' ')" = "$PG" ]
check "guard: premise, the watchdog was found" [ -n "$WD" ]
kill -STOP "$WD"                                  # hold the watchdog while the premise is set up
kill -9 "$RPID"                                   # the runner dies (a zombie: its parent never reaps)
for p in $(identity_members); do kill -9 "$p" 2>/dev/null; done
sleep 0.3
check "guard: premise, no member carries the run identity" [ -z "$(identity_members)" ]
check "guard: premise, claude still alive" kill -0 "$CPID"
kill -CONT "$WD"
i=0; while [ $i -lt 80 ] && kill -0 "$WD" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
check "guard: the watchdog ran and finished" bash -c '! kill -0 "$0" 2>/dev/null' "$WD"
check "guard: a live process without the run identity was not killed" kill -0 "$CPID"
kill -KILL -- "-$PG" 2>/dev/null                  # test cleanup by group id, never by pattern

# 16f. kill_tree continues what it TERMs (#448): a stopped process that handles TERM does not act on it until
# CONT. claude waits for such a child of its own (its own process group, so no orphaned-group CONT from the
# kernel); the kill is the TERM `close --force` sends the runner.
hsetup
rm -f "$FAKE_DIR/stopped.pid"
hdirect hangstop 600
hpar=$!                                           # hdirect's parent: it never reaps the runner
gone() { local st; st=$(ps -o stat= -p "$1" | tr -d ' '); [ -z "$st" ] || [ "${st#Z}" != "$st" ]; }
i=0; while [ $i -lt 50 ] && ! [ -s "$FAKE_DIR/stopped.pid" ]; do sleep 0.1; i=$((i + 1)); done
SPID=$(cat "$FAKE_DIR/stopped.pid")
i=0; while [ $i -lt 50 ] && ! ps -o stat= -p "$SPID" | grep -q '^T'; do sleep 0.1; i=$((i + 1)); done
check "stopped: premise, claude's child is stopped" grep -q '^T' <(ps -o stat= -p "$SPID")
kill -TERM "$RPID"
i=0; while [ $i -lt 150 ] && ! { gone "$RPID" && gone "$CPID" && gone "$SPID"; }; do sleep 0.1; i=$((i + 1)); done
check "stopped: the run ended" gone "$RPID"
check "stopped: exit.json says killed by the signal" jqt '.killed == "signal"' .harness/asks/analyst.exit.json
check "stopped: the stopped child ended" gone "$SPID"
check "stopped: claude, which waited for it, ended" gone "$CPID"
wait_no_runs "$RID"
check "stopped: no harness-run process left" [ -z "$(live_runs "$RID")" ]
# cleanup after a failure, by recorded pid: KILL ends a stopped process too
for p in "$SPID" "$CPID" "$RPID"; do gone "$p" || kill -KILL "$p" 2>/dev/null; done
for p in $(live_runs "$RID"); do kill -KILL "$p" 2>/dev/null; done
kill "$hpar" 2>/dev/null; wait "$hpar" 2>/dev/null

# 16e. set -m on a tty with tostop (a terminal watching the run): SIGTTOU must not stop the run
if [ "$(perl -e 'alarm 5; exec @ARGV' script -q /dev/null /bin/echo ttyok </dev/null 2>/dev/null | tr -d '\r\004\b^D')" = ttyok ]; then
  hsetup
  mkdir -p .harness/asks
  printf 'x\n' > .harness/asks/analyst.prompt; printf 'resume=\nmax_s=20\n' > .harness/asks/analyst.run
  cat > "$WORK/tty.sh" <<EOS
stty tostop
cd "$WORK"
HARNESS_ROLE=worker FAKE_CLAUDE_MODE=success PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" /bin/bash "$HERE/../bin/harness-run" analyst TTY-$$ "$WORK"
EOS
  perl -e 'alarm 15; exec @ARGV' script -q /dev/null /bin/bash "$WORK/tty.sh" </dev/null >"$WORK/tty.out" 2>&1
  probe_err "$(cat "$WORK/tty.out")"
  check "tty tostop: the run finished normally (not stopped, not watchdog-killed)" jqt '.rc == 0 and .killed == null' .harness/asks/analyst.exit.json
  # a stopped run outlives script(1): harness-run removes its pid file only when it ends, so one that is
  # still there names a live runner and a possibly stopped (state T) pipeline group (#418)
  if [ -f .harness/asks/analyst.pid ] && read -r tid trun tpg < .harness/asks/analyst.pid && [ "$tid" = "TTY-$$" ]; then
    kill -CONT -- "$trun" "-$tpg" 2>/dev/null
    kill -KILL -- "$trun" "-$tpg" 2>/dev/null     # by pid and group id, never by pattern
  fi
else
  echo "skip: tty tostop (no script(1) with the BSD syntax)"
fi

# live-script safety: overwrite a copy of harness-run in place while it waits; it must still finish
hsetup
mkdir -p "$WORK/binc"
cp "$HERE/../bin/harness-run" "$WORK/binc/harness-run"
HR_BIN="$WORK/binc/harness-run"
hdirect slow20 600
i=0; while [ $i -lt 5 ]; do sleep 0.1; i=$((i + 1)); done
i=0; : > "$WORK/junk"; while [ $i -lt 300 ]; do echo 'echo CORRUPT >&2; exit 9' >> "$WORK/junk"; i=$((i + 1)); done
cat "$WORK/junk" > "$WORK/binc/harness-run"
i=0; while [ $i -lt 60 ] && [ ! -f .harness/asks/analyst.exit.json ]; do sleep 0.2; i=$((i + 1)); done
check "in-place rewrite: the running harness-run still writes exit.json" jqt '.rc == 0' .harness/asks/analyst.exit.json
unset HR_BIN

# status
hsetup
hrun ask analyst "q"
hrun status
check "status: headless idle line" grep -Eq 'analyst +idle +hl' <<<"$OUT"

# metrics: runner split (old lines without runner group under "null")
setup
mkdir -p .harness
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '%s\n' "{\"ts\":\"$now\",\"agent\":\"analyst\",\"exit\":0,\"dur_s\":5}" \
  "{\"ts\":\"$now\",\"agent\":\"analyst\",\"exit\":0,\"dur_s\":9,\"runner\":\"headless\",\"cost_usd\":0.5,\"startup_s\":2}" > .harness/progress.jsonl
hrun metrics --json
check "metrics: by_runner keys" jqt '.current.by_runner | keys == ["analyst/headless","analyst/null"]' <<<"$OUT"
check "metrics: headless cost" jqt '.current.by_runner["analyst/headless"].cost_usd_sum == 0.5' <<<"$OUT"
hrun metrics
check "metrics text: runner split shown" grep -q "analyst/headless" <<<"$OUT"
printf '%s\n' "{\"ts\":\"$now\",\"agent\":\"analyst\",\"exit\":0,\"dur_s\":5}" > .harness/progress.jsonl
hrun metrics
check "metrics text: no split without headless rows" not_grep "runner split" <(printf '%s' "$OUT")

# 17. next: lines (#460): every exit 3/4/5 of ask, wait and report says on stdout what to do now
last_line() { printf '%s\n' "$OUT" | tail -n 1; }
# nsplit ARGS... — like hrun, stdout only in OUT (the next: lines are part of stdout)
nsplit() {
  OUT=$(HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 HARNESS_HL_START_S=5 PATH="$FAKE_CLAUDE:$HERE/../bin:$PATH" \
    probe_cmd perl -e 'alarm(60);exec(@ARGV)' env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@")
  RC=$?
}
WR="--keep 'Write the report for the task you just finished.'"
has() { grep -qxF -- "$1" <<<"$OUT"; }

hsetup; export FAKE_CLAUDE_MODE=noreport
nsplit ask analyst "q"
check "next noreport: rc 3" [ "$RC" -eq 3 ]
check "next noreport: the keep form" has "next: ask it to write the report: harness ask analyst $WR"
check "next noreport: the next line ends stdout" grep -q '^next: ' <(last_line)
check "next noreport: no collect hint that would exit 3 again" not_grep "collect: harness report" <<<"$OUT"
nsplit report analyst
check "next report noreport: rc 3, same line" has "next: ask it to write the report: harness ask analyst $WR"
hsetup; export FAKE_CLAUDE_MODE=noreport
D="$WORK"; cd /
nsplit -C "$D" ask analyst "q"
check "next -C: rc 3" [ "$RC" -eq 3 ]
check "next -C: the command carries the folder" has "next: ask it to write the report: harness -C $(cd "$D" && pwd) ask analyst $WR"
cd "$D"
hsetup; mkdir "$WORK/a b"; ( cd "$WORK/a b" && hinit ); export FAKE_CLAUDE_MODE=noreport
nsplit -C "$WORK/a b" ask analyst "q"
check "next -C with a space: quoted folder" has "next: ask it to write the report: harness -C '$(cd "$WORK/a b" && pwd)' ask analyst $WR"
hsetup; export FAKE_CLAUDE_MODE=error
nsplit ask analyst "q"
check "next error: rc 3, the keep form" has "next: ask it to write the report: harness ask analyst $WR"
UNF="if the task is unfinished, have it continue with --keep and then write the report."
check "next error: cut off, so unfinished is the conductor's call" has "next: your call: the run ended with an error; $UNF"
check "next error: the keep form last" [ "$(last_line)" = "next: ask it to write the report: harness ask analyst $WR" ]
hsetup; export FAKE_CLAUDE_MODE=maxturns
nsplit ask analyst "q"
check "next maxturns: the keep form" has "next: ask it to write the report: harness ask analyst $WR"
check "next maxturns: unfinished task is the conductor's call" grep -q '^next: your call: .*max-turns' <<<"$OUT"
check "next maxturns: one form only" not_grep "ask analyst '\.\.\.'" <<<"$OUT"
NOSESS="next: your call: analyst's run has no recorded session, so --keep would resume an earlier task or run fresh and cannot write this report; send the task again."
hrun close analyst
nsplit report analyst
check "next maxturns, no session: send the task again, last" [ "$(last_line)" = "$NOSESS" ]
check "next maxturns, no session: no continue-with---keep line" not_grep "have it continue with --keep" <<<"$OUT"
hsetup; export FAKE_CLAUDE_MODE=hang HARNESS_HL_MAX_S=1
nsplit ask analyst "q" --timeout 30000
check "next watchdog: rc 3" [ "$RC" -eq 3 ]
check "next watchdog: unfinished is the conductor's call" grep -q "^next: your call: the run hit its time cap" <<<"$OUT"
check "next watchdog: the keep form last" [ "$(last_line)" = "next: ask it to write the report: harness ask analyst $WR" ]
hsetup; export FAKE_CLAUDE_MODE=hangpre
nsplit ask analyst "q" --timeout 30000
check "next watchdog, no session: send the task again, last" [ "$(last_line)" = "$NOSESS" ]
check "next watchdog, no session: no continue-with---keep line" not_grep "have it continue with --keep" <<<"$OUT"
check "watchdog, no session: no --keep resume hint" not_grep "keep resumes session" <<<"$OUT"
killpids "$FAKE_DIR/claude.pids"
unset HARNESS_HL_MAX_S
hsetup; export FAKE_CLAUDE_MODE=hang
( PROBE_SKIP="$NOCUR" nsplit ask analyst "q" --timeout 60000; printf '%s\n' "$OUT" > "$WORK/k.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.session 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
hrun close analyst --force
wait "$bg"
OUT=$(cat "$WORK/k.out")
check "next killed: a close by the conductor is covered" grep -q "^next: your call: if you closed this run yourself" <<<"$OUT"

# a run gone without a session: --keep cannot reach it
hsetup; export FAKE_CLAUDE_MODE=hangpre
( nsplit ask analyst "q" --timeout 60000; printf '%s\n' "$OUT" > "$WORK/gone.out"; echo "$RC" > "$WORK/gone.rc" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
wait "$bg"
OUT=$(cat "$WORK/gone.out")
check "next gone, no session: rc 3" [ "$(cat "$WORK/gone.rc")" = 3 ]
check "next gone, no session: re-send, not a keep report request" grep -q "^next: your call: .*has no recorded session.*send the task again" <<<"$OUT"
check "next gone, no session: no continue-with---keep line" not_grep "have it continue with --keep" <<<"$OUT"
check "next gone, no session: no keep report command" not_grep "Write the report" <<<"$OUT"
nsplit report analyst
check "next report of a run without exit.json: rc 3" [ "$RC" -eq 3 ]
check "next report of a run without exit.json: same advice" grep -q "^next: your call: .*has no recorded session" <<<"$OUT"
# a run gone with a session: it was cut off
hsetup; export FAKE_CLAUDE_MODE=hang
( nsplit ask analyst "q" --timeout 60000; printf '%s\n' "$OUT" > "$WORK/gone2.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/analyst.session 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
killpids "$FAKE_DIR/claude.pids"
wait "$bg"
OUT=$(cat "$WORK/gone2.out")
check "next gone with a session: unfinished is the conductor's call" has "next: your call: the run is gone without a result; $UNF"
check "next gone with a session: the keep form last" [ "$(last_line)" = "next: ask it to write the report: harness ask analyst $WR" ]
# nothing asked at all
hsetup
nsplit report analyst
check "next report, never asked: rc 3" [ "$RC" -eq 3 ]
check "next report, never asked: says so" grep -q "^next: your call: no ask of analyst is open (never asked, or closed)" <<<"$OUT"
nsplit wait analyst
check "next wait, never asked: rc 3" [ "$RC" -eq 3 ]
check "next wait, never asked: says so" grep -q "^next: your call: no ask of analyst is open (never asked, or closed)" <<<"$OUT"

# reviewer verdicts
hsetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nVERDICT: FAIL\n' > $WORK/.harness/reports/reviewer.md"
nsplit ask reviewer "q"
check "next reviewer FAIL: rc 5" [ "$RC" -eq 5 ]
check "next reviewer FAIL: last line" [ "$(last_line)" = "next: review FAIL: send the findings to the implementer with /implement (see the prompt's review rules for Minor, Style and repeated FAILs); your call: when two FAILs of one change have a finding of the same class, send no further fix within that design and first /analyze a new one (the prompt's rule)." ]
hsetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nVERDICT: PASS\n' > $WORK/.harness/reports/reviewer.md"
nsplit ask reviewer "q"
check "next reviewer PASS: no next line" not_grep '^next: ' <<<"$OUT"
hsetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# r\nno verdict\n' > $WORK/.harness/reports/reviewer.md"
nsplit ask reviewer "q"
check "next reviewer no verdict: rc 3" [ "$RC" -eq 3 ]
check "next reviewer no verdict: rewrite with a verdict line" has "next: ask it to rewrite the report: harness ask reviewer --keep 'Rewrite the report for the review you just finished, ending with a VERDICT: PASS or VERDICT: FAIL line.'"

# exit 4: still running, busy, report/wait while running
n1() { printf 'next: do not resend. harness %swait analyst (Bash run_in_background, timeout 7200000), then harness %sreport analyst; if that exits 3, ask it to write the report.' "$1" "$1"; }
LIMIT="next: your call: a worker at the subscription usage limit sits waiting for the reset and looks the same: tell the user and wait, or they switch the worker's model."
hsetup; export FAKE_CLAUDE_MODE=hang
nsplit ask analyst "q" --timeout 500
P=$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)
check "next still running: rc 4" [ "$RC" -eq 4 ]
check "next still running: wait then report" has "$(n1 '')"
check "next still running: usage limit" has "$LIMIT"
check "next still running: names role and pid" grep -qx "next: analyst is still running (pid $P).*" <<<"$OUT"
hrun ask analyst "q" --timeout 500
check "next busy: rc 4" [ "$RC" -eq 4 ]
check "next busy: wait then report" has "$(n1 '')"
check "next busy: nothing was sent" grep -q "^next: analyst is still running (pid $P).*nothing was sent" <<<"$OUT"
check "drift busy: collect says wait, then report" grep -qF "Collect with: harness wait analyst, then harness report analyst;" <<<"$OUT"
nsplit report analyst
check "next report while running: rc 4" [ "$RC" -eq 4 ]
check "next report while running: wait then report" has "$(n1 '')"
nsplit wait analyst --timeout 500
check "next wait timeout: rc 4" [ "$RC" -eq 4 ]
check "next wait timeout: wait then report" has "$(n1 '')"
check "next wait timeout: usage limit" has "$LIMIT"
D="$WORK"; cd /
nsplit -C "$D" wait analyst --timeout 500
check "next -C wait: folder in both commands" has "$(n1 "-C $(cd "$D" && pwd) ")"
hrun -C "$D" wait analyst --timeout 500
F=$(cd "$D" && pwd)
check "drift -C wait timeout: wait and close carry the folder (#460)" grep -qF "harness -C $F wait analyst again, or harness -C $F close analyst --force" <<<"$OUT"
hrun -C "$D" ask analyst "q" --timeout 500
check "drift -C busy: stop carries the folder (#460)" grep -qF "stop: harness -C $(cd "$D" && pwd) close analyst --force" <<<"$OUT"
check "drift -C busy: collect carries the folder" grep -qF "Collect with: harness -C $(cd "$D" && pwd) wait analyst, then harness -C $(cd "$D" && pwd) report analyst;" <<<"$OUT"
cd "$D"
hrun close analyst --force
hsetup; export FAKE_CLAUDE_MODE=hang
hrun ask analyst "q" --timeout 500
check "drift still running: collect says wait, then report" grep -qF "collect: harness wait analyst, then harness report analyst;" <<<"$OUT"
hrun close analyst --force

hsetup; mkdir "$WORK/a b"; ( cd "$WORK/a b" && hinit ); export FAKE_CLAUDE_MODE=hang
D="$WORK/a b"; Q="'$(cd "$D" && pwd)'"
hrun -C "$D" ask analyst "q" --timeout 500
check "drift -C still running: stop carries the quoted folder (#460)" grep -qF "stop: harness -C $Q close analyst --force" <<<"$OUT"
hrun -C "$D" ask analyst "q" --timeout 500
check "drift -C busy, space: stop carries the quoted folder (#460)" grep -qF "stop: harness -C $Q close analyst --force" <<<"$OUT"
hrun -C "$D" close analyst --force

# wait: the run is gone without a result
hsetup; export FAKE_CLAUDE_MODE=hang
hrun ask analyst "q" --timeout 500
rid=$(awk 'NR == 1 { print $1 }' .harness/asks/analyst.pid)
kill -9 "$(awk 'NR == 1 { print $2 }' .harness/asks/analyst.pid)"
nsplit wait analyst --timeout 30000
check "next wait gone: rc 3" [ "$RC" -eq 3 ]
check "next wait gone: run report" has "next: harness report analyst says why the run is gone; follow its next: line."
wait_no_runs "$rid"
killpids "$FAKE_DIR/claude.pids"
nsplit report analyst
check "next report of a gone run: unfinished is the conductor's call" has "next: your call: the run is gone without a result; $UNF"
check "next report of a gone run: the keep form last" [ "$(last_line)" = "next: ask it to write the report: harness ask analyst $WR" ]

check_probe_stderr
echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
