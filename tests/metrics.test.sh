#!/bin/bash
# Tests for `harness metrics` (JSON/text output, windows, wiki block) against bin/harness.
# Run: /bin/bash tests/metrics.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
GUARD="perl -e alarm(40);exec(@ARGV)"
msetup() { setup; unset HARNESS_LOG_KEEP HARNESS_LOG_DAYS HARNESS_NOW; }

# --- harness metrics ---
# fixed clock: NOW = 2026-10-29T00:00:00Z -> current window 2026-10-01..2026-10-29, previous 2026-09-03..2026-10-01
NOW=$(perl -MTime::Local -e 'print timegm(0,0,0,29,9,2026)')
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-02T10:00:00Z","agent":"analyst","exit":0,"dur_s":100,"status":"done"}
{"ts":"2026-10-03T10:00:00Z","agent":"analyst","exit":4,"dur_s":600}
{"ts":"2026-10-04T10:00:00Z","agent":"implementer","exit":0,"dur_s":300,"verify":"pass","verify_attempts":1}
{"ts":"2026-10-05T10:00:00Z","agent":"implementer","exit":5,"dur_s":900,"verify":"fail","verify_attempts":3}
{"ts":"2026-10-06T10:00:00Z","agent":"implementer","exit":0,"dur_s":500,"verify":"pass","verify_attempts":2}
{"ts":"2026-10-07T10:00:00Z","agent":"implementer","exit":0,"dur_s":100}
{"ts":"2026-10-08T10:00:00Z","agent":"reviewer","exit":0,"dur_s":50}
{"ts":"2026-10-09T10:00:00Z","agent":"reviewer","exit":5,"dur_s":150}
{"ts":"2026-10-09T10:30:00Z","agent":"reviewer","exit":3,"dur_s":200}
{"ts":"2026-10-10T10:00:00Z","event":"close","role":"implementer","reason":"after_ask"}
this is not json
{"ts":"2026-09-10T10:00:00Z","agent":"analyst","exit":0,"dur_s":40}
{"ts":"2026-09-11T10:00:00Z","agent":"reviewer","exit":5,"dur_s":60}
{"ts":"2026-09-12T10:00:00Z","agent":"reviewer","exit":5,"dur_s":80}
{"ts":"2026-08-01T10:00:00Z","agent":"analyst","exit":0,"dur_s":1}
{"agent":"analyst","exit":0,"dur_s":1}
EOF
export HARNESS_NOW=$NOW
run metrics --json
check "metrics json: rc 0" [ "$RC" -eq 0 ]
J=$OUT
jv() { printf '%s' "$J" | jq -r "$1"; }
check "json: valid" jq -e . <<<"$J" >/dev/null
check "json: window" [ "$(jv '.window.start + " " + .window.end + " " + (.window.days|tostring)')" = "2026-10-01 2026-10-29 28" ]
check "json: previous window" [ "$(jv '.previous.start + " " + .previous.end')" = "2026-09-03 2026-10-01" ]
check "json: asks total" [ "$(jv .current.total.asks)" -eq 9 ]
check "json: asks per role" [ "$(jv '[.current.roles.analyst.asks,.current.roles.implementer.asks,.current.roles.reviewer.asks]|join(",")')" = "2,4,3" ]
check "json: exit distribution" [ "$(jv '.current.total.exit|to_entries|map("\(.key)=\(.value)")|join(",")')" = "0=5,3=1,4=1,5=2" ]
check "json: abnormal total" [ "$(jv .current.total.abnormal)" -eq 2 ]
check "json: abnormal rate total (2/9)" [ "$(jv .current.total.abnormal_rate)" = 22.2 ]
check "json: abnormal rate analyst (1/2)" [ "$(jv .current.roles.analyst.abnormal_rate)" = 50 ]
check "json: abnormal rate implementer" [ "$(jv .current.roles.implementer.abnormal_rate)" = 0 ]
check "json: abnormal rate reviewer (1/3)" [ "$(jv .current.roles.reviewer.abnormal_rate)" = 33.3 ]
check "json: implementer verify-failure rate (1/4)" [ "$(jv .current.roles.implementer.verify_failure_rate)" = 25 ]
check "json: mean verify attempts (old lines skipped)" [ "$(jv .current.roles.implementer.mean_verify_attempts)" = 2 ]
check "json: reviewer FAIL rate (1/3)" [ "$(jv .current.roles.reviewer.fail_rate)" = 33.3 ]
check "json: implementer median/p95" [ "$(jv '"\(.current.roles.implementer.duration_median_s)/\(.current.roles.implementer.duration_p95_s)"')" = "400/900" ]
check "json: analyst median/p95 (600,100)" [ "$(jv '"\(.current.roles.analyst.duration_median_s)/\(.current.roles.analyst.duration_p95_s)"')" = "350/600" ]
check "json: reviewer median/p95" [ "$(jv '"\(.current.roles.reviewer.duration_median_s)/\(.current.roles.reviewer.duration_p95_s)"')" = "150/200" ]
check "json: previous asks" [ "$(jv .prev.total.asks)" -eq 3 ]
check "json: previous reviewer FAIL rate (2/2)" [ "$(jv .prev.roles.reviewer.fail_rate)" = 100 ]
check "json: previous empty role is null" [ "$(jv .prev.roles.implementer.verify_failure_rate)" = null ]
check "json: no retro key" [ "$(jv 'has("retro")')" = false ]
check "json: no wiki -> null" [ "$(jv .wiki)" = null ]

run metrics
check "text: rc 0" [ "$RC" -eq 0 ]
check "text: header" grep -q '^harness metrics  2026-10-01 .. 2026-10-29 (28d)  vs  2026-09-03 .. 2026-10-01' <<<"$OUT"
check "text: asks row" grep -Eq '^  asks +9 +3$' <<<"$OUT"
check "text: abnormal row" grep -Eq 'abnormal rate .* +22.2% +' <<<"$OUT"
check "text: exits line" grep -q 'exits current:  0:5 3:1 4:1 5:2' <<<"$OUT"
check "text: no retro line" bash -c '! grep -q "^retro:" <<<"$1"' _ "$OUT"
check "text: no wiki" grep -q '^wiki: none' <<<"$OUT"

run metrics --since 2026-10-05
check "since: window start" grep -q '2026-10-05 .. 2026-10-29 (24d)  vs  2026-09-11 .. 2026-10-05' <<<"$OUT"
run metrics --since 2099-01-01
check "since: future rc 1" [ "$RC" -eq 1 ]
check "since: future message" grep -q 'in the future' <<<"$OUT"
run metrics --since 2026-02-31
check "since: impossible date rc 1" [ "$RC" -eq 1 ]
run metrics --since nope
check "since: bad date rc 1" [ "$RC" -eq 1 ]
run metrics --bogus
check "metrics: bad flag rc 1" [ "$RC" -eq 1 ]

# empty / missing progress.jsonl
msetup
run metrics --json
check "metrics: no progress file rc 0" [ "$RC" -eq 0 ]
check "metrics: no progress file zero asks" [ "$(printf '%s' "$OUT" | jq -r .current.total.asks)" -eq 0 ]
run metrics
check "metrics: no data text rc 0" [ "$RC" -eq 0 ]

# wiki block
msetup
unset HARNESS_NOW
mkdir -p docs/wiki/troubleshooting
printf -- '---\nstatus: active\n---\n# a\n' > docs/wiki/troubleshooting/a.md
printf -- '---\nstatus: active\n---\n# b\n' > docs/wiki/troubleshooting/b.md
printf -- '---\nstatus: stale\n---\n# c\n' > docs/wiki/troubleshooting/c.md
printf -- '---\nstatus: draft\n---\n# d\n' > docs/wiki/troubleshooting/d.md
printf '# Wiki index\n\n- [a](troubleshooting/a.md) — h (active, 2026-10-21)\n- [b](troubleshooting/b.md) — h (active, 2026-10-21)\n- [c](troubleshooting/c.md) — h (stale, 2026-10-21)\n' > docs/wiki/index.md
printf 'x\n' > docs/wiki/log.md
run metrics --json
J=$OUT
check "wiki: pages" [ "$(jv '.wiki.pages|"\(.active)/\(.stale)/\(.draft)/\(.superseded)/\(.other)"')" = "2/1/1/0/0" ]
check "wiki: index lines" [ "$(jv .wiki.index_lines)" -eq 5 ]
check "wiki: SessionStart bytes = active lines only" [ "$(jv .wiki.session_start_bytes)" -eq "$(grep -F '(active,' docs/wiki/index.md | LC_ALL=C wc -c | tr -d ' ')" ]
run metrics
check "text: wiki pages line" grep -q '^wiki: pages active 2 · stale 1 · draft 1' <<<"$OUT"
check "text: wiki index line" grep -q '^wiki: index 5 lines' <<<"$OUT"

# a checkout path and a page name with spaces: each page is counted once (#513)
msetup
unset HARNESS_NOW
SP="$WORK/my repo"
mkdir -p "$SP/docs/wiki/sub dir"
git -C "$SP" init -q
printf -- '---\nstatus: active\n---\n# a\n' > "$SP/docs/wiki/sub dir/two words.md"
printf -- '---\nstatus: stale\n---\n# b\n' > "$SP/docs/wiki/b.md"
printf '# Wiki index\n' > "$SP/docs/wiki/index.md"
cd "$SP" || exit 1
run metrics --json
J=$OUT
check "wiki spaces: rc 0" [ "$RC" -eq 0 ]
check "wiki spaces: pages counted by status, none as other" [ "$(jv '.wiki.pages|"\(.active)/\(.stale)/\(.draft)/\(.superseded)/\(.other)"')" = "1/1/0/0/0" ]

# --- forced stops are not failures (#246) ---
# fixture: close --force then the waiting ask's row 1-2 s later; unrelated failures stay abnormal
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","event":"close","role":"analyst","reason":"force_kill"}
{"ts":"2026-10-10T10:00:01Z","agent":"analyst","exit":3,"dur_s":200}
{"ts":"2026-10-11T10:00:00Z","event":"close","role":"implementer","reason":"force_kill"}
{"ts":"2026-10-11T10:00:02Z","agent":"implementer","exit":5,"dur_s":300,"verify":"interrupted"}
{"ts":"2026-10-12T10:00:00Z","agent":"analyst","exit":3,"dur_s":50}
{"ts":"2026-10-13T10:00:00Z","event":"close","role":"analyst","reason":"force_kill"}
{"ts":"2026-10-13T10:00:11Z","agent":"analyst","exit":3,"dur_s":60}
{"ts":"2026-10-14T10:00:00Z","event":"close","role":"reviewer","reason":"force_kill"}
{"ts":"2026-10-14T10:00:02Z","agent":"analyst","exit":3,"dur_s":70}
{"ts":"2026-10-15T10:00:00Z","event":"close","role":"analyst","reason":"after_ask"}
{"ts":"2026-10-15T10:00:01Z","agent":"analyst","exit":3,"dur_s":80}
{"ts":"2026-10-16T10:00:00Z","agent":"implementer","exit":5,"dur_s":300,"verify":"fail"}
{"ts":"2026-10-17T10:00:00Z","event":"close","role":"analyst","reason":"force_kill"}
{"ts":"2026-10-17T10:00:03Z","agent":"analyst","exit":0,"dur_s":9}
EOF
export HARNESS_NOW=$NOW
run metrics --json
J=$OUT
check "forced stop: close + exit 3 one second later is stopped (analyst stopped 1)" [ "$(jv '.current.roles.analyst.stopped')" -eq 1 ]
check "forced stop: unrelated exit 3 rows stay abnormal (no close, 11 s, other role, after_ask)" [ "$(jv '.current.roles.analyst.abnormal')" -eq 4 ]
check "forced stop: analyst exit-3 rows are all still counted in exits" [ "$(jv '.current.roles.analyst.exit["3"]')" -eq 5 ]
check "forced stop: a reviewer close does not excuse an analyst row" [ "$(jv '.current.roles.reviewer.stopped')" -eq 0 ]
check "forced stop: exit 5 interrupted is no verify failure; plain fail stays (1 of 2)" [ "$(jv '.current.roles.implementer | "\(.stopped)/\(.exit5)/\(.verify_failure_rate)"')" = "1/1/50" ]
check "forced stop: an exit 0 row after a close is not stopped" [ "$(jv '.current.total.stopped')" -eq 2 ]
check "forced stop: abnormal total counts only real failures (4/8)" [ "$(jv '.current.total.abnormal')/$(jv '.current.total.asks')" = "4/8" ]
run metrics
check "forced stop: text line" grep -Eq '^  stopped by close --force +2 +0$' <<<"$OUT"

# one close stops one row: a second failed row of the role in the same 10 s window stays abnormal (#250)
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","event":"close","role":"analyst","reason":"force_kill"}
{"ts":"2026-10-10T10:00:01Z","agent":"analyst","exit":3,"dur_s":200}
{"ts":"2026-10-10T10:00:02Z","agent":"analyst","exit":3,"dur_s":5}
{"ts":"2026-10-10T10:00:03Z","agent":"analyst","exit":0,"dur_s":5}
EOF
export HARNESS_NOW=$NOW
run metrics --json
J=$OUT
check "one close, two failures in the window: the first is stopped, the second abnormal (1/1 of 3 rows)" [ "$(jv '.current.roles.analyst | "\(.stopped)/\(.abnormal)/\(.asks)"')" = "1/1/3" ]

# --- work-folder rows (mirrored with "lane", #246) are counted; the stopped join respects the lane ---
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","agent":"implementer","exit":0,"dur_s":100,"lane":"7"}
{"ts":"2026-10-11T10:00:00Z","agent":"implementer","exit":0,"dur_s":100,"lane":"8"}
{"ts":"2026-10-12T10:00:00Z","agent":"implementer","exit":0,"dur_s":100,"no_lane":true}
{"ts":"2026-10-13T10:00:00Z","event":"close","role":"implementer","reason":"force_kill","lane":"7"}
{"ts":"2026-10-13T10:00:01Z","agent":"implementer","exit":3,"dur_s":5}
{"ts":"2026-10-14T10:00:00Z","event":"close","role":"implementer","reason":"force_kill","lane":"7"}
{"ts":"2026-10-14T10:00:01Z","agent":"implementer","exit":3,"dur_s":5,"lane":"7"}
{"ts":"2026-10-15T10:00:00Z","event":"close","role":"implementer","reason":"force_kill"}
{"ts":"2026-10-15T10:00:01Z","agent":"implementer","exit":3,"dur_s":5,"lane":"7"}
{"ts":"2026-09-10T10:00:00Z","agent":"implementer","exit":0,"dur_s":5,"lane":"6"}
EOF
export HARNESS_NOW=$NOW
run metrics --json
J=$OUT
check "lane rows: implementer asks counts them (6 current)" [ "$(jv .current.roles.implementer.asks)" -eq 6 ]
check "lane rows: lane_asks 4 current, 1 previous" [ "$(jv '"\(.current.roles.implementer.lane_asks)/\(.prev.roles.implementer.lane_asks)"')" = "4/1" ]
check "lane rows: total lane_asks 4" [ "$(jv .current.total.lane_asks)" -eq 4 ]
check "lane rows: stopped only when the lane matches (lane 7 close stops the lane 7 row only)" [ "$(jv '.current.roles.implementer.stopped')" -eq 1 ]
check "lane rows: a lane close does not excuse a no-lane row; a no-lane close does not excuse a lane row" [ "$(jv '.current.roles.implementer.abnormal')" -eq 2 ]
run metrics
check "lane rows: text row" grep -Eq '^  implementer in work folders +4 +1$' <<<"$OUT"

# interrupted exit 5 without a close row (the close row may be rotated away) is still no verify failure
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","agent":"implementer","exit":5,"dur_s":5,"verify":"interrupted"}
{"ts":"2026-10-11T10:00:00Z","agent":"implementer","exit":0,"dur_s":5}
EOF
export HARNESS_NOW=$NOW
run metrics --json
check "interrupted exit 5 without a close row: verify-failure 0" [ "$(printf '%s' "$OUT" | jq -r '.current.roles.implementer.verify_failure_rate')" = 0 ]

# old usage-error rows copied the previous run's cost: duration 0 and a negative startup_s stay out of the cost sums
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","agent":"analyst","exit":0,"dur_s":90,"runner":"headless","cost_usd":1.5,"startup_s":3}
{"ts":"2026-10-10T10:01:00Z","agent":"analyst","exit":1,"dur_s":0,"runner":"headless","cost_usd":4.34,"startup_s":-781}
EOF
export HARNESS_NOW=$NOW
run metrics --json
check "cost sum ignores a copied usage-error row" [ "$(printf '%s' "$OUT" | jq -r '.current.by_runner["analyst/headless"].cost_usd_sum')" = 1.5 ]

# --keep: cost_usd of a resumed row is the session total so far; metrics counts each run's own cost (#441)
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-09-10T10:00:00Z","agent":"implementer","exit":0,"dur_s":90,"runner":"headless","session":"s3","resume":false,"cost_usd":1}
{"ts":"2026-10-10T10:00:00Z","agent":"analyst","exit":0,"dur_s":90,"runner":"headless","session":"s1","resume":false,"cost_usd":1.25}
{"ts":"2026-10-10T11:00:00Z","agent":"reviewer","exit":0,"dur_s":90,"runner":"headless","session":"s2","resume":false,"cost_usd":2}
{"ts":"2026-10-11T10:00:00Z","agent":"analyst","exit":0,"dur_s":90,"runner":"headless","session":"s1","resume":true,"cost_usd":2.25}
{"ts":"2026-10-11T11:00:00Z","agent":"reviewer","exit":0,"dur_s":90,"runner":"headless","session":"s2","resume":true,"cost_usd":0.5}
{"ts":"2026-10-12T10:00:00Z","agent":"analyst","exit":4,"dur_s":90,"runner":"headless","session":"s1","resume":true,"cost_usd":null}
{"ts":"2026-10-12T11:00:00Z","agent":"implementer","exit":0,"dur_s":90,"runner":"headless","session":"s3","resume":true,"cost_usd":1.5}
{"ts":"2026-10-13T10:00:00Z","agent":"analyst","exit":0,"dur_s":90,"runner":"headless","session":"s1","resume":true,"cost_usd":2.5}
EOF
export HARNESS_NOW=$NOW
run metrics --json
J=$OUT
check "keep: a session's fresh and resumed rows sum to its last total" [ "$(jv '.current.by_runner["analyst/headless"].cost_usd_sum')" = 2.5 ]
check "keep: the median is over each run's own cost" [ "$(jv '.current.by_runner["analyst/headless"].cost_usd_median')" = 1 ]
check "keep: the earlier total is found in the previous window" [ "$(jv '"\(.current.by_runner["implementer/headless"].cost_usd_sum) \(.prev.by_runner["implementer/headless"].cost_usd_sum)"')" = "0.5 1" ]
check "keep: a total lower than the one before is counted as it is" [ "$(jv '.current.by_runner["reviewer/headless"].cost_usd_sum')" = 2.5 ]

# unconfigured verify gate (#324): counted per role, text row only when > 0
msetup; export HARNESS_NOW=$NOW
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-04T10:00:00Z","agent":"implementer","exit":0,"dur_s":300,"verify":"pass","verify_attempts":1}
{"ts":"2026-10-05T10:00:00Z","agent":"implementer","exit":0,"dur_s":300,"verify":"unconfigured","verify_attempts":0}
{"ts":"2026-10-06T10:00:00Z","agent":"implementer","exit":6,"dur_s":300,"verify":"unconfigured","verify_attempts":0}
{"ts":"2026-10-07T10:00:00Z","agent":"analyst","exit":0,"dur_s":50}
EOF
run metrics --json
check "unconfigured: counted for the implementer" [ "$(printf '%s' "$OUT" | jq -r .current.roles.implementer.unconfigured)" = 2 ]
check "unconfigured: counted in the total" [ "$(printf '%s' "$OUT" | jq -r .current.total.unconfigured)" = 2 ]
check "unconfigured: zero for a role with none" [ "$(printf '%s' "$OUT" | jq -r .current.roles.analyst.unconfigured)" = 0 ]
run metrics
check "unconfigured: text row shown" grep -Eq '^  implementer verify unconfigured +2 +0$' <<<"$OUT"
msetup; export HARNESS_NOW=$NOW
mkdir -p .harness
printf '%s\n' '{"ts":"2026-10-04T10:00:00Z","agent":"implementer","exit":0,"dur_s":300,"verify":"pass","verify_attempts":1}' > .harness/progress.jsonl
run metrics
check "unconfigured: no text row at zero" bash -c '! grep -q "unconfigured" <<<"$1"' _ "$OUT"

# --- exit 6 (unconfigured verify gate under =fail) is a policy result, not abnormal (#324) ---
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-10-10T10:00:00Z","agent":"implementer","exit":0,"dur_s":10,"verify":"pass"}
{"ts":"2026-10-11T10:00:00Z","agent":"implementer","exit":6,"dur_s":10,"verify":"unconfigured"}
{"ts":"2026-10-12T10:00:00Z","agent":"implementer","exit":3,"dur_s":10}
EOF
export HARNESS_NOW=$NOW
run metrics --json
J=$OUT
check "exit 6: not abnormal, unconfigured counted (abnormal 1 of 3: only the exit 3 row)" [ "$(jv '.current.roles.implementer | "\(.abnormal)/\(.asks)/\(.unconfigured)"')" = "1/3/1" ]

# --- golden: the metrics document the monitoring app reads (#517; paths in fixtures/app-fields.txt) ---
# every role in both windows, headless rows, a --keep row, a previous-window row without runner and attempts.
# `.wiki` depends on the checkout and is not part of the contract.
msetup
mkdir -p .harness
cat > .harness/progress.jsonl <<'EOF'
{"ts":"2026-09-10T10:00:00Z","agent":"analyst","exit":0,"dur_s":40}
{"ts":"2026-09-11T10:00:00Z","agent":"implementer","exit":0,"dur_s":300,"runner":"headless","verify":"pass","cost_usd":1.5,"startup_s":3}
{"ts":"2026-09-12T10:00:00Z","agent":"reviewer","exit":5,"dur_s":80,"runner":"headless","cost_usd":0.5,"startup_s":2}
{"ts":"2026-10-02T10:00:00Z","agent":"analyst","exit":0,"dur_s":100,"runner":"headless","session":"s1","resume":false,"cost_usd":1.25,"startup_s":3}
{"ts":"2026-10-03T10:00:00Z","agent":"analyst","exit":3,"dur_s":60,"runner":"headless","session":"s1","resume":true,"cost_usd":2.5,"startup_s":2}
{"ts":"2026-10-04T10:00:00Z","agent":"implementer","exit":5,"dur_s":900,"runner":"headless","verify":"fail","verify_attempts":3,"cost_usd":4,"startup_s":4}
{"ts":"2026-10-05T10:00:00Z","agent":"reviewer","exit":0,"dur_s":150,"runner":"headless","cost_usd":0.75,"startup_s":2}
EOF
export HARNESS_NOW=$NOW
run metrics --json
MGOLD="$HERE/fixtures/metrics-v1.json"
printf '%s\n' "$OUT" | jq -S 'del(.wiki)' > "$WORK/mgold.out"
if [ -n "${GOLDEN_UPDATE:-}" ]; then cp "$WORK/mgold.out" "$MGOLD"; fi
check "golden: metrics --json equals tests/fixtures/metrics-v1.json" cmp -s "$WORK/mgold.out" "$MGOLD"

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
