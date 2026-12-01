# harness-dash.sh — status JSON and step fields: `harness status --json`, `--recent` and record_progress.
# Sourced eagerly by bin/harness: definitions only, no side effects. Reads .harness/asks/<role>.*, the
# stream and verify/<role>.*. HARNESS_DASH_NOW pins the clock (tests). bash 3.2 + jq.

# dash_now — epoch seconds; HARNESS_DASH_NOW pins the clock (tests)
dash_now() { if [ -n "${HARNESS_DASH_NOW:-}" ]; then printf '%s' "$HARNESS_DASH_NOW"; else date +%s; fi; }

# dash_brief_file <prompt> — the first existing .md under a .harness/ directory that the prompt names
# (absolute or relative, e.g. "Read /abs/.harness/task-67.md"); nothing when none
dash_brief_file() {
  local tok
  for tok in $(grep -oE '[^[:space:]`"'"'"'()]*\.harness/[^[:space:]`"'"'"'()]*\.md' "$1" 2>/dev/null); do
    case "$tok" in */../*|*/..|../*) continue ;; esac
    case "$tok" in .harness/*|*/.harness/*) ;; *) continue ;; esac
    if [ -f "$tok" ]; then printf '%s\n' "$tok"; return 0; fi
  done
  return 1
}

# dash_brief <role> — title line, then "T<TAB>title-ko" (a `Title-ko:` line above the first `## `), then
# "S<TAB>step" / "H<TAB>heading" lines, then "K<TAB>n<TAB>ko" for each step that ends in `[ko: ...]` (the
# suffix is cut from the S line). The brief is the task
# file only when the ask's prompt names one under .harness/; otherwise the prompt text itself (first line, no steps).
dash_brief() {
  local role=$1 p="$ASK_DIR/$1.prompt" f
  if f=$(dash_brief_file "$p"); then
    awk '
      BEGIN { t = ""; sec = 0; tk = ""; top = 1 }
      { sub(/\r$/, "") }   # CRLF brief: every rule below sees the line without its CR
      top && tk == "" && /^Title-ko:/ { tk = $0; sub(/^Title-ko:[ \t]*/, "", tk); sub(/[ \t\r]+$/, "", tk); gsub(/\t/, " ", tk) }
      /^# / && t == "" { t = substr($0, 3); next }
      /^## / { top = 0; h[++nh] = substr($0, 4); sec = ($0 ~ /^## Steps[ \t]*$/); next }
      sec && /^[0-9]+[.)] / {
        s = $0; sub(/^[0-9]+[.)] +/, "", s); ++k
        if (match(s, /[ \t]*\[ko:[^]]*\][ \t]*$/)) {
          ko = substr(s, RSTART, RLENGTH); s = substr(s, 1, RSTART - 1)
          sub(/^[ \t]*\[ko:[ \t]*/, "", ko); sub(/[ \t]*\][ \t]*$/, "", ko); gsub(/\t/, " ", ko)
          if (ko != "") kos[k] = ko
        }
        st[++ns] = k ". " s
      }
      END {
        print (t == "" ? "(untitled brief)" : t)
        if (tk != "") print "T\t" tk
        if (ns > 0) { for (i = 1; i <= ns; i++) print "S\t" st[i] }
        else { for (i = 1; i <= nh; i++) print "H\t" h[i] }
        for (i = 1; i <= ns; i++) if (i in kos) print "K\t" i "\t" kos[i]
      }' "$f"
  else
    awk 'NR == 1 { print; exit }' "$p" 2>/dev/null
  fi
}

# dash_facts <raw> — one JSON object of what the stream says (model, turns, ctx, now, verify, markers).
# markers: the n of every `STEP <n>` line of an assistant text block, in order (workers write one when they
# start a step of the brief); status --json maps the last valid one to step. Texts that are only markers
# are dropped from now, marker lines are cut from the rest.
dash_facts() {
  local raw=$1
  { if [ -f "$raw" ]; then cat "$raw"; elif [ -f "$raw.gz" ]; then gzip -dc "$raw.gz"; fi; } 2>/dev/null | jq -R -n -c '
    def first_line: tostring | split("\n")[0];
    [inputs | fromjson? | select(type == "object")] as $e
    | ([$e[] | select(.type == "system" and .subtype == "init")] | first) as $i
    | [$e[] | select(.type == "assistant")] as $a
    | ([$a[] | .message.usage?] | map(select(. != null)) | last) as $u
    | [$a[] | select(.parent_tool_use_id == null) | (.message.content // [])[] | select(.type == "text") | (.text // "" | tostring) | scan("(?m)^STEP ([0-9]+)[ \t]*$") | .[0] | tonumber] as $mk
    | [$a[] | (.message.content // [])[]
       | if .type == "text" then .text = ((.text // "" | tostring) | split("\n") | map(select(test("^STEP [0-9]+[ \t]*$") | not)) | join("\n")) else . end
       | select((.type == "text" and (.text | test("\\S"))) or .type == "tool_use")] as $it
    | ($it | last) as $n | ($it | if length > 1 then .[-2] else null end) as $p
    | ([$e[] | select(.type == "system" and .hook_event == "Stop" and (.subtype == "hook_started" or .subtype == "hook_response"))] | last) as $h
    | {model: ($i.model // "?"),
       markers: $mk,
       turns: ([$a | to_entries[] | (.value.message.id // "n\(.key)")] | unique | length),
       ctx: (if $u then (($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0) + ($u.cache_creation_input_tokens // 0)) else 0 end),
       now: (if $n == null then {sum: "", detail: ""}
             elif $n.type == "text" then {sum: "", detail: $n.text}
             else ($n.input // {}) as $in
               | ($in | (.command // .file_path // .pattern // .url // .path // "") | tostring) as $known
               | (if $known != "" then $known elif ($in | type) == "object" and ($in | length) > 0 then ($in | tojson) else "" end) as $arg
               | "\($n.name // "?") \($arg | first_line)" as $fb
               | {sum: (if ((($in.description // "") | tostring) | test("\\S")) then ($in.description | first_line)
                        elif ($p != null and $p.type == "text") then ($p.text | split("\n") | map(select(test("\\S"))) | .[0] // "")
                        else $fb end)} as $o
               | $o + {detail: (if $o.sum == $fb and (($n.name // "") | IN("Read", "Edit", "Write")) then "" else $arg end)} end),
       verify: (if $h == null then "none"
                elif $h.subtype == "hook_started" then "running"
                elif ([($h.stdout // "") | fromjson? | select(type == "object" and .decision == "block" and ((.reason // "") | test("\\.harness/reports/")))] | length > 0) then "report"
                elif (($h.exit_code // 0) != 0) or ([($h.stdout // "") | fromjson? | select(type == "object" and .decision == "block")] | length > 0) then "fail"
                else "pass" end)}'
}

# --- `harness status --json [--all]` (#305): machine-readable worker state, version 1 (docs/reference.md) ---
# Pure read of <folder>/.harness/ (cwd = the folder): writes, creates and locks nothing.

# jq def stepfields($bl; $f): title_ko, steps and step from the dash_brief lines ($bl, split on newline) and the
# dash_facts object ($f); one definition for status --json (st_worker_json) and for the row written at finish
DASH_JQ_STEPS='def stepfields($bl; $f):
  ([$bl[1:][] | select(startswith("K\t")) | .[2:] | capture("^(?<n>[0-9]+)\t(?<k>.*)$")? | {key: .n, value: .k}] | from_entries) as $ko
  | {title_ko: ([$bl[1:][] | select(startswith("T\t")) | .[2:] | select(. != "")] | first // null),
     steps: [$bl[1:][] | select(startswith("S\t")) | .[2:] | capture("^(?<n>[0-9]+)[.] (?<t>.*)$")? | {n: (.n | tonumber), text: .t, ko: ($ko[.n] // null)}],
     step: ([($f.markers // [])[] | select(type == "number" and . >= 1 and . <= ($bl[1:] | map(select(startswith("S\t"))) | length))] | last)};
'

# dash_step_fields <role> — {"title_ko","steps","step"} of the role's current run, as record_progress stores it at
# finish (the stream counts only when .stream names this ask, as in st_worker_json); a null-filled object on any failure
dash_step_fields() {
  local role=$1 a="$ASK_DIR/$1" id raw facts="" brief out
  read -r id _ < "$a.current" 2>/dev/null
  raw=$(hl_stream_of "$role")
  [ "$(hl_stream_id "$role")" = "${id:-}" ] || raw=""
  if [ -n "$raw" ] && { [ -f "$raw" ] || [ -f "$raw.gz" ]; }; then facts=$(dash_facts "$raw"); fi
  brief=$(dash_brief "$role" 2>/dev/null)
  out=$(jq -n -c --arg facts "$facts" --arg brief "$brief" "$DASH_JQ_STEPS"'
    ($facts | (try fromjson catch {}) | if type == "object" then . else {} end) as $f
    | stepfields($brief | split("\n"); $f)' 2>/dev/null) && [ -n "$out" ] || out='{"title_ko":null,"steps":[],"step":null}'
  printf '%s' "$out"
}

# st_starting <role> <id> <start> <now> — hl_starting on the pinned clock: just launched, no pid file for this ask yet
st_starting() {
  grep -q "^$2 " "$ASK_DIR/$1.pid" 2>/dev/null && return 1
  digits_only "${3:-}" && [ $(( $4 - $3 )) -lt "${HARNESS_HL_START_S:-15}" ]
}

# st_worker_json <role> — one compact worker object; nothing when the role has no .current here
st_worker_json() {
  local role=$1 a="$ASK_DIR/$1" id start state raw="" facts="" brief="" ej="" rep verdict="" now
  [ -f "$a.current" ] || return 0
  read -r id start _ < "$a.current" 2>/dev/null
  now=$(dash_now)
  if hl_alive "$role" || st_starting "$role" "${id:-}" "${start:-}" "$now"; then state=running
  elif hl_done "$role" "${id:-}"; then state=exited
  else state=dead; fi
  raw=$(hl_stream_of "$role")
  # a stream counts only when .stream names this ask: between `ask` writing .current and the runner writing
  # .stream, hl_stream_of falls back to the previous ask's log, and its values must not show under the new id
  [ "$(hl_stream_id "$role")" = "${id:-}" ] || raw=""
  if [ -n "$raw" ] && { [ -f "$raw" ] || [ -f "$raw.gz" ]; }; then facts=$(dash_facts "$raw"); else raw=""; fi
  brief=$(dash_brief "$role" 2>/dev/null)
  [ "$state" != exited ] || ej=$(cat "$a.exit.json" 2>/dev/null)
  rep=".harness/reports/$role.md"
  if [ "$state" = exited ] && [ "$role" = reviewer ] && [ -f "$rep" ] && ! [ "$rep" -ot "$a.current" ]; then
    verdict=$(awk 'NF { l = $0 } END { print l }' "$rep" 2>/dev/null)
  fi
  local idle=""
  if [ "$state" = running ] && [ -n "$raw" ] && [ -f "$raw" ] && idle=$(file_mtime "$raw"); then idle=$((now - idle)); else idle=""; fi
  jq -n -c --arg role "$role" --arg state "$state" --arg id "${id:-}" --argjson start "$(num_or_null "${start:-}")" \
    --argjson now "$now" --argjson idle "$(num_or_null "$idle")" --arg facts "$facts" --arg brief "$brief" \
    --arg ej "$ej" --arg verdict "$verdict" "$DASH_JQ_STEPS"'
    def num: if type == "number" then . else null end;
    def str: if type == "string" and . != "" then . else null end;
    def obj: if type == "object" then . else {} end;
    ($facts | (try fromjson catch {}) | obj) as $f
    | ($ej | (try fromjson catch {}) | obj) as $e
    | ($brief | split("\n")) as $bl
    | stepfields($bl; $f) as $sf
    | {role: $role, state: $state, ask_id: ($id | str), started_at: $start,
       elapsed_s: (if $state == "running" and $start != null then ([$now - $start, 0] | max)
                   elif $state == "exited" and ($e.duration_ms | num) != null then (($e.duration_ms / 1000) | floor)
                   else null end),
       idle_s: (if $idle == null then null else ([$idle, 0] | max) end),
       turns: ($f.turns | num), ctx: ($f.ctx | num),
       model: (if ($f.model // "?") == "?" then null else ($f.model | str) end),
       brief_title: (($bl[0] // "") | if . == "(untitled brief)" then "" else . end | str),
       now: (if $state == "running" then (($f.now // {}) | ([.sum, (.detail // "" | split("\n") | map(select(test("\\S"))) | .[0])] | map(select(type == "string" and test("\\S"))) | .[0] // null) | if . == null then null else .[0:120] end) else null end),
       title_ko: $sf.title_ko, steps: $sf.steps, step: $sf.step,
       verify: ($f.verify | if . == "running" or . == "pass" or . == "fail" then . else null end),
       exit: (if $state == "exited" then {rc: ($e.rc | num), result: ($e.result | str), cost_usd: ($e.cost_usd | num),
                duration_s: (if ($e.duration_ms | num) != null then (($e.duration_ms / 1000) | floor) else null end),
                verdict: (if $role == "reviewer" and ($verdict == "VERDICT: PASS" or $verdict == "VERDICT: FAIL") then ($verdict | ltrimstr("VERDICT: ")) else null end)} else null end)}' 2>/dev/null
}

# st_folder_json <primary 0|1> <branch> — the folder object for the cwd, workers in role order
st_folder_json() {
  local prim=$1 br=${2:-} role w="" lane=""
  for role in $AGENTS; do w="$w$(st_worker_json "$role")"$'\n'; done
  case "$br" in feat/[0-9]*-*|fix/[0-9]*-*|docs/[0-9]*-*) lane=${br#*/}; lane=${lane%%-*} ;; esac
  { [ "$prim" = 0 ] && digits_only "$lane"; } || lane=""
  printf '%s' "$w" | jq -s -c --arg path "$(pwd -P)" --argjson primary "$([ "$prim" = 1 ] && echo true || echo false)" \
    --arg branch "${br#refs/heads/}" --argjson lane "$(num_or_null "$lane")" \
    '{path: $path, primary: $primary, lane: $lane, branch: (if $branch == "" then null else $branch end), workers: .}'
}

# dash_recent_json <n> — the newest <n> finished runs (a JSON array, newest first) from the primary checkout's
# progress.jsonl: lane work is mirrored there at finish, so each run appears once. Rows without the step fields
# (written before #338) get title_ko null, steps [], step null; folder is `#<lane>` for a mirrored row (its `label` when the lane id is not all digits: the band's text), else `main`.
dash_recent_json() {
  local prim n=$1
  # #431: BSD `tail -n N` on a pipe allocates for N lines up front (N = 10^12 reserved ~15 TB and filled real memory);
  # clamp by string length/compare (no arithmetic on a 12-digit value), so --recent above 1000 is read as 1000
  case "$n" in ????*) n=1000 ;; esac
  prim=$(lane_primary); [ -n "$prim" ] || prim=$(pwd -P)
  { grep '"agent":"' "$prim/$JSONL" 2>/dev/null || true; } | tail -n $(( n + 20 )) | jq -R -s -c --argjson n "$n" '
    [split("\n")[] | fromjson? | select(type == "object" and (.agent | type) == "string")]
    | reverse | .[0:$n]
    | map({ts: (.ts // null), agent, folder: (if .lane == null then "main" elif (.label | type) == "string" and .label != "" then .label else "#\(.lane)" end),
           exit: (.exit // null), verify: (.verify // null), dur_s: (.dur_s // null), summary: (.summary // null),
           title_ko: (.title_ko // null), steps: (if (.steps | type) == "array" then .steps else [] end), step: (.step // null)})' 2>/dev/null || echo '[]'
}

# dash_status_json <all 0|1> [recent N] — the whole document (one line) on stdout; with N, plus a top-level `recent`
dash_status_json() {
  local all=$1 recent=${2:-} here rows p b first=1 docs="" cur rj=null
  here=$(pwd -P)
  rows=$(lane_all_rows 2>/dev/null)
  if [ "$all" = 1 ] && [ -n "$rows" ]; then
    while IFS=$'\t' read -r p b; do
      if [ -d "$p/.harness/asks" ]; then docs="$docs$(cd "$p" 2>/dev/null && st_folder_json "$first" "$b")"$'\n'; fi
      first=0
    done <<<"$rows"
  else
    cur=$(printf '%s\n' "$rows" | awk -F'\t' -v h="$here" '$1 == h { print NR "\t" $2; exit }')   # row number, branch
    if [ -n "$cur" ]; then
      b=${cur#*$'\t'}
      if [ "${cur%%$'\t'*}" = 1 ]; then first=1; else first=0; fi
    else
      b=$(git symbolic-ref -q --short HEAD 2>/dev/null || true)
      if git rev-parse --git-dir >/dev/null 2>&1 && ! lane_in_primary; then first=0; else first=1; fi
    fi
    docs="$(st_folder_json "$first" "$b")"$'\n'
  fi
  [ -z "$recent" ] || rj=$(dash_recent_json "$recent")
  printf '%s' "$docs" | jq -s -c --argjson now "$(dash_now)" --argjson rj "$rj" \
    '{version: 1, generated_at: $now, folders: .} + (if $rj == null then {} else {recent: $rj} end)'
}
