#!/bin/bash
# Tests for bin/harness-verify. Run: /bin/bash tests/verify.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
VERIFY="$HERE/../bin/harness-verify"
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
N=0

# newrepo -> sets R to a fresh git repo with one commit (cwd stays put)
newrepo() {
  N=$((N + 1))
  R="$ROOT/r$N"
  mkdir -p "$R"
  ( cd "$R" && git init -q && git config user.email t@t && git config user.name t \
      && echo seed > seed.txt && git add seed.txt && git -c core.hooksPath=/dev/null commit -q -m seed )
}

# hv ARGS... -> runs harness-verify inside $R; sets OUT (stdout) and RC
hv() { OUT=$(cd "$R" && /bin/bash "$VERIFY" "$@" 2>/dev/null </dev/null); RC=$?; }
# hvin JSON ARGS... -> same, with JSON on stdin
hvin() { local j=$1; shift; OUT=$(cd "$R" && printf '%s' "$j" | /bin/bash "$VERIFY" "$@" 2>/dev/null); RC=$?; }

cfg() { mkdir -p "$R/.claude"; printf '%s' "$1" > "$R/.claude/harness.json"; }
lcfg() { mkdir -p "$R/.harness"; printf '%s' "$1" > "$R/.harness/verify.local.json"; }
det() { hv detect; printf '%s' "$OUT" | jq -r "$1" 2>/dev/null; }
stopjson() { jq -n -c --arg c "$R" '{hook_event_name:"Stop",agent_type:"implementer",cwd:$c,stop_hook_active:false}'; }
postjson() { jq -n -c --arg c "$R" --arg t "$1" --arg f "$2" '{hook_event_name:"PostToolUse",agent_type:"implementer",cwd:$c,tool_name:$t,tool_input:{file_path:$f}}'; }
not_cmp() { ! cmp -s "$@"; }
not_out_has() { ! printf '%s' "$OUT" | grep -q -- "$1"; }
reason_grep() { printf '%s' "$OUT" | jq -r .reason | grep "$@"; }
not_reason_grep() { ! reason_grep "$@"; }
result() { jq -r ".$1" "$R/.harness/verify/implementer.json" 2>/dev/null; }

# --- detect: explicit config only, no auto-detection ---------------------------------
newrepo
hv detect
check "detect empty rc" [ "$RC" -eq 0 ]
check "detect empty format null" [ "$(det .format)" = null ]
check "detect empty lint null" [ "$(det .lint)" = null ]
check "detect empty test null" [ "$(det .test)" = null ]
check "detect default maxAttempts" [ "$(det .maxAttempts)" = 3 ]
OUT=$(cd "$R" && /bin/bash "$VERIFY" detect 2>&1 >/dev/null </dev/null)
check "detect unconfigured: no stderr warning (init prints it, #324)" [ -z "$OUT" ]

# project-type files are ignored
newrepo
printf 'fmt:\n\ttrue\nlint:\n\ttrue\ntest:\n\ttrue\n' > "$R/Makefile"
echo '{"scripts":{"format":"x","lint":"y","test":"z"}}' > "$R/package.json"
printf '[tool.ruff]\n[tool.pytest.ini_options]\n' > "$R/pyproject.toml"
echo '[package]' > "$R/Cargo.toml"; echo 'module x' > "$R/go.mod"
printf '#!/bin/bash\n# --test\n' > "$R/install.sh"; chmod +x "$R/install.sh"
check "no autodetect format" [ "$(det .format)" = null ]
check "no autodetect lint" [ "$(det .lint)" = null ]
check "no autodetect test" [ "$(det .test)" = null ]
OUT=$(cd "$R" && /bin/bash "$VERIFY" detect 2>&1 >/dev/null </dev/null)
check "detect autodetect-files: no stderr warning" [ -z "$OUT" ]

# configured: no hint on stderr
newrepo
cfg '{"test":"x"}'
OUT=$(cd "$R" && /bin/bash "$VERIFY" detect 2>&1 >/dev/null </dev/null)
check "detect configured: silent stderr" [ -z "$OUT" ]

# --- precedence: local > project ----------------------------------------------------
newrepo
cfg '{"test":"project-test","maxAttempts":5}'
check "project test" [ "$(det .test)" = project-test ]
check "key absent everywhere is null" [ "$(det .lint)" = null ]
check "project maxAttempts" [ "$(det .maxAttempts)" = 5 ]
lcfg '{"test":"local-test"}'
check "local beats project" [ "$(det .test)" = local-test ]
check "project still used when local lacks key" [ "$(det .maxAttempts)" = 5 ]
lcfg '{"test":null}'
check "null disables a step" [ "$(det .test)" = null ]
cfg '{"app":{"start":"npm run dev","url":"http://localhost:3000"}}'
check "app passes through" [ "$(det .app.url)" = "http://localhost:3000" ]
cfg 'not json'
rm "$R/.harness/verify.local.json"
check "invalid config ignored" [ "$(det .test)" = null ]

# --- run -----------------------------------------------------------------------------
newrepo
cfg '{"lint":"echo lint-ran {files}","test":"echo test-ran"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv run
check "run all rc" [ "$RC" -eq 0 ]
check "run all runs test" grep -q test-ran <<<"$OUT"
check "run all skips file-less lint when nothing changed" not_out_has lint-ran
hv run test
check "run test only" grep -q test-ran <<<"$OUT"
cfg '{"test":"echo broken; exit 3"}'
hv run test
check "run failing rc" [ "$RC" -eq 1 ]
check "run failing prints output" grep -q broken <<<"$OUT"
cfg '{"lint":"echo bad-lint; exit 1","test":"echo test-ran"}'
hv run all
check "run all stops at lint failure" [ "$RC" -eq 1 ]
cfg '{}'
hv run all
check "run nothing configured rc" [ "$RC" -eq 0 ]

# {files} with spaces
newrepo
echo x > "$R/a b.txt"; echo y > "$R/c.txt"
cfg '{"lint":"printf \"%s\\n\" {files} > files.out"}'
hv run lint
check "files: rc" [ "$RC" -eq 0 ]
check "files: name with space is one argument" grep -qx 'a b.txt' "$R/files.out"
check "files: other file" grep -qx 'c.txt' "$R/files.out"
check "files: .harness excluded" not_grep '^.harness' "$R/files.out"

# --- baseline ------------------------------------------------------------------------
newrepo
hv baseline
check "baseline rc" [ "$RC" -eq 0 ]
check "baseline writes base" [ -s "$R/.harness/verify/implementer.base" ]
check "baseline attempts 0" [ "$(cat "$R/.harness/verify/implementer.attempts")" = 0 ]
echo '{"status":"fail"}' > "$R/.harness/verify/implementer.json"
echo 2 > "$R/.harness/verify/implementer.attempts"
hv baseline
check "baseline resets attempts" [ "$(cat "$R/.harness/verify/implementer.attempts")" = 0 ]
check "baseline clears last result" [ ! -e "$R/.harness/verify/implementer.json" ]
hv baseline reviewer
check "baseline other agent" [ -s "$R/.harness/verify/reviewer.base" ]

# baseline after a fail keeps the original .base; pass/skipped/no json re-baselines
newrepo
hv baseline
cp "$R/.harness/verify/implementer.base" "$R/orig.base"
echo c > "$R/new.txt"
echo '{"status":"fail","attempts":2,"step":"test","tail":""}' > "$R/.harness/verify/implementer.json"
echo 2 > "$R/.harness/verify/implementer.attempts"
( cd "$R" && git add new.txt && git -c core.hooksPath=/dev/null commit -q -m moved )
hv baseline
check "baseline after fail keeps base" cmp -s "$R/orig.base" "$R/.harness/verify/implementer.base"
check "baseline after fail resets attempts" [ "$(cat "$R/.harness/verify/implementer.attempts")" = 0 ]
check "baseline after fail clears json" [ ! -e "$R/.harness/verify/implementer.json" ]
hv baseline
check "baseline with no json re-baselines" not_cmp "$R/orig.base" "$R/.harness/verify/implementer.base"
for st in pass skipped; do
  cp "$R/orig.base" "$R/.harness/verify/implementer.base"
  echo "{\"status\":\"$st\"}" > "$R/.harness/verify/implementer.json"
  hv baseline
  check "baseline after $st re-baselines" not_cmp "$R/orig.base" "$R/.harness/verify/implementer.base"
done
newrepo
mkdir -p "$R/.harness/verify"; echo '{"status":"fail"}' > "$R/.harness/verify/implementer.json"
hv baseline
check "baseline after fail without base creates one" [ -s "$R/.harness/verify/implementer.base" ]

# fail -> baseline -> stop with no new change still verifies and fails
newrepo
cfg '{"test":"exit 1","maxAttempts":1}'
hv baseline; echo c > "$R/new.txt"
hvin "$(stopjson)" stop
hvin "$(stopjson)" stop
check "fail recorded at cap" [ "$(result status)" = fail ]
hv baseline
hvin "$(stopjson)" stop
check "stop after re-ask without change: not skipped" [ "$(result status)" != skipped ]
check "stop after re-ask without change: blocks" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]

# --- stop ----------------------------------------------------------------------------
newrepo
cfg '{"test":"echo tests-ran"}'
hv baseline
hvin "$(stopjson)" stop
check "stop unchanged rc" [ "$RC" -eq 0 ]
check "stop unchanged allows" [ -z "$OUT" ]
check "stop unchanged status" [ "$(result status)" = skipped ]

echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop pass allows" [ -z "$OUT" ]
check "stop pass status" [ "$(result status)" = pass ]

newrepo
hv baseline
echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop no config allows" [ -z "$OUT" ]
check "stop no config: unconfigured" [ "$(result status)" = unconfigured ]

# configured but disabled / lint-only / docs-only without config (#324)
newrepo
cfg '{"test":false}'
hv baseline; echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop {test:false}: allows" [ -z "$OUT" ]
check "stop {test:false}: skipped" [ "$(result status)" = skipped ]
newrepo
cfg '{"lint":"true"}'
hv baseline; echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop lint-only config: pass, not unconfigured" [ "$(result status)" = pass ]
newrepo
lcfg '{"lint":false}'
hv baseline; echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop local {lint:false}: skipped" [ "$(result status)" = skipped ]
newrepo
hv baseline; mkdir -p "$R/docs"; echo d > "$R/docs/a.md"
hvin "$(stopjson)" stop
check "stop docs-only, no config: skipped (docs-only)" [ "$(result step)" = "skipped (docs-only)" ]
check "stop docs-only, no config: status skipped" [ "$(result status)" = skipped ]
newrepo
hv baseline
hvin "$(stopjson)" stop
check "stop unchanged, no config: skipped" [ "$(result status)" = skipped ]
newrepo
hv detect --quiet
check "detect --quiet unconfigured: rc 1" [ "$RC" -eq 1 ]
check "detect --quiet unconfigured: no output" [ -z "$OUT" ]
OUT=$(cd "$R" && /bin/bash "$VERIFY" detect --quiet 2>&1 </dev/null)
check "detect --quiet unconfigured: no stderr" [ -z "$OUT" ]
cfg '{"test":false}'
hv detect --quiet
check "detect --quiet {test:false}: rc 0" [ "$RC" -eq 0 ]
newrepo
cfg '{"lint":"x"}'
hv detect --quiet
check "detect --quiet lint-only: rc 0" [ "$RC" -eq 0 ]
newrepo
lcfg '{"test":"x"}'
hv detect --quiet
check "detect --quiet local config: rc 0" [ "$RC" -eq 0 ]

newrepo
cfg '{"test":"echo boom-output; exit 1","maxAttempts":2}'
mkdir -p "$R/.harness/reports"; echo report > "$R/.harness/reports/implementer.md"
hv baseline
echo change > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop fail rc" [ "$RC" -eq 0 ]
check "stop fail decision" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
check "stop fail reason has output" reason_grep -q boom-output
check "stop fail reason names step" reason_grep -q test
check "stop fail only decision+reason" [ "$(printf '%s' "$OUT" | jq -c 'keys')" = '["decision","reason"]' ]
check "stop fail deletes report" [ ! -e "$R/.harness/reports/implementer.md" ]
check "stop fail leaves no pending" [ ! -e "$R/.harness/reports/implementer.md.pending" ]
check "stop fail status" [ "$(result status)" = fail ]
check "stop fail step" [ "$(result step)" = test ]
check "stop fail attempts 1" [ "$(result attempts)" = 1 ]
hvin "$(stopjson)" stop
check "stop 2nd fail blocks" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
check "stop attempts 2" [ "$(result attempts)" = 2 ]
echo report > "$R/.harness/reports/implementer.md"
hvin "$(stopjson)" stop
check "stop cap allows" [ -z "$OUT" ]
check "stop cap keeps report" [ -e "$R/.harness/reports/implementer.md" ]
check "stop cap leaves no pending" [ ! -e "$R/.harness/reports/implementer.md.pending" ]
check "stop cap records fail" [ "$(result status)" = fail ]
check "stop cap attempts stay" [ "$(result attempts)" = 2 ]
hv baseline
check "baseline after cap resets" [ "$(cat "$R/.harness/verify/implementer.attempts")" = 0 ]

# stop: tail limited to 40 lines
newrepo
cfg '{"test":"seq 1 100; exit 1"}'
hv baseline; echo c > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop tail has last line" reason_grep -qx 100
check "stop tail drops early lines" not_reason_grep -qx 10
check "stop tail 40 lines in json" [ "$(result tail | wc -l | tr -d ' ')" -le 41 ]

# stop: lint failure reported before test; lint uses changed files
newrepo
cfg '{"lint":"grep -q ^ok {files}","test":"echo tests-ran"}'
hv baseline; echo nope > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop lint fail blocks" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
check "stop lint step" [ "$(result step)" = lint ]

# stop: report hidden while verifying, restored on pass
newrepo
cfg '{"test":"test ! -e .harness/reports/implementer.md && test -e .harness/reports/implementer.md.pending"}'
mkdir -p "$R/.harness/reports"; echo rep > "$R/.harness/reports/implementer.md"
hv baseline; echo c > "$R/new.txt"
hvin "$(stopjson)" stop
check "stop hides report while verifying" [ "$(result status)" = pass ]
check "stop pass restores report" [ "$(cat "$R/.harness/reports/implementer.md")" = rep ]
check "stop pass no pending" [ ! -e "$R/.harness/reports/implementer.md.pending" ]

# root = nearest .harness above the hook cwd, up to the git toplevel
# hvat DIR JSON ARGS... -> run as a worker with process cwd DIR
hvat() { local d=$1 j=$2; shift 2; OUT=$(cd "$d" && printf '%s' "$j" | HARNESS_ROLE=worker /bin/bash "$VERIFY" "$@" 2>/dev/null); RC=$?; }
stopat() { jq -n -c --arg c "$1" '{hook_event_name:"Stop",agent_type:"implementer",session_id:"s1",cwd:$c,stop_hook_active:false}'; }

# retro case: .harness at the toplevel, worker ended its turn in R/sub/deep
newrepo
mkdir -p "$R/sub/deep" "$R/.harness/asks" "$R/.harness/reports"
echo "ask1 100" > "$R/.harness/asks/implementer.current"; echo rep > "$R/.harness/reports/implementer.md"
cfg '{"test":"echo tests-ran"}'
hv baseline; echo c > "$R/new.txt"
hvat "$R" "$(stopat "$R/sub/deep")" stop
check "deep: result at .harness root" [ "$(result status)" = pass ]
ok=0; [ ! -e "$R/sub/.harness" ] && [ ! -e "$R/sub/deep/.harness" ] && ok=1
check "deep: no .harness in subdirs" [ "$ok" = 1 ]

# subdir conductor: .harness + config in R/pkg, hook cwd R/pkg/src
newrepo
mkdir -p "$R/pkg/src" "$R/pkg/.harness/asks" "$R/pkg/.harness/reports" "$R/pkg/.claude"
printf '%s' '{"test":"echo tests-ran > ran.out"}' > "$R/pkg/.claude/harness.json"
echo "ask2 100" > "$R/pkg/.harness/asks/implementer.current"; echo rep > "$R/pkg/.harness/reports/implementer.md"
hvat "$R/pkg" "" baseline
check "pkg: baseline in pkg" [ -s "$R/pkg/.harness/verify/implementer.base" ]
echo c > "$R/pkg/new.txt"
hvat "$R/pkg/src" "$(stopat "$R/pkg/src")" stop
check "pkg: config found, test ran in pkg" [ -s "$R/pkg/ran.out" ]
check "pkg: verify state in pkg" [ "$(jq -r .status "$R/pkg/.harness/verify/implementer.json")" = pass ]
check "pkg: nothing in toplevel .harness" [ ! -e "$R/.harness" ]
hvat "$R/pkg/src" "" detect
check "pkg: detect from src finds test" [ "$(printf '%s' "$OUT" | jq -r .test)" = "echo tests-ran > ran.out" ]

# no .harness up to the toplevel: root is the hook cwd
newrepo
mkdir -p "$R/sub/deep"
hvat "$R/sub/deep" "" baseline
check "none: state at hook cwd" [ -s "$R/sub/deep/.harness/verify/implementer.base" ]
ok=0; [ ! -e "$R/sub/.harness" ] && [ ! -e "$R/.harness" ] && ok=1
check "none: nothing above" [ "$ok" = 1 ]

# stray .harness (config only, no asks/) in a subdir must not capture the root
newrepo
mkdir -p "$R/tests/.harness" "$R/.harness/asks" "$R/.harness/reports" "$R/.claude"
echo '{}' > "$R/tests/.harness/config.json"
printf '%s' '{"test":"false"}' > "$R/.claude/harness.json"
echo "ask3 100" > "$R/.harness/asks/implementer.current"; echo rep > "$R/.harness/reports/implementer.md"
hvat "$R" "" baseline
echo c > "$R/new.txt"
hvat "$R/tests" "$(stopat "$R/tests")" stop
check "stray: failing test blocks (config from real root)" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
check "stray: state at real root" [ "$(jq -r .status "$R/.harness/verify/implementer.json")" = fail ]
check "stray: no verify dir in stray" [ ! -e "$R/tests/.harness/verify" ]
printf '%s' '{"test":"true"}' > "$R/.claude/harness.json"
echo rep > "$R/.harness/reports/implementer.md"  # the worker rewrites the report after the block
hvat "$R/tests" "$(stopat "$R/tests")" stop
check "stray: no done dir anywhere" bash -c '[ ! -e "$1/.harness/done" ] && [ ! -e "$1/tests/.harness/done" ]' _ "$R"

# stop: staged at baseline, edited + re-added -> must run
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
echo v1 > "$R/st.txt"; ( cd "$R" && git add st.txt )
hv baseline
echo v2 > "$R/st.txt"; ( cd "$R" && git add st.txt )
hvin "$(stopjson)" stop
check "staged edit: not skipped" [ "$(result status)" = pass ]
check "staged edit: test ran" [ -s "$R/ran.out" ]

# stop: implementer committed (HEAD moved) still counts as changed
newrepo
cfg '{"lint":"printf \"%s\\n\" {files} > files.out","test":"echo tests-ran > ran.out"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv baseline
echo c > "$R/c.txt"; ( cd "$R" && git add c.txt && git -c core.hooksPath=/dev/null commit -q -m work )
hvin "$(stopjson)" stop
check "committed: not skipped" [ "$(result status)" = pass ]
check "committed: test ran" [ -s "$R/ran.out" ]
check "committed: committed file linted" grep -qx 'c.txt' "$R/files.out"

# baseline clears stale result even outside git
N=$((N + 1)); R="$ROOT/nogitb$N"; mkdir -p "$R/.harness/verify"
echo '{"status":"fail"}' > "$R/.harness/verify/implementer.json"
hv baseline
check "baseline non-repo clears stale result" [ ! -e "$R/.harness/verify/implementer.json" ]

# run all: files versus merge base of --base, plus dirty
newrepo
cfg '{"lint":"printf \"%s\\n\" {files} > files.out","test":"echo test-ran"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg && git branch -M main && git checkout -q -b feat )
echo a > "$R/committed.txt"; ( cd "$R" && git add committed.txt && git -c core.hooksPath=/dev/null commit -q -m c )
echo d > "$R/dirty.txt"
hv run all
check "run all: committed file linted" grep -qx committed.txt "$R/files.out"
check "run all: dirty file linted" grep -qx dirty.txt "$R/files.out"
check "run all: seed not linted" not_grep seed "$R/files.out"
( cd "$R" && git checkout -q -b other main~0 ) 
hv run all --base feat
check "run --base: committed on base not linted" not_grep committed "$R/files.out"
( cd "$R" && git checkout -q feat && rm dirty.txt )
rm -f "$R/files.out"
hv run all --base feat
check "run empty list: test still runs" grep -q test-ran <<<"$OUT"
check "run empty list: lint not run" [ ! -e "$R/files.out" ]
OUT=$(cd "$R" && /bin/bash "$VERIFY" run all --base feat 2>&1 >/dev/null </dev/null)
check "run empty list: says so on stderr" grep -qi 'no changed files' <<<"$OUT"

# {files} is never filtered by extension
newrepo
echo a > "$R/a.py"; echo b > "$R/b.md"
cfg '{"lint":"printf \"%s\\n\" {files} > files.out"}'
hv run lint
check "explicit lint unfiltered" grep -qx b.md "$R/files.out"
check "explicit lint all files" grep -qx a.py "$R/files.out"

# --base: unresolvable ref -> exit 2; main missing -> master -> error
newrepo
cfg '{"test":"echo test-ran"}'
( cd "$R" && git branch -M master )
hv run all
check "run default base falls back to master" [ "$RC" -eq 0 ]
hv run all --base nosuchref
check "run bad --base exits 2" [ "$RC" -eq 2 ]
OUT=$(cd "$R" && /bin/bash "$VERIFY" run all --base nosuchref 2>&1 >/dev/null </dev/null)
check "run bad --base names ref" grep -q nosuchref <<<"$OUT"
( cd "$R" && git branch -M trunk )
hv run all
check "run no main/master exits 2" [ "$RC" -eq 2 ]

# stop with an interrupted hook leaves .pending (harness handles it); nothing configured -> unconfigured
newrepo
hv baseline; echo c > "$R/new.txt"
mkdir -p "$R/.harness/reports"; echo rep > "$R/.harness/reports/implementer.md"
hvin "$(stopjson)" stop
check "stop nothing configured: allows" [ -z "$OUT" ]
check "stop nothing configured: unconfigured" [ "$(result status)" = unconfigured ]
check "stop nothing configured: report kept" [ -e "$R/.harness/reports/implementer.md" ]

# stop: not a git repo -> skipped, allowed
N=$((N + 1)); R="$ROOT/nogit$N"; mkdir -p "$R"
cfg '{"test":"exit 1"}'
hvin "$(stopjson)" stop
check "stop non-repo allows" [ -z "$OUT" ] 
check "stop non-repo rc" [ "$RC" -eq 0 ]

# --- format (PostToolUse) ---------------------------------------------------------------
newrepo
echo base > "$R/x.txt"
cfg '{"format":"echo formatted >> {files}","lint":"grep -q formatted {files}"}'
hvin "$(postjson Write "$R/x.txt")" format
check "format rc" [ "$RC" -eq 0 ]
check "format passing lint is silent" [ -z "$OUT" ]
check "format ran on the file" grep -qx formatted "$R/x.txt"
cfg '{"format":"true","lint":"echo LINT-ERR-1; echo LINT-ERR-2; exit 1 #{files}"}'
hvin "$(postjson Edit "$R/x.txt")" format
check "format lint failure blocks" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
check "format lint reason" reason_grep -q LINT-ERR-2
check "format lint only decision+reason" [ "$(printf '%s' "$OUT" | jq -c 'keys')" = '["decision","reason"]' ]
hvin "$(postjson MultiEdit "$R/x.txt")" format
check "format MultiEdit handled" [ "$(printf '%s' "$OUT" | jq -r .decision)" = block ]
cfg '{"format":"echo SHOULD-NOT-RUN >> {files}"}'
hvin "$(postjson Read "$R/x.txt")" format
check "format ignores other tools" [ -z "$OUT" ] 
check "format ignored tool leaves file" not_grep SHOULD-NOT-RUN "$R/x.txt"
cfg '{"lint":"echo ran-full-lint; exit 1"}'
hvin "$(postjson Write "$R/x.txt")" format
check "format skips lint without {files}" [ -z "$OUT" ]
cfg '{}'
hvin "$(postjson Write "$R/x.txt")" format
check "format no config silent" [ -z "$OUT" ]
hvin "$(postjson Write "$R/missing.txt")" format
check "format missing file silent" [ -z "$OUT" ]
hvin "$(postjson Write "/etc/hosts")" format
check "format outside repo silent" [ -z "$OUT" ]
echo q > "$R/f q.txt"
cfg '{"format":"echo ok >> {files}"}'
hvin "$(postjson Write "$R/f q.txt")" format
check "format quotes file with space" grep -qx ok "$R/f q.txt"
hv format x.txt
check "format with file argument" [ "$RC" -eq 0 ]

# --- jq missing never blocks ------------------------------------------------------------
newrepo
JB=$(mktemp -d); for b in cat sed awk tr; do ln -s "$(command -v $b)" "$JB/$b"; done
OUT=$(cd "$R" && printf '{}' | PATH="$JB" /bin/bash "$VERIFY" stop 2>&1); RC=$?
check "no jq rc 0" [ "$RC" -eq 0 ]
check "no jq one stderr line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]
check "no jq mentions jq" grep -q jq <<<"$OUT"
rm -rf "$JB"

# --- `done` is a no-op ---------------------------------------------------------------------
hvw() { local j=$1; shift; OUT=$(cd "$R" && printf '%s' "$j" | HARNESS_ROLE=worker /bin/bash "$VERIFY" "$@" 2>/dev/null); RC=$?; }
newrepo
hvw '{"cwd":"'"$R"'"}' done bogus
check "done: unknown role ignored" [ "$RC" -eq 0 ]

# missing .current -> exit 0
newrepo
ERR=$(cd "$R" && printf '{"cwd":"%s"}' "$R" | HARNESS_ROLE=worker /bin/bash "$VERIFY" done analyst 2>&1 >/dev/null); RC=$?
check "done: missing .current exits 0" [ "$RC" -eq 0 ]

# --- stop: docs-only / .harness-only changes skip the suite -------------------------
# docs-only ask: skipped (docs-only), test not run
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv baseline
mkdir -p "$R/docs/superpowers" "$R/.harness"; echo n > "$R/docs/superpowers/plan.md"; echo r > "$R/.harness/note.md"
hvin "$(stopjson)" stop
check "docs-only: allows" [ -z "$OUT" ]
check "docs-only: skipped" [ "$(result status)" = skipped ]
check "docs-only: step label" [ "$(result step)" = "skipped (docs-only)" ]
check "docs-only: test not run" [ ! -e "$R/ran.out" ]

# docs-only but committed (HEAD moved) and a deleted file: still docs-only
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
mkdir -p "$R/docs"; echo d > "$R/docs/old.md"
( cd "$R" && git add .claude docs && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv baseline
echo d2 > "$R/docs/new.md"; rm "$R/docs/old.md"
( cd "$R" && git add -A docs && git -c core.hooksPath=/dev/null commit -q -m docs )
hvin "$(stopjson)" stop
check "docs-only committed+deleted: skipped" [ "$(result step)" = "skipped (docs-only)" ]
check "docs-only committed+deleted: test not run" [ ! -e "$R/ran.out" ]

# source changes made in an EARLIER ask (before this baseline) do not count
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
mkdir -p "$R/bin"; echo s > "$R/bin/tool"
( cd "$R" && git add .claude bin && git -c core.hooksPath=/dev/null commit -q -m earlier )
hv baseline
mkdir -p "$R/docs"; echo n > "$R/docs/n.md"
hvin "$(stopjson)" stop
check "earlier-ask source: docs-only skip" [ "$(result step)" = "skipped (docs-only)" ]

# commit-only ask: nothing since baseline but HEAD moved with earlier uncommitted src -> full run
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
mkdir -p "$R/bin"; echo s > "$R/bin/tool"
hv baseline
( cd "$R" && git add bin && git -c core.hooksPath=/dev/null commit -q -m 'commit earlier work' )
hvin "$(stopjson)" stop
check "commit-only of src: full run" [ "$(result status)" = pass ]
check "commit-only of src: test ran" [ -s "$R/ran.out" ]

# rename of a source file into docs/ (committed, then staged): the old path counts -> full run
for mode in committed staged; do
  newrepo
  cfg '{"test":"echo tests-ran > ran.out"}'
  mkdir -p "$R/bin" "$R/docs"; echo s > "$R/bin/x.sh"
  ( cd "$R" && git add .claude bin && git -c core.hooksPath=/dev/null commit -q -m cfg )
  hv baseline
  ( cd "$R" && git mv bin/x.sh docs/x.sh )
  [ "$mode" = committed ] && ( cd "$R" && git -c core.hooksPath=/dev/null commit -q -m mv )
  hvin "$(stopjson)" stop
  check "rename src->docs ($mode): full run" [ "$(result status)" = pass ]
  check "rename src->docs ($mode): test ran" [ -s "$R/ran.out" ]
done

# subdir ROOT (repo/pkg): pkg/docs only -> docs-only; untracked file outside ROOT -> full run
for outside in 0 1; do
  newrepo
  REPO=$R; R="$REPO/pkg"; mkdir -p "$R"
  cfg '{"test":"echo tests-ran > ran.out"}'
  ( cd "$REPO" && git add pkg && git -c core.hooksPath=/dev/null commit -q -m cfg )
  hv baseline
  mkdir -p "$R/docs"; echo n > "$R/docs/x.md"
  [ "$outside" = 1 ] && { mkdir -p "$REPO/bin"; echo s > "$REPO/bin/new.sh"; }
  hvin "$(stopjson)" stop
  if [ "$outside" = 0 ]; then
    check "subdir root, docs only: skipped" [ "$(result step)" = "skipped (docs-only)" ]
  else
    check "subdir root, outside file: full run" [ "$(result status)" = pass ]
    check "subdir root, outside file: test ran" [ -s "$R/ran.out" ]
  fi
done
R=$REPO

# docs/wiki change: only wiki-lint runs; a bad page fails like a test failure
newrepo
cfg '{"test":"echo tests-ran > ran.out","maxAttempts":1}'
mkdir -p "$R/docs/wiki"
printf '# Wiki index\n' > "$R/docs/wiki/index.md"
( cd "$R" && git add .claude docs && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv baseline
printf 'no frontmatter\n' > "$R/docs/wiki/bad.md"
hvin "$(stopjson)" stop
check "wiki bad page: blocks or fails" [ "$(result status)" = fail ]
check "wiki bad page: step wiki-lint" [ "$(result step)" = wiki-lint ]
check "wiki bad page: test not run" [ ! -e "$R/ran.out" ]
rm "$R/docs/wiki/bad.md"; echo more >> "$R/docs/wiki/index.md"
hv baseline
echo more >> "$R/docs/wiki/index.md"
hvin "$(stopjson)" stop
check "wiki good: skipped" [ "$(result step)" = "skipped (docs-only)" ]
check "wiki good: test not run" [ ! -e "$R/ran.out" ]

# mixed docs + bin: full run
newrepo
cfg '{"test":"echo tests-ran > ran.out"}'
( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
hv baseline
mkdir -p "$R/docs" "$R/bin"; echo n > "$R/docs/n.md"; echo s > "$R/bin/tool"
hvin "$(stopjson)" stop
check "mixed: pass" [ "$(result status)" = pass ]
check "mixed: test ran" [ -s "$R/ran.out" ]

# agents md / AGENTS.md / README.md are not docs: full run
for p in claude/agents/x.md AGENTS.md README.md; do
  newrepo
  cfg '{"test":"echo tests-ran > ran.out"}'
  ( cd "$R" && git add .claude && git -c core.hooksPath=/dev/null commit -q -m cfg )
  hv baseline
  mkdir -p "$R/$(dirname "$p")"; echo n > "$R/$p"
  hvin "$(stopjson)" stop
  check "non-docs $p: test ran" [ -s "$R/ran.out" ]
done

# --- report gate: a harness ask must end with a fresh report (2 blocks max) -----------
rg_setup() { newrepo; mkdir -p "$R/.harness/asks" "$R/.harness/reports"; printf 'id1 100\n' > "$R/.harness/asks/implementer.current"; printf '%s\ndo it\n' "${1:-}" > "$R/.harness/asks/implementer.prompt"; }
rg_setup
hvin "$(stopjson)" stop
check "report gate: missing report blocks" reason_grep -q 'reports/implementer.md'
echo "# r" > "$R/.harness/reports/implementer.md"
hvin "$(stopjson)" stop
check "report gate: fresh report allowed" not_out_has '"block"'
check "report gate: report kept" [ -f "$R/.harness/reports/implementer.md" ]
rg_setup "[no-report]"
hvin "$(stopjson)" stop
check "report gate: [no-report] not blocked" not_out_has '"block"'
rg_setup
hvin "$(stopjson)" stop; b1=$OUT
hvin "$(stopjson)" stop; b2=$OUT
hvin "$(stopjson)" stop
check "report gate: first stop blocks" [ -n "$b1" ]
check "report gate: second stop blocks" [ -n "$b2" ]
check "report gate: third stop not blocked" not_out_has '"block"'
rg_setup
echo old > "$R/.harness/reports/implementer.md"; touch -t 200001010000 "$R/.harness/reports/implementer.md"
hvin "$(stopjson)" stop
check "report gate: stale report blocks" reason_grep -q 'reports/implementer.md'

# analyst / reviewer wire `done <role>`: the gate must run there too, counter per ask id
for role in analyst reviewer; do
  newrepo; mkdir -p "$R/.harness/asks" "$R/.harness/reports"
  printf 'id1 100\n' > "$R/.harness/asks/$role.current"; printf 'look\n' > "$R/.harness/asks/$role.prompt"
  dj=$(jq -n -c --arg c "$R" --arg a "$role" '{hook_event_name:"Stop",agent_type:$a,cwd:$c}')
  hvin "$dj" done "$role"
  check "report gate $role: missing report blocks" reason_grep -q "reports/$role.md"
  echo "# r" > "$R/.harness/reports/$role.md"
  hvin "$dj" done "$role"
  check "report gate $role: written allowed" not_out_has '"block"'
  rm -f "$R/.harness/reports/$role.md"
  printf 'id2 200\n' > "$R/.harness/asks/$role.current"
  hvin "$dj" done "$role"
  check "report gate $role: counter per ask id" reason_grep -q "reports/$role.md"
  hvin "$dj" done "$role"; hvin "$dj" done "$role"
  check "report gate $role: capped at 2 blocks" not_out_has '"block"'
done

# [no-report] inside the brief an instruction points at, and inline
rg_setup; mkdir -p "$R/.harness"; printf 'x\n[no-report]\n' > "$R/.harness/task-implementer.md"
printf 'Read .harness/task-implementer.md and do it.\n' > "$R/.harness/asks/implementer.prompt"
hvin "$(stopjson)" stop
check "report gate: [no-report] in brief honoured" not_out_has '"block"'
rg_setup; printf 'x\n' > "$R/.harness/task-implementer.md"
printf 'Read .harness/task-implementer.md and do it.\n' > "$R/.harness/asks/implementer.prompt"
hvin "$(stopjson)" stop
check "report gate: brief without [no-report] blocks" reason_grep -q 'reports/implementer.md'

# a brief that merely mentions the marker mid-sentence does not opt out
rg_setup; printf 'never write [no-report] here\nmore [no-report] text\n' > "$R/.harness/task-implementer.md"
printf 'Read .harness/task-implementer.md and do it.\n' > "$R/.harness/asks/implementer.prompt"
hvin "$(stopjson)" stop
check "report gate: brief mentioning [no-report] mid-sentence blocks" reason_grep -q 'reports/implementer.md'
# nor does an instruction that mentions it mid-sentence (even on a later line)
rg_setup; printf 'do it, do not use [no-report] here\n[no-report]x is not it\nsay [no-report]\n' > "$R/.harness/asks/implementer.prompt"
hvin "$(stopjson)" stop
check "report gate: instruction mentioning [no-report] mid-sentence blocks" reason_grep -q 'reports/implementer.md'

# --- pass records, push gate, Stop reuse (#324 stage 2) -----------------------------
pgjson() { jq -n -c --arg c "$R" --arg cmd "$1" '{hook_event_name:"PreToolUse",agent_type:"implementer",cwd:$c,tool_name:"Bash",tool_input:{command:$cmd}}'; }
pg() { hvin "$(pgjson "$1")" pushgate; }
denied() { printf '%s' "$OUT" | grep -q '"permissionDecision":"deny"'; }
not_denied() { ! denied; }
pgrepo() { newrepo; lcfg '{"lint":"true","test":"echo t >> .harness/count"}'; ( cd "$R" && git checkout -q -b feat/x ); }
passes() { cat "$R/.git/harness/verify.passes" 2>/dev/null; }
count() { wc -l < "$R/.harness/count" 2>/dev/null | tr -d ' '; }

pgrepo
pg 'git push origin feat/x'
check "pushgate: no record denies" denied
check "pushgate: deny reason names harness-verify run" bash -c 'printf %s "$1" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -qF "run \`harness-verify run\` first (records a pass for this tree)"' _ "$OUT"
check "pushgate: deny is exit 0 JSON" [ "$RC" -eq 0 ]
hv run
check "run all passes" [ "$RC" -eq 0 ]
check "run records one line: tree cfg epoch ask-id" bash -c '[ "$(wc -l < "$1" | tr -d " ")" = 1 ] && awk "NF==4 && \$1 ~ /^[0-9a-f]{40}\$/ && \$2 ~ /^[0-9]+\$/ && \$3 ~ /^[0-9]+\$/ && \$4 == \"-\"" "$1" | grep -q .' _ "$R/.git/harness/verify.passes"
check "records file is not in the work tree" bash -c '[ -z "$(cd "$1" && git status --porcelain --ignored | grep -F harness/verify.passes)" ]' _ "$R"
pg 'git push origin feat/x'
check "pushgate: recorded tree allowed" not_denied
check "pushgate: recorded tree allowed silently" [ -z "$OUT" ]
pg 'git push'
check "pushgate: default HEAD allowed after run" not_denied
pg 'git status'
check "pushgate: non-push command ignored" not_denied
pg 'cd sub && git -c push.default=simple push origin feat/x'
check "pushgate: -c option and chained command parsed" not_denied
# dirty tree but HEAD tree recorded: the pushed tree is HEAD's
echo dirty > "$R/dirty.txt"
pg 'git push origin feat/x'
check "pushgate: dirty tree, HEAD tree recorded: allowed" not_denied
# an edit committed after the run
( cd "$R" && echo more > more.txt && git add more.txt && git -c core.hooksPath=/dev/null commit -q -m more )
pg 'git push origin feat/x'
check "pushgate: edit + commit after the run denied" denied
pg 'git push'
check "pushgate: HEAD after the commit denied" denied
# another branch: feat/x still recorded? no: feat/x moved. A branch that stayed on the recorded tree resolves by name
( cd "$R" && git branch -q old HEAD~1 && mkdir -p sub )
pg 'git push origin old'
check "pushgate: branch on the recorded tree allowed though HEAD is not" not_denied
pg 'git -C sub push origin old'
check "pushgate: git -C sub push origin old resolves old" not_denied
pg 'git -C sub push origin feat/x'
check "pushgate: git -C sub push origin feat/x denied (HEAD tree unrecorded)" denied
pg 'git push origin old:refs/heads/other'
check "pushgate: src:dst resolves src" not_denied
pg 'git push origin feat/x:refs/heads/other'
check "pushgate: src:dst with unrecorded src denied" denied
pg 'git push origin --delete old'
check "pushgate: --delete allowed" not_denied
pg 'git push origin :old'
check "pushgate: :dst allowed" not_denied
pg 'git push origin --tags'
check "pushgate: --tags alone allowed" not_denied
# config change invalidates records
lcfg '{"lint":"true","test":"echo changed >> .harness/count"}'
pg 'git push origin old'
check "pushgate: config change denies a recorded tree" denied
# test disabled / unconfigured: allowed
pgrepo; lcfg '{"test": false}'
pg 'git push origin feat/x'
check "pushgate: test false allowed" not_denied
pgrepo; rm -f "$R/.harness/verify.local.json"
pg 'git push origin feat/x'
check "pushgate: unconfigured allowed" not_denied
# a stray untracked file: the record would cover the working tree, not the pushed ref
pgrepo; echo stray > "$R/stray.txt"
pg 'git push origin feat/x'
check "pushgate: untracked file denies" denied
check "pushgate: dirty deny names the difference and the way out" bash -c 'r=$(printf %s "$1" | jq -r .hookSpecificOutput.permissionDecisionReason); printf %s "$r" | grep -qF "the working tree differs from feat/x (uncommitted or untracked files): commit them, or \`git stash -u\`, run \`harness-verify run\`, push, then \`git stash pop\`"' _ "$OUT"
hv run
pg 'git push origin feat/x'
check "pushgate: run on the dirty tree still denies (record is for the working tree)" denied
( cd "$R" && git stash -u -q -m pgtest )
hv run
pg 'git push origin feat/x'
check "pushgate: after stash -u and run: allowed" not_denied
( cd "$R" && git stash pop -q )
pgrepo; echo edit >> "$R/seed.txt"
pg 'git push'
check "pushgate: uncommitted edit: differs reason" bash -c 'printf %s "$1" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -qF "the working tree differs from HEAD"' _ "$OUT"
pgrepo
pg 'git push origin feat/x'
check "pushgate: clean tree without a record keeps the run-first reason" bash -c 'printf %s "$1" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -qF "run \`harness-verify run\` first (records a pass for this tree)"' _ "$OUT"
check "pushgate: clean tree reason has no differs text" bash -c '! printf %s "$1" | grep -qF differs' _ "$OUT"
# Stop reuses a record
pgrepo
hvin "$(stopjson)" stop
check "stop without a record runs the test" [ "$(count)" = 1 ]
check "stop pass writes a record" [ "$(passes | wc -l | tr -d ' ')" = 1 ]
hv run
check "stop's and run's records agree on tree and cfg" bash -c '[ "$(wc -l < "$1" | tr -d " ")" = 2 ] && [ "$(cut -d" " -f1,2 "$1" | sort -u | wc -l | tr -d " ")" = 1 ]' _ "$R/.git/harness/verify.passes"
pgrepo; echo edit > "$R/f.txt"
hv run
check "run on a dirty tree records the working tree" [ "$(passes | wc -l | tr -d ' ')" = 1 ]
n=$(count)
hvin "$(stopjson)" stop
check "stop after run on the same tree does not run the test" [ "$(count)" = "$n" ]
check "stop after run writes pass" [ "$(result status)" = pass ]
check "stop after run: step reused" [ "$(result step)" = reused ]
check "stop after run does not block" not_out_has '"block"'
echo edit2 >> "$R/f.txt"
hvin "$(stopjson)" stop
check "stop after a further edit runs the test again" [ "$(count)" = $((n + 1)) ]
# a failing run records nothing
pgrepo; lcfg '{"test":"false"}'
hv run
check "failing run: rc 1" [ "$RC" -eq 1 ]
check "failing run records nothing" [ -z "$(passes)" ]

# --- has-pass: the gate's read-only record check (#324 stage 3) -----------------------
pgrepo
hv has-pass feat/x
check "has-pass: no record -> 1" [ "$RC" -eq 1 ]
hv run
HP_N=$(count)
hv has-pass feat/x
check "has-pass: recorded tree -> 0" [ "$RC" -eq 0 ]
hv has-pass
check "has-pass: default ref is HEAD -> 0" [ "$RC" -eq 0 ]
check "has-pass: silent" [ -z "$OUT" ]
hv has-pass no-such-ref
check "has-pass: unresolvable ref -> 2" [ "$RC" -eq 2 ]
( cd "$R" && echo x > more.txt && git add more.txt && git -c core.hooksPath=/dev/null commit -q -m more )
hv has-pass HEAD
check "has-pass: unrecorded commit -> 1" [ "$RC" -eq 1 ]
hv has-pass HEAD~1
check "has-pass: older recorded tree -> 0" [ "$RC" -eq 0 ]
lcfg '{"lint":"true","test":"echo changed >> .harness/count"}'
hv has-pass HEAD~1
check "has-pass: config change -> 1" [ "$RC" -eq 1 ]
lcfg '{"test": false}'
hv has-pass HEAD
check "has-pass: test false -> 0" [ "$RC" -eq 0 ]
rm -f "$R/.harness/verify.local.json"
hv has-pass HEAD
check "has-pass: unconfigured -> 0" [ "$RC" -eq 0 ]
check "has-pass runs nothing" [ "$(count)" = "$HP_N" ]
NOGIT=$(mktemp -d); OUT=$(cd "$NOGIT" && /bin/bash "$VERIFY" has-pass 2>/dev/null); RC=$?; rm -rf "$NOGIT"
check "has-pass: not a git repo -> 2" [ "$RC" -eq 2 ]

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
