#!/bin/bash
# Tests for the mktemp failure handling of tests/gate.test.sh (#550). Run: /bin/bash tests/gate-cleanup.test.sh
# Each case runs the gate suite from a scratch cwd with a stub mktemp first in PATH.
set -u
HERE=$(cd "$(dirname "$0")" && pwd -P)
SUITE=$HERE/gate.test.sh
pass=0
fail=0

# this suite follows the rule it tests: check its own mktemp, and remove only the dir that call made
T=$(mktemp -d "${TMPDIR:-/tmp}/gate-cleanup.XXXXXX") || { echo "gate-cleanup.test.sh: mktemp -d failed" >&2; exit 1; }
case $T in /*) ;; *) echo "gate-cleanup.test.sh: mktemp -d gave no absolute path: '$T'" >&2; exit 1 ;; esac
trap 'rm -rf "$T"' EXIT
ROOT=$(cd "$T" && pwd -P) || exit 1

REAL_MKTEMP=$(command -v mktemp)
mkdir "$ROOT/bin"
cat > "$ROOT/bin/mktemp" <<'EOF'
#!/bin/bash
# call $FAIL_AT fails (0: every call); any other call runs the real mktemp and logs the dir in $MADE
n=$(($(cat "$CALLS" 2>/dev/null || echo 0) + 1))
echo "$n" > "$CALLS"
if [ "$FAIL_AT" -eq 0 ] || [ "$n" -eq "$FAIL_AT" ]; then exit 1; fi
d=$("$REAL_MKTEMP" "$@") || exit
echo "$d" >> "$MADE"
echo "$d"
EOF
chmod +x "$ROOT/bin/mktemp"
# the gate is not under test here, and an empty gate keeps the probe lines before call 2 short
printf 'exit 0\n' > "$ROOT/gate.sh"

check() {  # check LABEL CMD...: CMD is one assertion
  local label=$1; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [$label] rc=$RC stderr: $(tail -n 3 "$ERR")"; fi
}
has() { grep -q -- "$1" "$2"; }
lacks() { ! grep -q -- "$1" "$2"; }
# snapshot DIR: every path and every file's checksum; empty when DIR is gone
snapshot() { (cd "$1" 2>/dev/null && find . | LC_ALL=C sort && find . -type f -exec shasum {} + | LC_ALL=C sort); }
intact() { [ "$(snapshot "$CWD")" = "$BEFORE" ]; }

# run_suite NAME FAIL_AT [CD_FAIL_AT]: run the gate suite from a new scratch dir; sets CWD BEFORE OUT ERR MADE RC
# CD_FAIL_AT: a cd to the dir of that mktemp call fails.
run_suite() {
  local case_dir=$ROOT/$1
  CWD=$case_dir/cwd OUT=$case_dir/out ERR=$case_dir/err MADE=$case_dir/made
  mkdir -p "$CWD/sub" "$case_dir/home"
  echo one > "$CWD/file"; echo two > "$CWD/.dotfile"; echo three > "$CWD/sub/file"
  : > "$MADE"
  BEFORE=$(snapshot "$CWD")
  (
    # a broken gate suite deletes its cwd: never start it outside the scratch dir
    cd "$CWD" && [ "$(pwd -P)" = "$CWD" ] || { echo "not in the scratch cwd" >&2; exit 97; }
    if [ -n "${3:-}" ]; then
      export CD_FAIL_AT=$3
      cd() {
        if [ "${1:-}" = "$(sed -n "${CD_FAIL_AT}p" "$MADE")" ]; then echo "injected cd failure" >&2; return 1; fi
        builtin cd "$@"
      }
      export -f cd
    fi
    HOME=$case_dir/home GATE_UNDER_TEST=$ROOT/gate.sh PATH="$ROOT/bin:$PATH" FAIL_AT=$2 CALLS=$case_dir/calls MADE=$MADE REAL_MKTEMP=$REAL_MKTEMP \
      /bin/bash "$SUITE"
  ) >"$OUT" 2>"$ERR"
  RC=$?
}

run_suite every-call 0
check "every call fails: rc is not 0" [ "$RC" -ne 0 ]
check "every call fails: names GATE_HOME" has '^gate.test.sh: mktemp -d for GATE_HOME failed' "$ERR"
check "every call fails: the suite ends before its summary" lacks '^PASS ' "$OUT"
check "every call fails: scratch files intact" intact

# call 2 makes JQBIN; a later call runs hundreds of probe lines first
run_suite second-call 2
made=$(head -n 1 "$MADE")
check "call 2 fails: rc is not 0" [ "$RC" -ne 0 ]
check "call 2 fails: names JQBIN" has '^gate.test.sh: mktemp -d for JQBIN failed' "$ERR"
check "call 2 fails: the suite ends before its summary" lacks '^PASS ' "$OUT"
check "call 2 fails: call 1 made the GATE_HOME dir" [ -n "$made" ]
check "call 2 fails: the GATE_HOME dir is gone" [ ! -e "$made" ]
check "call 2 fails: scratch files intact" intact

# every mktemp call works, but the cd that resolves the GATE_HOME dir fails
run_suite cd-fails -1 1
made=$(head -n 1 "$MADE")
check "cd fails: rc is not 0" [ "$RC" -ne 0 ]
check "cd fails: the cd to GATE_HOME failed" has '^injected cd failure' "$ERR"
check "cd fails: the suite ends before its summary" lacks '^PASS ' "$OUT"
check "cd fails: call 1 made the GATE_HOME dir" [ -n "$made" ]
check "cd fails: the GATE_HOME dir is gone" [ ! -e "$made" ]
check "cd fails: scratch files intact" intact

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
