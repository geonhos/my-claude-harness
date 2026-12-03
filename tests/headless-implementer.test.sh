#!/bin/bash
# Headless implementer (decision 0009): exit 2 on denials, verify exit map,
# lifecycle. bin/harness ask against tests/fake-claude.
# Run: /bin/bash tests/headless-implementer.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
# an implementer run exports these (bin/harness-run): the cases below set their own
unset ${!GIT_CONFIG_@} HARNESS_VERIFY_ROOT

# isetup — implementer (and analyst) headless; the fake claude writes an implementer report
isetup() {
  setup
  :
  export FAKE_CLAUDE_MODE=success
  unset FAKE_CLAUDE_DENY
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md"
}

# 1. permission pin + denial parsing + exit 2
isetup
hrun ask implementer "q"
check "pin: rc 0" [ "$RC" -eq 0 ]
check "pin: implementer argv has --permission-mode auto" logged "--permission-mode auto"
check "pin: implementer argv has --permission-prompts none" logged "--permission-prompts none"
for tool in 'Bash(harness ask *)' 'Bash(harness -C *)' 'Bash(harness lane *)' 'Bash(harness close *)'; do
  check "pin: implementer argv disallows $tool (#316)" logged "$(printf '%q' "$tool")"
done
check "pin: implementer argv still disallows AskUserQuestion (#316)" logged "AskUserQuestion"
check "pin: implementer argv does not disallow harness status (#316)" not_logged "harness\\ status"
isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# analyst report\nstatus: done\n' > $WORK/.harness/reports/analyst.md"
hrun ask analyst "q"
check "pin: analyst argv has --permission-mode auto" logged "--permission-mode auto"
check "pin: analyst argv has --permission-prompts none" logged "--permission-prompts none"
for tool in 'Bash(harness ask *)' 'Bash(harness -C *)' 'Bash(harness lane *)' 'Bash(harness close *)'; do
  check "pin: analyst argv disallows $tool (#316)" logged "$(printf '%q' "$tool")"
done
check "pin: analyst argv still disallows AskUserQuestion (#316)" logged "AskUserQuestion"
check "pin: analyst argv does not disallow harness status (#316)" not_logged "harness\\ status"
isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# reviewer report\nstatus: done\nVERDICT: PASS\n' > $WORK/.harness/reports/reviewer.md"
hrun ask reviewer "q"
check "pin: reviewer argv has --permission-mode auto" logged "--permission-mode auto"
check "pin: reviewer argv has --permission-prompts none" logged "--permission-prompts none"
for tool in 'Bash(harness ask *)' 'Bash(harness -C *)' 'Bash(harness lane *)' 'Bash(harness close *)'; do
  check "pin: reviewer argv disallows $tool (#316)" logged "$(printf '%q' "$tool")"
done
check "pin: reviewer argv still disallows AskUserQuestion (#316)" logged "AskUserQuestion"
check "pin: reviewer argv does not disallow harness status (#316)" not_logged "harness\\ status"

isetup; export FAKE_CLAUDE_MODE=noreport FAKE_CLAUDE_DENY=1
hrun ask implementer "q"
check "denied, no report: rc 2" [ "$RC" -eq 2 ]
check "denied, no report: names tool and first line" grep -q 'Bash: rm -rf /tmp/x (safetyCheck)' <<<"$OUT"
check "denied, no report: only first line of the input" not_grep "second line" <(printf '%s' "$OUT")
check "denied, no report: re-ask hint" grep -qF 'nothing to answer. Re-ask with a changed brief' <<<"$OUT"
check "denied, no report: exit.json denied[]" jqt '.denied[0].tool == "Bash" and .denied[0].reason == "safetyCheck" and .denials == 1' .harness/asks/implementer.exit.json
check "denied, no report: progress exit 2" jqt '.exit == 2' <<<"$(lastprog)"
check "next denied: last line (#460)" [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "next: your call: re-ask implementer with a changed brief as the denial message above says, or ask the user to adjust the permissions." ]

isetup; export FAKE_CLAUDE_DENY=1
hrun ask implementer "q"
check "denied + report: rc 0" [ "$RC" -eq 0 ]
check "denied + report: report printed" grep -q "implementer report" <<<"$OUT"
check "denied + report: note about the denial" grep -q 'note: 1 denied tool call' <<<"$OUT"

isetup; export FAKE_CLAUDE_MODE=noreport FAKE_CLAUDE_DENY=1
hrun ask analyst "q"
check "denied, no report: analyst (all headless roles) rc 2" [ "$RC" -eq 2 ]

# denied[] is the union of system events and result.permission_denials, de-duplicated (#181)
isetup; export FAKE_CLAUDE_DENY=2
hrun ask implementer "q"
check "denied union: Bash event + Read result-only gives 2 entries" jqt '(.denied | length) == 2 and .denied[0].tool == "Bash" and .denied[1].tool == "Read" and .denied[1].input == ".env" and .denials == 2' .harness/asks/implementer.exit.json
check "denied union: the Bash entry keeps the event reason" jqt '.denied[0].reason == "safetyCheck"' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=3
hrun ask implementer "q"
check "denied events only: unchanged" jqt '(.denied | length) == 1 and .denied[0].tool == "Bash" and .denied[0].reason == "safetyCheck" and .denials == 0' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=4
hrun ask implementer "q"
check "denied result only: unchanged" jqt '.denied == [{"tool":"Read","input":".env","reason":""}] and .denials == 1' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=5
hrun ask implementer "q"
check "denied event without tool_input + result with input: one entry" jqt '(.denied | length) == 1 and .denied[0].input == "rm -rf /tmp/x" and .denied[0].reason == "safetyCheck" and .denials == 1' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=6
hrun ask implementer "q"
check "denied event without tool_input + result with empty input: one entry" jqt '(.denied | length) == 1 and .denied[0].tool == "Bash" and .denied[0].reason == "safetyCheck" and .denials == 1' .harness/asks/implementer.exit.json
check "denied empty input: \"\" not null in denied[]" jqt '.denied[0].input == ""' .harness/asks/implementer.exit.json
check "denied empty input: printed line has no null" not_grep 'null' <(printf '%s' "$OUT")
check "denied empty input: line is exactly one space after the colon" grep -qx '  - Bash: (safetyCheck)' <<<"$OUT"
isetup; export FAKE_CLAUDE_DENY=8
hrun ask implementer "q"
check "denied 2 input-less events + 2 identical results: one entry, denials 2" jqt '(.denied | length) == 1 and .denied[0].input == "a" and .denied[0].reason == "safetyCheck" and .denials == 2' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=9
hrun ask implementer "q"
check "denied 2 input-less events + 1 result: one entry" jqt '(.denied | length) == 1 and .denied[0].input == "a" and .denials == 1' .harness/asks/implementer.exit.json
isetup; export FAKE_CLAUDE_DENY=10
hrun ask implementer "q"
check "denied tool_use_id pairs reasons despite reversed order" jqt '(.denied | length) == 2 and (.denied | map(select(.input == "a"))[0].reason) == "reasonA" and (.denied | map(select(.input == "b"))[0].reason) == "reasonB"' .harness/asks/implementer.exit.json
isetup
hrun ask implementer "q"
check "denied neither: empty" jqt '.denied == [] and .denials == 0' .harness/asks/implementer.exit.json

isetup; export FAKE_CLAUDE_MODE=noreport
hrun ask implementer "q"
check "no denial, no report: still rc 3" [ "$RC" -eq 3 ]
check "next implementer noreport: keep form (#460)" grep -qxF "next: ask it to write the report: harness ask implementer --keep 'Write the report for the task you just finished.'" <<<"$OUT"
isetup; export FAKE_CLAUDE_MODE=noreport
git init -q . && git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m a
hrun ask implementer "q" --no-lane
check "next implementer noreport in a primary checkout: rc 3" [ "$RC" -eq 3 ]
check "next implementer noreport in a primary checkout: --no-lane, or the command is refused (#460)" grep -qxF "next: ask it to write the report: harness ask implementer --no-lane --keep 'Write the report for the task you just finished.'" <<<"$OUT"

# 2. implementer exit map (the Stop hook is simulated by the fake claude's report command)
isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports $WORK/.harness/verify && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md && printf '{\"status\":\"pass\",\"attempts\":1}' > $WORK/.harness/verify/implementer.json"
hrun ask implementer "q"
check "map: report + verify pass: rc 0" [ "$RC" -eq 0 ]
check "map: report + verify pass: report printed" grep -q "implementer report" <<<"$OUT"

isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports $WORK/.harness/verify && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md && printf '{\"status\":\"fail\",\"step\":\"test\",\"attempts\":3}' > $WORK/.harness/verify/implementer.json"
hrun ask implementer "q"
check "map: verify FAIL at cap: rc 5" [ "$RC" -eq 5 ]
check "map: verify FAIL line" grep -q 'verify: FAIL (test, 3 attempts)' <<<"$OUT"
check "map: verify FAIL: report still printed" grep -q "implementer report" <<<"$OUT"
check "next verify FAIL: step and attempts (#460)" grep -qxF "next: verify FAIL (test, 3 attempts): send the printed failure to the implementer with /implement (--keep when the fix needs its previous conversation). Ask the user only when two consecutive /implement rounds fail at the same step with the same error (your call: the harness does not compare errors)." <<<"$OUT"

isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports $WORK/.harness/verify && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md && printf '{\"status\":\"fail\",\"step\":\"lint\",\"attempts\":2}' > $WORK/.harness/verify/implementer.json"
D=$WORK; cd /
hrun -C "$D" ask implementer "q" --no-lane
check "next -C verify FAIL: names the folder (#460)" grep -q "^next: verify FAIL (lint, 2 attempts) in $(cd "$D" && pwd): send the printed failure" <<<"$OUT"
cd "$D"

# unconfigured gate (#324): warn (default) exits 0 with the line on stderr, fail exits 6
UNCONF_LINE='verify: UNCONFIGURED — put {"test": "<cmd>"} (or {"test": false} for no verification) in .claude/harness.json'
UNCONF_NEXT="verify is unconfigured: nothing for the implementer to fix; tell the user to commit .claude/harness.json as the verify: UNCONFIGURED line says."
uask() { # uask [VAR=VALUE] -> OUT (stdout), ERR (stderr), RC
  OUT=$(env -u HARNESS_VERIFY_UNCONFIGURED "$@" HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 HARNESS_HL_START_S=5 \
    PATH="$FAKE_CLAUDE:$RUN_ROOT/bin:$HERE/../bin:$PATH" perl -e 'alarm(60);exec(@ARGV)' \
    env -u HARNESS_ROLE /bin/bash "$HARNESS" ask implementer "q" 2>"$WORK/uask.err")
  RC=$?; ERR=$(cat "$WORK/uask.err")
}
for mode in fail warn unset; do
  isetup
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports $WORK/.harness/verify && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md && printf '{\"status\":\"unconfigured\",\"attempts\":0}' > $WORK/.harness/verify/implementer.json"
  case $mode in fail) uask HARNESS_VERIFY_UNCONFIGURED=fail ;; warn) uask HARNESS_VERIFY_UNCONFIGURED=warn ;; unset) uask X=1 ;; esac
  check "unconfigured $mode: report printed" grep -q "implementer report" <<<"$OUT"
  if [ "$mode" = fail ]; then
    check "unconfigured fail: rc 6" [ "$RC" -eq 6 ]
    check "unconfigured fail: line on stdout" grep -qF "$UNCONF_LINE" <<<"$OUT"
    check "next unconfigured fail: last stdout line (#460)" [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "next: $UNCONF_NEXT" ]
  else
    check "unconfigured $mode: rc 0" [ "$RC" -eq 0 ]
    check "unconfigured $mode: line on stderr" grep -qF "$UNCONF_LINE" <<<"$ERR"
    check "unconfigured $mode: line not on stdout" bash -c '! grep -qF "UNCONFIGURED" <<<"$1"' _ "$OUT"
    check "next unconfigured $mode: on stderr, relay once (#460)" grep -qxF "next: $UNCONF_NEXT Under warn the ask exits 0 with that line: relay it to the user once." <<<"$ERR"
  fi
done

isetup
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md.pending"
hrun ask implementer "q"
check "map: only .pending: rc 5" [ "$RC" -eq 5 ]
check "map: only .pending: INTERRUPTED" grep -q 'verify: INTERRUPTED' <<<"$OUT"
check "map: only .pending: report restored" test -f .harness/reports/implementer.md
INTERRUPTED_NEXT="next: verify INTERRUPTED: verification did not finish, so the report above is unverified: send it to the implementer with /implement (--keep when the work needs its previous conversation)."
check "next INTERRUPTED: last line (#460)" [ "$(printf '%s\n' "$OUT" | grep '^next: ' | tail -n 1)" = "$INTERRUPTED_NEXT" ]

# deadline while the Stop hook is verifying (.pending present): exit 4 "still verifying", run not killed
isetup; export FAKE_CLAUDE_MODE=hang
( hrun ask implementer "q" --timeout 3000; echo "$RC" > "$WORK/ask.rc"; echo "$OUT" > "$WORK/ask.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/implementer.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
mkdir -p .harness/reports; printf '# implementer report\nstatus: done\n' > .harness/reports/implementer.md.pending
wait "$bg"
check "deadline+pending: rc 4" [ "$(cat "$WORK/ask.rc")" = 4 ]
check "deadline+pending: says still verifying" grep -q 'still verifying' "$WORK/ask.out"
check "deadline+pending: run still alive" grep -q . .harness/asks/implementer.pid
check "next verifying: wait then report (#460)" grep -qxF "next: do not resend. harness wait implementer (Bash run_in_background, timeout 7200000), then harness report implementer; if that exits 3, ask it to write the report." "$WORK/ask.out"
check "next verifying: names the pid" grep -q "^next: implementer is still running (pid $(awk 'NR == 1 { print $2 }' .harness/asks/implementer.pid))" "$WORK/ask.out"
check "next verifying: leave .pending alone" grep -q "^next: its Stop hook is verifying: leave .harness/reports/implementer.md.pending alone" "$WORK/ask.out"
check "next verifying: a killed hook is covered" grep -q "^next: your call: .*killed.*exits 5 INTERRUPTED" "$WORK/ask.out"
check "drift verifying: collect says wait, then report" grep -qF "collect: harness wait implementer, then harness report implementer;" "$WORK/ask.out"
hrun report implementer
check "next report while verifying: leave .pending alone (#460)" grep -q "^next: its Stop hook is verifying: leave .harness/reports/implementer.md.pending alone" <<<"$OUT"
hrun close implementer
check "deadline+pending: close without --force refused (4)" [ "$RC" -eq 4 ]
hrun close implementer --force
hrun report implementer
check "killed mid-verify: report is INTERRUPTED rc 5" [ "$RC" -eq 5 ]
check "killed mid-verify: INTERRUPTED line" grep -q 'verify: INTERRUPTED' <<<"$OUT"

# the same deadline from a work folder (-C): every command in the line names the folder
isetup; export FAKE_CLAUDE_MODE=hang
D=$(pwd)
( cd /; hrun -C "$D" ask implementer "q" --timeout 3000; echo "$OUT" > "$D/ask.out" ) &
bg=$!
i=0; while [ $i -lt 50 ] && ! grep -q . .harness/asks/implementer.pid 2>/dev/null; do sleep 0.2; i=$((i + 1)); done
mkdir -p .harness/reports; printf '# implementer report\nstatus: done\n' > .harness/reports/implementer.md.pending
wait "$bg"
check "drift -C verifying: stop carries the folder (#460)" grep -qF "stop: harness -C $D close implementer --force" ask.out
hrun close implementer --force

# 3. failcmd: an implementer ask that ends with verification failed (exit 5)
failcmd() { echo "mkdir -p $WORK/.harness/reports $WORK/.harness/verify && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md && printf '{\"status\":\"fail\",\"step\":\"test\",\"attempts\":3}' > $WORK/.harness/verify/implementer.json"; }
isetup
export FAKE_REPORT_CMD=$(failcmd)
hrun ask implementer "first"
check "no autoresume: first ask exits 5" [ "$RC" -eq 5 ]
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md"
hrun ask implementer "second"
check "no autoresume: the ask after a failure runs fresh" not_logged "--resume"
check "no autoresume: progress not resumed" jqt '.resume == false' <<<"$(lastprog)"

# 3b. a resume of a session claude no longer knows: one fresh retry in the same ask
isetup
export FAKE_REPORT_CMD=$(failcmd)
hrun ask implementer "first"
export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# implementer report\nstatus: done\n' > $WORK/.harness/reports/implementer.md"
export FAKE_CLAUDE_RESUME_MISSING=1
hrun ask implementer "second" --keep
unset FAKE_CLAUDE_RESUME_MISSING
check "resume missing: fresh retry succeeds, rc 0" [ "$RC" -eq 0 ]
check "resume missing: first attempt did resume" logged "--resume sess-1"
check "resume missing: second attempt ran fresh" test "$(grep -c '^claude: ' "$FAKE_LOG")" = 3
check "resume missing: stderr line" grep -q 'resume of sess-1 failed, running fresh' <<<"$OUT"
check "resume missing: report relayed" grep -q "implementer report" <<<"$OUT"
check "resume missing: progress resume:false" jqt '.resume == false and .exit == 0' <<<"$(lastprog)"
check "resume missing: session no longer the dead one" jqt '.session != "sess-1" and .session != ""' <<<"$(lastprog)"

# 3c. error branches win over the denial branch (exit 3 with the --keep hint, not 2)
isetup; export FAKE_CLAUDE_MODE=maxturns FAKE_CLAUDE_DENY=1
hrun ask implementer "q"
check "denial + max_turns: rc 3" [ "$RC" -eq 3 ]
check "denial + max_turns: --keep hint" grep -q -- '--keep' <<<"$OUT"
isetup; export FAKE_CLAUDE_MODE=error FAKE_CLAUDE_DENY=1
hrun ask implementer "q"
check "denial + error result: rc 3" [ "$RC" -eq 3 ]

# 4. harness-view (design §7): verify blocks, Stop start/done, denials, failing-test tails
vw() { printf '%s\n' "$@" | NO_COLOR=1 PATH="$HERE/../bin:$PATH" /bin/bash "$HERE/../bin/harness-view" 2>&1; }
OUT=$(vw '{"type":"system","subtype":"hook_started","hook_event":"Stop","hook_name":"Stop"}' \
  '{"type":"system","subtype":"hook_response","hook_event":"Stop","hook_name":"Stop","exit_code":0,"stdout":"{\"decision\":\"block\",\"reason\":\"Verification failed at step test (attempt 1 of 3)\\nmore\"}"}' \
  '{"type":"system","subtype":"hook_response","hook_event":"Stop","hook_name":"Stop","exit_code":0,"stdout":""}' \
  '{"type":"system","subtype":"hook_response","hook_event":"PostToolUse","hook_name":"PostToolUse:Edit","exit_code":0,"stdout":"{\"decision\":\"block\",\"reason\":\"LINT: add END\"}"}' \
  '{"type":"system","subtype":"permission_denied","tool_name":"Bash","decision_reason":"safetyCheck","message":"m"}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"FAIL suite\nl2\nl3\nl4\nl5\nl6\nl7\nfinal line"}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"single"}]}}')
check "view: Stop hook start line" grep -q '⧗ verify (Stop hook)' <<<"$OUT"
check "view: Stop block reason (exit 0)" grep -q '⟲ Stop block: Verification failed at step test (attempt 1 of 3)' <<<"$OUT"
check "view: Stop block shows only the first reason line" not_grep "more" <(printf '%s' "$OUT")
check "view: Stop done line" grep -q '✓ verify done' <<<"$OUT"
check "view: PostToolUse block" grep -q '⟲ PostToolUse block: LINT: add END' <<<"$OUT"
check "view: permission_denied" grep -q '⛔ denied Bash: safetyCheck' <<<"$OUT"
check "view: failed result keeps the tail" grep -q '| final line' <<<"$OUT"
check "view: failed result drops the middle" not_grep "| l3" <(printf '%s' "$OUT")
check "view: failed result first line kept" grep -q '✗ FAIL suite' <<<"$OUT"
check "view: single-line failure unchanged" grep -qx '✗ single' <<<"$OUT"
OUT=$(vw 'not json' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":"not json"}' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":2,"stderr":"boom"}')
check "view: odd hook stdout still never fails" grep -q 'hook .* exit 2: boom' <<<"$OUT"

# 5. lifecycle: the session stays for --keep
isetup
hrun ask implementer "q"
check "lifecycle: the session kept for --keep" test -s .harness/asks/implementer.session

# 6. per-role headless cap: implementer 90 min, analyst 60, config headless_max_minutes wins
isetup
hrun ask implementer "q"
check "cap: implementer default 5400 s" grep -qx 'max_s=5400' .harness/asks/implementer.run
hrun ask analyst "q"
check "cap: analyst default 3600 s" grep -qx 'max_s=3600' .harness/asks/analyst.run
check "cap: no config.json was auto-created by the asks above (#257)" [ ! -e .harness/config.json ]
mkdir -p .harness; printf '{"headless_max_minutes": 7}\n' > .harness/config.json
hrun ask implementer "q"
check "cap: config headless_max_minutes wins for the implementer" grep -qx 'max_s=420' .harness/asks/implementer.run

# #257: a leading zero in the cap is decimal (08 aborted ask_headless after the launch: a worker with no progress row)
isetup; rm -f .harness/config.json
HARNESS_HL_MAX_S=08 hrun ask analyst "q"
check "cap: HARNESS_HL_MAX_S=08 is 8 s, the run ended (exit.json)" bash -c '[ -s .harness/asks/analyst.exit.json ] && grep -qx "max_s=8" .harness/asks/analyst.run' _
check "cap: HARNESS_HL_MAX_S=08 left no arithmetic error" bash -c '! grep -q "value too great" <<<"$1"' _ "$OUT"
mkdir -p .harness; printf '{"headless_max_minutes": "08"}\n' > .harness/config.json
hrun ask analyst "q"
check "cap: config headless_max_minutes \"08\" is 480 s, the run ended (exit.json)" bash -c '[ -s .harness/asks/analyst.exit.json ] && grep -qx "max_s=480" .harness/asks/analyst.run' _
# a cap with more than 12 digits falls back like a non-number (it wraps in $(( )))
HARNESS_HL_MAX_S=9999999999999 hrun ask analyst "q"
check "cap: 13-digit env cap falls through to the config (480 s)" grep -qx 'max_s=480' .harness/asks/analyst.run
HARNESS_HL_MAX_S=999999999999 hrun ask analyst "q"
check "cap: 12-digit env cap is used" grep -qx 'max_s=999999999999' .harness/asks/analyst.run
printf '{"headless_max_minutes": "9999999999999"}\n' > .harness/config.json
hrun ask analyst "q"
check "cap: 13-digit config cap falls back to the 3600 s default" grep -qx 'max_s=3600' .harness/asks/analyst.run

# the implementer runs under the harness git hooks (#435): per-process core.hooksPath, other roles get nothing
unset HARNESS_HL_MAX_S
HOOKS="$RUN_ROOT/git-hooks"
dumped() { grep -qxF -- "$1" "$WORK/env.dump"; }
nodump() { ! grep -q -- "$1" "$WORK/env.dump"; }
isetup
FAKE_ENV_DUMP="$WORK/env.dump" hrun ask implementer "q"
check "hooks env: implementer ask rc 0" [ "$RC" -eq 0 ]
check "hooks env: implementer GIT_CONFIG_COUNT=1" dumped "GIT_CONFIG_COUNT=1"
check "hooks env: implementer key" dumped "GIT_CONFIG_KEY_0=core.hooksPath"
check "hooks env: implementer value is the git-hooks beside harness-run" dumped "GIT_CONFIG_VALUE_0=$HOOKS"
check "hooks env: HARNESS_VERIFY_ROOT is the ask root" dumped "HARNESS_VERIFY_ROOT=$(pwd -P)"
for role in analyst reviewer; do
  isetup
  export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# $role report\nstatus: done\nVERDICT: PASS\n' > $WORK/.harness/reports/$role.md"
  FAKE_ENV_DUMP="$WORK/env.dump" hrun ask "$role" "q"
  check "hooks env: $role dump written" [ -s "$WORK/env.dump" ]
  check "hooks env: $role gets no git config entry" nodump "^GIT_CONFIG_"
  check "hooks env: $role gets no HARNESS_VERIFY_ROOT" nodump "^HARNESS_VERIFY_ROOT="
done
isetup
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=probe.keep GIT_CONFIG_VALUE_0=yes FAKE_ENV_DUMP="$WORK/env.dump" hrun ask implementer "q"
check "hooks env: an existing entry is kept" dumped "GIT_CONFIG_KEY_0=probe.keep"
check "hooks env: an existing entry keeps its value" dumped "GIT_CONFIG_VALUE_0=yes"
check "hooks env: ours is appended" dumped "GIT_CONFIG_KEY_1=core.hooksPath"
check "hooks env: ours is appended: value" dumped "GIT_CONFIG_VALUE_1=$HOOKS"
check "hooks env: count incremented" dumped "GIT_CONFIG_COUNT=2"
# an inherited harness entry (a nested run, or another checkout) is switched off, not stacked
isetup
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$HOOKS" FAKE_ENV_DUMP="$WORK/env.dump" hrun ask implementer "q"
check "hooks env: inherited harness entry switched off" dumped "GIT_CONFIG_KEY_0=harness.offHooksPath"
check "hooks env: ...and ours is the only live one" [ "$(grep -c '^GIT_CONFIG_KEY_[0-9]*=core.hooksPath$' "$WORK/env.dump")" = 1 ]

# harness-run refuses to start the implementer when the push check cannot be set up (#435). Every case
# runs a copy of this harness that is its own git checkout, so the damage never touches the real one.
hcopy() {  # hcopy [nogit|nocommit] -> HC
  HC=$(mktemp -d); WORKS="$WORKS $HC"; HC=$(cd "$HC" && pwd -P)
  cp -R "$HERE/../bin" "$HERE/../lib" "$HERE/../git-hooks" "$HC/"
  [ "${1:-}" != nogit ] || return 0
  git -C "$HC" init -q --template=
  [ "${1:-}" != nocommit ] || return 0
  git -C "$HC" add -f bin lib git-hooks
  git -C "$HC" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm h
}
crun() { EXTRA_PATH="$HC/bin" FAKE_ENV_DUMP="$WORK/env.dump" hrun ask "${1:-implementer}" "q"; }
started() {  # started LABEL
  check "$1: rc 0" [ "$RC" -eq 0 ]
  check "$1: the copy's hooks are in the env" dumped "GIT_CONFIG_VALUE_0=$HC/git-hooks"
}
refused() {  # refused LABEL REASON
  check "$1: rc 1" [ "$RC" -eq 1 ]
  check "$1: claude not started" not_logged "--agent"
  check "$1: one-line reason printed" grep -q "^harness-run: implementer not started: .*$2" <<<"$OUT"
}

isetup; hcopy; crun; started "start check: clean checkout"
isetup; hcopy; touch -t 200001010000 "$HC/git-hooks/_delegate" "$HC/git-hooks/pre-push"; crun
started "start check: touched but unchanged files"
isetup; hcopy; rm "$HC/git-hooks/pre-push"; crun
refused "start check: no pre-push" "git-hooks/pre-push is missing or not executable"
check "start check: exit.json rc 1" jqt '.rc == 1' .harness/asks/implementer.exit.json
check "start check: progress exit 1" jqt '.exit == 1' <<<"$(lastprog)"
hrun report implementer
check "start check: harness report repeats the reason" grep -q "implementer not started: .*pre-push is missing" <<<"$OUT"
isetup; hcopy; chmod -x "$HC/git-hooks/pre-push"; crun
refused "start check: pre-push not executable" "git-hooks/pre-push is missing or not executable"
isetup; hcopy; GIT_CONFIG_COUNT=abc crun
refused "start check: non-numeric GIT_CONFIG_COUNT" "GIT_CONFIG_COUNT is not a number"
isetup; hcopy; echo '# changed' >> "$HC/git-hooks/_delegate"; crun
refused "start check: modified tracked file" "differs from HEAD at git-hooks/_delegate "
isetup; hcopy; : > "$HC/git-hooks/pre-push.old"; crun
refused "start check: untracked file" "differs from HEAD at git-hooks/pre-push.old "
isetup; hcopy; mkdir -p "$HC/.git/info"; echo 'git-hooks/p4-changelist' >> "$HC/.git/info/exclude"
: > "$HC/git-hooks/p4-changelist"; crun
refused "start check: ignored untracked file" "differs from HEAD at git-hooks/p4-changelist "
isetup; hcopy; rm "$HC/git-hooks/pre-commit"; : > "$HC/git-hooks/extra"; crun
refused "start check: removed link and a new file" "differs from HEAD at git-hooks/pre-commit and 1 more "
# only git-hooks/ is compared: the installed checkout has ignored files elsewhere at all times (.harness/)
isetup; hcopy; mkdir -p "$HC/.git/info" "$HC/docs" "$HC/.harness"; echo '.harness/' >> "$HC/.git/info/exclude"
: > "$HC/docs/x"; : > "$HC/.harness/x"; echo '# changed' >> "$HC/lib/harness-headless.sh"; crun
started "start check: untracked, ignored and modified files outside git-hooks/"
# dotfiles directly in git-hooks/ are left out: git runs no hook named .*, and Finder writes .DS_Store
isetup; hcopy; : > "$HC/git-hooks/.DS_Store"; crun
started "start check: untracked .DS_Store"
isetup; hcopy; mkdir -p "$HC/.git/info"; echo '.DS_Store' >> "$HC/.git/info/exclude"; : > "$HC/git-hooks/.DS_Store"; crun
started "start check: ignored .DS_Store"
isetup; hcopy; : > "$HC/git-hooks/.DS_Store"; : > "$HC/git-hooks/extra"; crun
refused "start check: .DS_Store beside a new file" "differs from HEAD at git-hooks/extra ("
isetup; hcopy; mkdir "$HC/git-hooks/.d"; : > "$HC/git-hooks/.d/x"; crun
refused "start check: a file in a dot directory" "differs from HEAD at git-hooks/.d/x ("
isetup; hcopy nocommit; crun
refused "start check: HEAD cannot be compared" "cannot compare git-hooks/"
isetup; hcopy nogit; : > "$HC/git-hooks/extra"; crun
started "start check: not a git checkout, nothing to compare"
# (--no-lane: with GIT_DIR set, harness itself sees a repository in $WORK)
isetup; hcopy; git init -q "$WORK/other"
GIT_DIR="$WORK/other/.git" EXTRA_PATH="$HC/bin" FAKE_ENV_DUMP="$WORK/env.dump" hrun ask implementer --no-lane "q"
started "start check: an inherited GIT_DIR is not the one compared"
for role in analyst reviewer; do
  for damage in nopush dirty count; do
    isetup; hcopy
    export FAKE_REPORT_CMD="mkdir -p $WORK/.harness/reports && printf '# $role report\nstatus: done\nVERDICT: PASS\n' > $WORK/.harness/reports/$role.md"
    case $damage in
      nopush) rm "$HC/git-hooks/pre-push"; crun "$role" ;;
      dirty) : > "$HC/git-hooks/extra"; crun "$role" ;;
      count) GIT_CONFIG_COUNT=abc crun "$role" ;;
    esac
    check "start check: $role is not affected ($damage)" [ "$RC" -eq 0 ]
  done
done

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
