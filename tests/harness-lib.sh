# Shared helpers for the harness*.test.sh suites (sourced, not a suite itself).
# Sourcing suite must `set -u` first; $0 is then that suite, so HERE is tests/.
HERE=$(cd "$(dirname "$0")" && pwd)
HARNESS="$HERE/../bin/harness"
pass=0
fail=0

# `harness init` creates GitHub labels (#390), so no suite may find the real gh: the fake one is on PATH
# for all of them (a suite with its own fake puts that one ahead).
export PATH="$HERE/fake-gh:$PATH"

# hinit — make the current dir a harness checkout (what `harness init` does, minus the agent
# settings); ask refuses without it. Leaves OUT/RC alone.
hinit() { env -u HARNESS_ROLE /bin/bash "$HARNESS" init --no-agent >/dev/null 2>&1; }

# fresh WORK FAKE_DIR per case; every case starts as an initialised checkout (hinit); all of them removed on exit
WORKS=""
trap 'cd / && for d in $WORKS; do rm -rf "$d"; done' EXIT

setup() {
  WORK=$(mktemp -d)
  WORKS="$WORKS $WORK"
  export FAKE_DIR="$WORK/fake"
  export FAKE_LOG="$WORK/claude.log"
  mkdir -p "$FAKE_DIR"
  # run/hrun give harness a fake HOME: `ask` reads $HOME/.claude/settings.json (hook paths, #413), never the real one
  FAKE_HOME="$WORK/home"
  : > "$FAKE_LOG"
  unset FAKE_PROMPT_HOOK
  export HARNESS_POLL_SEC=0.2
  cd "$WORK" || exit 1
  hinit
}

# run ARGS... -> sets OUT, RC  (killed by SIGALRM after 10s so a hang fails fast)
# Suites that never call setup() get an empty fake home, so the hook-file check (#413) never reads the real ~/.claude.
FAKE_HOME="${FAKE_HOME:-/nonexistent-harness-test-home}"
GUARD="perl -e alarm(10);exec(@ARGV)"
run() {
  OUT=$(HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 PATH="$HERE/../bin:$PATH" probe_split $GUARD env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@")
  RC=$?
}

# hrun ARGS... -> OUT, RC. Like run(), with the fake claude (and $EXTRA_PATH, e.g. a fake gh dir) on PATH,
# a 60 s alarm (HRUN_ALARM_S) and HARNESS_HL_START_S=${HRUN_START_S:-5}.
FAKE_CLAUDE="$HERE/fake-claude"
hrun() {
  OUT=$(HOME="$FAKE_HOME" HARNESS_POLL_SEC=0.2 HARNESS_HL_START_S=${HRUN_START_S:-5} \
    PATH="${EXTRA_PATH:+$EXTRA_PATH:}$FAKE_CLAUDE:$HERE/../bin:$PATH" probe_split perl -e 'alarm($ENV{HRUN_ALARM_S} || 60);exec(@ARGV)' \
    env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@")
  RC=$?
}
# Probe stderr (#548, as tests/gate.test.sh does): a probe that lost the tools of its stub PATH dir can still pass.
# A suite calls probe_stderr after sourcing. It sends the stderr of its stub-PATH probes to PROBE_ERR (run and hrun
# do it themselves) and calls check_probe_stderr before its summary line.
PROBE_ERR=
probe_stderr() { PROBE_ERR=${1:-$(mktemp)}; : >>"$PROBE_ERR"; WORKS="$WORKS $PROBE_ERR $PROBE_ERR.ran"; } # [FILE] — pass a file under the dir of a suite that replaces the EXIT trap
# TEXT... — stderr a probe already captured, less the lines that match PROBE_SKIP (ERE); then the logs its run left.
# PROBE_ERR.ran records that a probe got here: a probe with no stderr writes nothing to PROBE_ERR.
probe_err() {
  [ -n "$PROBE_ERR" ] || return 0
  : >>"$PROBE_ERR.ran"
  [ -z "$*" ] || printf '%s\n' "$@" | command -p grep -Ev -- "${PROBE_SKIP:-^\$}" >>"$PROBE_ERR"
  probe_logs
}
# The detached runner writes its stderr to <role>.runner.log and claude's goes to <role>.err: no OUT holds them.
# probe_err reads them after each probe: the next run of a role overwrites <role>.err, and a suite may remove the
# folder before check_probe_stderr. PROBE_LOG_SKIP (ERE) names the lines that a suite's killed or failing runs print.
# A log line that PROBE_ERR already holds is not added again.
# Gap: a second run of a role within one probe truncates <role>.err (`2> "$errf"` in bin/harness-run), so the first
# run's .err is not read.
probe_logs() {
  command -p find $WORKS -type f \( -path '*/.harness/asks/*.runner.log' -o -path '*/.harness/asks/*.err' \) -exec /bin/cat {} + 2>/dev/null |
    command -p grep -Ev -- "${PROBE_LOG_SKIP:-^\$}" |
    command -p awk 'FILENAME != "-" { seen[$0] = 1; next } !seen[$0]++' "$PROBE_ERR" - >>"$PROBE_ERR"
  return 0
}
# CMD... — for a caller that reads stdout alone: stdout passes through, stderr goes to probe_err.
probe_cmd() { local e rc; { e=$("$@" 2>&1 >&3 3>&-); rc=$?; } 3>&1; probe_err "$e"; return $rc; }
# CMD... — for OUT=$(probe_split CMD): prints CMD's stderr, then its stdout, and collects only the stderr.
probe_split() {
  [ -n "$PROBE_ERR" ] || { "$@" 2>&1; return; }
  local t o e rc
  t=$(command -p mktemp "$PROBE_ERR.XXXXXX") || return 125
  o=$( { "$@" 2>&1 >&3 3>&- | command -p cat >"$t"; exit "${PIPESTATUS[0]}"; } 3>&1 ); rc=$?
  e=$(<"$t"); command -p rm -f "$t"
  probe_err "$e"
  printf '%s' "${e:+$e
}$o"
  return $rc
}
check_probe_stderr() {
  local err
  probe_logs
  err=$(grep -E ': line [0-9]+:|unbound variable|command not found' "$PROBE_ERR" | head -5)
  if [ -e "$PROBE_ERR.ran" ] && [ -z "$err" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [stderr: runtime error in a probe]: ${err:-no probe reached the collector}"; fi
}

jqt() { jq -e "$@" >/dev/null; }
lastprog() { tail -n 1 .harness/progress.jsonl 2>/dev/null; }
# killpids FILE — kill exactly the pids a test recorded (no pattern kills anywhere in tests/)
killpids() { local p; for p in $(cat "$1" 2>/dev/null); do kill "$p" 2>/dev/null; done; return 0; }
# live_runs RID — pids whose command line carries this run id (empty RID matches nothing)
live_runs() { [ -n "${1:-}" ] || return 0; pgrep -f "harness-run analyst $1 "; }
# wait_no_runs <run-id> [tenths] — until no process of that run is left (the watchdog reaps the
# group in steps: claude dies first, the pipeline's subshells a moment later; 15 s cap)
wait_no_runs() { local i=0; while [ $i -lt "${2:-150}" ] && [ -n "$(live_runs "$1")" ]; do sleep 0.1; i=$((i + 1)); done; }

# FAKE_LOG holds `printf %q` of each fake-claude argv: match literally (spaces inside an
# argument appear as "\ ").
logged() { grep -qF -- "$1" "$FAKE_LOG"; }
not_logged() { ! grep -qF -- "$1" "$FAKE_LOG"; }
not() { ! "$@"; }
check() { # check LABEL CONDITION...
  local label=$1; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [$label]: $OUT"; fi
}
not_grep() { ! grep -q "$@" 2>/dev/null; }
REPORT_HOOK() { echo "mkdir -p $WORK/.harness/reports && printf '# $1 report\nstatus: done\n' > $WORK/.harness/reports/$1.md"; }
