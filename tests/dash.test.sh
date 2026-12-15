#!/bin/bash
# lib/harness-dash.sh: dash_facts / dash_brief from a fixture stream and brief, then `harness status --json`.
# Run: /bin/bash tests/dash.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
probe_stderr
LIB="$HERE/../lib/harness-dash.sh"

# digits_only and file_mtime come from bin/harness
DO_SRC=$(sed -n '/^digits_only() {/,/^}/p' "$HARNESS")
. "$LIB" 2>/dev/null || { echo "FAIL [load lib/harness-dash.sh]"; fail=$((fail + 1)); }
eval "$DO_SRC"
eval "$(sed -n '/^file_mtime() {/,/^}/p' "$HARNESS")"

setup
ASK_DIR=.harness/asks
mkdir -p .harness/log .harness/verify .harness/reports
NOW=$(date +%s)
printf 'ask-1 %s\n' $((NOW - 724)) > $ASK_DIR/implementer.current
cp $ASK_DIR/implementer.current $ASK_DIR/analyst.current
printf 'Read .harness/task-implementer.md and do it.\n' > $ASK_DIR/implementer.prompt
printf 'plain question about code\nsecond line\n' > $ASK_DIR/analyst.prompt
cat > .harness/task-implementer.md <<'EOB'
# Implement the thing

## Goal
words

## Steps
1. Branch from main
2. Tests first
3. Implement
- not numbered

## Done criteria
x
EOB
RAW=.harness/log/x-implementer.jsonl
cat > $RAW <<'EOS'
not json at all
{"type":"system","subtype":"init","model":"sonnet","session_id":"s1"}
{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"Starting work\nsecond\nthird\nfourth"}],"usage":{"input_tokens":100,"cache_read_input_tokens":80000,"cache_creation_input_tokens":2000}}}
{"type":"assistant","message":{"id":"m2","content":[{"type":"tool_use","name":"Bash","input":{"command":"echo hi","description":"Say hi"}}],"usage":{"input_tokens":1,"cache_read_input_tokens":82000,"cache_creation_input_tokens":0}}}
EOS
OUT=""   # harness-lib's check prints it on a failure
fq() { dash_facts "$1" | jq -r "$2"; }

# dash_facts: now from tool_use when no assistant text; Bash description preferred, then command
grep -v '"type":"text"' $RAW > .harness/log/tool.jsonl
check "now from tool_use: description is the summary" [ "$(fq .harness/log/tool.jsonl .now.sum)" = "Say hi" ]
check "now from tool_use: the command is the detail" [ "$(fq .harness/log/tool.jsonl .now.detail)" = "echo hi" ]
sed 's/,"description":"Say hi"//' .harness/log/tool.jsonl > .harness/log/tool2.jsonl
check "now from tool_use: command fallback summary" [ "$(fq .harness/log/tool2.jsonl .now.sum)" = "Bash echo hi" ]
check "now from tool_use: command fallback detail" [ "$(fq .harness/log/tool2.jsonl .now.detail)" = "echo hi" ]

# now summary fallback: the argument is .command, .file_path, .pattern, .url or .path; an unknown input shape is its JSON
tool1() { printf '{"type":"assistant","message":{"id":"t1","content":[{"type":"tool_use","name":"%s","input":%s}]}}\n' "$1" "$2" > .harness/log/tool1.jsonl; }
tool1 Read '{"file_path":"/x/a.md"}'
check "now fallback: Read file_path is the summary, no detail" [ "$(fq .harness/log/tool1.jsonl '[.now.sum, .now.detail] | @json')" = '["Read /x/a.md",""]' ]
tool1 Grep '{"pattern":"foo.*bar"}'
check "now fallback: Grep pattern is summary and detail" [ "$(fq .harness/log/tool1.jsonl '[.now.sum, .now.detail] | @json')" = '["Grep foo.*bar","foo.*bar"]' ]
tool1 Mystery '{"q":"zz"}'
check "now fallback: unknown input shape shows its JSON" [ "$(fq .harness/log/tool1.jsonl '[.now.sum, .now.detail] | @json')" = '["Mystery {\"q\":\"zz\"}","{\"q\":\"zz\"}"]' ]

# now = whichever item is later in the stream (text after tool_use, and tool_use after text)
{ grep -v '"type":"text"' $RAW | sed -n 1,2p; echo '{"type":"assistant","message":{"id":"m3","content":[{"type":"text","text":"Final words"}]}}'; } > .harness/log/order1.jsonl
printf '%s\n' '{"type":"assistant","message":{"id":"m4","content":[{"type":"text","text":"l1\nl2\nl3\nl4"}]}}' >> .harness/log/order1.jsonl
check "now: text later than tool_use wins (no summary)" [ "$(fq .harness/log/order1.jsonl '[.now.sum, .now.detail] | @json')" = '["","l1\nl2\nl3\nl4"]' ]
check "now: tool_use later than text wins" [ "$(fq $RAW .now.sum)" = "Say hi" ]

# turns count unique message ids: one message streamed as several content-block events is one turn
cat > .harness/log/blocks.jsonl <<'EOS'
{"type":"system","subtype":"init","model":"sonnet","session_id":"s1"}
{"type":"assistant","message":{"id":"mA","content":[{"type":"text","text":"a"}]}}
{"type":"assistant","message":{"id":"mA","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x"}}]}}
{"type":"assistant","message":{"id":"mA","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/y"}}]}}
{"type":"assistant","message":{"id":"mB","content":[{"type":"text","text":"b"}]}}
EOS
check "turns: unique message ids (4 events, 2 messages)" [ "$(fq .harness/log/blocks.jsonl '[.turns, .model] | @json')" = '[2,"sonnet"]' ]

# long stream: init line and turns survive more than 2000 events
{ sed -n 1p .harness/log/blocks.jsonl; i=0; while [ $i -lt 2500 ]; do echo "{\"type\":\"assistant\",\"message\":{\"id\":\"L$i\",\"content\":[{\"type\":\"text\",\"text\":\"t\"}]}}"; i=$((i + 1)); done; } > .harness/log/long.jsonl
check "long stream: model from init and turns over the whole stream" [ "$(fq .harness/log/long.jsonl '[.turns, .model] | @json')" = '[2500,"sonnet"]' ]

# dash_brief: heading fallback (no ## Steps) lists the ## headings as H lines
sed -e '/^## Steps/,/^- not numbered/d' .harness/task-implementer.md > t.md && mv t.md .harness/task-implementer.md
check "brief: heading fallback" [ "$(dash_brief implementer | tail -n +2)" = "$(printf 'H\tGoal\nH\tDone criteria')" ]

# dash_facts verify states
check "verify: none before any Stop hook event" [ "$(fq $RAW .verify)" = none ]
printf '%s\n' '{"type":"system","subtype":"hook_started","hook_event":"Stop"}' >> $RAW
check "verify: running" [ "$(fq $RAW .verify)" = running ]
printf '%s\n' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":""}' >> $RAW
check "verify: pass" [ "$(fq $RAW .verify)" = pass ]
printf '%s\n' '{"type":"system","subtype":"hook_started","hook_event":"Stop"}' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":"{\"decision\":\"block\",\"reason\":\"lint failed\"}"}' >> $RAW
check "verify: a block decision is fail" [ "$(fq $RAW .verify)" = fail ]
printf '%s\n' '{"type":"system","subtype":"hook_started","hook_event":"Stop"}' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":"{\"decision\":\"block\",\"reason\":\"write .harness/reports/implementer.md for this ask, then stop\"}"}' >> $RAW
printf '%s\n' '{"type":"system","subtype":"hook_started","hook_event":"Stop"}' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":2,"stdout":""}' >> $RAW
check "verify: a non-zero exit_code is fail" [ "$(fq $RAW .verify)" = fail ]
printf '%s\n' '{"type":"system","subtype":"hook_started","hook_event":"Stop"}' '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":"{\"decision\":\"block\",\"reason\":\"write .harness/reports/implementer.md for this ask, then stop\"}"}' >> $RAW
check "verify: report_gate block is report, not fail" [ "$(fq $RAW .verify)" = report ]

# brief path named in the prompt: absolute or relative, any .md under a .harness/ dir; nothing outside .harness/
mkdir -p .harness/other elsewhere
printf '# Abs brief\n## Steps\n1. one\n2. two\n' > .harness/other/task-67.md
printf '# Outside brief\n## Steps\n1. nope\n' > elsewhere/task-9.md
printf 'Read %s/.harness/other/task-67.md and do it.\n' "$PWD" > $ASK_DIR/implementer.prompt
check "brief: absolute path in the prompt is followed" [ "$(dash_brief implementer | head -n 1)" = "Abs brief" ]
check "brief: its steps are listed" [ "$(dash_brief implementer | grep -c '^S')" = 2 ]
printf 'Read .harness/other/task-67.md.\n' > $ASK_DIR/implementer.prompt
check "brief: relative path (trailing period) is followed" [ "$(dash_brief implementer | head -n 1)" = "Abs brief" ]
printf 'Read elsewhere/task-9.md and do it.\nsecond\n' > $ASK_DIR/implementer.prompt
check "brief: file outside .harness/ is not read (prompt line shown)" [ "$(dash_brief implementer)" = "Read elsewhere/task-9.md and do it." ]
printf 'Read .harness/../elsewhere/task-9.md\n' > $ASK_DIR/implementer.prompt
check "brief: .. escape is not followed" [ "$(dash_brief implementer | head -n 1)" = "Read .harness/../elsewhere/task-9.md" ]
mkdir -p foo.harness; printf '# Fake brief\n' > foo.harness/t.md
printf 'Read foo.harness/t.md\n' > $ASK_DIR/implementer.prompt
check "brief: foo.harness/ is not a .harness/ directory" [ "$(dash_brief implementer)" = "Read foo.harness/t.md" ]
# #333: a CRLF brief parses like an LF one; a tab inside Title-ko and [ko: ...] becomes a space
printf 'Title-ko: \t제목\t하나\r\n# CRLF brief\r\n\r\n## Steps\t \r\n1. one [ko: 하나\t둘]\r\n2) two\r\n- not numbered\r\n\r\n## Done\r\n' > .harness/task-crlf.md
printf 'Read .harness/task-crlf.md and do it.\n' > $ASK_DIR/implementer.prompt
check "brief CRLF: title without CR" [ "$(dash_brief implementer | head -n 1)" = "CRLF brief" ]
check "brief CRLF: Title-ko tab -> space" [ "$(dash_brief implementer | grep '^T')" = "$(printf 'T\t제목 하나')" ]
check "brief CRLF: steps parsed, no CR" [ "$(dash_brief implementer | grep '^S')" = "$(printf 'S\t1. one\nS\t2. two')" ]
check "brief CRLF: ko marker with a tab -> space" [ "$(dash_brief implementer | grep '^K')" = "$(printf 'K\t1\t하나 둘')" ]
check "brief CRLF: no CR anywhere" [ "$(dash_brief implementer | tr -cd '\r' | wc -c | tr -d ' ')" = 0 ]
rm -f .harness/task-crlf.md
printf 'Read .harness/task-implementer.md and do it.\n' > $ASK_DIR/implementer.prompt

# ---- harness status --json [--all] (#305): machine-readable worker state, pure read ----
setup
SJ_BASE=$(mktemp -d); WORKS="$WORKS $SJ_BASE"
printf '#!/bin/bash\nsleep 60\n' > "$SJ_BASE/harness-run"; chmod +x "$SJ_BASE/harness-run"
"$SJ_BASE/harness-run" & SJ_LIVE=$!
"$SJ_BASE/harness-run" & SJ_LIVE2=$!
echo "$SJ_LIVE $SJ_LIVE2" > "$SJ_BASE/pids"
SJ_NOW=1795867512
git init -q -b main . && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# at_mtime EPOCH FILE — set a file's mtime to an epoch (UTC, portable BSD/GNU)
at_mtime() { TZ=UTC touch -t "$(TZ=UTC date -u -r "$1" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$1" +%Y%m%d%H%M.%S)" "$2"; }
# mkrun DIR ROLE ID START — .current + .prompt + a small stream (init, a Bash tool_use with quotes) + .stream
mkrun() {
  local d=$1 r=$2 id=$3 st=$4
  mkdir -p "$d/.harness/asks" "$d/.harness/log" "$d/.harness/verify" "$d/.harness/reports"
  printf '%s %s\n' "$id" "$st" > "$d/.harness/asks/$r.current"
  printf 'Read .harness/task-%s.md and do it.\n' "$r" > "$d/.harness/asks/$r.prompt"
  printf '%s .harness/log/s-%s.jsonl\n' "$id" "$r" > "$d/.harness/asks/$r.stream"
  cat > "$d/.harness/log/s-$r.jsonl" <<EOS
{"type":"system","subtype":"init","model":"sonnet","session_id":"s1"}
{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"start"}],"usage":{"input_tokens":10,"cache_read_input_tokens":60000,"cache_creation_input_tokens":990}}}
{"type":"assistant","message":{"id":"m2","content":[{"type":"tool_use","name":"Bash","input":{"command":"x","description":"Run the \"dash\" suite"}}],"usage":{"input_tokens":10,"cache_read_input_tokens":60000,"cache_creation_input_tokens":990}}}
EOS
}
mkexit() { printf '{"ask_id":"%s","rc":0,"result":"success","num_turns":5,"cost_usd":0.25,"duration_ms":220000,"ctx":61000,"stream_log":".harness/log/s-%s.jsonl"}\n' "$2" "$3" > "$1/.harness/asks/$3.exit.json"; }
sj() { OUT=$(HARNESS_DASH_NOW=$SJ_NOW env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@" 2>"$WORK/sj.err"); RC=$?; probe_err "$(cat "$WORK/sj.err")"; }
P=$(pwd -P)
# primary: analyst running (live pid), implementer exited (matching exit.json, brief with Steps, Stop hook pass),
# reviewer exited with a VERDICT line in its report
mkrun "$P" analyst a-1 $((SJ_NOW - 252))
printf '한국어 질문: 코드를 읽어 주세요\nsecond line\n' > $P/.harness/asks/analyst.prompt
printf 'a-1 %s %s\n' "$SJ_LIVE" "$SJ_LIVE" > $P/.harness/asks/analyst.pid
at_mtime $((SJ_NOW - 4)) $P/.harness/log/s-analyst.jsonl
mkrun "$P" implementer i-1 $((SJ_NOW - 300))
printf 'Title-ko: 상태 JSON에 한글 필드\n# 작업: 상태 JSON\n\n## Goal\nx\n\n## Steps\n1. Read AGENTS.md [ko: AGENTS.md 읽기]\n2) Add failing tests\n- not numbered\n\n## Done\ny\n' > $P/.harness/task-implementer.md
echo '{"type":"system","subtype":"hook_response","hook_event":"Stop","exit_code":0,"stdout":""}' >> $P/.harness/log/s-implementer.jsonl
mkexit "$P" i-1 implementer
mkrun "$P" reviewer r-1 $((SJ_NOW - 100))
printf '# reviewer report\nstatus: done\nVERDICT: PASS\n' > $P/.harness/reports/reviewer.md
mkexit "$P" r-1 reviewer
before=$(cd "$P" && find .harness -type f | sort | xargs cksum | cksum)
sj status --json
check "status --json: exit 0" [ "$RC" -eq 0 ]
check "status --json: stderr empty" [ ! -s "$WORK/sj.err" ]
check "status --json: one valid document, version 1" jqt '.version == 1 and (.generated_at == 1795867512) and (.folders | length == 1)' <<<"$OUT"
check "status --json: stdout is a single JSON value" [ "$(jq -c . <<<"$OUT" | wc -l | tr -d ' ')" = 1 ]
check "folder fields" jqt --arg p "$P" '.folders[0] | .path == $p and .primary == true and .lane == null and .branch == "main"' <<<"$OUT"
check "roles in order analyst, implementer, reviewer" jqt '[.folders[0].workers[].role] == ["analyst","implementer","reviewer"]' <<<"$OUT"
check "running worker: state, ids, times, facts" jqt '.folders[0].workers[0] | .state == "running" and .ask_id == "a-1" and .started_at == 1795867260 and .elapsed_s == 252 and .idle_s == 4 and .turns == 2 and .ctx == 61000 and .model == "sonnet" and .exit == null' <<<"$OUT"
check "running worker: Korean title kept, no brief steps" jqt '.folders[0].workers[0] | .brief_title == "한국어 질문: 코드를 읽어 주세요" and .steps == [] and .step == null' <<<"$OUT"
check "running worker: now keeps quotes (jq-escaped)" jqt '.folders[0].workers[0].now == "Run the \"dash\" suite"' <<<"$OUT"
check "exited worker (matching exit.json): state, exit, verify" jqt '.folders[0].workers[1] | .state == "exited" and .elapsed_s == 220 and .idle_s == null and .now == null and .verify == "pass" and .exit == {rc: 0, result: "success", cost_usd: 0.25, duration_s: 220, verdict: null}' <<<"$OUT"
check "brief with ## Steps: numbered list, Korean title" jqt '.folders[0].workers[1] | .brief_title == "작업: 상태 JSON" and .steps == [{n:1,text:"Read AGENTS.md",ko:"AGENTS.md 읽기"},{n:2,text:"Add failing tests",ko:null}]' <<<"$OUT"
check "brief with Title-ko and one [ko:] step: title_ko set, suffix not in text" jqt '.folders[0].workers[1] | .title_ko == "상태 JSON에 한글 필드" and (.steps | map(.text | contains("[ko") | not) | all)' <<<"$OUT"
check "reviewer: verdict from the report's VERDICT line" jqt '.folders[0].workers[2] | .state == "exited" and .exit.verdict == "PASS"' <<<"$OUT"
check "status --json writes and creates nothing" [ "$before" = "$(cd "$P" && find .harness -type f | sort | xargs cksum | cksum)" ]
# a brief without markers: both fields null; `[ko:` mid-line, an empty `[ko: ]` and a Title-ko below a heading are not Korean names
printf '# Plain\n\n## Steps\n1. Keep [ko: x] inside\n2. Empty [ko: ]\n3. Plain\n\n## Notes\nTitle-ko: late\n' > $P/.harness/task-implementer.md
sj status --json
check "brief: mid-line [ko:], empty [ko: ] and late Title-ko are ignored" jqt '.folders[0].workers[1] | .title_ko == null and .steps == [{n:1,text:"Keep [ko: x] inside",ko:null},{n:2,text:"Empty",ko:null},{n:3,text:"Plain",ko:null}]' <<<"$OUT"
# a brief with Steps and no Korean marker: title_ko and every ko are null on real steps
printf '# Plain\n\n## Steps\n1. Read it\n2. Do it\n' > $P/.harness/task-implementer.md
sj status --json
check "brief without Korean: title_ko null, ko null on real steps" jqt '.folders[0].workers[1] | .title_ko == null and (.steps | length == 2) and (.steps | map(.ko == null) | all)' <<<"$OUT"
printf 'Title-ko: 상태 JSON에 한글 필드\n# 작업: 상태 JSON\n\n## Steps\n1. Read AGENTS.md [ko: AGENTS.md 읽기]\n2) Add failing tests\n' > $P/.harness/task-implementer.md
# a role that never ran is omitted
rm -f $P/.harness/asks/reviewer.*
sj status --json
check "role that never ran is omitted" jqt '[.folders[0].workers[].role] == ["analyst","implementer"]' <<<"$OUT"
# --all needs --json; a bare status is untouched
sj status --all
check "--all without --json: usage error, exit 1" [ "$RC" -eq 1 ]
sj status
check "plain status: text lines, not JSON" bash -c '! jq -e . >/dev/null 2>&1 <<<"$1" && grep -q "^analyst  *running" <<<"$1"' _ "$OUT"
# dead (current ask, pid gone, no matching exit.json) and stale exit.json (other ask_id); corrupt exit.json; --all over worktrees
git worktree add -q "$P/wt1" -b feat/12-x && git worktree add -q "$P/wt2" -b scratch
W1=$(cd "$P/wt1" && pwd -P)
mkrun "$W1" implementer i-9 $((SJ_NOW - 60))
printf 'i-9 999999 999999\n' > $W1/.harness/asks/implementer.pid
mkexit "$W1" i-OLD implementer
mkrun "$W1" reviewer r-9 $((SJ_NOW - 30))
printf '{"ask_id":"r-9","rc":\n' > $W1/.harness/asks/reviewer.exit.json
printf 'garbage\n' > $W1/.harness/asks/analyst.current
sj status --json --all
check "--all: exit 0" [ "$RC" -eq 0 ]
check "--all: one document, version 1" jqt '.version == 1' <<<"$OUT"
check "--all: primary first, folder without .harness/asks skipped" jqt --arg p "$P" --arg w "$W1" '[.folders[].path] == [$p, $w]' <<<"$OUT"
check "--all: lane folder: primary false, lane 12, branch" jqt '.folders[1] | .primary == false and .lane == 12 and .branch == "feat/12-x"' <<<"$OUT"
check "dead worker: stale exit.json is ignored" jqt '.folders[1].workers[] | select(.role == "implementer") | .state == "dead" and .exit == null and .elapsed_s == null and .now == null' <<<"$OUT"
check "corrupt exit.json: exited, exit fields null" jqt '.folders[1].workers[] | select(.role == "reviewer") | .state == "exited" and .exit == {rc: null, result: null, cost_usd: null, duration_s: null, verdict: null}' <<<"$OUT"
check "garbage .current: worker emitted with null start" jqt '.folders[1].workers[] | select(.role == "analyst") | .state == "dead" and .started_at == null and .ask_id == "garbage"' <<<"$OUT"
# from a work folder: current folder only, even with --all it lists the whole repository
sj -C "$W1" status --json
check "from a work folder: only that folder" jqt --arg w "$W1" '[.folders[].path] == [$w] and .folders[0].primary == false' <<<"$OUT"
sj -C "$W1" status --json --all
check "--all from a work folder: same list, primary first" jqt --arg p "$P" '.folders[0].path == $p and (.folders | length) == 2' <<<"$OUT"
# a worker session may read status as it can today
OUT=$(HARNESS_ROLE=worker env /bin/bash "$HARNESS" status --json 2>&1); RC=$?
check "worker session: exit 0" [ "$RC" -eq 0 ]
check "worker session: status --json works" jqt '.version == 1' <<<"$OUT"
# empty ask dir / no git: emits the folder with no workers
NG=$(mktemp -d); WORKS="$WORKS $NG"; mkdir -p "$NG/.harness/asks"
sj -C "$NG" status --json --all
check "no git repo: exit 0" [ "$RC" -eq 0 ]
check "no git repo: the folder alone" jqt '(.folders | length == 1) and .folders[0].primary == true and .folders[0].workers == [] and .folders[0].branch == null' <<<"$OUT"
# verdict freshness: a reviewer report older than .current is a leftover of an earlier ask, so its VERDICT is not read
VT=$(mktemp -d); WORKS="$WORKS $VT"
mkrun "$VT" reviewer r-5 $((SJ_NOW - 100))
mkexit "$VT" r-5 reviewer
printf '# reviewer report\nstatus: done\nVERDICT: PASS\n' > $VT/.harness/reports/reviewer.md
at_mtime $((SJ_NOW - 5000)) $VT/.harness/reports/reviewer.md
at_mtime $((SJ_NOW - 100)) $VT/.harness/asks/reviewer.current
sj -C "$VT" status --json
check "stale reviewer report (older than .current): verdict null" jqt '.folders[0].workers[0] | .state == "exited" and .exit.rc == 0 and .exit.verdict == null' <<<"$OUT"
at_mtime $((SJ_NOW - 50)) $VT/.harness/reports/reviewer.md
sj -C "$VT" status --json
check "fresh reviewer report (newer than .current): verdict PASS" jqt '.folders[0].workers[0].exit.verdict == "PASS"' <<<"$OUT"
# start grace (pinned clock): just launched and no pid file for this ask yet counts as running
GT=$(mktemp -d); WORKS="$WORKS $GT"
mkrun "$GT" analyst g-1 $((SJ_NOW - 5))
sj -C "$GT" status --json
check "start grace: fresh .current, no .pid: running" jqt '.folders[0].workers[0].state == "running"' <<<"$OUT"
printf 'g-0 999999 999999\n' > $GT/.harness/asks/analyst.pid
sj -C "$GT" status --json
check "start grace: .pid of an older ask, within the grace: running" jqt '.folders[0].workers[0].state == "running"' <<<"$OUT"
mkrun "$GT" analyst g-1 $((SJ_NOW - 60))
sj -C "$GT" status --json
check "start grace: .pid of an older ask, past the grace: dead" jqt '.folders[0].workers[0].state == "dead"' <<<"$OUT"
mkrun "$GT" analyst g-2 $((SJ_NOW - 60))
rm -f $GT/.harness/asks/analyst.pid
sj -C "$GT" status --json
check "start grace: no .pid, past the grace: dead" jqt '.folders[0].workers[0].state == "dead"' <<<"$OUT"
# #314: a live harness-run pid whose pid file names another ask (a reused pid) is not this ask's worker
mkrun "$GT" analyst g-3 $((SJ_NOW - 60))
printf 'g-OLD %s %s\n' "$SJ_LIVE" "$SJ_LIVE" > $GT/.harness/asks/analyst.pid
sj -C "$GT" status --json
check "pid file of another ask, live harness-run pid, past the grace: dead" jqt '.folders[0].workers[0].state == "dead"' <<<"$OUT"
printf 'g-3 %s %s\n' "$SJ_LIVE" "$SJ_LIVE" > $GT/.harness/asks/analyst.pid
sj -C "$GT" status --json
check "pid file of this ask, live harness-run pid: running" jqt '.folders[0].workers[0].state == "running"' <<<"$OUT"
# #314: status --help and -h print usage on stdout and exit 0, like harness --help
for h in --help -h; do
  sj status $h
  check "status $h: rc 0" [ "$RC" -eq 0 ]
  check "status $h: usage on stdout, stderr empty" bash -c 'grep -q "^usage:" <<<"$1" && [ ! -s "$2" ]' _ "$OUT" "$WORK/sj.err"
done
# arguments: an unknown flag is a usage error, a plain extra word is ignored as before
sj status --bogus
check "status --bogus: usage error, exit 1" [ "$RC" -eq 1 ]
sj status extra
check "status extra: ignored, exit 0, text lines" [ "$RC" -eq 0 ]
check "status extra: same output as plain status" bash -c '[ "$1" = "$(HARNESS_DASH_NOW='"$SJ_NOW"' env -u HARNESS_ROLE /bin/bash "$2" status)" ]' _ "$OUT" "$HARNESS"
# #361: a clock that ticks between two runs must not change the text status (a `date` shim counts up per call)
TK=$(mktemp -d); WORKS="$WORKS $TK"
printf '#!/bin/sh\nn=$(cat "%s/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "%s/n"; echo $((%s + n))\n' "$TK" "$TK" "$SJ_NOW" > "$TK/date"
chmod +x "$TK/date"
tick_status() { PATH="$TK:$PATH" HARNESS_DASH_NOW=$SJ_NOW env -u HARNESS_ROLE /bin/bash "$HARNESS" status 2>>"$PROBE_ERR"; }
T1=$(tick_status); T2=$(tick_status)
check "status: pinned clock, ticking date: same output twice" [ -n "$T1" -a "$T1" = "$T2" ]
check "status: pinned clock, ticking date: running elapsed unchanged" grep -q 'hl 252s' <<<"$T1"
sj status --json extra
check "status --json extra: extra word ignored" jqt '.version == 1' <<<"$OUT"

# ---- step marker (#305 PR B): `STEP <n>` in an assistant text block -> .step ----
# evt_text ID TEXT — an assistant text event; evt_tool ID JSON-INPUT — a tool_use event
evt_text() { jq -n -c --arg id "$1" --arg t "$2" '{type:"assistant",message:{id:$id,content:[{type:"text",text:$t}]}}'; }
evt_tool() { jq -n -c --arg id "$1" --argjson i "$2" '{type:"assistant",message:{id:$id,content:[{type:"tool_use",name:"Bash",input:$i}]}}'; }
# the token each agent prompt tells the worker to print (on its `## Steps` line) is one dash_facts reads
prints_marker() { # AGENT-FILE
  local tok raw; raw=$(mktemp); WORKS="$WORKS $raw"
  tok=$(grep -F '## Steps' "$1" | grep -o '`[^`]*<n>[^`]*`' | tr -d '`')
  evt_text p "${tok//<n>/7}" > "$raw"
  OUT="$1: token '$tok' -> markers $(dash_facts "$raw" | jq -c .markers)"
  [ "$(dash_facts "$raw" | jq -c .markers)" = '[7]' ]
}
for ag in analyst implementer reviewer; do
  check "agent $ag.md: the step token it names is read as a marker" prints_marker "$HERE/../claude/agents/$ag.md"
done
OUT=""
ST=$(mktemp -d); WORKS="$WORKS $ST"
mkrun "$ST" implementer s-1 $((SJ_NOW - 300))
printf '# Steps task\n\n## Steps\n1. one\n2. two\n3. three\n' > $ST/.harness/task-implementer.md
SR=.harness/log/s-implementer.jsonl
step_of() { sj -C "$ST" status --json; jq -c '.folders[0].workers[0].step' <<<"$OUT"; }
check "step: no marker -> null" [ "$(step_of)" = null ]
{ evt_text m3 'STEP 2'; } >> $ST/$SR
check "step: marker -> number" [ "$(step_of)" = 2 ]
sj -C "$ST" status --json
check "step: a number, not a string" jqt '.folders[0].workers[0].step | type == "number"' <<<"$OUT"
{ evt_text m4 'STEP 3'; } >> $ST/$SR
check "step: last marker wins" [ "$(step_of)" = 3 ]
{ evt_text m5 $'plain prose\nSTEP 1\nSTEP 2  \t\nmore'; } >> $ST/$SR
check "step: two markers in one block, trailing blanks: the last" [ "$(step_of)" = 2 ]
{ evt_text m6 'STEP 9'; } >> $ST/$SR
check "step: n above the step count ignored (previous valid stands)" [ "$(step_of)" = 2 ]
{ evt_text m7 'STEP 0'; evt_text m8 'STEP 03'; } >> $ST/$SR
check "step: n = 0 ignored, 03 is step 3" [ "$(step_of)" = 3 ]
{ evt_text m9 'STEP 2 done'; evt_text m10 'xSTEP 1'; evt_text m11 'step 1'; evt_text m12 'STEP'; evt_text m13 'STEP -1'; } >> $ST/$SR
check "step: near-miss lines are not markers" [ "$(step_of)" = 3 ]
# marker only inside a tool_use input, a tool_result, a user prompt, thinking: not a marker
mkrun "$ST" implementer s-2 $((SJ_NOW - 300))
{ evt_tool n1 '{"command":"echo","description":"x\nSTEP 2\ny"}'
  jq -n -c '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"t",content:"STEP 2\nSTEP 1"}]}}'
  jq -n -c '{type:"user",message:{content:[{type:"text",text:"STEP 3"}]}}'
  jq -n -c '{type:"user",message:{content:"STEP 3"}}'
  jq -n -c '{type:"assistant",message:{id:"n2",content:[{type:"thinking",thinking:"STEP 2"}]}}'
  jq -n -c '{type:"system",subtype:"init",model:"STEP 2"}'
  printf 'STEP 2\n'; } >> $ST/$SR
check "step: marker only in tool input / tool_result / prompt / thinking / raw line -> null" [ "$(step_of)" = null ]
# brief without ## Steps -> null even with a marker
printf '# No steps\n\n## Goal\nx\n' > $ST/.harness/task-implementer.md
evt_text n3 'STEP 1' >> $ST/$SR
check "step: brief without Steps -> null" [ "$(step_of)" = null ]
sj -C "$ST" status --json
check "step: ... and steps is []" jqt '.folders[0].workers[0].steps == []' <<<"$OUT"
printf '# Steps task\n\n## Steps\n1. one\n2. two\n3. three\n' > $ST/.harness/task-implementer.md
check "step: Steps back -> number" [ "$(step_of)" = 1 ]
# .gz part: the stream only as <raw>.gz
gzip -c $ST/$SR > $ST/$SR.gz; rm -f $ST/$SR
check "step: read from a .gz stream" [ "$(step_of)" = 1 ]
rm -f $ST/$SR.gz
# exited worker keeps its step; a new ask (new log, even --keep) starts at null
mkrun "$ST" implementer s-3 $((SJ_NOW - 300)); evt_text n4 'STEP 2' >> $ST/$SR
mkexit "$ST" s-3 implementer
check "step: exited worker keeps the last marker" [ "$(step_of)" = 2 ]
sj -C "$ST" status --json
check "step: ... state is exited" jqt '.folders[0].workers[0].state == "exited"' <<<"$OUT"
mkrun "$ST" implementer s-4 $((SJ_NOW - 10))
# the window first: .stream still names the previous ask (s-3), whose log carries STEP 2
rm -f $ST/.harness/asks/implementer.exit.json   # `ask` removes it; left over, it would lead the lookup to the shared s-implementer log (rewritten by mkrun) and hide the guard
printf 's-3 .harness/log/s-new.jsonl\n' > $ST/.harness/asks/implementer.stream
cp $ST/$SR $ST/.harness/log/s-new.jsonl; evt_text n5 'STEP 2' >> $ST/.harness/log/s-new.jsonl
check "step: a new ask whose .stream is still the old ask's -> null" [ "$(step_of)" = null ]
printf 's-4 .harness/log/s-new.jsonl\n' > $ST/.harness/asks/implementer.stream
grep -v 'STEP' $ST/$SR > $ST/.harness/log/s-new.jsonl
check "step: a new ask (new log without a marker) -> null" [ "$(step_of)" = null ]
# the start window (#305 round 2): .current is the new ask, .stream still the old ask's -> every stream field null
mkrun "$ST" implementer x2 $((SJ_NOW - 3)); evt_text w1 'STEP 2' >> $ST/$SR
printf 'x1 %s\n' "$SR" > $ST/.harness/asks/implementer.stream
rm -f $ST/.harness/asks/implementer.exit.json
sj -C "$ST" status --json
check "start window: old .stream id -> state running, ask_id new" jqt '.folders[0].workers[0] | .state == "running" and .ask_id == "x2"' <<<"$OUT"
check "start window: step, turns, ctx, model, now, idle_s all null" jqt '.folders[0].workers[0] | .step == null and .turns == null and .ctx == null and .model == null and .now == null and .idle_s == null' <<<"$OUT"
printf 'x2 %s\n' "$SR" > $ST/.harness/asks/implementer.stream
sj -C "$ST" status --json
check "matching .stream id: values present" jqt '.folders[0].workers[0] | .step == 2 and .turns > 0 and .model == "sonnet" and .ctx > 0' <<<"$OUT"
# sub-agent (sidechain) messages do not move the step
mkrun "$ST" implementer x3 $((SJ_NOW - 3)); evt_text w2 'STEP 1' >> $ST/$SR
jq -n -c '{type:"assistant",parent_tool_use_id:"toolu_1",message:{id:"sc1",content:[{type:"text",text:"STEP 3"}]}}' >> $ST/$SR
check "step: a sub-agent message (parent_tool_use_id) is ignored" [ "$(step_of)" = 1 ]
jq -n -c '{type:"assistant",parent_tool_use_id:null,message:{id:"sc2",content:[{type:"text",text:"STEP 2"}]}}' >> $ST/$SR
check "step: parent_tool_use_id null still counts" [ "$(step_of)" = 2 ]
rm -f $ST/.harness/asks/implementer.exit.json
# Now: a bare marker is skipped as the summary of a tool call; marker + prose keeps the prose
mkrun "$ST" implementer s-5 $((SJ_NOW - 10))
{ evt_text p1 $'Reading the code now'; evt_text p2 'STEP 2'; evt_tool p3 '{"command":"ls"}'; } >> $ST/$SR
sj -C "$ST" status --json
check "now: bare marker skipped, previous text is the summary" jqt '.folders[0].workers[0].now == "Reading the code now"' <<<"$OUT"
mkrun "$ST" implementer s-6 $((SJ_NOW - 10))
{ evt_text q1 $'STEP 2\nDoing the second thing'; evt_tool q2 '{"command":"ls"}'; } >> $ST/$SR
sj -C "$ST" status --json
check "now: marker line stripped, prose kept" jqt '.folders[0].workers[0].now == "Doing the second thing"' <<<"$OUT"
mkrun "$ST" implementer s-7 $((SJ_NOW - 10))
{ evt_text r1 'STEP 1'; } >> $ST/$SR
sj -C "$ST" status --json
check "now: a bare marker as the last item falls back to the earlier item" jqt '.folders[0].workers[0].now == "Run the \"dash\" suite"' <<<"$OUT"
# golden: the full document of the representative fixture (path normalised) is the checked-in file the mod reads too
GOLD="$HERE/fixtures/status-v1.json"
mkrun "$P" reviewer r-1 $((SJ_NOW - 100))
printf '# reviewer report\nstatus: done\nVERDICT: PASS\n' > $P/.harness/reports/reviewer.md
mkexit "$P" r-1 reviewer
# one golden worker carries a marker (same message id as m1: turns/ctx stay as they were)
evt_text m1 'STEP 2' >> $P/.harness/log/s-implementer.jsonl
sj status --json
jq -S --arg p "$P" '.folders[0].path = "/FIXTURE"' <<<"$OUT" > "$WORK/gold.out"
if [ -n "${GOLDEN_UPDATE:-}" ]; then cp "$WORK/gold.out" "$GOLD"; fi
check "golden: status --json equals tests/fixtures/status-v1.json" cmp -s "$WORK/gold.out" "$GOLD"
# ---- --recent N (#338): the newest finished runs from the primary progress.jsonl, top-level `recent` ----
setup
git init -q -b main . && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
RP=$(pwd -P)
# resolved now: the EXIT trap removes $RP first, after which a "$RP/.." path no longer resolves (#418)
RW="$(cd "$RP/.." && pwd -P)/lane-rc-$$"; WORKS="$WORKS $RW"
git worktree add -q -b feat/21-x "$RW" && mkdir -p "$RW/.harness/asks"
RW=$(cd "$RW" && pwd -P)
S2='[{"n":1,"text":"Read it","ko":"읽기"},{"n":2,"text":"Do it","ko":null}]'
{
  echo '{"ts":"2026-11-29T01:00:00Z","agent":"analyst","exit":0,"dur_s":60,"summary":"old row"}'
  echo '{"ts":"2026-11-29T02:00:00Z","event":"close","role":"implementer","reason":"x"}'
  echo '{"ts":"2026-11-29T03:00:00Z","agent":"reviewer","exit":0,"verify":null,"dur_s":220,"summary":"review it","title_ko":"리뷰","steps":[],"step":null}'
  jq -n -c --argjson s "$S2" '{ts:"2026-11-29T04:00:00Z",agent:"implementer",exit:5,verify:"fail",dur_s:400,summary:"lane work",lane:"21",title_ko:"작업",steps:$s,step:2}'
  jq -n -c --argjson s "$S2" '{ts:"2026-11-29T05:00:00Z",agent:"implementer",exit:0,verify:"pass",dur_s:900,summary:"main work",title_ko:"본작업",steps:$s,step:1}'
} > .harness/progress.jsonl
cp .harness/progress.jsonl "$WORK/prog.before"
printf '{"ts":"2026-11-29T04:00:00Z","agent":"implementer","exit":5,"dur_s":400,"summary":"lane work"}\n' > "$RW/.harness/progress.jsonl"
sj status --json --all --recent 2
check "--recent 2: exit 0" [ "$RC" -eq 0 ]
check "--recent 2: stderr empty" [ ! -s "$WORK/sj.err" ]
check "--recent 2: version 1, folders still there" jqt '.version == 1 and (.folders | length) == 2' <<<"$OUT"
check "--recent 2: newest two, newest first, lane tag, no duplicate" jqt '.recent | map({ts, agent, folder, exit, verify, dur_s, summary, title_ko, step}) == [
  {ts:"2026-11-29T05:00:00Z",agent:"implementer",folder:"main",exit:0,verify:"pass",dur_s:900,summary:"main work",title_ko:"본작업",step:1},
  {ts:"2026-11-29T04:00:00Z",agent:"implementer",folder:"#21",exit:5,verify:"fail",dur_s:400,summary:"lane work",title_ko:"작업",step:2}]' <<<"$OUT"
check "--recent 2: steps carried" jqt --argjson s "$S2" '.recent[0].steps == $s' <<<"$OUT"
sj status --json --all --recent 10
check "--recent 10: close events skipped, 4 runs" jqt '(.recent | length) == 4 and ([.recent[].agent] == ["implementer","implementer","reviewer","analyst"])' <<<"$OUT"
check "--recent: old row has null/empty step fields" jqt '.recent[3] | .title_ko == null and .steps == [] and .step == null and .verify == null and .folder == "main"' <<<"$OUT"
sj status --json --all --recent 1
check "--recent 1: one item" jqt '.recent | length == 1' <<<"$OUT"
sj -C "$RW" status --json --all --recent 1
check "--recent from a lane: reads the primary file" jqt '.recent[0].summary == "main work"' <<<"$OUT"
check "--recent writes nothing" cmp -s "$WORK/prog.before" .harness/progress.jsonl
sj status --json --all
check "no --recent: no recent key" jqt 'has("recent") | not' <<<"$OUT"
for bad in "--recent" "--recent 0" "--recent -1" "--recent abc" "--recent 2x" "--recent 1.5" "--recent 01" "--recent 1000000000000"; do
  sj status --json --all $bad
  check "bad '$bad': exit 1" [ "$RC" -eq 1 ]
  check "bad '$bad': no stdout" [ -z "$OUT" ]
  check "bad '$bad': usage on stderr" grep -q '^usage' "$WORK/sj.err"
done
sj status --json --recent 2
check "--recent without --all: usage error: exit 1" [ "$RC" -eq 1 ]
check "--recent without --all: usage error: no stdout" [ -z "$OUT" ]
sj status --all --recent 2
check "--recent without --json: usage error: exit 1" [ "$RC" -eq 1 ]
check "--recent without --json: usage error: no stdout" [ -z "$OUT" ]
sj status --recent 2
check "--recent alone: usage error: exit 1" [ "$RC" -eq 1 ]
check "--recent alone: usage error: no stdout" [ -z "$OUT" ]
sj status --json --all --recent 999999999999
check "--recent with 12 digits: accepted" jqt '(.recent | type) == "array"' <<<"$OUT"
# #431: BSD `tail -n N` on a pipe allocates for N lines; a shim records the -n value instead of letting 10^12 through
TS=$(mktemp -d); WORKS="$WORKS $TS"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/tail.args"\ncase "$2" in ?????*) exec /usr/bin/tail -n 1000 ;; esac\nexec /usr/bin/tail "$@"\n' "$TS" > "$TS/tail"; chmod +x "$TS/tail"
PATH="$TS:$PATH" sj status --json --all --recent 999999999999
check "--recent 12 digits: tail is handed the clamped count (1020), not 10^12" grep -qx -- '-n 1020' "$TS/tail.args"
check "--recent 12 digits: tail never sees a huge count" [ -z "$(grep -E -- '-n [0-9]{5,}' "$TS/tail.args")" ]
sj status --help
check "usage lists --recent" grep -q 'harness status \[--json \[--all \[--recent N\]\]\]' <<<"$OUT"
# golden: the recent document (paths normalised) is a second checked-in file; status-v1.json stays recent-free
RGOLD="$HERE/fixtures/status-v1-recent.json"
sj status --json --all --recent 3
jq -S --arg p "$RP" --arg w "$RW" '.folders[0].path = "/FIXTURE" | .folders[1].path = "/FIXTURE-LANE"' <<<"$OUT" > "$WORK/rgold.out"
if [ -n "${GOLDEN_UPDATE:-}" ]; then cp "$WORK/rgold.out" "$RGOLD"; fi
check "golden: status --json --all --recent 3 equals tests/fixtures/status-v1-recent.json" cmp -s "$WORK/rgold.out" "$RGOLD"
check "golden: status-v1.json has no recent" jqt 'has("recent") | not' < "$GOLD"

# #346: dash_step_fields (the row written at finish) ignores a .stream that still names the previous ask, as status does
DS=$(mktemp -d); WORKS="$WORKS $DS"
mkdir -p $DS/.harness/asks $DS/.harness/log
printf 'Read .harness/task-implementer.md and do it.\n' > $DS/.harness/asks/implementer.prompt
printf '# t\n\n## Steps\n1. one\n2. two\n' > $DS/.harness/task-implementer.md
printf 'new-1 100\n' > $DS/.harness/asks/implementer.current
printf 'old-1 .harness/log/old.jsonl\n' > $DS/.harness/asks/implementer.stream
printf '{"type":"assistant","message":{"id":"o1","content":[{"type":"text","text":"STEP 2"}]}}\n' > $DS/.harness/log/old.jsonl
step_fields_step() { ( . "$HERE/../lib/harness-headless.sh"; cd "$DS" && dash_step_fields implementer ) | jq -c .step; }
check "step fields: .stream names the previous ask -> step null" [ "$(step_fields_step)" = null ]
printf 'new-1 .harness/log/old.jsonl\n' > $DS/.harness/asks/implementer.stream
check "step fields: .stream names this ask -> its marker (the log is read at all)" [ "$(step_fields_step)" = 2 ]
# #405: hl_stream_of reads its argument, not the caller's `role`
printf 'new-1 .harness/log/new.jsonl\n' > $DS/.harness/asks/implementer.stream
printf '{"stream_log":".harness/log/old.jsonl"}\n' > $DS/.harness/asks/implementer.exit.json
printf 'rev-1 100\n' > $DS/.harness/asks/reviewer.current
stream_of_other_role() { ( . "$HERE/../lib/harness-headless.sh"; cd "$DS" && ASK_DIR=.harness/asks && role=reviewer && hl_stream_of implementer ); }
check "hl_stream_of: a caller whose role differs gets the argument's stream" [ "$(stream_of_other_role)" = .harness/log/new.jsonl ]

# #345: lane_mirror (the real function) tags a row with the band's folder text; status --recent shows it
setup
git init -q -b main . && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p .harness/asks; : > .harness/progress.jsonl
LP=$(pwd -P)
. "$HERE/../lib/harness-lane.sh"
write_progress_md() { :; }
mirror_in() { # mirror_in BRANCH-OR-"" DIRNAME -> one mirrored analyst row from that work folder
  local d="$(cd "$LP/.." && pwd -P)/lane-lb-$$-$2"   # resolved for the EXIT trap, as RW above
  WORKS="$WORKS $d"
  if [ -n "$1" ]; then git worktree add -q -b "$1" "$d"; else git worktree add -q --detach "$d"; fi
  ( cd "$d" && lane_mirror "{\"ts\":\"2026-11-29T0$3:00:00Z\",\"agent\":\"analyst\",\"exit\":0,\"summary\":\"$2\"}" )
}
mirror_in feat/21-x num 1
mirror_in feat/12abc-x mixed 2
mirror_in scratch plain 3
mirror_in "" detached 4
sj status --json --all --recent 4
check "recent folder: digits lane -> #21, else the band text (branch, or folder name when detached)" jqt '[.recent | reverse[] | .folder] == ["#21", "feat/12abc-x", "scratch", "lane-lb-'"$$"'-detached"]' <<<"$OUT"
printf '{"ts":"2026-11-29T05:00:00Z","agent":"analyst","exit":0,"lane":"old-id"}\n' >> .harness/progress.jsonl
sj status --json --all --recent 1
check "recent folder: an old non-numeric row without label keeps #<lane>" jqt '.recent[0].folder == "#old-id"' <<<"$OUT"

kill $SJ_LIVE $SJ_LIVE2 2>/dev/null; wait $SJ_LIVE $SJ_LIVE2 2>/dev/null

check_probe_stderr
echo "dash: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
