#!/bin/bash
# bin/harness (headless runner only): preconditions, worker guard, report, defaults, init. Run: /bin/bash tests/harness.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
probe_stderr

# --- preconditions -----------------------------------------------------------
setup
OUT=$(env -u HARNESS_ROLE /bin/bash "$HARNESS" status 2>&1); RC=$?
check "status works" [ "$RC" -eq 0 ]
check "status lists the roles" grep -q "analyst" <<<"$OUT"

run
check "no args shows usage" [ "$RC" -eq 1 ]
check "usage text" grep -q "harness ask" <<<"$OUT"

# #304: help forms print usage on stdout and exit 0; error paths keep usage on stderr, rc 1
setup
NOREPO=$(mktemp -d); WORKS="$WORKS $NOREPO"
hsplit() { # hsplit ARGS... -> SOUT, SERR, RC (cwd: a dir without harness init, worker session)
  SOUT=$(cd "$NOREPO" && HARNESS_ROLE=worker $GUARD /bin/bash "$HARNESS" "$@" 2>"$NOREPO/.err"); RC=$?
  SERR=$(cat "$NOREPO/.err")
}
for h in --help -h help "-C $NOREPO --help" "-C $NOREPO -h" "-C $NOREPO help"; do
  hsplit $h
  check "harness $h: rc 0" [ "$RC" -eq 0 ]
  check "harness $h: usage on stdout" grep -q "^usage:" <<<"$SOUT"
  check "harness $h: stderr empty" [ -z "$SERR" ]
done
check "usage lists help" grep -q "harness help | --help | -h" <<<"$SOUT"
# #405: every subcommand takes --help/-h right after its name, before its checkout and worker guards
for c in ask report wait status lane init close wiki-lint metrics "lane ls" "lane rm" "-C $NOREPO init"; do
  for h in --help -h; do
    hsplit $c $h
    check "harness $c $h: rc 0" [ "$RC" -eq 0 ]
    check "harness $c $h: usage on stdout" grep -q "^usage:" <<<"$SOUT"
    check "harness $c $h: stderr empty" [ -z "$SERR" ]
  done
done
# only that position: an instruction after a bare -- is passed on, not read as a help request
hsplit ask analyst -- --help
check "ask -- --help: not help (the worker guard answers)" bash -c '[ "$1" -eq 1 ] && grep -q conductor <<<"$2" && [ -z "$3" ]' _ "$RC" "$SERR" "$SOUT"
hsplit
check "no args: rc 1" [ "$RC" -eq 1 ]
check "no args: usage on stderr, stdout empty" bash -c 'grep -q "^usage:" <<<"$1" && [ -z "$2" ]' _ "$SERR" "$SOUT"
hsplit no-such-command
check "unknown command: rc 1" [ "$RC" -eq 1 ]
check "unknown command: usage on stderr, stdout empty" bash -c 'grep -q "^usage:" <<<"$1" && [ -z "$2" ]' _ "$SERR" "$SOUT"

setup
run ask analyst "x" --timeout
check "ask --timeout without value rc" [ "$RC" -eq 1 ]
run ask analyst "x" --timeout abc
check "ask --timeout abc rc" [ "$RC" -eq 1 ]
run ask analyst "x" --timeout 0
check "ask --timeout 0 rc" [ "$RC" -eq 1 ]
run ask analyst
check "ask without instruction rc" [ "$RC" -eq 1 ]

# --- worker guard: ask refused in worker sessions ----------------------------
setup
OUT=$(HARNESS_ROLE=worker $GUARD /bin/bash "$HARNESS" ask analyst x 2>&1); RC=$?
check "worker ask rc 1" [ "$RC" -eq 1 ]
check "worker ask message" grep -q conductor <<<"$OUT"
check "worker ask: no progress.jsonl" [ ! -e "$WORK/.harness/progress.jsonl" ]
OUT=$(HARNESS_ROLE=worker $GUARD /bin/bash "$HARNESS" status 2>&1); RC=$?
check "worker status still works" [ "$RC" -eq 0 ]

# fin ROLE — a finished headless run for ROLE (report needs exit.json)
fin() { mkdir -p .harness/asks; [ -f ".harness/asks/$1.exit.json" ] || printf '{"ask_id":"t-1-1","exit":0}\n' > ".harness/asks/$1.exit.json"; }

# --- report ------------------------------------------------------------------------
setup
mkdir -p .harness/reports && printf 'R1\nVERDICT: PASS\n' > .harness/reports/reviewer.md
fin reviewer; run report reviewer
check "report rc" [ "$RC" -eq 0 ]
check "report prints file (the no-record stderr note aside)" [ "$(printf '%s\n' "$OUT" | grep -v '^harness: review verdict not recorded')" = "$(printf 'R1\nVERDICT: PASS')" ]

setup
run report reviewer
check "report without a finished run rc" [ "$RC" -eq 3 ]
check "report without a finished run message" grep -q "no finished run for reviewer" <<<"$OUT"
check "report without a finished run: next line (#460)" grep -q "^next: your call: no ask of reviewer is open" <<<"$OUT"

run report bogus
check "report unknown agent rc" [ "$RC" -eq 1 ]

run

# --- report: ## Notes -> comments on the `wiki inbox` issue ----------------------------------
export FAKE_GH_LOG=$(mktemp); GH_LOGS="$FAKE_GH_LOG"
trap 'cd / && for d in $WORKS; do rm -rf "$d"; done; rm -f $GH_LOGS' EXIT
GH_PATH="$HERE/fake-gh:$PATH"
ghrun() { PATH="$GH_PATH" run "$@"; }
INBOX=387
# fake gh state ($FAKE_GH_DIR): issues.tsv is the search index; created.tsv/comments-N.jsonl see tests/fake-gh/gh
ISOAGO() { jq -nr --argjson d "$1" 'now - $d * 86400 | floor | todate'; }
comments() { cat "$FAKE_GH_DIR/comments-${1:-$INBOX}.jsonl" 2>/dev/null; }
lessons() { comments "${1:-$INBOX}" | jq -r 'select(.body | test("\nSource: ")) | .body | split("\n")[0]' | grep -c . ; }
recurs() { comments "${1:-$INBOX}" | jq -r 'select(.body | startswith("recurred: ")) | .body' | grep -c . ; }
posts() { grep -c '^issue comment ' "$FAKE_GH_LOG"; }
creates() { grep -c '^issue create ' "$FAKE_GH_LOG"; }
# seed_comment BODY [DAYS_AGO] — a comment already on the inbox
seed_comment() { jq -n -c --arg b "$1" --arg t "$(ISOAGO "${2:-1}")" '{body: $b, createdAt: $t}' >> "$FAKE_GH_DIR/comments-$INBOX.jsonl"; }
# gh_state — fresh fake gh: the `wiki` label and an open inbox #387 (created 10 days ago), no comments; NOINBOX drops the inbox
gh_state() {
  export FAKE_GH_DIR="$WORK/gh"; rm -rf "$FAKE_GH_DIR"; mkdir -p "$FAKE_GH_DIR"; : > "$FAKE_GH_DIR/issues.tsv"
  printf 'wiki\tF9D0C4\tinbox\n' > "$FAKE_GH_DIR/labels.tsv"
  if [ -z "${NOINBOX:-}" ]; then
    printf '%s\twiki inbox\tOPEN\t%s\n' "$INBOX" "$(ISOAGO 10)" > "$FAKE_GH_DIR/issues.tsv"
    : > "$FAKE_GH_DIR/comments-$INBOX.jsonl"
  fi
}
# ask_case ASKID BODY — checkout (fresh unless KEEP) whose analyst report has Notes BODY, ask id ASKID
ask_case() {
  [ -n "${KEEP:-}" ] || { setup; : > "$FAKE_GH_LOG"; unset FAKE_GH_FAIL FAKE_GH_COMMENT_OK FAKE_GH_CREATE_FAIL; gh_state; }
  mkdir -p .harness/reports .harness/asks
  printf '%s 1700000000\n' "$1" > .harness/asks/analyst.current
  printf '# analyst report\nstatus: done\n## Notes\n%b## Open questions\n- none\n' "$2" > .harness/reports/analyst.md
  fin analyst; ghrun report analyst
}
# notes_case BODY — fresh checkout, ask 1700000000-123-456, then `report analyst`
notes_case() { ask_case 1700000000-123-456 "$1"; }

notes_case '- stat -f is GNU-hostile (bin/harness:815)\n- vague claim with no proof\n- fixed in commit 79a1964\n'
check "notes rc" [ "$RC" -eq 0 ]
check "notes: one comment per evidence bullet" [ "$(lessons)" -eq 2 ]
check "notes: no issue created, inbox exists" [ "$(creates)" -eq 0 ]
check "notes: summary line" grep -qx 'wiki: inbox #387: 2 lesson(s) added, 0 recurred (2 untriaged, 10 days since triage)' <<<"$OUT"
check "notes: comment first line is the bullet" [ "$(comments | jq -r '.body | split("\n")[0]' | head -n 1)" = 'stat -f is GNU-hostile (bin/harness:815)' ]
check "notes: no-evidence bullet not posted" not grep -q 'vague claim' "$FAKE_GH_DIR/comments-$INBOX.jsonl"
check "notes: warns on dropped bullet" grep -q 'dropped 1 Notes bullet' <<<"$OUT"
check "notes: comment has source line" grep -q 'Source: analyst ask 1700000000-123-456, ' "$FAKE_GH_DIR/comments-$INBOX.jsonl"
check "notes: inbox found by title, comments read with issue view" grep -q "^issue view $INBOX --json comments" "$FAKE_GH_LOG"
check "notes: comment body goes by --body-file" grep -q "^issue comment $INBOX --body-file " "$FAKE_GH_LOG"

# a. same ask collected twice (ask, then report; #383): exactly one lesson comment, no recurred line
notes_case '- seen in bin/harness:1\n'
KEEP=1 notes_case '- seen in bin/harness:1\n'
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "re-collection: one lesson comment" [ "$(lessons)" -eq 1 ]
check "re-collection: no recurred line" [ "$(recurs)" -eq 0 ]
check "re-collection: one comment posted in total" [ "$(posts)" -eq 1 ]
check "re-collection: summary still printed, nothing added" grep -qx 'wiki: inbox #387: 0 lesson(s) added, 0 recurred (1 untriaged, 10 days since triage)' <<<"$OUT"

# b. same title from a second ask: one lesson comment + one recurred line; a repeat of that ask adds nothing
notes_case '- seen in bin/harness:1\n'
KEEP=1 ask_case 1700000001-9-9 '- seen in bin/harness:1\n'
check "recurrence: lesson comment of the first ask only" [ "$(lessons)" -eq 1 ]
check "recurrence: one recurred line" [ "$(recurs)" -eq 1 ]
check "recurrence: line text" [ "$(comments | jq -r 'select(.body | startswith("recurred: ")) | .body')" = 'recurred: seen in bin/harness:1 (1700000001-9-9)' ]
check "recurrence: summary counts it" grep -qx 'wiki: inbox #387: 0 lesson(s) added, 1 recurred (1 untriaged, 10 days since triage)' <<<"$OUT"
KEEP=1 ask_case 1700000001-9-9 '- seen in bin/harness:1\n'
check "recurrence: third collection adds no comment" [ "$(posts)" -eq 2 ]
check "recurrence: third collection adds no recurred line" [ "$(recurs)" -eq 1 ]
KEEP=1 ask_case 1700000002-9-9 '- seen in bin/harness:1\n'
check "recurrence: a third ask adds its own recurred line" [ "$(recurs)" -eq 2 ]

# c. no open inbox: one is created (label wiki, title wiki inbox) and takes the lesson
NOINBOX=1 notes_case '- seen in bin/harness:1\n'
check "no inbox: rc 0" [ "$RC" -eq 0 ]
check "no inbox: one issue created" [ "$(creates)" -eq 1 ]
check "no inbox: label and title" grep -q '^issue create --title wiki inbox --label wiki ' "$FAKE_GH_LOG"
check "no inbox: lesson lands in the new inbox (#900)" [ "$(lessons 900)" -eq 1 ]
check "no inbox: summary names the new inbox, 0 days" grep -qx 'wiki: inbox #900: 1 lesson(s) added, 0 recurred (1 untriaged, 0 days since triage)' <<<"$OUT"
# a closed `wiki inbox` is not the inbox
setup; : > "$FAKE_GH_LOG"; NOINBOX=1 gh_state; printf '387\twiki inbox\tCLOSED\t%s\n' "$(ISOAGO 3)" > "$FAKE_GH_DIR/issues.tsv"
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "closed inbox: a new one is created" [ "$(creates)" -eq 1 ]

# d. legacy per-Note wiki issue with the same title: ignored, gets no comment, does not suppress the lesson
setup; : > "$FAKE_GH_LOG"; gh_state
# listed first, as the lowest open `wiki` issue would be
{ printf '12\tseen in bin/harness:1\tOPEN\t%s\n' "$(ISOAGO 20)"; cat "$FAKE_GH_DIR/issues.tsv"; } > "$FAKE_GH_DIR/i.tmp" && mv "$FAKE_GH_DIR/i.tmp" "$FAKE_GH_DIR/issues.tsv"; : > "$FAKE_GH_DIR/comments-12.jsonl"
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "legacy issue: lesson posted to the inbox" [ "$(lessons)" -eq 1 ]
check "legacy issue: no comment on it" [ "$(comments 12 | grep -c .)" -eq 0 ]
check "legacy issue: no issue created" [ "$(creates)" -eq 0 ]
check "one inbox: no several-inboxes warning" not grep -q "open 'wiki inbox' issues" <<<"$OUT"
# only the exact title is the inbox: with no inbox, an open "wiki inbox (2)" is not taken
setup; : > "$FAKE_GH_LOG"; NOINBOX=1 gh_state
printf '5\twiki inbox (2)\tOPEN\t%s\n' "$(ISOAGO 2)" >> "$FAKE_GH_DIR/issues.tsv"
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "exact title: wiki inbox (2) is not taken, a new inbox is created" [ "$(creates)" -eq 1 ]
check "exact title: wiki inbox (2) gets nothing" [ "$(comments 5 | grep -c .)" -eq 0 ]
# #397: two open inboxes: the first listed one is taken, and one stderr line says so
setup; : > "$FAKE_GH_LOG"; gh_state
{ printf '388\twiki inbox\tOPEN\t%s\n' "$(ISOAGO 2)"; cat "$FAKE_GH_DIR/issues.tsv"; } > "$FAKE_GH_DIR/i.tmp" && mv "$FAKE_GH_DIR/i.tmp" "$FAKE_GH_DIR/issues.tsv"; : > "$FAKE_GH_DIR/comments-388.jsonl"
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "two inboxes: one warning naming the count and the chosen number" [ "$(grep -cx "harness: wiki: 2 open 'wiki inbox' issues; using #388" <<<"$OUT")" -eq 1 ]
check "two inboxes: the first listed one gets the lesson" [ "$(lessons 388)" -eq 1 ]
check "two inboxes: the other one gets nothing" [ "$(comments 387 | grep -c .)" -eq 0 ]

# e. summary line: K and D with and without a `triaged ` checkpoint
setup; : > "$FAKE_GH_LOG"; gh_state
seed_comment $'old lesson one (bin/harness:2)\n\nSource: analyst ask 1600000000-1-1, 2026-11-01' 9
seed_comment $'old lesson two (bin/harness:3)\n\nSource: analyst ask 1600000000-1-1, 2026-11-01' 8
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "summary, no checkpoint: K counts every lesson, D from the inbox creation" grep -qx 'wiki: inbox #387: 1 lesson(s) added, 0 recurred (3 untriaged, 10 days since triage)' <<<"$OUT"
setup; : > "$FAKE_GH_LOG"; gh_state
seed_comment $'before checkpoint (bin/harness:2)\n\nSource: analyst ask 1600000000-1-1, 2026-11-01' 9
seed_comment 'triaged 2026-11-21: promoted none, dropped 1' 6
seed_comment $'after checkpoint (bin/harness:3)\n\nSource: analyst ask 1600000000-1-1, 2026-11-25' 3
seed_comment 'recurred: after checkpoint (bin/harness:3) (1600000009-1-1)' 2
KEEP=1 notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'
check "summary, checkpoint: K counts lessons after it (recurred lines excluded), D from the checkpoint" grep -qx 'wiki: inbox #387: 2 lesson(s) added, 0 recurred (3 untriaged, 6 days since triage)' <<<"$OUT"
seed_comment 'triaged 2026-11-30: all done' 0
KEEP=1 ask_case 1700000000-123-456 '- seen in bin/harness:1\n'
check "summary: the newest checkpoint wins" grep -qx 'wiki: inbox #387: 0 lesson(s) added, 0 recurred (0 untriaged, 0 days since triage)' <<<"$OUT"
# #397: only `triaged YYYY-MM-DD` is a checkpoint; a comment that merely starts with `triaged ` is not
setup; : > "$FAKE_GH_LOG"; gh_state
seed_comment $'old lesson (bin/harness:2)\n\nSource: analyst ask 1600000000-1-1, 2026-11-01' 9
seed_comment 'triaged issues pile up when nobody reads them (bin/harness:3)' 2
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "summary: a dateless triaged line is no checkpoint" grep -qx 'wiki: inbox #387: 1 lesson(s) added, 0 recurred (2 untriaged, 10 days since triage)' <<<"$OUT"

# f. status texts are dropped, lessons are kept
notes_case '- Commit a622bba on feat/305-workers-mod, pushed (new remote branch, upstream set). One commit; no PR opened.\n- Commits: d1c2e39 (refactor open-watch), 6bd0c71 (feat status --json). Pushed: origin/feat/305-worker-status (new branch, tracking set). No PR opened.\n- commit 3b6c506 pushed to origin/feat/300-repo-readme-move-checkout-how (succeeded); no PR opened\n'
check "status texts: gh not called" [ ! -s "$FAKE_GH_LOG" ]
check "status texts: warns on 3 dropped" grep -q 'dropped 3 Notes bullet' <<<"$OUT"
check "status texts: counted as task status" grep -q 'dropped 3 Notes bullet(s): 3 only task status, 0 without evidence ' <<<"$OUT"
notes_case '- commit 3b6c506 pushed\n- no proof here at all\n- also unproven\n'
check "dropped: the two rules are counted apart" grep -q 'dropped 3 Notes bullet(s): 1 only task status, 2 without evidence ' <<<"$OUT"
notes_case '- Turning a 1:1 map into flatMap silently breaks every index taken from the source array (here findIndex on w.steps, used to slice the flattened lines): model.ts:399-400 at 12468e9.\n- stat -f is GNU-hostile (bin/harness:815)\n'
check "lessons stay: both posted" [ "$(lessons)" -eq 2 ]

# title cut at 70 chars (comment first line is the whole bullet; the title is what dedupe compares)
L=$(printf 'x%.0s' $(seq 1 90))
notes_case "- $L see bin/harness:1\n"
KEEP=1 ask_case 1700000009-1-1 "- $L see bin/harness:1\n"
check "long bullet: recurred line carries the title cut at 70 chars + ellipsis" grep -q "recurred: $(printf 'x%.0s' $(seq 1 70))… (1700000009-1-1)" "$FAKE_GH_DIR/comments-$INBOX.jsonl"
notes_case '- Hooks run in a fresh shell, so exported variables from the parent session are lost (bin/harness:9)\n'
KEEP=1 ask_case 1700000009-1-1 '- Hooks run in a fresh shell, so exported variables from the parent session are lost (bin/harness:9)\n'
check "long bullet: english title cut at a word boundary" grep -q 'recurred: Hooks run in a fresh shell… (1700000009-1-1)' "$FAKE_GH_DIR/comments-$INBOX.jsonl"
notes_case '- 워커 세션은 부모 셸의 환경 변수를 물려받지 않으므로 헤드리스 실행기에서 명시적으로 넘겨야 하고 그렇지 않으면 값이 사라진다 (bin/harness:9)\n'
KEEP=1 ask_case 1700000009-1-1 '- 워커 세션은 부모 셸의 환경 변수를 물려받지 않으므로 헤드리스 실행기에서 명시적으로 넘겨야 하고 그렇지 않으면 값이 사라진다 (bin/harness:9)\n'
check "long bullet: korean title cut at a space with ellipsis" grep -q 'recurred: 워커 세션은 부모 셸의 환경 변수를 물려받지 않으므로 헤드리스 실행기에서 명시적으로 넘겨야 하고 그렇지 않으면 값이 사라진다… (1700000009-1-1)' "$FAKE_GH_DIR/comments-$INBOX.jsonl"

# status-only bullets are dropped, lessons kept
notes_case '- Commit 34f73c6, 7 files, +79/-14, pushed; PR not opened.\n- seen in bin/harness:1\n'
check "notes status: only the lesson posted" [ "$(lessons)" -eq 1 ]
check "notes status: status bullet not posted" not grep -q '34f73c6' "$FAKE_GH_DIR/comments-$INBOX.jsonl"
check "notes status: warns on dropped bullet" grep -q 'dropped 1 Notes bullet' <<<"$OUT"
notes_case '- Commit 34f73c6, 7 files, +79/-14, pushed; PR not opened.\n'
check "notes status only: gh not called" [ ! -s "$FAKE_GH_LOG" ]

# same title twice in one report -> one comment, no recurred line
notes_case '- seen in bin/harness:1\n- seen in bin/harness:1\n'
check "notes same title twice: one comment" [ "$(lessons)" -eq 1 ]
check "notes same title twice: no recurred line" [ "$(recurs)" -eq 0 ]
check "notes same title twice: summary counts one" grep -q '^wiki: inbox #387: 1 lesson(s) added, 0 recurred' <<<"$OUT"

# lesson text with backticks, quotes and $ reaches the comment unchanged
notes_case '- a `cmd` with "quotes", '"'"'single'"'"' and $HOME in bin/harness:4\n'
check "special characters: body intact" [ "$(comments | jq -r '.body | split("\n")[0]')" = 'a `cmd` with "quotes", '"'"'single'"'"' and $HOME in bin/harness:4' ]

# gh failing: one warning, ask output and rc intact
notes_case '- seen in bin/harness:1\n'; : > "$FAKE_GH_LOG"
fin analyst; FAKE_GH_FAIL=1 ghrun report analyst
check "notes gh fail: rc 0" [ "$RC" -eq 0 ]
check "notes gh fail: warns once" [ "$(grep -c 'harness: wiki: gh' <<<"$OUT")" -eq 1 ]
check "notes gh fail: report still printed" grep -q '^# analyst report' <<<"$OUT"
# #538: no docs/wiki, `wiki` label present: the inbox is created and takes the lesson
NOINBOX=1 notes_case '- seen in bin/harness:1\n'
check "notes no docs/wiki: rc 0" [ "$RC" -eq 0 ]
check "notes no docs/wiki: the fixture has none" [ ! -e docs/wiki ]
check "notes no docs/wiki: inbox created" [ "$(creates)" -eq 1 ]
check "notes no docs/wiki: lesson lands in it" [ "$(lessons 900)" -eq 1 ]
# the label name is matched case-insensitively, as on GitHub
setup; : > "$FAKE_GH_LOG"; gh_state; printf 'Wiki\t123456\tmine\n' > "$FAKE_GH_DIR/labels.tsv"
KEEP=1 notes_case '- seen in bin/harness:1\n'
check "label Wiki: lesson posted" [ "$(lessons)" -eq 1 ]
# report_split — `report analyst` with stdout (SOUT) and stderr (SERR) apart
report_split() {
  fin analyst
  SOUT=$(HOME="$FAKE_HOME" PATH="$GH_PATH" $GUARD env -u HARNESS_ROLE /bin/bash "$HARNESS" report analyst 2>"$WORK/err"); RC=$?
  SERR=$(cat "$WORK/err"); OUT="$SOUT
$SERR"
  probe_err "$SERR"
}
# no label named exactly `wiki`: no issue call, one stdout line, the Notes stay in the report
notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'
printf 'wiki-old\t123456\twiki\nmy wiki\t123456\twiki\n' > "$FAKE_GH_DIR/labels.tsv"; : > "$FAKE_GH_LOG"
report_split
check "no label: rc 0" [ "$RC" -eq 0 ]
check "no label: no issue call" not_grep '^issue ' "$FAKE_GH_LOG"
check "no label: skip line on stdout" grep -qx "wiki: no 'wiki' label in this repository (run harness init); 2 Notes bullet(s) left in the report" <<<"$SOUT"
check "no label: no warning on stderr" [ -z "$SERR" ]
check "no label: report still printed" grep -q '^# analyst report' <<<"$SOUT"
# the label lookup fails (no auth, no remote): one stderr warning, no issue call
notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'; : > "$FAKE_GH_LOG"
FAKE_GH_FAIL=1 report_split
check "label lookup fails: rc 0" [ "$RC" -eq 0 ]
check "label lookup fails: no issue call" not_grep '^issue ' "$FAKE_GH_LOG"
check "label lookup fails: the one stderr line" [ "$SERR" = 'harness: wiki: gh label list failed; 2 Notes bullet(s) not filed as issues, they remain in the report' ]
check "label lookup fails: no wiki line on stdout" not_grep '^wiki:' <<<"$SOUT"
# a label lookup that never answers is killed (labels_gh): the same warning and rc; unbounded, GUARD kills the report
notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'
HARNESS_LABEL_TIMEOUT_S=1 FAKE_GH_HANG=1 report_split
check "label lookup hangs: rc 0" [ "$RC" -eq 0 ]
check "label lookup hangs: the one stderr line" [ "$SERR" = 'harness: wiki: gh label list failed; 2 Notes bullet(s) not filed as issues, they remain in the report' ]
# label present, the inbox lookup fails: its own warning, rc unchanged
notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'; : > "$FAKE_GH_LOG"
fin analyst; FAKE_GH_ISSUE_LIST_FAIL=1 ghrun report analyst
check "notes issue list fails: warning names the count" grep -qx 'harness: wiki: gh issue list failed; 2 Notes bullet(s) not filed as issues, they remain in the report' <<<"$OUT"
check "notes issue list fails: rc 0" [ "$RC" -eq 0 ]
# comment fails after one success: n - made - recurred - skipped (4 bullets, 1 made, 1 duplicate -> 2 left); the loop stops
setup; : > "$FAKE_GH_LOG"; gh_state
FAKE_GH_COMMENT_OK=1 KEEP=1 notes_case '- seen in bin/harness:1\n- seen in bin/harness:1\n- second in bin/harness:2\n- third in bin/harness:3\n'
check "notes comment fails: warning counts the bullets left (2)" grep -q 'gh issue comment failed; 2 Notes bullet(s) not filed' <<<"$OUT"
check "notes comment fails: no comment after the failed one (2 attempts)" [ "$(posts)" -eq 2 ]
check "notes comment fails: rc 0" [ "$RC" -eq 0 ]
check "notes comment fails: summary still printed" grep -q '^wiki: inbox #387: 1 lesson(s) added' <<<"$OUT"
# inbox creation fails
setup; : > "$FAKE_GH_LOG"; NOINBOX=1 gh_state
FAKE_GH_CREATE_FAIL=1 KEEP=1 notes_case '- seen in bin/harness:1\n'
check "inbox create fails: rc 0" [ "$RC" -eq 0 ]
check "inbox create fails: no comment attempted" [ "$(posts)" -eq 0 ]
check "inbox create fails: warns once" [ "$(grep -c 'gh issue create failed' <<<"$OUT")" -eq 1 ]
# working gh: posted as before
notes_case '- seen in bin/harness:1\n- also in bin/harness:2\n'
check "notes wiki: two lessons posted" [ "$(lessons)" -eq 2 ]
check "notes wiki: no-label line absent" not grep -q "no 'wiki' label" <<<"$OUT"

# gh missing: PATH holds only the tools harness needs, no gh
setup; mkdir -p nogh
for t in bash sh awk sed cut grep date git jq mkdir cat printf ls wc tr head tail sort rm find stat perl env dirname basename uname mktemp; do
  p=$(command -v "$t" 2>/dev/null) && [ -x "$p" ] && ln -sf "$p" "nogh/$t"
done
mkdir -p .harness/reports .harness/asks; printf '1700000000-1-1 1700000000\n' > .harness/asks/analyst.current
printf '# analyst report\nstatus: done\n## Notes\n- seen in bin/harness:1\n' > .harness/reports/analyst.md
fin analyst; OUT=$(PATH="$WORK/nogh" /bin/bash "$HARNESS" report analyst 2>&1); RC=$?; probe_err "$OUT"
check "notes gh missing: rc 0" [ "$RC" -eq 0 ]
check "notes gh missing: warns" grep -q 'harness: wiki: gh not found' <<<"$OUT"

# no-evidence-only, none, no Notes: gh never called
notes_case '- none\n'
check "notes none: gh not called" [ ! -s "$FAKE_GH_LOG" ]
notes_case '- no proof here at all\n- also unproven\n'
check "notes without evidence: warns" grep -q 'dropped 2 Notes bullet' <<<"$OUT"
check "notes without evidence: gh not called" [ ! -s "$FAKE_GH_LOG" ]
notes_case ''
check "empty Notes: gh not called" [ ! -s "$FAKE_GH_LOG" ]

# reviewer: Notes before VERDICT
setup; : > "$FAKE_GH_LOG"; gh_state
mkdir -p .harness/reports .harness/asks
printf '1700000001-1-2 1700000001\n' > .harness/asks/reviewer.current
printf '# reviewer report\nstatus: done\n## Notes\n- race seen in .harness/progress.jsonl\nVERDICT: PASS\n' > .harness/reports/reviewer.md
fin reviewer; ghrun report reviewer
check "notes before VERDICT: rc 0" [ "$RC" -eq 0 ]
check "notes reviewer posted" [ "$(lessons)" -eq 1 ]
check "reviewer VERDICT still last line" [ "$(printf '%s\n' "$OUT" | tail -1)" = "VERDICT: PASS" ]

# reviewer verdict: exit status and the next: line (#460)
vsetup() { setup; mkdir -p .harness/reports .harness/asks
  printf '1700000001-1-2 1700000001\n' > .harness/asks/reviewer.current; fin reviewer; }
vsetup
printf '# reviewer report\nstatus: done\nVERDICT: FAIL\n' > .harness/reports/reviewer.md
run report reviewer
check "verdict FAIL: rc 5" [ "$RC" -eq 5 ]
check "verdict FAIL: report prints the next line (#460)" grep -qxF "next: review FAIL: send the findings to the implementer with /implement (see the prompt's review rules for Minor, Style and repeated FAILs); your call: when two FAILs of one change have a finding of the same class, send no further fix within that design and first /analyze a new one (the prompt's rule)." <<<"$OUT"
(cd / && run -C "$WORK" report reviewer; printf '%s\n' "$OUT" > "$WORK/c.out")
check "verdict FAIL with -C: the next line names the folder (#460)" grep -q "^next: review FAIL in $(cd "$WORK" && pwd): " "$WORK/c.out"
vsetup
printf '# reviewer report\nstatus: done\n' > .harness/reports/reviewer.md
echo sess-1 > .harness/asks/reviewer.session
run report reviewer
check "no VERDICT line: rc 3" [ "$RC" -eq 3 ]
check "no VERDICT line: report prints the next line (#460)" grep -qF "next: ask it to rewrite the report: harness ask reviewer --keep 'Rewrite" <<<"$OUT"
run close reviewer
run report reviewer
check "no VERDICT line after close: stderr does not ask for a rewrite (#460)" not_grep 'ask it to rewrite' <<<"$OUT"
check "no VERDICT line after close: --keep cannot reach the run, so no keep command (#460)" bash -c '[ "$2" -eq 3 ] && grep -qxF "next: your call: reviewer'\''s run has no recorded session, so --keep would resume an earlier task or run fresh and cannot write this report; send the task again." <<<"$1" && ! grep -qF -- "--keep '\''Rewrite" <<<"$1"' _ "$OUT" "$RC"

# continuation lines, evidence strictness, no ask-id
notes_case '- wrapped lesson that\n  cites tests/x.sh:42 on the next line\n'
check "notes continuation joined" grep -q "that cites tests/x.sh:42" "$FAKE_GH_DIR/comments-$INBOX.jsonl"
for ok in 'see 1700000000-123-456' 'bin/harness:815' 'foo.sh:12' 'stale cache, commit 79a1964' 'stale cache, commit deadbee1' 'in .harness/progress.jsonl' 'see run.log'; do
  notes_case "- $ok\n"
  check "evidence accepted: $ok" [ "$(lessons)" -eq 1 ]
done
for bad in 'step:2' 'host:8080' 'about 12345678 items' 'deadbeef word' 'abcdefabc' 'v1.2 notes'; do
  notes_case "- $bad\n"
  check "evidence rejected: $bad" [ "$(lessons)" -eq 0 ]
done
notes_case '- x\n'; : > "$FAKE_GH_LOG"
notes_case '- see bin/harness:1\n'; : > "$FAKE_GH_LOG"
rm -f .harness/asks/analyst.current
fin analyst; ghrun report analyst
check "notes no ask-id: gh not called" [ ! -s "$FAKE_GH_LOG" ]
check "notes no ask-id: warns" grep -q 'no ask-id' <<<"$OUT"

# --- shared defaults: one source (lib/harness-defaults.sh) ------------------------------------
setup
DEF=$(/bin/bash "$HARNESS" _defaults); dv() { printf '%s\n' "$DEF" | sed -n "s/^$1=//p"; }
check "_defaults lists the roles" [ "$(dv HARNESS_ROLES)" = "analyst implementer reviewer" ]
CDPATH=. /bin/bash "$HARNESS" _defaults >"$WORK/cdp.out" 2>&1; rc=$?
check "CDPATH=. harness _defaults exits 0" [ "$rc" = 0 ]
check "CDPATH=. harness _defaults prints no extra output" [ "$(cat "$WORK/cdp.out")" = "$DEF" ]
T_DEF=$(dv HARNESS_DEFAULT_TIMEOUT_MS); T_IMPL=$(dv HARNESS_IMPLEMENTER_TIMEOUT_MS)
check "default ask timeouts equal the headless caps (ms)" bash -c '[ "$1" = $(($3 * 1000)) ] && [ "$2" = $(($4 * 1000)) ]' _ "$T_DEF" "$T_IMPL" "$(dv HARNESS_HL_MAX_S_DEFAULT)" "$(dv HARNESS_HL_MAX_S_IMPLEMENTER_DEFAULT)"
OUT=$(/bin/bash "$HARNESS" 2>&1)
check "usage text prints the default timeouts" bash -c 'grep -q "implementer $2" <<<"$1" && grep -q "others $3" <<<"$1"' _ "$OUT" "$T_IMPL" "$T_DEF"
check "no config template left in bin/harness (#257)" bash -c '! grep -q "config_template\|ensure_config" "$1"' _ "$HARNESS"
check "metrics --json lists every role" bash -c 'cd "$1" && "$2" metrics --json | jq -e ".current.roles | keys == [\"analyst\",\"implementer\",\"reviewer\"]" >/dev/null' _ "$WORK" "$HARNESS"

check "_defaults: headless cap implementer 90 min, others 60" bash -c '[ "$1" = 5400 ] && [ "$2" = 3600 ]' _ "$(dv HARNESS_HL_MAX_S_IMPLEMENTER_DEFAULT)" "$(dv HARNESS_HL_MAX_S_DEFAULT)"

# --- harness init / checkout marker (decision 0010) ---
ALLOW_JSON='["Bash(harness)","Bash(harness *)"]'
ASK_JSON='["Bash(harness * --force*)","Bash(gh pr merge*)"]'
DENY_JSON='["Bash(git reset *--hard*)","Bash(git clean *)","Bash(git push *--force*)","Bash(git push -f*)","Bash(git push * -f*)","Read(.env)","Read(.env.*)","Read(~/.ssh/**)","Read(~/.aws/**)","Bash(git checkout -- .)","Bash(git checkout .)","Bash(git restore .)","Bash(git stash drop*)","Bash(git stash clear*)","Bash(git push *--delete*)","Bash(git push -d*)","Bash(git push * -d*)","Bash(git push * +*)","Bash(git push * :**)","Read(~/.config/gh/**)","Read(~/.gnupg/**)","Read(~/.npmrc)","Read(~/.git-credentials)"]'
OLD_DENY_JSON='["Bash(git reset *--hard*)","Bash(git clean *)","Bash(git push *--force*)","Bash(git push -f*)","Bash(git push * -f*)","Read(.env)","Read(.env.*)","Read(~/.ssh/**)","Read(~/.aws/**)"]'
OLD_ASK_JSON='["Bash(harness * --force*)"]'
setup; rm -rf .harness
run ask analyst "q"
check "ask without marker: exit 1" [ "$RC" = 1 ]
check "ask without marker: message" grep -q "not a harness checkout (no .harness/asks); run 'harness init' here first" <<<"$OUT"
check "ask without marker: no .harness created" [ ! -e .harness ]
run status
check "status without marker still works" [ "$RC" = 0 ]
check "status without marker creates nothing" [ ! -e .harness ]

setup; rm -rf .harness
run init
check "init: exit 0" [ "$RC" = 0 ]
check "init creates asks/" [ -d .harness/asks ]
check "init warns when no lint/test key is configured (#324)" grep -qF 'verify gate unconfigured' <<<"$OUT"
check "init warning names the config file and the opt-out" grep -qF '{"test": false}' <<<"$OUT"
check "init warning is one line" [ "$(grep -c 'verify gate unconfigured' <<<"$OUT")" = 1 ]
mkdir -p .claude; echo '{"test":"true"}' > .claude/harness.json
run init
check "init: no warning with a test key (#324)" bash -c '! grep -qF "verify gate unconfigured" <<<"$1"' _ "$OUT"
echo '{"test":false}' > .claude/harness.json
run init
check "init: no warning with {test:false} (#324)" bash -c '! grep -qF "verify gate unconfigured" <<<"$1"' _ "$OUT"
rm -f .claude/harness.json
check "init creates no config.json (#257)" [ ! -e .harness/config.json ]
check "init output does not mention config.json" bash -c '! grep -q config.json <<<"$1"' _ "$OUT"
check "init writes settings.local.json agent conductor" [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]
check "init (default) leaves the tracked settings.json alone" [ ! -e .claude/settings.json ]
check "init names the target file" grep -q "settings.local.json" <<<"$OUT"
run status
check "status creates no config.json (#257)" [ ! -e .harness/config.json ]
run init
check "init is idempotent" bash -c '[ "$1" = 0 ] && [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]' _ "$RC"
check "init writes autoCompactWindow 400000 (#276)" [ "$(jq -c .autoCompactWindow .claude/settings.local.json)" = 400000 ]
cp .claude/settings.local.json "$WORK/acw1.json"; run init
check "init twice: settings.local.json bytes equal (#276)" cmp -s "$WORK/acw1.json" .claude/settings.local.json
setup; rm -rf .harness; mkdir -p .claude; printf '{"autoCompactWindow":300000}\n' > .claude/settings.local.json
run init
check "init keeps an existing autoCompactWindow (#276)" [ "$(jq -c .autoCompactWindow .claude/settings.local.json)" = 300000 ]
check "init says the value was kept (#276)" grep -qF "autoCompactWindow already 300000" <<<"$OUT"
check "init still sets agent next to a kept autoCompactWindow (#276)" [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]
setup; rm -rf .harness; run init --no-agent
check "init --no-agent writes no autoCompactWindow (#276)" jq -e 'has("autoCompactWindow") | not' .claude/settings.local.json
# conductor session only (#276): a foreign agent in the target file means no key
setup; rm -rf .harness; mkdir -p .claude; printf '{"agent":"other"}\n' > .claude/settings.local.json
run init
check "init: foreign agent in local: no autoCompactWindow (#276)" jq -e 'has("autoCompactWindow") | not' .claude/settings.local.json
check "init: foreign agent in local: says why (#276)" grep -qF "autoCompactWindow not set" <<<"$OUT"
setup; rm -rf .harness; mkdir -p .claude; printf '{"agent":"other"}\n' > .claude/settings.json
run init --shared
check "init --shared: foreign agent in settings.json: no autoCompactWindow anywhere (#276)" bash -c '! cat .claude/settings.json .claude/settings.local.json | grep -q autoCompactWindow'
check "init --shared: foreign agent in settings.json: says why (#276)" grep -qF "autoCompactWindow not set" <<<"$OUT"
# a tracked value is respected: local outranks it, so nothing is written to local (#276)
setup; rm -rf .harness; mkdir -p .claude; printf '{"autoCompactWindow":250000}\n' > .claude/settings.json
run init
check "init: tracked settings.json value: local gets none (#276)" jq -e 'has("autoCompactWindow") | not' .claude/settings.local.json
check "init: tracked settings.json value: says already 250000 (#276)" grep -qF "settings.json: autoCompactWindow already 250000" <<<"$OUT"
check "init: tracked settings.json value: agent still set (#276)" [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]
run init --bogus
check "init rejects unknown flag" [ "$RC" != 0 ]

# #257: the test-only _mtime subcommand is gone: an unknown command prints usage
setup
run _mtime .
check "_mtime is an unknown command (usage, rc 1)" bash -c '[ "$1" = 1 ] && grep -q "^usage:" <<<"$2"' _ "$RC" "$OUT"

# worker deny rules (#165): the rules, written by every init into settings.local.json
eval "$(sed -n '/^digits_only() {/,/^}/p;/^file_mtime() {/,/^}/p' "$HARNESS")"
mtime() { file_mtime "$1"; }
setup; rm -rf .harness .claude
run init
check "init deny: settings.local.json has exactly the harness deny rules in order" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
check "init deny: output lists the added rules" grep -qF 'Bash(git clean *)' <<<"$OUT"
M1=$(mtime .claude/settings.local.json)
sleep 1.1
run init
check "init deny re-run: same count, no duplicates" [ "$(jq '.permissions.deny | length' .claude/settings.local.json)" = "$(jq length <<<"$DENY_JSON")" ]
check "init deny re-run: file not rewritten" [ "$(mtime .claude/settings.local.json)" = "$M1" ]
check "init deny re-run: says the rules are present" grep -q "deny rules present" <<<"$OUT"
check "init deny re-run: no .bak (nothing changed)" [ ! -e .claude/settings.local.json.bak ]

setup; rm -rf .harness; mkdir -p .claude; SEED='{"permissions":{"deny":["Bash(curl *)"],"allow":["Bash(ls *)"]}}'; printf '%s\n' "$SEED" > .claude/settings.local.json
run init
check "init deny merge: existing deny entry first, harness rules after" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$(jq -c '["Bash(curl *)"] + .' <<<"$DENY_JSON")" ]
check "init deny merge: user allow kept first (#316)" [ "$(jq -c '.permissions.allow[0]' .claude/settings.local.json)" = '"Bash(ls *)"' ]
check "init deny merge: .bak equals the seed" [ "$(jq -c . .claude/settings.local.json.bak)" = "$(jq -c . <<<"$SEED")" ]
check "init deny merge: agent set too" [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]

setup; rm -rf .harness; mkdir -p .claude; printf '{"agent":"conductor","permissions":{"deny":["Bash(git clean *)","Read(.env)"]}}\n' > .claude/settings.local.json
run init
check "init deny partial: only missing rules appended, no duplicates" [ "$(jq -c '.permissions.deny | length' .claude/settings.local.json)" = "$(jq length <<<"$DENY_JSON")" ]
check "init deny partial: existing order kept" [ "$(jq -c '.permissions.deny[0:2]' .claude/settings.local.json)" = '["Bash(git clean *)","Read(.env)"]' ]

# harness allow and ask rules (#316): written next to the deny rules, always into settings.local.json
setup; rm -rf .harness .claude
run init
check "init allow/ask: exact allow rules in order (#316)" [ "$(jq -c .permissions.allow .claude/settings.local.json)" = "$ALLOW_JSON" ]
check "init allow/ask: exact ask rule (#316)" [ "$(jq -c .permissions.ask .claude/settings.local.json)" = "$ASK_JSON" ]
check "init allow/ask: output lists them (#316)" bash -c 'grep -qF "Bash(harness *)" <<<"$1" && grep -qF "Bash(harness * --force*)" <<<"$1"' _ "$OUT"
check "init allow/ask: deny rules unchanged (#316)" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
cp .claude/settings.local.json "$WORK/aa1.json"; run init
check "init allow/ask twice: bytes equal (#316)" cmp -s "$WORK/aa1.json" .claude/settings.local.json
check "init allow/ask twice: nothing to write, says present (#316)" grep -q "allow and ask rules present" <<<"$OUT"
setup; rm -rf .harness; mkdir -p .claude; printf '{"permissions":{"allow":["Bash(ls *)","Bash(harness *)"],"ask":["Bash(rm *)"]}}\n' > .claude/settings.local.json
run init
check "init allow/ask merge: user rule kept, harness rules appended once (#316)" [ "$(jq -c .permissions.allow .claude/settings.local.json)" = '["Bash(ls *)","Bash(harness *)","Bash(harness)"]' ]
check "init allow/ask merge: user ask kept, harness ask appended (#316)" [ "$(jq -c .permissions.ask .claude/settings.local.json)" = "$(jq -c '["Bash(rm *)"] + .' <<<"$ASK_JSON")" ]
setup; rm -rf .harness .claude
run init --shared
check "init --shared: allow/ask not in settings.json (#316)" jq -e 'has("permissions") | not' .claude/settings.json
check "init --shared: allow/ask in settings.local.json (#316)" [ "$(jq -c '[.permissions.allow, .permissions.ask]' .claude/settings.local.json)" = "[$ALLOW_JSON,$ASK_JSON]" ]
setup; rm -rf .harness .claude
run init --no-agent
check "init --no-agent: allow/ask still written (#316)" [ "$(jq -c '[.permissions.allow, .permissions.ask]' .claude/settings.local.json)" = "[$ALLOW_JSON,$ASK_JSON]" ]

# an unmergeable settings file fails init before anything is created (#165, user decision 2026-11-19)
# odd_case LABEL CONTENT MSG — init exits non-zero, file byte-identical, no .bak, message names the file + MSG, nothing created
# nothing_created LABEL — init left no trace: no .harness/asks, no config.json, no ignore line in .git/info/exclude (git's stock template comments and blank lines do not count)
nothing_created() {
  check "init odd ($1): nothing created" bash -c '[ ! -e .harness/asks ] && [ ! -e .harness/config.json ] && ! grep -qsvE "^[[:space:]]*(#|\$)" .git/info/exclude && [ ! -e AGENTS.md ]' _
}
odd_case() {
  setup; git init -q; rm -rf .harness AGENTS.md; mkdir -p .claude; printf "$2" > .claude/settings.local.json; cp .claude/settings.local.json "$WORK/before.json"
  run init
  check "init odd ($1): exits non-zero" [ "$RC" != 0 ]
  check "init odd ($1): file byte-identical" cmp -s "$WORK/before.json" .claude/settings.local.json
  check "init odd ($1): no .bak" [ ! -e .claude/settings.local.json.bak ]
  check "init odd ($1): message names the file and the problem" grep -qF -- ".claude/settings.local.json $3" <<<"$OUT"
  nothing_created "$1"
}
odd_case "invalid JSON" '{"a":' "is not valid JSON"
odd_case "empty" '' "is empty"
odd_case "whitespace only" ' \n\n' "is empty"
odd_case "top level array" '[1]\n' "has a top level that is not an object"
odd_case "permissions not object" '{"permissions":"x"}\n' "has a permissions that is not an object"
odd_case "deny not array" '{"permissions":{"deny":"nope"},"model":"x"}\n' "has a permissions.deny that is not an array"
check "init odd: deny message is not the permissions one" bash -c '! grep -qF "permissions that is not an object" <<<"$1"' _ "$OUT"
ERR=$(PATH="$HERE/../bin:$PATH" env -u HARNESS_ROLE /bin/bash "$HARNESS" init 2>&1 >/dev/null)
probe_err "$ERR"
check "init odd: message on stderr" grep -q "permissions.deny" <<<"$ERR"
odd_case "allow not array" '{"permissions":{"allow":"nope"},"model":"x"}\n' "has a permissions.allow that is not an array"
odd_case "ask not array" '{"permissions":{"ask":{"a":1}}}\n' "has a permissions.ask that is not an array"
# a settings path that is a directory or an unreadable file: its own message, no raw error leaked, nothing changed
setup; git init -q; rm -rf .harness .claude AGENTS.md; mkdir -p .claude/settings.local.json
run init
check "init odd (directory): exits non-zero" [ "$RC" != 0 ]
check "init odd (directory): own message" grep -qF ".claude/settings.local.json is not a regular file" <<<"$OUT"
check "init odd (directory): not reported as empty or invalid JSON" bash -c '! grep -qE "empty|not valid JSON" <<<"$1"' _ "$OUT"
nothing_created "directory"
if [ "$(id -u)" = 0 ]; then echo "skip: init odd (unreadable file) — root reads mode 000 files"
else
  setup; git init -q; rm -rf .harness AGENTS.md; mkdir -p .claude; printf '{"a":1}\n' > .claude/settings.local.json; chmod 000 .claude/settings.local.json
  run init
  chmod 644 .claude/settings.local.json
  check "init odd (unreadable): exits non-zero" [ "$RC" != 0 ]
  check "init odd (unreadable): own message" grep -qF ".claude/settings.local.json is not readable" <<<"$OUT"
  check "init odd (unreadable): no raw error leaked, not called empty" bash -c '! grep -qiE "permission denied|empty|not valid JSON" <<<"$1"' _ "$OUT"
  chmod 000 .claude/settings.local.json
  nothing_created "unreadable"
  chmod 644 .claude/settings.local.json
fi
# null counts as absent: the deny rules are merged in, other keys kept
setup; rm -rf .harness; mkdir -p .claude; printf '{"permissions":null,"model":"x"}\n' > .claude/settings.local.json
run init
check "init null permissions: rc 0, harness rules merged, model kept" bash -c '[ "$1" = 0 ] && [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$2" ] && [ "$(jq -r .model .claude/settings.local.json)" = x ]' _ "$RC" "$DENY_JSON"
setup; rm -rf .harness; mkdir -p .claude; printf '{"permissions":{"deny":null,"allow":["Bash(ls *)"]}}\n' > .claude/settings.local.json
run init
check "init null deny: rc 0, harness rules merged, allow kept" bash -c '[ "$1" = 0 ] && [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$2" ] && [ "$(jq -c .permissions.allow[0] .claude/settings.local.json)" = "\"Bash(ls *)\"" ]' _ "$RC" "$DENY_JSON"

setup; rm -rf .harness .claude; mkdir -p .claude; printf '[1]\n' > .claude/settings.json; cp .claude/settings.json "$WORK/before.json"
run init --shared
check "init --shared odd settings.json: exits non-zero" [ "$RC" != 0 ]
check "init --shared odd settings.json: names settings.json" grep -qF ".claude/settings.json has a top level" <<<"$OUT"
check "init --shared odd settings.json: file unchanged" cmp -s "$WORK/before.json" .claude/settings.json
check "init --shared odd settings.json: settings.local.json not created, nothing else" bash -c '[ ! -e .claude/settings.local.json ] && [ ! -e .harness ]'
setup; rm -rf .harness .claude; mkdir -p .claude; printf '{"a":1}\n' > .claude/settings.json; printf '{"permissions":[]}\n' > .claude/settings.local.json; cp .claude/settings.json "$WORK/b1"; cp .claude/settings.local.json "$WORK/b2"
run init --shared
check "init --shared odd local, good shared: fails, neither file changed" bash -c '[ "$1" != 0 ] && cmp -s "$2" .claude/settings.json && cmp -s "$3" .claude/settings.local.json && [ ! -e .harness ]' _ "$RC" "$WORK/b1" "$WORK/b2"
setup; rm -rf .harness .claude; mkdir -p .claude; printf '[1]\n' > .claude/settings.json
run init --shared --no-agent
check "init --shared --no-agent: odd settings.json is not touched, so init works" [ "$RC" = 0 ]
setup; rm -rf .harness .claude; mkdir -p .claude; printf '{"agent":"solo","permissions":{"deny":[]}}\n' > .claude/settings.local.json
run init
check "init: a different agent value is still not an error" [ "$RC" = 0 ]

# symlinked settings.local.json: rules added, symlink survives, .bak written once
setup; rm -rf .harness .claude; mkdir real .claude; printf '{"model":"x"}\n' > real/s.json; ln -s ../real/s.json .claude/settings.local.json
run init
check "init symlink: rules added through the link" [ "$(jq -c .permissions.deny real/s.json)" = "$DENY_JSON" ]
check "init symlink: still a symlink" [ -L .claude/settings.local.json ]
check "init symlink: .bak written" [ "$(jq -r .model .claude/settings.local.json.bak)" = x ]
jq 'del(.permissions.deny[0])' real/s.json > real/t && cat real/t > real/s.json
run init
check "init symlink: second change adds the rule again" [ "$(jq '.permissions.deny | length' real/s.json)" = "$(jq length <<<"$DENY_JSON")" ]
check "init symlink: .bak not overwritten by the second change" [ "$(jq -c . .claude/settings.local.json.bak)" = '{"model":"x"}' ]

# harness ask warns (never refuses) when the checkout lacks the deny rules (#165, D5)
setup; export FAKE_CLAUDE_MODE=success; unset FAKE_CLAUDE_DENY; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
rm -f .claude/settings.local.json
hrun ask analyst "q"
check "ask warns: settings.local.json missing" grep -q "lacks harness permission rules (deny, allow, ask); run 'harness init' again" <<<"$OUT"
check "ask warns (missing): the ask still ran" [ -s "$FAKE_LOG" ]
setup; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
mkdir -p .claude; jq -n '{permissions:{deny:["Bash(git clean *)"]}}' > .claude/settings.local.json
hrun ask analyst "q"
check "ask warns: partial deny set" grep -q "lacks harness permission rules" <<<"$OUT"
check "ask warns (partial): the ask still ran" [ -s "$FAKE_LOG" ]
setup; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
hrun ask analyst "q"
check "ask: no warning when the set is complete" not_grep "permission rules" <<<"$OUT"
setup; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
mkdir -p .claude; jq -n --argjson d "$DENY_JSON" '{permissions:{deny:$d}}' > .claude/settings.local.json
hrun ask analyst "q"
check "ask warns: deny rules but no allow/ask (#316)" grep -q "lacks harness permission rules" <<<"$OUT"
jq -n --argjson d "$DENY_JSON" --argjson a "$ALLOW_JSON" '{permissions:{deny:$d,allow:$a}}' > .claude/settings.local.json
hrun ask analyst "q"
check "ask warns: deny and allow but no ask (#316)" grep -q "lacks harness permission rules" <<<"$OUT"
# #413: a checkout initialised before it has the old nine deny rules and one ask rule: warned, then init adds only the new ones
setup; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
jq -n --argjson d "$OLD_DENY_JSON" --argjson a "$ALLOW_JSON" --argjson k "$OLD_ASK_JSON" '{permissions:{deny:$d,allow:$a,ask:$k}}' > .claude/settings.local.json
hrun ask analyst "q"
check "ask warns: old nine deny rules and old ask list (#413)" grep -q "lacks harness permission rules" <<<"$OUT"
run init
check "init after old rules: deny list is old nine then new ones, in order" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
check "init after old rules: ask list is old then merge rule" [ "$(jq -c .permissions.ask .claude/settings.local.json)" = "$ASK_JSON" ]
check "init after old rules: output names only the added rules" bash -c 'grep -qF "added deny rules: Bash(git checkout -- .)" <<<"$1" && ! grep -F "added deny rules" <<<"$1" | grep -qF "git reset" && grep -qF "added ask rules: Bash(gh pr merge*)" <<<"$1"' _ "$OUT"
hrun ask analyst "q"
check "ask after init: no warning" not_grep "permission rules" <<<"$OUT"
jq -n --argjson d "$DENY_JSON" --argjson a "$ALLOW_JSON" --argjson k "$ASK_JSON" '{permissions:{deny:$d,allow:$a,ask:$k}}' > .claude/settings.local.json
hrun ask analyst "q"
check "ask: all three lists present: no warning (#316)" not_grep "permission rules" <<<"$OUT"
check "ask (complete): the ask ran" [ -s "$FAKE_LOG" ]
# the warning names the checkout; under -C it is that checkout's own file that is checked
setup; export FAKE_CLAUDE_MODE=success; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
LANE="$WORK/lane1"; mkdir -p "$LANE/.harness/asks" "$LANE/.claude"
hrun -C "$LANE" ask analyst "q"
check "ask warns under -C: names the lane path" grep -qF "$(cd "$LANE" && pwd -P)" <<<"$(grep 'lacks harness permission rules' <<<"$OUT")"
check "ask warns under -C: still says run harness init" grep -q "harness init" <<<"$OUT"
jq -n --argjson d "$DENY_JSON" --argjson a "$ALLOW_JSON" --argjson k "$ASK_JSON" '{permissions:{deny:$d,allow:$a,ask:$k}}' > "$LANE/.claude/settings.local.json"
hrun -C "$LANE" ask analyst "q"
check "ask under -C: lane file complete, no warning (the primary's file is not consulted)" not_grep "permission rules" <<<"$OUT"
# (the no-mirror guard for a nested non-worktree -C dir is tested inside git in tests/lane.test.sh, #252)
check "ask under -C: its own row is in the folder" [ "$(jq -s 'length' "$LANE/.harness/progress.jsonl")" -ge 1 ]

# #498: the minutes the worker reads on stdin: the run's cap (role default, lowered or raised), or a shorter --timeout
budget_ask() { local cap=$1; shift; setup; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"
  HARNESS_HL_MAX_S=$cap hrun ask analyst "$@" q; got="$got/$(sed -n 's/^Time budget: \([0-9]*\) min$/\1/p' "$FAKE_LOG")"; }
got=""; budget_ask ""; budget_ask "" --timeout 90000; budget_ask 600; budget_ask 600 --timeout 3600000; budget_ask 7200
check "ask: the worker's time budget is the effective wait (#498)" [ "$got" = "/$(($(dv HARNESS_HL_MAX_S_DEFAULT) / 60))/2/10/10/120" ]
unset FAKE_CLAUDE_MODE FAKE_REPORT_CMD

# --- #413: ask refuses when a configured conductor-gate hook file is missing; other missing hooks warn
# hooksettings FILE CMD... — write FILE with one PreToolUse hook per CMD (parents created)
hooksettings() { local f=$1; shift; mkdir -p "$(dirname "$f")"; printf '%s\n' "$@" | jq -R '{type:"command",command:.}' | jq -s '{hooks:{PreToolUse:[{matcher:"Bash",hooks:.}]}}' > "$f"; }
hsetup() { setup; export FAKE_CLAUDE_MODE=success; export FAKE_REPORT_CMD="$(REPORT_HOOK analyst)"; mkdir -p "$WORK/hooks"; printf '#!/bin/sh\n' > "$WORK/hooks/ok.sh"; }
hsetup
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/conductor-gate.sh"
hrun ask analyst "q"
check "gate missing: ask refuses (rc 1)" [ "$RC" -eq 1 ]
check "gate missing: message names the path" grep -qF "$WORK/hooks/conductor-gate.sh" <<<"$OUT"
check "gate missing: message names the settings file" grep -qF "$FAKE_HOME/.claude/settings.json" <<<"$OUT"
check "gate missing: message gives the fix" grep -q "install.sh" <<<"$OUT"
check "gate missing: nothing started (no claude call)" [ ! -s "$FAKE_LOG" ]
check "gate missing: no progress row" [ ! -s .harness/progress.jsonl ]
hrun -C "$WORK" ask analyst "q"
check "gate missing under -C: refuses too" [ "$RC" -eq 1 ]
OUT=$(HARNESS_ROLE=worker $GUARD /bin/bash "$HARNESS" status 2>&1); RC=$?
check "gate missing: status is not blocked" [ "$RC" -eq 0 ]
# dangling symlink counts as missing
hsetup
ln -s "$WORK/hooks/gone" "$WORK/hooks/conductor-gate.sh"
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/conductor-gate.sh"
hrun ask analyst "q"
check "gate dangling symlink: refuses" [ "$RC" -eq 1 ]
check "gate dangling symlink: nothing started" [ ! -s "$FAKE_LOG" ]
# ~ and $FAKE_HOME expand against HOME (the fake one); the gate named in the repo's own settings file counts too
hsetup
hooksettings "$FAKE_HOME/.claude/settings.json" '~/hooks/conductor-gate.sh'
hrun ask analyst "q"
check "gate with ~: refuses, names the expanded path" bash -c '[ "$1" = 1 ] && grep -qF "$2/hooks/conductor-gate.sh" <<<"$3"' _ "$RC" "$FAKE_HOME" "$OUT"
hooksettings "$FAKE_HOME/.claude/settings.json" '$HOME/hooks/conductor-gate.sh --flag'
hrun ask analyst "q"
check "gate with \$HOME and an argument: refuses" [ "$RC" -eq 1 ]
# other half: the gate file is present and its command carries an argument -> not refused
hsetup
cp "$WORK/hooks/ok.sh" "$WORK/hooks/conductor-gate.sh"
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/conductor-gate.sh --flag"
hrun ask analyst "q"
check "gate present with an argument: ask is not refused" [ -s "$FAKE_LOG" ]
check "gate present with an argument: no refusal message" not_grep "conductor gate hook" <<<"$OUT"
hsetup
hooksettings "$WORK/.claude/settings.local.json" "$WORK/hooks/conductor-gate.sh"
hrun ask analyst "q"
check "gate missing in the repo's settings.local.json: refuses, names that file" bash -c '[ "$1" = 1 ] && grep -qF "$2/.claude/settings.local.json" <<<"$3"' _ "$RC" "$WORK" "$OUT"
# another hook missing: one warning, the ask goes on
hsetup
cp "$WORK/hooks/ok.sh" "$WORK/hooks/conductor-gate.sh"
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/conductor-gate.sh" "$WORK/hooks/notify-gone.sh"
hrun ask analyst "q"
check "other hook missing: ask goes on" [ -s "$FAKE_LOG" ]
check "other hook missing: one warning naming the path" bash -c '[ "$(grep -c "warning: hook" <<<"$1")" = 1 ] && grep "warning: hook" <<<"$1" | grep -qF "$2/hooks/notify-gone.sh"' _ "$OUT" "$WORK"
# non-path commands are skipped
hsetup
cp "$WORK/hooks/ok.sh" "$WORK/hooks/conductor-gate.sh"
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/conductor-gate.sh" 'jq -e . >/dev/null' 'echo hi; true' 'no-such-program-413 --x' 'relative/hook.sh'
hrun ask analyst "q"
check "non-path commands: no warning" not_grep "hook" <<<"$OUT"
check "non-path commands: ask ran" [ -s "$FAKE_LOG" ]
# valid setup, no hooks at all, unreadable JSON: no refusal, no hook warning
hsetup
hooksettings "$FAKE_HOME/.claude/settings.json" "$WORK/hooks/ok.sh"
hrun ask analyst "q"
check "valid hooks: no hook output" not_grep "hook" <<<"$OUT"
check "valid hooks: ask ran" [ -s "$FAKE_LOG" ]
hsetup
hrun ask analyst "q"
check "no settings with hooks at all: ask runs, no refusal" bash -c '[ "$1" = 0 ] && [ -s "$2" ]' _ "$RC" "$FAKE_LOG"
hsetup
mkdir -p "$FAKE_HOME/.claude"; printf '{bad\n' > "$FAKE_HOME/.claude/settings.json"
hrun ask analyst "q"
check "unparseable user settings: ask still runs" [ -s "$FAKE_LOG" ]
unset FAKE_CLAUDE_MODE FAKE_REPORT_CMD

# --- init writes the harness rules block into AGENTS.md (#243, decision 0016) ---
# Expected text is built from the template file and literal markers, not from init's code.
RB='<!-- harness:rules begin -->'; RE='<!-- harness:rules end -->'
RTPL="$HERE/../claude/templates/agents-rules.md"
rules_expected() { printf '%s\n' "$RB"; cat "$RTPL"; printf '%s\n' "$RE"; }
# irun ARGS... -> OUT (stdout), ERR (stderr), RC; no alarm needed, init is file work
irun() { OUT=$(PATH="$HERE/../bin:$PATH" env -u HARNESS_ROLE /bin/bash "$HARNESS" "$@" 2>"$WORK/err"); RC=$?; ERR=$(cat "$WORK/err"); probe_err "$ERR"; }
# rsetup — fresh git checkout with no harness state and no AGENTS.md
rsetup() { setup; git init -q; rm -rf .harness .claude AGENTS.md; }
excl_count() { grep -cxF AGENTS.md .git/info/exclude; }

rsetup
irun init
rules_expected > "$WORK/want"
check "rules 1: AGENTS.md is begin + template + end" cmp -s "$WORK/want" AGENTS.md
check "rules 1: rc 0" [ "$RC" = 0 ]
check "rules 1: AGENTS.md excluded once" [ "$(excl_count)" = 1 ]
check "rules 1: output says created and excluded" bash -c 'grep -qF "created AGENTS.md (harness rules)" <<<"$1" && grep -qF "added AGENTS.md to" <<<"$1"' _ "$OUT"
check "rules 1: git does not list AGENTS.md" [ -z "$(git status --porcelain AGENTS.md)" ]

M1=$(mtime AGENTS.md); sleep 1.1
irun init
check "rules 2: rerun leaves the file byte-identical" cmp -s "$WORK/want" AGENTS.md
check "rules 2: rerun does not rewrite (mtime)" [ "$(mtime AGENTS.md)" = "$M1" ]
check "rules 2: rerun says up to date" grep -qF "AGENTS.md: harness rules up to date" <<<"$OUT"
check "rules 2: exclude line still once" [ "$(excl_count)" = 1 ]

rsetup; printf '# Mine\ntext' > AGENTS.md
irun init
printf '# Mine\ntext\n\n' > "$WORK/want"; rules_expected >> "$WORK/want"
check "rules 3: no trailing newline: text kept, blank line, block" cmp -s "$WORK/want" AGENTS.md
check "rules 3: output says appended" grep -qF "AGENTS.md: appended the harness rules block" <<<"$OUT"
check "rules 3: a file init did not create is not excluded" [ "$(excl_count)" = 0 ]
rsetup; printf '# Mine\n\ntext\n\n' > AGENTS.md
irun init
printf '# Mine\n\ntext\n\n' > "$WORK/want"; rules_expected >> "$WORK/want"
check "rules 3: blank last line: no extra blank line" cmp -s "$WORK/want" AGENTS.md

rsetup; printf 'before\r\n  keep  \n%s\nSTALE\n%s\nafter no newline' "$RB" "$RE" > AGENTS.md
irun init
printf 'before\r\n  keep  \n' > "$WORK/want"; rules_expected >> "$WORK/want"; printf 'after no newline' >> "$WORK/want"
check "rules 4: stale block replaced, prefix and suffix byte-identical" cmp -s "$WORK/want" AGENTS.md
check "rules 4: output says updated" grep -qF "AGENTS.md: updated the harness rules block" <<<"$OUT"

for kind in "begin only" "end before begin" "two begins"; do
  rsetup
  case "$kind" in
    "begin only") printf 'a\n%s\nb\n' "$RB" ;;
    "end before begin") printf 'a\n%s\nb\n%s\nc\n' "$RE" "$RB" ;;
    "two begins") printf '%s\nx\n%s\ny\n%s\n' "$RB" "$RB" "$RE" ;;
  esac > AGENTS.md
  cp AGENTS.md "$WORK/before.md"
  irun init
  check "rules 5 ($kind): exits 1" [ "$RC" = 1 ]
  check "rules 5 ($kind): file byte-identical" cmp -s "$WORK/before.md" AGENTS.md
  check "rules 5 ($kind): nothing else created" bash -c '[ ! -e .harness/asks ] && [ ! -e .claude ]'
  check "rules 5 ($kind): stderr says what to do" grep -qF "AGENTS.md has a broken harness:rules block; fix or remove the markers, then run 'harness init' again" <<<"$ERR"
done

rsetup; printf '# Tracked\n' > AGENTS.md; git add AGENTS.md; git -c user.name=t -c user.email=t@t commit -q -m a
irun init
printf '# Tracked\n\n' > "$WORK/want"; rules_expected >> "$WORK/want"
check "rules 6: tracked file gets the block" cmp -s "$WORK/want" AGENTS.md
check "rules 6: prints the uncommitted note" grep -qF "note: AGENTS.md is tracked; the rules change is uncommitted" <<<"$OUT"
check "rules 6: tracked file is never excluded" [ "$(excl_count)" = 0 ]

for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do
  rsetup; mkdir -p .claude; printf 'mine\n' > "$f"; cp "$f" "$WORK/before.md"
  irun init
  check "rules 7 ($f): AGENTS.md written" grep -qF "$RB" AGENTS.md
  check "rules 7 ($f): stderr names the file and @AGENTS.md" bash -c 'grep -qF "warning: $1 exists, so Claude Code does not read AGENTS.md here; add this line to $1: @AGENTS.md" <<<"$2"' _ "$f" "$ERR"
  check "rules 7 ($f): the file is not touched" cmp -s "$WORK/before.md" "$f"
  printf '@AGENTS.md\n' >> "$f"
  irun init
  check "rules 7 ($f): with an @AGENTS.md line there is no warning" not_grep "does not read AGENTS.md" <<<"$ERR"
done

WORK=$(mktemp -d); WORKS="$WORKS $WORK"; cd "$WORK" || exit 1
irun init
check "rules 8: no git: rc 0" [ "$RC" = 0 ]
check "rules 8: no git: AGENTS.md created in the cwd" cmp -s <(rules_expected) AGENTS.md
check "rules 8: no git: stderr empty" [ -z "$ERR" ]

rsetup
irun init --shared
check "rules 9: --shared creates the file" cmp -s <(rules_expected) AGENTS.md
check "rules 9: --shared does not exclude it" [ "$(excl_count)" = 0 ]
check "rules 9: --shared says commit it" grep -qF "created AGENTS.md (harness rules); commit it to share it" <<<"$OUT"

rsetup
irun init --no-agent
check "rules 10: --no-agent still creates it" cmp -s <(rules_expected) AGENTS.md

# 11: template missing (broken install): note on stderr, the rest of init runs
SCR=$(mktemp -d); WORKS="$WORKS $SCR"; cp -R "$HERE/../bin" "$HERE/../lib" "$SCR/"
rsetup
OUT=$(PATH="$SCR/bin:$PATH" env -u HARNESS_ROLE /bin/bash "$SCR/bin/harness" init 2>"$WORK/err"); RC=$?; ERR=$(cat "$WORK/err"); probe_err "$ERR"
check "rules 11: template missing: rc 0" [ "$RC" = 0 ]
check "rules 11: template missing: note on stderr" grep -qF "note: harness rules template not found ($(cd "$SCR/lib" && pwd -P)/../claude/templates/agents-rules.md); AGENTS.md skipped" <<<"$ERR"
check "rules 11: template missing: no AGENTS.md, rest of init ran" bash -c '[ ! -e AGENTS.md ] && [ -d .harness/asks ]'

# 12 (#247): CRLF marker lines are recognised; the file stays CRLF outside the block; marker lines keep
# their CR, the template text between them is written with LF; a second init is a no-op
rsetup; printf 'a\r\nb\r\n<!-- harness:rules begin -->\r\nold\r\n<!-- harness:rules end -->\r\ntail\r\n' > AGENTS.md
irun init
{ printf 'a\r\nb\r\n<!-- harness:rules begin -->\r\n'; cat "$RTPL"; printf '<!-- harness:rules end -->\r\ntail\r\n'; } > "$WORK/want"
check "rules 12: CRLF block replaced, outside bytes and marker CRs kept" cmp -s "$WORK/want" AGENTS.md
check "rules 12: CRLF: says updated" grep -qF "AGENTS.md: updated the harness rules block" <<<"$OUT"
irun init
check "rules 12: CRLF rerun: up to date, file unchanged" bash -c 'grep -qF "AGENTS.md: harness rules up to date" <<<"$1" && cmp -s "$2" AGENTS.md' _ "$OUT" "$WORK/want"
check "rules 12: CRLF rerun: exactly one block" [ "$(grep -c 'harness:rules begin' AGENTS.md)" = 1 ]
rsetup; printf 'a\r\n<!-- harness:rules begin -->\r\n' > AGENTS.md; cp AGENTS.md "$WORK/before.md"
irun init
check "rules 12: CRLF begin without end: still a broken block" bash -c '[ "$1" = 1 ] && cmp -s "$2" AGENTS.md' _ "$RC" "$WORK/before.md"

# 13 (#247): a dangling AGENTS.md symlink is skipped like any non-regular file: nothing written through it
rsetup; ln -s nowhere.md AGENTS.md
irun init
check "rules 13: dangling symlink: rc 0, note, nothing created" bash -c '[ "$1" = 0 ] && grep -qF "note: AGENTS.md is not a regular file; rules block skipped" <<<"$2" && [ ! -e nowhere.md ] && [ -L AGENTS.md ] && ! grep -qxF AGENTS.md .git/info/exclude' _ "$RC" "$ERR"

# 14 (#247): a read-only AGENTS.md gives the note only, no raw bash error
rsetup; printf '# Mine\n' > AGENTS.md; chmod 444 AGENTS.md
irun init
check "rules 14: read-only: rc 0, one note line on stderr, no raw error" bash -c '[ "$1" = 0 ] && [ "$2" = "note: could not write AGENTS.md" ]' _ "$RC" "$ERR"
chmod 644 AGENTS.md


setup; rm -rf .harness
INIT_OUT=$(PATH="$HERE/../bin:$PATH" env -u HARNESS_ROLE /bin/bash "$HARNESS" init 2>"$WORK/init.err")
probe_err "$(cat "$WORK/init.err")"
check "init: full workers hint" grep -qF "workers run as detached headless Claude sessions: follow them in the harness-workers band (mods/harness-workers) or with 'harness status'" <<<"$INIT_OUT"
check "init: stderr is empty" [ ! -s "$WORK/init.err" ]

setup; rm -rf .harness .claude
run init --shared
check "init --shared: writes settings.json" [ "$(jq -r .agent .claude/settings.json)" = conductor ]
check "init --shared: settings.json gets autoCompactWindow 400000 (#276)" [ "$(jq -c .autoCompactWindow .claude/settings.json)" = 400000 ]
check "init --shared: settings.local.json gets no autoCompactWindow (#276)" jq -e 'has("autoCompactWindow") | not' .claude/settings.local.json
cp .claude/settings.json "$WORK/acw2.json"; run init --shared
check "init --shared twice: settings.json bytes equal (#276)" cmp -s "$WORK/acw2.json" .claude/settings.json
check "init --shared: deny rules are not committed to settings.json" jq -e 'has("permissions") | not' .claude/settings.json
check "init --shared: deny rules go to settings.local.json" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
check "init --shared: settings.local.json has no agent key" jq -e 'has("agent") | not' .claude/settings.local.json

setup; rm -rf .harness; mkdir -p .claude; printf '{"model":"x","env":{"A":"1"}}\n' > .claude/settings.local.json
run init
check "init merges: agent set" [ "$(jq -r .agent .claude/settings.local.json)" = conductor ]
check "init merges: other keys kept" [ "$(jq -r '.model + .env.A' .claude/settings.local.json)" = x1 ]
check "init merge: .bak holds the original" [ "$(jq -c . .claude/settings.local.json.bak)" = '{"model":"x","env":{"A":"1"}}' ]
printf '{"model":"changed"}\n' > .claude/settings.local.json.bak
jq 'del(.agent)' .claude/settings.local.json > .claude/s.tmp && cat .claude/s.tmp > .claude/settings.local.json
run init
check "init: an existing .bak is never overwritten" [ "$(jq -r .model .claude/settings.local.json.bak)" = changed ]

setup; rm -rf .harness; mkdir -p .claude; printf '{"model":"x","env":{"A":"1"}}\n' > .claude/settings.json
run init --shared
check "init --shared merges into settings.json" [ "$(jq -r '.agent + .model' .claude/settings.json)" = conductorx ]

setup; rm -rf .harness .claude; mkdir real .claude; printf '{"model":"x"}\n' > real/s.json; ln -s ../real/s.json .claude/settings.local.json
run init
check "init: symlinked settings stays a symlink" [ -L .claude/settings.local.json ]
check "init: symlink target got the agent key" [ "$(jq -r '.agent + .model' real/s.json)" = conductorx ]

setup; rm -rf .harness; mkdir -p .claude; printf '{"agent":"solo","model":"x"}\n' > .claude/settings.local.json
run init
check "init keeps a different agent" [ "$(jq -r .agent .claude/settings.local.json)" = solo ]
check "init notes the kept agent" grep -q "kept" <<<"$OUT"
check "init keeps a different agent: deny rules still added" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
check "init keeps a different agent: .bak is the seed" [ "$(jq -c . .claude/settings.local.json.bak)" = '{"agent":"solo","model":"x"}' ]

setup; rm -rf .harness .claude
run init --no-agent
check "init --no-agent: no agent key anywhere, no settings.json" bash -c '[ ! -e .claude/settings.json ] && jq -e "has(\"agent\") | not" .claude/settings.local.json >/dev/null'
check "init --no-agent: deny rules still written" [ "$(jq -c .permissions.deny .claude/settings.local.json)" = "$DENY_JSON" ]
check "init --no-agent: asks created" [ -d .harness/asks ]

setup; rm -rf .harness; git init -q .; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME=$WORK/xdg
run init --no-agent
check "init in git: .harness/ excluded" grep -qx '.harness/' .git/info/exclude
run init --no-agent
check "init in git: exclude not duplicated" [ "$(grep -cx '.harness/' .git/info/exclude)" = 1 ]
check "init in git: git status clean of .harness" bash -c '! git status --porcelain | grep -q harness'

# every harness-made path stays out of git (#63); the user's excludesFile is neutralised
touch_all() { mkdir -p .harness/asks .claude/agent-memory/implementer docs/superpowers/plans
  echo x > .claude/settings.local.json; echo x > .claude/settings.local.json.bak
  echo x > .claude/agent-memory/implementer/m.md; echo x > docs/superpowers/plans/p.md; }
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0=/dev/null
setup; rm -rf .harness .claude; git init -q .
run init --no-agent
touch_all
check "init in git: no harness-made path shows in git status" bash -c '! git status --porcelain -uall | grep -E "harness|settings.local|agent-memory|superpowers"'
run init --no-agent
check "init twice: no duplicate exclude lines" [ -z "$(grep -v '^#' .git/info/exclude | sort | uniq -d)" ]
check "init: all five patterns present" [ "$(grep -cE '^(\.harness/|\.claude/settings\.local\.json|\.claude/settings\.local\.json\.bak|\.claude/agent-memory/|docs/superpowers/)$' .git/info/exclude)" = 5 ]
setup; rm -rf .harness .claude; git init -q .
run init --shared
check "init --shared: settings.json not excluded" bash -c '! git check-ignore -q .claude/settings.json'
check "init --shared: settings.json visible to git" bash -c 'git status --porcelain -uall | grep -q "claude/settings.json"'
setup; rm -rf .harness .claude; git init -q .
git -C "$WORK" -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s
git -C "$WORK" worktree add -q "$WORK/wt3" 2>/dev/null
( cd "$WORK/wt3" && env -u HARNESS_ROLE /bin/bash "$HARNESS" init --no-agent >/dev/null 2>&1 )
( cd "$WORK/wt3" && mkdir -p docs/superpowers && echo x > docs/superpowers/p.md && echo x > .harness/a )
check "worktree init: patterns excluded, worktree status clean" bash -c '! (cd "$1" && git status --porcelain -uall | grep -E "harness|superpowers")' _ "$WORK/wt3"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

setup; rm -rf .harness
run init --no-agent
run ask analyst "q"
check "after init, ask gets past the marker check" bash -c '! grep -q "not a harness checkout" <<<"$1"' _ "$OUT"
unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM XDG_CONFIG_HOME

# --- init from a subdir lands at the git toplevel (and from a git worktree) ---
setup; rm -rf .harness; git init -q .; mkdir -p deep/er
( cd deep/er && env -u HARNESS_ROLE /bin/bash "$HARNESS" init --no-agent >/dev/null 2>&1 )
check "init from a subdir: .harness/asks at the toplevel" [ -d .harness/asks ]
check "init from a subdir: nothing created in the subdir" [ ! -e deep/er/.harness ]
git -C "$WORK" -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s
git -C "$WORK" worktree add -q "$WORK/wt2" 2>/dev/null
mkdir -p "$WORK/wt2/sub"; ( cd "$WORK/wt2/sub" && env -u HARNESS_ROLE /bin/bash "$HARNESS" init --no-agent >/dev/null 2>&1 )
check "init from a worktree subdir: asks at the worktree root" [ -d "$WORK/wt2/.harness/asks" ]
OUT=$(cd "$WORK/wt2/sub" && env -u HARNESS_ROLE HOME="$FAKE_HOME" /bin/bash "$HARNESS" ask nosuchrole q 2>&1)
check "worktree subdir (.git is a file): ask passes the checkout check" bash -c '! grep -q "not a harness checkout" <<<"$1"' _ "$OUT"

# --- symlinked cwd: ask from L -> real/sub resolves the root physically ---
setup; rm -rf .harness; git init -q .; mkdir -p real/sub; ln -s "$WORK/real/sub" "$WORK/L"
env -u HARNESS_ROLE /bin/bash "$HARNESS" init --no-agent >/dev/null 2>&1
OUT=$(cd "$WORK/L" && env -u HARNESS_ROLE HOME="$FAKE_HOME" /bin/bash "$HARNESS" ask nosuchrole q 2>&1)
check "symlinked cwd: ask finds the checkout" bash -c '! grep -q "not a harness checkout" <<<"$1"' _ "$OUT"

# --- #390: init creates the labels the harness files issues with (fake gh only) ---
GHW=3   # follow-up, needs-user, wiki
# lbl_setup — a git repo with a GitHub remote and an empty fake label list
lbl_setup() {
  setup; git init -q . && git remote add origin https://github.com/x/y.git
  export FAKE_GH_DIR="$WORK/gh"; mkdir -p "$FAKE_GH_DIR"; : > "$FAKE_GH_DIR/labels.tsv"
  export FAKE_GH_LOG="$WORK/gh.log"; : > "$FAKE_GH_LOG"
  unset FAKE_GH_FAIL FAKE_GH_ERR FAKE_GH_HANG FAKE_GH_LABEL_CREATE_FAIL
}
label_lines() { grep -i 'label' <<<"$OUT"; }
labels_made() { grep -c '^label create ' "$FAKE_GH_LOG"; }
label_names() { cut -f1 "$FAKE_GH_DIR/labels.tsv" | tr '\n' ' '; }

lbl_setup
ghrun init
check "init labels: exit 0" [ "$RC" -eq 0 ]
check "init labels: the three are created" [ "$(label_names)" = "follow-up needs-user wiki " ]
check "init labels: one line names them" [ "$(label_lines)" = "created GitHub labels: follow-up, needs-user, wiki" ]
check "init labels: each has a colour and a description" [ "$(awk -F'\t' 'length($2) == 6 && $2 !~ /[^0-9A-Fa-f]/ && $3 != ""' "$FAKE_GH_DIR/labels.tsv" | grep -c .)" = "$GHW" ]
check "init labels: never --force" not_grep -e '--force' "$FAKE_GH_LOG"
# the two descriptions are the `git` guidance plugin's setup text, so either creator gives the same label (decision 0026, #530)
check "init labels: follow-up description matches the git plugin" grep -qxF "$(printf 'follow-up\tD93F0B\tFound while working on another change, left for a later change')" "$FAKE_GH_DIR/labels.tsv"
check "init labels: needs-user description matches the git plugin" grep -qxF "$(printf 'needs-user\tD93F0B\tA person must read or act on this issue')" "$FAKE_GH_DIR/labels.tsv"
cp "$FAKE_GH_DIR/labels.tsv" "$WORK/labels.1"; : > "$FAKE_GH_LOG"
ghrun init
check "init labels again: exit 0" [ "$RC" -eq 0 ]
check "init labels again: no create call" [ "$(labels_made)" = 0 ]
check "init labels again: labels unchanged" cmp -s "$WORK/labels.1" "$FAKE_GH_DIR/labels.tsv"
check "init labels again: one line says they are present" [ "$(label_lines)" = "GitHub labels follow-up, needs-user, wiki present" ]

# an existing label (any letter case) keeps its colour and description
lbl_setup
printf 'Wiki\t123456\tmine\n' > "$FAKE_GH_DIR/labels.tsv"
ghrun init
check "init labels existing: only the missing two are created" [ "$(labels_made)" = 2 ]
check "init labels existing: the user's label is untouched" grep -qxF "$(printf 'Wiki\t123456\tmine')" "$FAKE_GH_DIR/labels.tsv"
check "init labels existing: the line names the two" [ "$(label_lines)" = "created GitHub labels: follow-up, needs-user" ]

# failures: one line with the reason, exit 0, the rest of init done
lbl_setup
FAKE_GH_FAIL=1 FAKE_GH_ERR="To get started with GitHub CLI, please run:  gh auth login" ghrun init
check "init labels gh fails: exit 0" [ "$RC" -eq 0 ]
check "init labels gh fails: one line with gh's reason" [ "$(label_lines)" = "note: GitHub labels follow-up, needs-user, wiki not created: To get started with GitHub CLI, please run:  gh auth login" ]
check "init labels gh fails: init finished" grep -q "workers run as detached headless" <<<"$OUT"
lbl_setup
FAKE_GH_LABEL_CREATE_FAIL=needs-user ghrun init
check "init labels create fails: exit 0" [ "$RC" -eq 0 ]
check "init labels create fails: says what was created" grep -qxF "created GitHub labels: follow-up" <<<"$OUT"
check "init labels create fails: one line for the rest" grep -qxF "note: GitHub labels needs-user, wiki not created: HTTP 403: Resource not accessible" <<<"$OUT"

# a gh that never answers (ignores SIGALRM/TERM, a child holds stdout) is killed
lbl_setup
t0=$(date +%s)
HARNESS_LABEL_TIMEOUT_S=1 FAKE_GH_HANG=1 ghrun init
check "init labels hang: exit 0" [ "$RC" -eq 0 ]
check "init labels hang: bounded" [ $(( $(date +%s) - t0 )) -lt 8 ]
check "init labels hang: one line says why" [ "$(label_lines)" = "note: GitHub labels follow-up, needs-user, wiki not created: gh did not answer in 1 s" ]

# no gh on PATH
lbl_setup
NOGH="$WORK/nogh"; mkdir -p "$NOGH"; ln -s "$(command -v jq)" "$NOGH/jq"
check "init labels no gh: the restricted PATH has no gh" bash -c '! PATH="$1:/usr/bin:/bin" command -v gh' _ "$NOGH"
OUT=$(HOME="$FAKE_HOME" PATH="$NOGH:/usr/bin:/bin" $GUARD env -u HARNESS_ROLE /bin/bash "$HARNESS" init 2>&1); RC=$?; probe_err "$OUT"
check "init labels no gh: exit 0" [ "$RC" -eq 0 ]
check "init labels no gh: one line says why" [ "$(label_lines)" = "note: GitHub labels follow-up, needs-user, wiki not created: gh not found" ]

# nothing to ask GitHub about: no remote, no git repository
lbl_setup; git remote remove origin
ghrun init
check "init labels no remote: one line, no gh call" bash -c '[ "$1" = 0 ] && [ "$2" = "note: GitHub labels follow-up, needs-user, wiki not created: no git remote" ] && [ ! -s "$3" ]' _ "$RC" "$(label_lines)" "$FAKE_GH_LOG"
lbl_setup; rm -rf .git
ghrun init
check "init labels no git: one line, no gh call" bash -c '[ "$1" = 0 ] && [ "$2" = "note: GitHub labels follow-up, needs-user, wiki not created: not a git repository" ] && [ ! -s "$3" ]' _ "$RC" "$(label_lines)" "$FAKE_GH_LOG"

# a work folder (what `harness lane` runs init in) asks gh nothing and says nothing
lbl_setup
git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s
git worktree add -q "$WORK/wt" -b feat/1-x
cd "$WORK/wt" || exit 1
ghrun init
check "init labels work folder: exit 0" [ "$RC" -eq 0 ]
check "init labels work folder: no gh call" [ ! -s "$FAKE_GH_LOG" ]
check "init labels work folder: no label line" [ -z "$(label_lines)" ]
cd "$WORK" || exit 1
unset FAKE_GH_DIR FAKE_GH_LOG

# --- marker side effects: nothing creates .harness/ outside a checkout ---
setup; rm -rf .harness
run status
check "status outside a checkout: no .harness created" [ ! -e .harness ]
# a stray .harness/ (no asks/) in an un-init dir is never written to
setup; rm -rf .harness; mkdir -p .harness/log; echo x > .harness/log/a1.md
STRAY_BEFORE=$(find .harness | sort | tr '\n' ' ')
run status
check "status: stray .harness/ (no asks/) left unchanged" [ "$(find .harness | sort | tr '\n' ' ')" = "$STRAY_BEFORE" ]
# guard: docs/superpowers is gitignored; no file under it may be tracked (#133)
if git -C "$HERE/.." rev-parse --git-dir >/dev/null 2>&1; then
  check "docs/superpowers has no tracked files" [ -z "$(git -C "$HERE/.." ls-files docs/superpowers)" ]
fi
check_probe_stderr
echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
