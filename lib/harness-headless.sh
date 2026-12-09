# harness-headless.sh — the headless runner glue (decisions 0007, 0011): hl_*, ask/report/close_headless.
# Sourced eagerly by bin/harness (see the loader there): definitions only, no side effects.
# Shared helpers (die, ...) stay in bin/harness and resolve at call time.

# --- headless runner (decision 0007) --------------------------------------------------------------
# `harness ask` writes the instruction to a file and starts `harness-run` (claude -p, stream-json)
# detached in the background. Completion = the run's .harness/asks/<role>.exit.json carrying this
# ask-id. A human follows a run in the harness-workers band or with `harness status`.

# env a background run must not inherit: the conductor's Claude identity (a denylist, not
# env -i: API keys, CLAUDE_CONFIG_DIR, proxies, PATH, HOME and TMPDIR pass through).
# CLAUDE_CODE_EFFORT_LEVEL would override harness-run's role default --effort (#440)
HL_ENV_STRIP="-u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_AGENT -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_CHILD_SESSION"
HL_ENV_STRIP="$HL_ENV_STRIP -u CLAUDE_CODE_SESSION_ATTENDED -u CLAUDE_CODE_MESSAGING_SOCKET -u CLAUDE_CODE_MESSAGING_TOKEN -u CLAUDE_PID -u CLAUDE_EFFORT -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_EFFORT_LEVEL"

# hl_alive <role> — a harness-run for the role is running (pid file, live harness-run process). The pid
# file must name the current ask (.current): a pid left by an earlier ask may be reused by another harness-run.
hl_alive() {
  local f="$ASK_DIR/$1.pid" id pid cur=""
  [ -f "$f" ] || return 1
  read -r id pid _ < "$f"
  read -r cur _ < "$ASK_DIR/$1.current" 2>/dev/null || true
  [ -z "$cur" ] || [ "${id:-}" = "$cur" ] || return 1
  digits_only "${pid:-}" && kill -0 "$pid" 2>/dev/null || return 1
  ps -p "$pid" -o command= 2>/dev/null | grep -q 'harness-run'
}
# hl_last_session <role> — session id of the role's latest *successful* headless run (progress
# line with result "success" and a session). A close event of the role is a boundary: when one came after the last such run, print "closed" instead (no session id looks like that).
hl_last_session() {
  [ -f "$JSONL" ] || return 1
  grep -v '"lane":' "$JSONL" 2>/dev/null | tail -n 200 \
    | jq -R -n -r --arg r "$1" '
        reduce (inputs | fromjson? | select(type == "object")) as $e ({sid: "", closed: false};
          if $e.event == "close" then (if $e.role == $r then {sid: "", closed: true} else . end)
          elif $e.agent == $r and $e.runner == "headless" and $e.result == "success" and (($e.session // "") != "") then {sid: $e.session, closed: false}
          else . end)
        | if .sid != "" then .sid elif .closed then "closed" else empty end' 2>/dev/null \
    | grep .
}
hl_pid() { awk 'NR == 1 { print $2 }' "$ASK_DIR/$1.pid" 2>/dev/null; }
# hl_done <role> <ask-id> — exit.json exists for that ask
hl_done() { grep -q "\"ask_id\":\"$2\"" "$ASK_DIR/$1.exit.json" 2>/dev/null; }

# hl_grace <role> <id> — wait up to ~3 s for exit.json (the runner may still be writing it); 0 when there
hl_grace() {
  local g=0
  while [ "$g" -lt 30 ] && ! hl_done "$1" "$2"; do sleep 0.1; g=$((g + 1)); done
  hl_done "$1" "$2"
}
hl_cur_id() { awk 'NR == 1 { print $1 }' "$ASK_DIR/$1.current" 2>/dev/null; }
hl_cur_start() { awk 'NR == 1 { print $2 }' "$ASK_DIR/$1.current" 2>/dev/null; }

# hl_progress_obj <role> <t0> — extra progress.jsonl fields of the role's last run, as one
# JSON object (keys session / ctx_after are consumed by the caller)
hl_progress_obj() {
  local role=$1 t0=${2:-} ej="$ASK_DIR/$1.exit.json" id resume=false
  id=$(hl_cur_id "$role")
  [ -z "$(sed -n 's/^resume=//p' "$ASK_DIR/$role.run" 2>/dev/null | head -n 1)" ] || resume=true
  if [ -f "$ej" ] && { [ -z "$id" ] || hl_done "$role" "$id"; }; then
    jq -c --argjson resume "$resume" --argjson t0 "$(num_or_null "$t0")" '
      {runner: "headless", ask_id: (.ask_id // null), cost_usd: (.cost_usd // null), turns: (.num_turns // null), result: (.result // null),
       denials: (.denials // null), stream_log: (.stream_log // null), resume: $resume,
       startup_s: (if (.t_init | type) == "number" and $t0 != null then (.t_init - $t0) else null end),
       plugins: (.plugins // null), session: (.session_id // ""), ctx_after: (.ctx // "")}' "$ej" 2>/dev/null && return 0
  fi
  jq -n -c --argjson resume "$resume" '{runner: "headless", resume: $resume, session: "", ctx_after: ""}'
}

# hl_status_line <role> status|progress — one line for `harness status` / progress.md. Keyed on the
# run state
hl_status_line() {
  local role=$1 mode=$2 st el ctx
  if hl_alive "$role"; then st=running
  elif [ -f "$ASK_DIR/$role.current" ]; then st=idle
  else
    if [ "$mode" = status ]; then printf '%-12s %s\n' "$role" "-"; else printf '%s -' "$role"; fi
    return 0
  fi
  ctx=$(jq -r '.ctx // empty' "$ASK_DIR/$role.exit.json" 2>/dev/null)
  el=""
  [ "$st" != running ] || el=$(( $(dash_now) - $(hl_cur_start "$role" || echo 0) ))
  if [ "$mode" = status ]; then
    if [ "$st" = running ]; then printf '%-12s %-8s hl %ss\n' "$role" "$st" "$el"
    else printf '%-12s %-8s hl ctx %s\n' "$role" "$st" "$(fmt_ctx "$ctx")"; fi
  else
    printf '%s %s ctx %s hl' "$role" "$st" "$(fmt_ctx "$ctx")"
  fi
}

# `next:` lines (#460): what the conductor does after an exit 2-6, printed with the state read here. They go
# last on stdout; the conductor prompt only says to follow them. HL_CDIR is the folder of a global -C.
# hl_quote <path> — as one shell word the conductor gate accepts: bare when plain, else single-quoted
hl_quote() {
  case "$1" in
    *[!A-Za-z0-9._/@%+,:=-]*) printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
    *) printf '%s' "$1" ;;
  esac
}
# hl_cmd — `harness`, with -C <folder> when this run had one
hl_cmd() {
  printf 'harness'
  [ -z "${HL_CDIR:-}" ] || printf ' -C %s' "$(hl_quote "$HL_CDIR")"
}
# hl_in — " in <folder>" for a line that carries no command
hl_in() { [ -z "${HL_CDIR:-}" ] || printf ' in %s' "$HL_CDIR"; }
next_line() { printf 'next: %s\n' "$*"; }
# hl_keep_ask <role> <instruction> — the follow-up ask; the implementer in a primary checkout needs --no-lane
hl_keep_ask() {
  local lane=""
  if [ "$1" = implementer ] && lane_in_primary; then lane=" --no-lane"; fi
  printf "%s ask %s%s --keep '%s'" "$(hl_cmd)" "$1" "$lane" "$2"
}
next_write_report() {
  next_line "ask it to write the report: $(hl_keep_ask "$1" 'Write the report for the task you just finished.')"
}
# next_no_report <role> — a run ended without a report. --keep reaches that run only when it recorded a session
next_no_report() {
  if [ -s "$ASK_DIR/$1.session" ]; then
    next_write_report "$1"
  else
    next_line "your call: $1's run$(hl_in) has no recorded session, so --keep would resume an earlier task or run fresh and cannot write this report; send the task again."
  fi
}
next_never_asked() {
  next_line "your call: no ask of $1 is open$(hl_in) (never asked, or closed); check the folder (-C), or send the task."
}
# next_unfinished <what happened> — the run was cut off, so a report alone may not be enough
next_unfinished() {
  next_line "your call: $1; if the task is unfinished, have it continue with --keep and then write the report."
}
# next_cut_off <role> <what happened> — cut off and no report: the unfinished-task call only when --keep reaches it
next_cut_off() {
  [ ! -s "$ASK_DIR/$1.session" ] || next_unfinished "$2"
  next_no_report "$1"
}
# next_verifying <role> — the implementer's Stop hook has hidden the report as <report>.pending
next_verifying() {
  local p="$REPORT_DIR/$1.md.pending"
  [ "$1" = implementer ] && [ -f "$p" ] || return 0
  [ -z "${HL_CDIR:-}" ] || p="$HL_CDIR/$p"
  next_line "its Stop hook is verifying: leave $p alone, wait for the run to end, then collect with $(hl_cmd) report $1."
  next_line "your call: a killed Stop hook leaves that file too and looks the same until the run ends; report then exits 5 INTERRUPTED."
}
# next_running <role> — exit 4: how to collect; never resend
next_running() {
  next_line "do not resend. $(hl_cmd) wait $1 (Bash run_in_background, timeout 7200000), then $(hl_cmd) report $1; if that exits 3, ask it to write the report."
  next_line "your call: a worker at the subscription usage limit sits waiting for the reset and looks the same: tell the user and wait, or they switch the worker's model."
  next_verifying "$1"
}

# hl_collect <role> — a finished run (exit.json present): print the report or explain, exit.
# First match wins (spec §3). Never returns.
hl_collect() {
  local role=$1 ej="$ASK_DIR/$1.exit.json" report="$REPORT_DIR/$1.md" cur="$ASK_DIR/$1.current"
  local rc res iserr killed sid tinit perm ejc denied plugins dropped perrs
  ejc=$(cat "$ej" 2>/dev/null)   # one read
  rc=$(jq -r '.rc // empty' <<<"$ejc" 2>/dev/null); res=$(jq -r '.result // empty' <<<"$ejc" 2>/dev/null)
  iserr=$(jq -r '.is_error // false' <<<"$ejc" 2>/dev/null); killed=$(jq -r '.killed // empty' <<<"$ejc" 2>/dev/null)
  sid=$(jq -r '(.session_id // "") | .[0:8]' <<<"$ejc" 2>/dev/null); tinit=$(jq -r '.t_init // empty' <<<"$ejc" 2>/dev/null)
  perm=$(jq -r '.perm // empty' <<<"$ejc" 2>/dev/null)
  if [ -n "$perm" ] && [ "$perm" != auto ]; then
    echo "harness: warning: $role was launched with permission mode auto but ran in '$perm'; tools may have been denied (see harness report <role>)" >&2
  fi
  # plugins and the Stop hook (#539): lines on stderr only; a jq error here prints nothing and changes nothing
  plugins=$(jq -c '.plugins | arrays' <<<"$ejc" 2>/dev/null)
  if [ -n "$plugins" ]; then
    # compared with this role's last row here: this run's row is written later; "lane" rows are mirrored from work folders
    dropped=$(jq -R -n -r --arg r "$role" --argjson now "$plugins" '
      [inputs | fromjson? | objects | select(.agent == $r and (has("lane") | not) and (.plugins | type) == "array")]
      | (last | .plugins // []) - $now | join(", ")' "$JSONL" 2>/dev/null)
    [ -z "$dropped" ] || echo "harness: note: $role ran without plugin(s) present in its last run: $dropped" >&2
  fi
  perrs=$(jq -r '(.plugin_errors // []) | select(length > 0)
    | "\(length) plugin load error(s): " + (map("\(.plugin) (\(.type)): \(.message)") | join("; "))' <<<"$ejc" 2>/dev/null)
  [ -z "$perrs" ] || echo "harness: warning: $role ran with $perrs" >&2
  if jq -e '.result == "success" and .stop_hook == false' <<<"$ejc" >/dev/null 2>&1; then
    echo "harness: warning: $role's run ended without its Stop hook; hooks did not run, so the report gate and implementer verify were skipped (bare mode?)" >&2
  fi
  denied=$(jq -r '(.denied // [])[] | "  - \(.tool):\(if .input == "" then "" else " " + .input end)\(if (.reason // "") != "" then " (" + .reason + ")" else "" end)"' <<<"$ejc" 2>/dev/null)
  restore_interrupted "$role" "$report"
  if [ -f "$report" ] && { [ ! -f "$cur" ] || [ ! "$report" -ot "$cur" ]; }; then
    [ -z "$denied" ] || printf 'harness: note: %s denied tool call(s):\n%s\n' "$(grep -c . <<<"$denied")" "$denied" >&2
    if { [ -n "$rc" ] && [ "$rc" != 0 ]; } || [ "$iserr" = true ]; then
      echo "harness: note: $role's run ended with ${res:-no result} (rc ${rc:-?}) but wrote a report" >&2
    fi
    finish_report "$role" "$report"
  fi
  if [ "$res" = error_max_turns ]; then
    echo "harness: $role stopped at the max-turns limit without a report"
    hl_view_tail "$role" 30
    next_cut_off "$role" "the run stopped at the max-turns limit"
    exit 3
  fi
  if [ -n "$killed" ]; then
    local resume=""
    [ ! -s "$ASK_DIR/$role.session" ] || resume="; --keep resumes session ${sid:-?}"
    echo "harness: $role's run was killed ($killed)$resume"
    if [ "$killed" = watchdog ]; then
      next_cut_off "$role" "the run hit its time cap"
    else
      next_line "your call: if you closed this run yourself (close --force), there is nothing to ask: --keep after a close runs fresh."
      next_no_report "$role"
    fi
    exit 3
  fi
  if [ "$rc" = 127 ] || [ -z "$tinit" ]; then
    echo "harness: $role's claude did not start (rc ${rc:-?}):" >&2
    tail -n 20 "$ASK_DIR/$role.err" >&2 2>/dev/null
    exit 1
  fi
  if [ "$iserr" = true ] || [ -n "$res" -a "$res" != success ] || { [ -n "$rc" ] && [ "$rc" != 0 ]; }; then
    echo "harness: $role's worker ended with ${res:-error} (rc ${rc:-?}) and wrote no report"
    tail -n 20 "$ASK_DIR/$role.err" 2>/dev/null
    hl_view_tail "$role" 30
    next_cut_off "$role" "the run ended with an error"
    exit 3
  fi
  # permissions blocked the worker and it wrote nothing: there is no answer to relay (exit 2), only when the run ended without errors
  if [ -n "$denied" ] && [ -z "$killed" ] && [ -n "$tinit" ]; then
    printf 'harness: %s was denied %s tool call(s) and wrote no report; nothing to answer. Re-ask with a changed brief:\n%s\n' \
      "$role" "$(grep -c . <<<"$denied")" "$denied"
    hl_view_tail "$role" 30
    next_line "your call: re-ask $role$(hl_in) with a changed brief as the denial message above says, or ask the user to adjust the permissions."
    exit 2
  fi
  echo "harness: $role finished without a report at $report"
  hl_view_tail "$role" 30
  next_no_report "$role"
  exit 3
}
# hl_view_tail <role> <n> — the last n lines the run showed: the rendered stream
hl_view_tail() {
  local role=$1 n=${2:-30} raw
  raw=$(jq -r '.stream_log // empty' "$ASK_DIR/$role.exit.json" 2>/dev/null)
  [ -n "$raw" ] || raw=$(awk 'NR == 1 { print $2 }' "$ASK_DIR/$role.stream" 2>/dev/null)
  if [ -n "$raw" ] && [ -f "$raw" ]; then harness-view < "$raw" 2>/dev/null | tail -n "$n"; fi
  return 0
}

# hl_spawn_bg <role> <id> <root> — start harness-run detached from this process tree: a double fork
# (the subshell exits at once, so the run is reparented to init and ask_finish's kill_tree never
# reaches it) in a new session (no controlling tty, and a pgid kill of the caller's call misses it).
# There is no setsid binary on macOS: perl does it. HARNESS_HL_NO_PERL=1 forces the fallback (tests).
# Under this spawn harness-run's INT/HUP traps are inert (an async start ignores INT, nohup ignores
# HUP); only TERM reaches it, which is what hl_kill sends. Intended.
hl_spawn_bg() {
  local role=$1 id=$2 root=$3 log
  case "$ASK_DIR" in /*) log=$ASK_DIR ;; *) log=$root/$ASK_DIR ;; esac
  log=$log/$role.runner.log
  if [ "${HARNESS_HL_NO_PERL:-}" != 1 ] && command -v perl >/dev/null 2>&1; then
    ( cd "$root" && exec env $HL_ENV_STRIP HARNESS_ROLE=worker CLAUDE_CODE_AUTO_COMPACT_WINDOW=160000 \
        nohup perl -MPOSIX -e 'POSIX::setsid() or die "setsid: $!"; exec @ARGV or die "exec: $!"' \
        harness-run "$role" "$id" "$root" </dev/null >>"$log" 2>&1 & )
  else
    # no perl: its own process group through job control (the session stays shared)
    ( cd "$root" || exit 1; set -m
      env $HL_ENV_STRIP HARNESS_ROLE=worker CLAUDE_CODE_AUTO_COMPACT_WINDOW=160000 \
        nohup harness-run "$role" "$id" "$root" </dev/null >>"$log" 2>&1 & )
  fi
}

# hl_launch <role> <id> <resume> <max_s> <ctxb> <start_s> <poll> — write the run file, start
# harness-run detached in the background and wait for its pid file; exits 1 when it never starts.
hl_launch() {
  local role=$1 id=$2 resume=$3 max_s=$4 ctxb=$5 start_s=$6 poll=$7 a="$ASK_DIR/$1" s0 root
  root=$(pwd -P)
  rm -f "$a.exit.json" "$a.pid"
  printf 'resume=%s\nmax_s=%s\nctx_before=%s\n' "$resume" "$max_s" "$ctxb" > "$a.run"
  hl_spawn_bg "$role" "$id" "$root"
  # the run announces itself with its pid file
  s0=$(date +%s)
  until grep -q "^$id " "$a.pid" 2>/dev/null || hl_done "$role" "$id"; do
    if [ $(( $(date +%s) - s0 )) -ge "$start_s" ]; then
      echo "harness: $role's background run did not start in $start_s s; runner log:" >&2
      tail -n 20 "$a.runner.log" >&2 2>/dev/null
      exit 1
    fi
    sleep "$poll"
  done
}
# hl_resume_missing <role> — the finished run was a --resume that produced no init event because
# claude could not find the conversation (real claude: result-only stream, error_during_execution)
hl_resume_missing() {
  local role=$1 a="$ASK_DIR/$1" raw
  [ -n "$(sed -n 's/^resume=//p' "$a.run" 2>/dev/null | head -n 1)" ] || return 1
  [ -z "$(jq -r '.t_init // empty' "$a.exit.json" 2>/dev/null)" ] || return 1
  raw=$(jq -r '.stream_log // empty' "$a.exit.json" 2>/dev/null)
  grep -qi 'no conversation found' "$a.err" 2>/dev/null && return 0
  [ -z "$raw" ] || grep -qi 'no conversation found' "$raw" 2>/dev/null
}

# hl_max_s <role> — the role's headless run cap in seconds: env, then config headless_max_minutes, then the default
hl_max_s() {
  local m=${HARNESS_HL_MAX_S:-}
  digits_cap "$m" && { echo $((10#$m)); return 0; }
  m=$(jq -r '.headless_max_minutes // empty' "$CONFIG_FILE" 2>/dev/null)
  digits_cap "$m" && { echo $((10#$m * 60)); return 0; }
  if [ "$1" = implementer ]; then echo "$HARNESS_HL_MAX_S_IMPLEMENTER_DEFAULT"; else echo "$HARNESS_HL_MAX_S_DEFAULT"; fi
}

# hl_clock_gap <prev-epoch> <now-epoch> <poll-s> — print the seconds to add to a deadline when the
# wall clock jumped between two polls (laptop sleep): a gap above 5x the poll interval + 5 s counts as a
# suspend; 0 otherwise. Pure arithmetic, so tests inject the timestamps.
hl_clock_gap() {
  awk -v p="$1" -v n="$2" -v i="${3:-2}" 'BEGIN { g = n - p; if (g > 5 * i + 5) printf "%d\n", g; else print 0 }'
}
# hl_deadline_bump <prev> <now> <poll> <deadline> [<cap-s> <deadline0>] — print the (possibly extended) deadline;
# one stderr line when it moved. With a cap, one bump is at most <cap-s> and all bumps together at most
# 2x<cap-s> over <deadline0> (the deadline before any bump), so a bogus clock jump cannot keep an ask alive forever.
hl_deadline_bump() {
  local g=0 cap=${5:-} d0=${6:-$4} room
  g=$(hl_clock_gap "$1" "$2" "$3")
  case "$cap" in ''|*[!0-9]*) cap=0 ;; esac
  if [ "$g" -gt 0 ] && [ "$cap" -gt 0 ]; then
    [ "$g" -le "$cap" ] || g=$cap
    room=$((2 * cap - ($4 - d0)))
    [ "$room" -gt 0 ] || room=0
    [ "$g" -le "$room" ] || g=$room
  fi
  if [ "$g" -gt 0 ]; then
    echo "harness: clock jumped ${g}s (sleep?); deadline extended" >&2
    echo $(($4 + g))
  else
    echo "$4"
  fi
}

# ask_headless <role> <text> <timeout-ms> <keep> — the whole headless ask; always exits
ask_headless() {
  local role=$1 text=$2 timeout=$3 keep=$4 id start retried resume="" sid max_s budget ctxb="" report="$REPORT_DIR/$1.md"
  local a="$ASK_DIR/$role" now prev deadline dl0 poll=${HARNESS_POLL_SEC:-2} start_s=${HARNESS_HL_START_S:-15}
  mkdir -p "$ASK_DIR" "$REPORT_DIR" "$LOG_DIR"
  if hl_alive "$role"; then
    echo "harness: $role is still running (pid $(hl_pid "$role")); nothing sent. Collect with: $(hl_cmd) wait $role, then $(hl_cmd) report $role; stop: $(hl_cmd) close $role --force" >&2
    next_line "$role is still running (pid $(hl_pid "$role"))$(hl_in): nothing was sent; do not resend while it runs. your call: send this instruction after that run if it still applies."
    next_running "$role"
    exit 4
  fi
  rm -f "$a.run"
  if [ "$keep" = 1 ]; then
    sid=$(sed -n 1p "$a.session" 2>/dev/null)
    if [ -n "$sid" ]; then
      resume=$sid
      ctxb=$(jq -r '.ctx // empty' "$a.exit.json" 2>/dev/null)
    elif sid=$(hl_last_session "$role") && [ "$sid" = closed ]; then
      echo "harness: note: $role was closed after its last successful run; no session to resume — running fresh"
    elif [ -n "$sid" ]; then
      # the previous run died before it reported a session: fall back to the last successful one
      resume=$sid
      echo "harness: note: the previous run recorded no session; resuming the last successful one from progress.jsonl (${sid:0:8})"
    else
      echo "harness: note: no previous session for $role — running fresh"
    fi
  fi
  # a session file left by an earlier run must never be mistaken for this run's
  rm -f "$a.session"
  rm -f "$report"
  id="$(date +%s)-$$-$RANDOM"; start=$(date +%s)
  # .prompt before .current: status reads the brief through .prompt, so with the other order the new ask
  # would briefly show the previous ask's steps and title (#319)
  # the worker's time budget: the run's cap, or a shorter --timeout, in minutes rounded up
  max_s=$(hl_max_s "$role"); budget=$max_s
  [ "${ASK_TIMEOUT_SET:-0}" != 1 ] || [ $(((timeout + 999) / 1000)) -ge "$max_s" ] || budget=$(((timeout + 999) / 1000))
  printf '%s\nTime budget: %s min\n' "$text" $(((budget + 59) / 60)) > "$a.prompt"
  printf '%s %s\n' "$id" "$start" > "$a.current"
  rm -f "$a.exit.json" "$a.pid"
  if [ "$role" = implementer ]; then verify_tool baseline implementer 2>/dev/null || rm -f .harness/verify/implementer.json; fi
  hl_launch "$role" "$id" "$resume" "$max_s" "$ctxb" "$start_s" "$poll"
  deadline=$((start + (timeout + 999) / 1000))
  # no --timeout: wait for the run to end (its cap plus a margin for the watchdog kill and exit.json), so a
  # background `harness ask` returns exactly when the run does and the conductor's task notification fires
  [ "${ASK_TIMEOUT_SET:-0}" = 1 ] || deadline=$((start + max_s + 30))
  prev=$(date +%s); dl0=$deadline
  retried=0
  while :; do
    if hl_done "$role" "$id"; then
      if [ "$retried" = 0 ] && hl_resume_missing "$role"; then
        # the session is gone: one fresh run in the same ask; the dead sid must not stay the resume target
        retried=1
        echo "harness: resume of ${resume:0:8} failed, running fresh" >&2
        resume=""; ctxb=""
        hl_launch "$role" "$id" "" "$max_s" "" "$start_s" "$poll"
        continue
      fi
      hl_collect "$role"
    fi
    if ! hl_alive "$role"; then
      # the runner may still be writing exit.json (jq, mv) as its pid disappears: give it ~3 s
      if hl_grace "$role" "$id"; then continue; fi
      sid=$(sed -n 1p "$a.session" 2>/dev/null | cut -c1-8)
      if [ -n "$sid" ]; then
        echo "harness: $role's run is gone without a result (killed?); --keep resumes session $sid"
      else
        echo "harness: $role's run is gone without a result (killed?); it recorded no session (--keep resumes the last successful one, if any)"
      fi
      next_cut_off "$role" "the run is gone without a result"
      exit 3
    fi
    now=$(date +%s)
    deadline=$(hl_deadline_bump "$prev" "$now" "$poll" "$deadline" "$max_s" "$dl0"); prev=$now
    if [ "$now" -ge "$deadline" ]; then
      if [ "$role" = implementer ] && [ -f "$report.pending" ]; then
        # the Stop hook has hidden the report while it verifies; the run is never killed at the deadline
        echo "harness: $role is still verifying (Stop hook running, $(cat .harness/verify/implementer.attempts 2>/dev/null || echo 0) failed attempt(s) so far, $((now - start))s); collect: $(hl_cmd) wait $role, then $(hl_cmd) report $role; stop: $(hl_cmd) close $role --force" >&2
        next_line "$role is still running (pid $(hl_pid "$role"))$(hl_in): the ask outlived --timeout."
        next_running "$role"
        exit 4
      fi
      echo "harness: $role is still running (pid $(hl_pid "$role"), $((now - start))s); collect: $(hl_cmd) wait $role, then $(hl_cmd) report $role; stop: $(hl_cmd) close $role --force" >&2
      next_line "$role is still running (pid $(hl_pid "$role"))$(hl_in): the ask outlived --timeout."
      next_running "$role"
      exit 4
    fi
    sleep "$poll"
  done
}

# report_headless <role> — `harness report` for a headless role; always exits
report_headless() {
  local role=$1 report="$REPORT_DIR/$1.md"
  if hl_alive "$role"; then
    echo "harness: still running ($(( $(date +%s) - $(hl_cur_start "$role" || echo 0) ))s); harness wait $role blocks until done" >&2
    next_line "$role is still running (pid $(hl_pid "$role"))$(hl_in)."
    next_running "$role"
    exit 4
  fi
  if [ ! -f "$ASK_DIR/$role.exit.json" ]; then
    echo "harness: no finished run for $role" >&2
    if [ -f "$ASK_DIR/$role.current" ]; then next_cut_off "$role" "the run is gone without a result"; else next_never_asked "$role"; fi
    exit 3
  fi
  hl_collect "$role"
}

# hl_kill <role> — stop the role's run: TERM the runner (it kills its tree and writes
# exit.json killed:signal), wait up to 5 s, then kill the tree
hl_kill() {
  local role=$1 pid i=0 id
  pid=$(hl_pid "$role"); id=$(awk 'NR == 1 { print $1 }' "$ASK_DIR/$role.pid" 2>/dev/null)
  digits_only "$pid" || return 0
  kill -TERM "$pid" 2>/dev/null
  while [ "$i" -lt 50 ]; do
    hl_alive "$role" || return 0
    sleep 0.1; i=$((i + 1))
  done
  kill_tree "$pid"; kill -KILL "$pid" 2>/dev/null
  return 0
}

# hl_finish_close <role> <reason> — drop the conversation (--keep must not resume a session across
# a close), log
hl_finish_close() {
  local a="$ASK_DIR/$1"
  # .current ends the run slot: status shows "-" again (exit.json stays for the post-mortem)
  rm -f "$a.session" "$a.current"
  log_close "$1" "$2" headless
  echo "closed $1"
}

# close_headless <role> <force> — close the role's run slot: kill a live run (--force)
close_headless() {
  local role=$1 force=$2 reason=manual
  if ! hl_alive "$role" && [ ! -f "$ASK_DIR/$role.current" ]; then
    die "$role is not running"
  fi
  if hl_alive "$role"; then
    if [ "$force" != 1 ]; then
      echo "harness: $role has a run in progress (pid $(hl_pid "$role")); not closing (use --force to kill it)" >&2
      return 4
    fi
    hl_kill "$role"
    reason=force_kill
  fi
  hl_finish_close "$role" "$reason"
}

# hl_target <cmd> <target> — validate the role for wait: sets ASK_AGENT; dies for an unknown one
hl_target() {
  case " $AGENTS " in
    *" $2 "*) ASK_AGENT=$2 ;;
    *) die "$1: unknown agent '$2' (expected one of: $AGENTS)" ;;
  esac
}
# hl_starting <role> <id> — the run was just launched and has not written its pid file yet
hl_starting() {
  local a="$ASK_DIR/$1" st
  grep -q "^$2 " "$a.pid" 2>/dev/null && return 1
  st=$(awk -v i="$2" 'NR == 1 && $1 == i { print $2 }' "$a.current" 2>/dev/null)
  digits_only "${st:-}" && [ $(( $(date +%s) - st )) -lt "${HARNESS_HL_START_S:-15}" ]
}

# cmd_wait <role> [--timeout ms] — block until the target's run ends; never collects.
# 0 done (exit.json carries the ask), 3 no ask / run gone without a result, 4 timeout.
cmd_wait() {
  local t=${1:-} timeout="" role id a start deadline dl0 max_s prev now poll=${HARNESS_POLL_SEC:-2}
  [ -n "$t" ] || usage
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --timeout) case "${2:-}" in
                   ''|*[!0-9]*) die "--timeout needs a number of milliseconds above zero" ;;
                   *[!0]*) digits_cap "$2" || die "--timeout needs a number of milliseconds above zero (at most 12 digits)"
                           timeout=$((10#$2)); shift 2 ;;   # 10#: 08 is 8, not an octal error
                   *) die "--timeout needs a number of milliseconds above zero" ;;   # 0, 00
                 esac ;;
      *) usage ;;
    esac
  done
  hl_target wait "$t"
  role=$ASK_AGENT; a="$ASK_DIR/$role"
  id=$(hl_cur_id "$role")
  [ -n "$id" ] || { echo "harness: no ask for $role" >&2; next_never_asked "$role"; exit 3; }
  [ -n "$timeout" ] || timeout=$(( $(hl_max_s "$role") * 1000 ))
  start=$(date +%s); deadline=$((start + (timeout + 999) / 1000)); prev=$start; dl0=$deadline; max_s=$(hl_max_s "$role")
  while :; do
    if hl_done "$role" "$id"; then echo "done; collect: harness report $role"; exit 0; fi
    if ! hl_alive "$role" && ! hl_starting "$role" "$id"; then
      # the runner may still be writing exit.json as its pid disappears: the same ~3 s grace as ask
      if hl_grace "$role" "$id"; then continue; fi
      echo "harness: $role's run is gone without a result (killed?); harness report $role explains" >&2
      next_line "$(hl_cmd) report $role says why the run is gone; follow its next: line."
      exit 3
    fi
    now=$(date +%s)
    deadline=$(hl_deadline_bump "$prev" "$now" "$poll" "$deadline" "$max_s" "$dl0"); prev=$now
    if [ "$now" -ge "$deadline" ]; then
      echo "harness: $role is still running ($((now - start))s waited); $(hl_cmd) wait $role again, or $(hl_cmd) close $role --force" >&2
      next_line "$role is still running (pid $(hl_pid "$role"))$(hl_in)."
      next_running "$role"
      exit 4
    fi
    sleep "$poll"
  done
}

# hl_stream_of <role> — the raw stream of the role's current/last run (empty when unknown): .stream when its
# id is the current ask, else exit.json's stream_log; a rotated stream is <raw>.gz
hl_stream_of() {
  local a="$ASK_DIR/$1" raw cur
  cur=$(hl_cur_id "$1")
  raw=$(awk -v i="$cur" 'NR == 1 && $1 == i { print $2 }' "$a.stream" 2>/dev/null)
  [ -n "$raw" ] || raw=$(jq -r '.stream_log // empty' "$a.exit.json" 2>/dev/null)
  [ -n "$raw" ] || raw=$(awk 'NR == 1 { print $2 }' "$a.stream" 2>/dev/null)
  printf '%s' "$raw"
}

hl_stream_id() { awk 'NR == 1 { print $1 }' "$ASK_DIR/$1.stream" 2>/dev/null; }
