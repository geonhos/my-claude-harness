#!/bin/bash
# install.sh --test runs at most as many suites at once as the machine has CPUs (#560).
# Every case runs the runner against fake suites in HARNESS_TESTS_DIR, never the real ones.
# The CPU count comes from a PATH shim (sysctl / nproc / getconf).
set -u
. "$(dirname "$0")/harness-lib.sh"
REPO=$(cd "$HERE/.." && pwd)
RUNNER=${INSTALL_SH:-$REPO/install.sh}
OUT=""   # harness-lib check() prints $OUT after a failed label
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

# bound a runner call at 60 s so a hang fails the checks instead of the suite
bounded() {
  "$@" & local p=$!
  ( sleep 60 >/dev/null 2>&1 & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s" && kill -KILL "$p" ) >/dev/null 2>&1 & local w=$!
  wait "$p" 2>/dev/null; local r=$?
  kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  return $r
}

# mk_shim DIR CPUS: sysctl prints CPUS; nproc and getconf print nothing and fail
mk_shim() {
  mkdir -p "$1"
  printf '#!/bin/sh\n[ "%s" = none ] && exit 1\necho "%s"\n' "$2" "$2" > "$1/sysctl"
  printf '#!/bin/sh\nexit 1\n' > "$1/nproc"; cp "$1/nproc" "$1/getconf"
  chmod +x "$1/sysctl" "$1/nproc" "$1/getconf"
}

# mk_hold DIR EV NAME ABOVE: a suite that records how many suites run with it,
# then waits (polling, 1 s at most) until more than ABOVE suites run at once
mk_hold() {
  cat > "$1/$3.test.sh" <<EOF
#!/bin/bash
: > "$2/run.$3"
ls -1 "$2" | grep -c '^run\.' >> "$2/seen"
i=0
while [ "\$(ls -1 "$2" | grep -c '^run\.')" -le $4 ] && [ "\$i" -lt 20 ]; do sleep 0.05; i=\$((i+1)); done
echo $3 >> "$2/ran"
rm -f "$2/run.$3"
EOF
}

# run_case NAME CPUS N ABOVE [ENV=VAL...]: N hold suites under a CPU count of CPUS; sets DIR EV
run_case() {
  local name=$1 cpus=$2 n=$3 above=$4; shift 4
  DIR=$ROOT/$name; EV=$DIR.ev; mkdir -p "$DIR" "$EV"; : > "$EV/seen"; : > "$EV/ran"
  local k; for k in $(seq 1 "$n"); do mk_hold "$DIR" "$EV" "s$k" "$above"; done
  mk_shim "$ROOT/$name.shim" "$cpus"
  bounded env PATH="$ROOT/$name.shim:$PATH" HARNESS_TESTS_DIR="$DIR" HARNESS_TEST_LOG="$DIR.log" "$@" \
    /bin/bash -c '/bin/bash "$1" --test > "$2" 2>&1' _ "$RUNNER" "$DIR.out"
  RC=$?
  MAX=$(sort -n "$EV/seen" | tail -n 1); RAN=$(sort "$EV/ran" | tr '\n' ' ')
}

# 1. more suites than the cap: at most the cap run at once, every suite runs
run_case cap2 2 5 2
check "cap: 5 suites on 2 CPUs never run more than 2 at once (saw $MAX)" [ "$MAX" = 2 ]
check "cap: every suite runs once (ran: $RAN)" [ "$RAN" = "s1 s2 s3 s4 s5 " ]
check "cap: the runner exits 0" [ "$RC" -eq 0 ]
check "cap: the summary counts 5 passed" grep -q '^suites: 5 passed, 0 failed' "$DIR.out"

# 2. a suite that fails after the first batch still fails the run and is named
D=$ROOT/late; E=$D.ev; mkdir -p "$D" "$E"; mk_shim "$ROOT/late.shim" 1
printf '#!/bin/bash\necho ok-a\n' > "$D/a.test.sh"
printf '#!/bin/bash\necho ok-b\n' > "$D/b.test.sh"
printf '#!/bin/bash\necho boom-c\necho "FAIL [chk-c]: late"\nexit 1\n' > "$D/c.test.sh"
printf '#!/bin/bash\necho ok-d\n' > "$D/d.test.sh"
bounded env PATH="$ROOT/late.shim:$PATH" HARNESS_TESTS_DIR="$D" HARNESS_TEST_LOG="$D.log" \
  /bin/bash -c '/bin/bash "$1" --test > "$2" 2>&1' _ "$RUNNER" "$D.out"; RC=$?
check "late failure: the runner exits non-zero" [ "$RC" -ne 0 ]
check "late failure: names the failed suite" grep -qx 'FAILED suites: c' "$D.out"
check "late failure: prints the failing line" grep -qx 'c: FAIL \[chk-c\]: late' "$D.out"
check "late failure: the suite after it still runs" grep -q '^PASS d' "$D.out"
check "late failure: the summary counts 3 passed, 1 failed" grep -q '^suites: 3 passed, 1 failed' "$D.out"

# 3. a waiting suite is not killed for the time it waited: its timeout starts when it starts
D=$ROOT/wait; mkdir -p "$D"
for k in 1 2 3 4; do printf '#!/bin/bash\nsleep 1\n' > "$D/h$k.test.sh"; done
printf '#!/bin/bash\necho ok-last\n' > "$D/z-last.test.sh"
mk_shim "$ROOT/wait.shim" 1
bounded env PATH="$ROOT/wait.shim:$PATH" HARNESS_TESTS_DIR="$D" HARNESS_TEST_LOG="$D.log" HARNESS_TEST_TIMEOUT=3 \
  /bin/bash -c '/bin/bash "$1" --test > "$2" 2>&1' _ "$RUNNER" "$D.out"; RC=$?
# one CPU: each h suite runs about 1 s, so z-last starts after about 4 s, past the 3 s limit
check "wait: the runner exits 0" [ "$RC" -eq 0 ]
check "wait: no suite timed out" not_grep 'timed out' "$D.out"
check "wait: the last suite passes" grep -q '^PASS z-last ' "$D.out"
check "wait: the last suite prints its own seconds (0 or 1)" grep -Eq '^PASS z-last \([01]s\)' "$D.out"

# 4. an unreadable CPU count uses the fallback (4)
for bad in none abc 0 -3; do
  run_case "fb$bad" "$bad" 6 4
  check "fallback: CPU count '$bad' gives at most 4 at once (saw $MAX)" [ "$MAX" = 4 ]
  check "fallback: CPU count '$bad' still runs all 6 suites" [ "$(wc -l < "$EV/ran" | tr -d ' ')" = 6 ]
done

# 5. HARNESS_TEST_SERIAL=1 runs one at a time, whatever the CPU count
run_case serial 8 3 1 HARNESS_TEST_SERIAL=1
check "serial: HARNESS_TEST_SERIAL=1 runs one suite at a time (saw $MAX)" [ "$MAX" = 1 ]
check "serial: every suite runs once (ran: $RAN)" [ "$RAN" = "s1 s2 s3 " ]

echo "PASS $pass / FAIL $fail"; [ "$fail" -eq 0 ]
