#!/bin/bash
# Tests for claude/hooks/conductor-gate.sh. Run: /bin/bash tests/gate.test.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GATE="${GATE_UNDER_TEST:-$HERE/../claude/hooks/conductor-gate.sh}"
CWD=/repo
MARK=.gate-suite-$$-$RANDOM   # in each temp dir this run makes; cleanup runs rm -rf only on a dir that holds it
# mktmp VAR [TEMPLATE]: VAR = a new temp dir, or the suite ends. Never call it in $( ): exit would not end the suite.
mktmp() {
  local d why=
  d=$(mktemp -d ${2:+"$2"}) || why="exit status $?"
  if [ -z "$why" ]; then
    case $d in
      /*) if [ ! -d "$d" ] || [ -n "$(ls -A "$d")" ]; then why="not an empty directory: '$d'"
          elif ! : > "$d/$MARK"; then why="cannot write in '$d'"; fi ;;
      *)  why="not an absolute path: '$d'" ;;
    esac
  fi
  if [ -n "$why" ]; then echo "gate.test.sh: mktemp -d for $1 failed ($why)" >&2; exit 1; fi
  eval "$1=\$d"
}
# cleanup PATH...: rm -rf each PATH that is a dir, not a symlink, and holds this run's marker.
# It skips '' and a missing absolute PATH without a message. It keeps and names every other PATH.
# Last, it runs rmdir on the unmarked /private/tmp/claude-, which fails unless that dir is empty.
cleanup() {
  local p
  for p in "$@"; do
    case $p in
      '') continue ;;
      /*) [ -e "$p" ] || continue   # a case removed it already
          if [ ! -L "$p" ] && [ -f "$p/$MARK" ]; then rm -rf "$p"; continue; fi ;;
    esac
    echo "gate.test.sh: not deleting '$p': not a temporary directory this run created" >&2
  done
  rmdir /private/tmp/claude- 2>/dev/null
}
# every temp dir (and the temp repos with their worktrees inside) goes away even when a case aborts (#92)
# empty first: an early exit must not remove what the caller exported under these names
GATE_HOME= LR= SL= SLOUT= ML= CH= JQBIN= SLUG= TROOT= ZT=
trap 'cleanup "$GATE_HOME" "${LR:-}" "${SL:-}" "${SLOUT:-}" "${ML:-}" "${CH:-}" "${JQBIN:-}" "${TROOT:-}" "${ZT:-}" ${SLUG:+"/private/tmp/claude-/$SLUG"}' EXIT
# chk is a harness checkout (has .harness/asks), plain is not. The payloads say
# cwd=/repo (absent), so the gate falls back to $PWD = chk.
# phys: a failed cd must not empty GATE_HOME, because the trap removes the dir by that name.
mktmp GATE_HOME; phys=$(cd "$GATE_HOME" && pwd -P) || exit 1; GATE_HOME=$phys
mkdir -p "$GATE_HOME/chk/.harness/asks" "$GATE_HOME/plain"
GATE_ERR=$GATE_HOME/gate-stderr   # the stderr of every gate probe, checked once at the end
pass=0
fail=0

# run_gate ROLE JSON -> prints the gate's stdout; returns the gate's exit code
run_gate() {
  printf '%s' "$2" | (cd "$GATE_HOME/chk" && PATH="$HERE/../bin:$PATH" HARNESS_ROLE="$1" /bin/bash "$GATE" 2>>"$GATE_ERR")
}

# decision ROLE JSON -> prints allow|deny, or exit=<rc> when the gate exits
# non-zero (the hook must always exit 0)
decision() {
  local out rc
  out=$(run_gate "$1" "$2")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "exit=$rc"
  elif [ -z "$out" ]; then
    echo allow
  else
    printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision'
  fi
}

# subject JSON -> the payload's command or file path, for FAIL messages
subject() {
  printf '%s' "$1" | jq -r '.tool_input.command // .tool_input.file_path // .tool_input.path // empty' 2>/dev/null
}

# report OK LABEL EXPECTED GOT JSON
report() {
  if [ "$1" = ok ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL [$2]: expected $3, got $4 -- input: $(subject "$5")"
  fi
}

# expect EXPECTED ROLE LABEL JSON
expect() {
  local got
  got=$(decision "$2" "$4")
  if [ "$got" = "$1" ]; then report ok "$3" "$1" "$got" "$4"
  else report bad "$3" "$1" "$got" "$4"; fi
}

# expect_field FIELD PATTERN LABEL JSON -> conductor deny whose hookSpecificOutput.FIELD matches the case
# PATTERN (a leading ! negates it: the field must not match)
REASON=permissionDecisionReason
expect_field() {
  local got neg=0 pat=$2
  got=$(run_gate conductor "$4" | jq -r ".hookSpecificOutput.$1 // empty" 2>/dev/null)
  case "$pat" in '!'*) neg=1; pat=${pat#!} ;; esac
  case "$got" in
    $pat) [ "$neg" -eq 0 ] && report ok "$3" "$2" "$got" "$4" || report bad "$3" "$2" "$got" "$4" ;;
    *)    [ "$neg" -eq 1 ] && report ok "$3" "$2" "$got" "$4" || report bad "$3" "$2" "$got" "$4" ;;
  esac
}

# tool NAME INPUT_JSON -> full hook payload
tool() {
  jq -n -c --arg t "$1" --argjson i "$2" --arg c "$CWD" \
    '{tool_name:$t, tool_input:$i, cwd:$c, hook_event_name:"PreToolUse", session_id:"s1"}'
}

# bcmd COMMAND -> Bash hook payload with COMMAND as tool_input.command
bcmd() { tool Bash "$(printf '%s' "$1" | jq -Rs '{command:.}')"; }

TAB=$(printf '\t')
NL='
'

C=conductor
W=worker

# --- role bypass ---------------------------------------------------------
expect allow $W "worker: Edit src"        "$(tool Edit  '{"file_path":"/repo/src/a.ts","old_string":"a","new_string":"b"}')"
expect allow $W "worker: Read src"        "$(tool Read  '{"file_path":"/repo/src/a.ts"}')"
expect allow $W "worker: Agent"           "$(tool Agent '{"prompt":"x"}')"
expect allow $W "worker: Bash rm"         "$(bcmd 'rm -rf build')"

# --- agent_type keying (v21): the hook input's agent decides, not the env ---
# as_agent AGENT JSON -> JSON with agent_type set
as_agent() { printf '%s' "$2" | jq -c --arg a "$1" '. + {agent_type:$a}'; }
RM=$(bcmd 'rm -rf build')
expect deny  $C "agent conductor: Bash rm"                "$(as_agent conductor "$RM")"
expect deny  $W "agent conductor beats HARNESS_ROLE=worker" "$(as_agent conductor "$RM")"
expect allow $C "agent analyst allowed"                   "$(as_agent analyst "$RM")"
expect allow $C "agent implementer allowed"               "$(as_agent implementer "$RM")"
expect allow $W "agent solo + worker env allowed"         "$(as_agent solo "$RM")"
expect deny  $C "no agent_type, conductor env: gated"     "$RM"
expect allow $W "no agent_type, worker env: allowed"      "$RM"
as_sub() { printf '%s' "$2" | jq -c --arg a "$1" '. + {agent_type:$a, agent_id:"sub1"}'; }
expect deny  $C "subagent (agent_id) of conductor, conductor env: gated" "$(as_sub conductor "$RM")"
expect deny  $C "subagent (agent_id) other type, conductor env: gated"   "$(as_sub analyst "$RM")"
expect allow $W "subagent (agent_id), worker env: allowed"               "$(as_sub conductor "$RM")"
expect deny  $C "agent_type but no tool_name"             '{"agent_type":"analyst","tool_input":{}}'

# --- Edit / Write / NotebookEdit -------------------------------------------
expect deny  $C "Edit src abs"            "$(tool Edit  '{"file_path":"/repo/src/a.ts","old_string":"a","new_string":"b"}')"
expect deny  $C "Edit src rel"            "$(tool Edit  '{"file_path":"src/a.ts","old_string":"a","new_string":"b"}')"
expect deny  $C "Write root md"           "$(tool Write '{"file_path":"/repo/README.md","content":"x"}')"
expect allow $C "Write docs md abs"       "$(tool Write '{"file_path":"/repo/docs/superpowers/specs/x.md","content":"x"}')"
expect allow $C "Edit docs md rel"        "$(tool Edit  '{"file_path":"docs/plan.md","old_string":"a","new_string":"b"}')"
expect deny  $C "Write docs non-md"       "$(tool Write '{"file_path":"docs/data.json","content":"x"}')"
expect allow $C "Write .harness"          "$(tool Write '{"file_path":".harness/notes.txt","content":"x"}')"
expect deny  $C "Write outside cwd"       "$(tool Write '{"file_path":"/etc/hosts","content":"x"}')"
expect deny  $C "Write dotdot"            "$(tool Write '{"file_path":"docs/../src/a.md","content":"x"}')"
expect deny  $C "Write empty path"        "$(tool Write '{"content":"x"}')"
expect allow $C "cwd trailing slash"      "$(jq -n -c '{tool_name:"Write",tool_input:{file_path:"/repo/docs/a.md",content:"x"},cwd:"/repo/"}')"

# --- Read / Grep / Glob ------------------------------------------------------
expect deny  $C "Read src"                "$(tool Read '{"file_path":"/repo/src/a.ts"}')"
expect allow $C "Read root md"            "$(tool Read '{"file_path":"/repo/README.md"}')"
expect allow $C "Read docs any"           "$(tool Read '{"file_path":"docs/img.png"}')"
expect allow $C "Read .harness report"    "$(tool Read '{"file_path":".harness/reports/analyst.md"}')"
expect deny  $C "Read outside cwd"        "$(tool Read '{"file_path":"/Users/x/other/a.md"}')"
expect deny  $C "Read tilde"              "$(tool Read '{"file_path":"~/secret.md"}')"
expect deny  $C "Grep no path"            "$(tool Grep '{"pattern":"foo"}')"
expect deny  $C "Grep src"                "$(tool Grep '{"pattern":"foo","path":"src"}')"
expect allow $C "Grep docs"               "$(tool Grep '{"pattern":"foo","path":"docs"}')"
expect deny  $C "Grep .harness (raw streams)" "$(tool Grep '{"pattern":"foo","path":"/repo/.harness"}')"
expect deny  $C "Grep .harness/log"        "$(tool Grep '{"pattern":"foo","path":".harness/log"}')"
expect allow $C "Grep .harness/reports"    "$(tool Grep '{"pattern":"foo","path":".harness/reports"}')"
expect deny  $C "Read raw stream"          "$(tool Read '{"file_path":"/repo/.harness/log/20261023-analyst.jsonl"}')"
expect deny  $C "Read gz raw stream"       "$(tool Read '{"file_path":".harness/log/20261023-analyst.jsonl.gz"}')"
expect allow $C "Read failure log .md"     "$(tool Read '{"file_path":".harness/log/20261023-analyst.md"}')"
expect allow $C "cat log md"               "$(bcmd 'cat .harness/log/x.md')"
expect deny  $C "harness-run not delegable" "$(bcmd 'harness-run analyst x /')"
expect allow $C "harness -C folder ask"            "$(bcmd "harness -C /work/repo-12 ask implementer 'Read .harness/task-implementer.md and do it.'")"
expect allow $C "harness -C folder wait"           "$(bcmd 'harness -C /work/repo-12 wait implementer')"
expect allow $C "harness lane 12"                  "$(bcmd 'harness lane 12')"
expect allow $C "harness lane rm 12"               "$(bcmd 'harness lane rm 12')"
expect allow $C "harness lane ls"                  "$(bcmd 'harness lane ls')"
expect deny  $C "harness -C .. path denied"          "$(bcmd 'harness -C ../repo-12 status')"
expect deny  $C "harness -C ... && chained"        "$(bcmd 'harness -C /work/repo-12 status && ls')"
expect allow $C "harness wait allowed"             "$(bcmd 'harness wait analyst')"
expect deny  $C "jq raw stream"            "$(bcmd 'jq . .harness/log/x.jsonl')"
expect deny  $C "Read raw stream .JSONL"    "$(tool Read '{"file_path":".harness/log/20261023-analyst.JSONL"}')"
expect deny  $C "Read raw stream .Jsonl.GZ" "$(tool Read '{"file_path":"/repo/.harness/log/x.Jsonl.GZ"}')"
expect deny  $C "cat raw stream .JSONL"     "$(bcmd 'cat .harness/log/x.JSONL')"
expect deny  $C "Grep file raw .Jsonl"      "$(tool Grep '{"pattern":"foo","path":".harness/log/x.Jsonl"}')"
expect deny  $C "Read raw stream mixed dir" "$(tool Read '{"file_path":".harness/LOG/x.jsonl"}')"
expect deny  $C "Glob no path"            "$(tool Glob '{"pattern":"**/*.ts"}')"
expect deny  $C "Glob src"                "$(tool Glob '{"pattern":"*.ts","path":"/repo/src"}')"
expect allow $C "Glob docs"               "$(tool Glob '{"pattern":"*.md","path":"docs/superpowers"}')"
expect deny  $C "Glob pattern dotdot"     "$(tool Glob '{"pattern":"../src/**","path":"docs"}')"
expect deny  $C "Glob pattern abs"        "$(tool Glob '{"pattern":"/repo/src/**","path":"docs"}')"
expect deny  $C "Glob pattern tilde"      "$(tool Glob '{"pattern":"~/x/**","path":"docs"}')"
expect allow $C "Glob docs pattern no path"     "$(tool Glob '{"pattern":"docs/**/*.md"}')"
expect allow $C "Glob .harness pattern no path" "$(tool Glob '{"pattern":".harness/reports/*.md"}')"
expect deny  $C "Glob src pattern no path"      "$(tool Glob '{"pattern":"src/**"}')"


# --- Bash: allowlist ---------------------------------------------------------
expect allow $C "bash harness ask"        "$(bcmd 'harness ask analyst "what is this"')"
expect allow $C "bash gh"                 "$(bcmd 'gh pr view 12')"
expect deny  $C "bash npm test"           "$(bcmd 'npm test')"
expect deny  $C "bash sed -i"             "$(bcmd 'sed -i s/a/b/ src/a.ts')"
expect deny  $C "bash cd"                 "$(bcmd 'cd src && ls')"
expect deny  $C "bash empty"              "$(tool Bash '{}')"   # missing command field: bcmd cannot build this
expect deny  $C "bash only separator"     "$(bcmd ';')"
expect allow $C "bash git branch -a"      "$(bcmd 'git branch -a')"
expect allow $C "bash gh pr merge"        "$(bcmd 'gh pr merge 30 --squash')"
expect allow $C "bash gh pr create"       "$(bcmd 'gh pr create --head feat-fixture --title x --body-file .harness/pr.md')"
expect deny  $C "bash gh api"             "$(bcmd 'gh api repos/o/r/contents/src/a.ts')"
expect deny  $C "bash gh pr diff"         "$(bcmd 'gh pr diff 12')"
expect allow $C "gh issue create"          "$(bcmd 'gh issue create --title x --body-file .harness/x.md')"
expect allow $C "gh issue list"            "$(bcmd 'gh issue list')"
expect allow $C "gh issue view"            "$(bcmd 'gh issue view 5')"
expect allow $C "gh issue comment docs"    "$(bcmd 'gh issue comment 5 --body-file docs/x.md')"
expect allow $C "gh issue close"           "$(bcmd 'gh issue close 5')"
expect deny  $C "gh issue body-file /tmp"  "$(bcmd 'gh issue create --title x --body-file /tmp/x')"
expect deny  $C "gh issue body-file src"   "$(bcmd 'gh issue create --title x -F src/a.sh')"
expect deny  $C "gh issue chained"         "$(bcmd 'gh issue list; ls')"
expect deny  $C "gh issue delete"          "$(bcmd 'gh issue delete 5')"
expect deny  $C "gh issue bare"            "$(bcmd 'gh issue')"
expect deny  $C "bash gh quoted api"      "$(bcmd 'gh "api" repos/o/r/contents/src/a.ts')"
expect deny  $C "bash gh pr  diff spaces" "$(bcmd 'gh pr  diff 12')"
expect deny  $C "bash gh alias"           "$(bcmd "gh alias set x '!sh -c id'")"
expect deny  $C "bash gh extension"       "$(bcmd 'gh extension install o/r')"

# --- Bash: separators --------------------------------------------------------
expect deny  $C "bash compound bad"       "$(bcmd 'git status && npm test')"
expect deny  $C "bash single &"           "$(bcmd 'git status & npm test')"
expect deny  $C "bash single & nospace"   "$(bcmd 'harness status &rm -rf src')"
expect deny  $C "bash pipe bad"           "$(bcmd 'cat .harness/reports/a.md | sh')"
expect deny  $C "bash newline separator"  "$(bcmd "git status${NL}rm -rf src")"
expect deny  $C "bash tab separator"      "$(bcmd "cat .harness/x${TAB}src/a.ts")"
expect deny  $C "bash comment quote"      "$(bcmd "harness x #'${NL}echo PWNED #'")"
expect deny  $C "bash comment ;"          "$(bcmd 'harness x # ; rm -rf src')"

# --- Bash: quoting and expansion ---------------------------------------------
expect allow $C "bash quoted ;"           "$(bcmd 'harness ask analyst "fix a; b"')"
expect allow $C "bash quoted >"           "$(bcmd 'harness ask analyst "is a > b?"')"
expect allow $C "bash squoted &&"         "$(bcmd "harness ask implementer 'run x && y'")"
expect allow $C "bash quoted #"           "$(bcmd 'harness ask analyst "see issue #12"')"
expect deny  $C "bash subshell"           "$(bcmd 'harness ask analyst "$(cat src/a.ts)"')"
expect deny  $C "bash quote confusion"    "$(bcmd "harness 'a\"' ; rm -rf src ; echo '\"'")"
expect deny  $C "bash escaped quotes"     "$(bcmd 'harness \" ; rm -rf src ; echo \"')"
expect deny  $C "bash unterminated quote" "$(bcmd 'harness "abc')"
expect deny  $C "bash ansi-c quote"       "$(bcmd "harness \$'\\'' ; rm -rf src #'")"
expect deny  $C "bash locale quote"       "$(bcmd 'harness $"x" ; rm -rf src')"
expect deny  $C "bash proc subst <("     "$(bcmd 'cat <(ls src)')"
expect deny  $C "bash proc subst >("     "$(bcmd 'harness status >(cat)')"
expect allow $C "bash sq backticks"       "$(bcmd "harness ask analyst 'Edit \`src/a.ts\` then run tests'")"
expect allow $C "bash sq \$("            "$(bcmd "harness ask analyst 'see \$(not expanded)'")"
expect deny  $C "bash dq backticks"       "$(bcmd 'harness ask analyst "run `id`"')"
expect deny  $C "bash unquoted backticks" "$(bcmd 'harness `id`')"
expect deny  $C "bash dq escaped \$("    "$(bcmd 'harness ask analyst "cost \$(x)"')"

# --- Bash: redirects ---------------------------------------------------------
expect deny  $C "bash redirect"           "$(bcmd 'git status > out.txt')"
expect deny  $C "bash here-string"        "$(bcmd 'jq . <<< x')"
expect deny  $C "bash 2>&1 pipe denied"          "$(bcmd 'harness status 2>&1 | jq .result')"
expect deny  $C "bash 2>&1 glued file"    "$(bcmd 'cat .harness/x2>&1src')"
expect deny  $C "bash 2>&1 glued tail"    "$(bcmd 'harness status 2>&1x')"

# --- Bash: jq is not on the allowlist (pipes are denied outright) ----------------------------------------------------------------
expect deny  $C "bash jq quoted pipe denied"   "$(bcmd "harness status | jq -r '.roles[]'")"
expect deny  $C "bash jq first"           "$(bcmd 'jq . src/secret.json')"

# --- Bash: git ---------------------------------------------------------------
expect allow $C "bash git status"         "$(bcmd 'git status')"
expect allow $C "bash git status short"   "$(bcmd 'git status --short')"
expect allow $C "bash git log"            "$(bcmd 'git log --oneline -5')"
expect allow $C "bash git log --stat"     "$(bcmd 'git log --stat')"
expect allow $C "bash git diff --stat"    "$(bcmd 'git diff --stat main...HEAD')"
expect allow $C "bash git branch"         "$(bcmd 'git branch --show-current')"
expect deny  $C "bash git diff full"      "$(bcmd 'git diff main...HEAD')"
expect deny  $C "bash git commit"         "$(bcmd 'git commit -m x')"
expect deny  $C "bash git show path"      "$(bcmd 'git show --stat HEAD:src/a.ts')"
expect deny  $C "bash git show qpath"     "$(bcmd 'git show --stat "HEAD:src/a.ts"')"
expect deny  $C "bash git log --output"   "$(bcmd 'git log --output=src/a.ts')"
expect deny  $C "bash git branch -D"      "$(bcmd 'git branch -D main')"
expect deny  $C "bash git branch -Df"     "$(bcmd 'git branch -Df main')"
expect deny  $C "bash git branch qD"      "$(bcmd 'git branch "-D" main')"
expect deny  $C "bash git branch --delete" "$(bcmd 'git branch --delete main')"
expect deny  $C "bash git branch -m"      "$(bcmd 'git branch -m x')"
expect deny  $C "bash git branch --move"  "$(bcmd 'git branch --move x y')"
expect deny  $C "bash git branch -c"      "$(bcmd 'git branch -c x y')"
expect deny  $C "bash git log --patch"    "$(bcmd 'git log --patch')"
expect deny  $C "bash git diff --stat -p" "$(bcmd 'git diff --stat -p')"
expect deny  $C "bash git log -u"         "$(bcmd 'git log -u')"
expect deny  $C "bash git log -U3"        "$(bcmd 'git log -U3')"
expect deny  $C "bash git diff --unified" "$(bcmd 'git diff --stat --unified=3')"
expect deny  $C "bash git log --cc"       "$(bcmd 'git log --cc')"
expect deny  $C "bash git log --binary"   "$(bcmd 'git log --binary')"
expect deny  $C "bash git log --remerge"  "$(bcmd 'git log --remerge-diff')"
expect deny  $C "bash git log --raw"      "$(bcmd 'git log --raw')"
expect deny  $C "bash git log --dd"       "$(bcmd 'git log --dd')"
expect deny  $C "bash git log diff-merges" "$(bcmd 'git log --diff-merges=on')"
expect deny  $C "bash git log --check"    "$(bcmd 'git log --check')"
expect deny  $C "bash git diff --check"   "$(bcmd 'git diff --stat --check')"
# short-flag clusters: a denied letter in any position or with an attached value (#443 F6)
expect deny  $C "bash git log -sp"        "$(bcmd 'git log -1 -sp -- claude/hooks/conductor-gate.sh')"
expect deny  $C "bash git log -wpb"       "$(bcmd 'git log -1 -wpb')"
expect deny  $C "bash git log -Rp"        "$(bcmd 'git log -1 -Rp')"
expect deny  $C "bash git log -su"        "$(bcmd 'git log -1 -su')"
expect deny  $C "bash git log -sU5"       "$(bcmd 'git log -1 -sU5')"
expect deny  $C "bash git log -G."        "$(bcmd 'git log --oneline -G.')"
expect deny  $C "bash git log -S."        "$(bcmd 'git log --oneline -S.')"
expect deny  $C "bash git log -o/x"       "$(bcmd 'git log -o/tmp/x')"
expect deny  $C "bash git diff stat -sp"  "$(bcmd 'git diff --stat -sp main...HEAD')"
expect deny  $C "bash git log -s'p'"      "$(bcmd "git log -1 -s'p'")"
expect deny  $C "bash git log tab -sp"    "$(bcmd "git log -1${TAB}-sp")"
expect allow $C "bash git log -1 --stat"  "$(bcmd 'git log -1 --stat')"
expect allow $C "bash git diff --stat"    "$(bcmd 'git diff --stat')"
expect allow $C "bash git log --oneline -5" "$(bcmd 'git log --oneline -5')"
expect deny  $C "bash git log -wW"        "$(bcmd 'git log -1 -wW')"
expect allow $C "bash git log --format"   "$(bcmd "git log -1 --format='%h %s'")"
expect allow $C "bash git log --since --date" "$(bcmd 'git log --since=2.weeks --date=short --decorate --oneline')"
expect allow $C "bash git status -sb"     "$(bcmd 'git status -sb')"

# --- Bash: git / gh flag allowlist (#540) -------------------------------------
FLAGS_PAT='Conductor shell refuses this git or gh flag, value or argument: git and gh take only the listed flags*'
# dflag COMMAND -> deny with the flag reason
dflag() {
  expect deny $C "flag: $1" "$(bcmd "$1")"
  expect_field $REASON "$FLAGS_PAT" "flag reason: $1" "$(bcmd "$1")"
}
dflag 'git log --pat'                       # unlisted long
dflag 'gh pr view 1 --web'
dflag 'gh issue comment 1 --edit-last'
dflag 'gh pr merge 1 --rebase'
dflag 'gh issue edit 1 --body x'            # listed for create, not for edit
dflag 'git log -W'                          # unlisted short
dflag 'gh issue view 1 -c'
dflag 'gh pr view 1 -R o/r'                 # -R only before the group
dflag 'git log -N'
dflag 'git log -1 -wW'                      # unlisted cluster
dflag 'gh pr merge 1 -sa'
dflag 'git branch -vv'
dflag 'git diff --stat --no-index a b'
dflag 'git log --since 2.weeks'             # git takes a long flag value only as --x=v
dflag 'gh issue list --limit 5x'            # value shape
dflag 'git log -3 --format=%h\ %s'          # "\ " splits the word the gate reads
dflag 'gh issue comment 1 --body x\ --body --edit-last'
dflag 'gh issue comment 1 --body x\ --body --body-file=/etc/passwd'
# positionals and quoting: the reason names the shapes
RULES_PAT="$FLAGS_PAT"'Give a path, a number or a digit value without quotes. Other arguments: git log and diff take revs and relative paths. gh takes one PR or issue number (not for create or list; issue edit takes more). git status and branch take none.*'
# rflag COMMAND -> deny with the flag reason and its argument and quoting rules
rflag() {
  expect deny $C "args: $1" "$(bcmd "$1")"
  expect_field $REASON "$RULES_PAT" "args reason: $1" "$(bcmd "$1")"
}
rflag 'git diff --stat /etc/hosts README.md'          # implicit no-index
rflag 'git diff --stat -- /etc/hosts /dev/null'       # the same after --
rflag "git log -1 '-W'"                               # quoted flag
rflag "git log -1 'HEAD''~1'"                         # joined quoted parts of a rev
rflag 'gh issue close 1 2'                            # two numbers
rflag "gh issue view '540'"                           # quoted number
rflag "git log -n '5'"                                # quoted digit value
rflag "gh issue list --limit '5'"
rflag "git log -- 'bin/harness'"                      # quoted path after --
rflag "gh pr comment 12 --body-file '.harness/x.md'"  # quoted --body-file path
# the git ":" rule alone refuses pathspec magic and rev:path
expect deny $C "git diff --stat pathspec magic" "$(bcmd 'git diff --stat -- :/src')"
expect_field $REASON "Conductor shell is limited to ONE command*" "reason: git diff pathspec magic" "$(bcmd 'git diff --stat -- :/src')"
# pflag drops the = of -F=x and reads x; "=bin" resolves under docs/, "bin/harness" does not
mkdir -p "$GATE_HOME/chk/docs" "$GATE_HOME/chk/bin"; : > "$GATE_HOME/chk/docs/harness"; : > "$GATE_HOME/chk/bin/harness"
ln -s docs "$GATE_HOME/chk/=bin"
CWD=$GATE_HOME/chk                          # the gate resolves --body-file paths from the payload cwd
dflag 'gh pr comment 1 -F=bin/harness'
CWD=/repo
# every listed flag of every subcommand stays allowed
aflag() { expect allow $C "listed: $1" "$(bcmd "$1")"; }
aflag 'git status -s -b --short --branch --porcelain=v2 --untracked-files=all'
aflag 'git branch -r -v --show-current'
aflag "git log --oneline --stat --decorate --simplify-by-decoration -n 5 -n5 -3 --date=short --since=2.weeks --until='1 day ago' --format='%h %s'"
aflag "git diff --stat 'HEAD~1' main...HEAD -- docs/wiki/index.md"
aflag "gh pr create --head b --base main --title 'a b' --body 'c d' --draft -d --repo o/r"
aflag 'gh pr create --body-file .harness/pr.md --recover .harness/recover.json'
aflag "gh pr view 12 --json title --jq .title --template '{{.title}}' --comments"
aflag "gh pr list --state open --limit 20 --json number --jq '.[0]' --template '{{.}}' -t x --search 'is:open'"
aflag 'gh pr checks 12 --watch'
aflag "gh pr comment 12 --body 'ok done'"
aflag "gh pr edit 12 --title 'new title' --body-file=.harness/pr.md"
aflag "gh pr merge 12 --squash --auto --subject 'x (#1)' --body y"
aflag "gh pr close 12 --comment 'not needed'"
aflag 'gh issue create --title t --body b --label bug -l needs-user --body-file docs/x.md'
aflag "gh issue list --limit 50 --state all --json number --jq length --template '{{.}}' --label bug -l x --search y"
aflag 'gh issue view 540 --json body --jq .body --comments'
aflag "gh issue comment 540 --body='done now'"
aflag 'gh issue close 540 --reason completed --comment ok'
aflag 'gh issue edit 1 2 3 --add-label x --remove-label y --title z'
aflag 'gh issue reopen 540 --comment again'
aflag "gh issue comment 540 --body 'a/../b'"   # a quoted value is any word

# --- Bash: cat / ls ----------------------------------------------------------
expect allow $C "bash cat report"         "$(bcmd 'cat .harness/reports/analyst.md')"
expect allow $C "bash cat docs"           "$(bcmd 'cat docs/superpowers/specs/x.md')"
expect allow $C "bash ls .harness"        "$(bcmd 'ls .harness/reports')"
expect allow $C "bash ls docs"            "$(bcmd 'ls -la docs/superpowers')"
expect deny  $C "bash cat src"            "$(bcmd 'cat src/a.ts')"
expect allow $C "bash ls src (any path)"  "$(bcmd 'ls src')"
expect allow $C "bash ls .harnessx (any path)"       "$(bcmd 'ls .harnessx')"
expect deny  $C "bash cat dotdot"         "$(bcmd 'cat .harness/../src/a.ts')"
expect deny  $C "bash cat docs dotdot"    "$(bcmd 'cat docs/../src/a.ts')"
expect deny  $C "bash ls dotdot"          "$(bcmd 'ls docs/../src')"
expect deny  $C "bash cat quoted dotdot"  "$(bcmd 'cat ".harness/../src/a.ts"')"
expect deny  $C "bash cat dq dotdot"      "$(bcmd 'cat .harness/"../src/a.ts"')"
expect deny  $C "bash cat sq dotdot"      "$(bcmd "cat .harness/'..'/src/a.ts")"
expect deny  $C "bash ls dq dotdot"       "$(bcmd 'ls docs/".."/src')"
expect deny  $C "bash cat brace"          "$(bcmd 'cat .harness/{,../src/a.ts}')"
expect deny  $C "bash cat param exp"      "$(bcmd 'cat .harness/${X:-../src/a.ts}')"
expect deny  $C "bash cat ?"              "$(bcmd 'cat .harness/.?/src/a.ts')"
expect deny  $C "bash cat *"              "$(bcmd 'cat .harness/*')"
expect deny  $C "bash cat \$HOME"         "$(bcmd 'cat .harness/$HOME')"
expect deny  $C "bash cat backslash"      "$(bcmd 'cat .harness/\.\./src/a.ts')"
expect deny  $C "bash cat escaped space"  "$(bcmd 'cat .harness/a\ .harness/b')"   # one file to the shell, two words to the gate


# --- hardening: jq missing fails closed (spec 5) ----------------------------
mktmp JQBIN
for b in cat awk sed tr grep; do ln -s "$(command -v $b)" "$JQBIN/$b"; done
nojq() { printf '%s' "$2" | (cd "${3:-$GATE_HOME/chk}" && PATH="$JQBIN" HARNESS_ROLE="$1" /bin/bash "$GATE" 2>>"$GATE_ERR"); }
got=$(nojq conductor "$(bcmd 'ls')")
if [ "$got" = '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Conductor gate requires jq. Install jq, or run a worker session."}}' ]
then report ok "no jq: conductor denied" deny deny x; else report bad "no jq: conductor denied" deny "$got" "$(bcmd 'ls')"; fi
got=$(nojq worker "$(bcmd 'rm -rf x')")
if [ -n "$got" ]; then report ok "no jq: worker env denied (agent unknown)" deny deny x; else report bad "no jq: worker env denied (agent unknown)" deny "$got" "$(bcmd 'rm -rf x')"; fi

# --- hardening: gh allowlist (spec 1) ---------------------------------------
expect deny  $C "gh run view --log-failed" "$(bcmd 'gh run view 1 --log-failed')"
expect deny  $C "gh --repo pr diff"       "$(bcmd 'gh --repo o/r pr diff 1')"
expect deny  $C "gh search"               "$(bcmd 'gh search code foo')"
expect deny  $C "gh release download"     "$(bcmd 'gh release download v1')"
expect deny  $C "gh run download"         "$(bcmd 'gh run download 1')"
expect deny  $C "gh bare"                 "$(bcmd 'gh')"
expect deny  $C "gh pr bare"              "$(bcmd 'gh pr')"
expect deny  $C "gh hostname api"         "$(bcmd 'gh --hostname h.com api x')"
expect deny  $C "gh -R no value"          "$(bcmd 'gh -R')"
expect deny  $C "gh unknown flag first"   "$(bcmd 'gh --version')"
expect deny  $C "gh run view quoted log"  "$(bcmd 'gh run view 1 "--log"')"
expect allow $C "gh pr create body-file"  "$(bcmd "gh pr create --head feat-fixture --title 't' --body-file .harness/pr.md")"
expect allow $C "gh -R pr view"           "$(bcmd 'gh -R o/r pr view 1')"
expect allow $C "gh --repo= pr view"      "$(bcmd 'gh --repo=o/r pr view 1')"
expect allow $C "gh pr list"              "$(bcmd 'gh pr list')"
expect allow $C "gh pr checks"            "$(bcmd 'gh pr checks 1')"
expect allow $C "gh pr checks --watch"    "$(bcmd 'gh pr checks 12 --watch')"
expect allow $C "gh pr edit"              "$(bcmd 'gh pr edit 1 --title x')"
# the gate looks at no pass record or review verdict (#483): no --head and no git repo needed
expect allow $C "gh pr create, no record"  "$(bcmd 'gh pr create --title x --body-file .harness/pr.md')"

# --- hardening: git branch list-only (spec 2) -------------------------------
expect deny  $C "git branch -D x"         "$(bcmd 'git branch -D x')"
expect deny  $C "git branch -m a b"       "$(bcmd 'git branch -m a b')"
expect deny  $C "git branch -u"           "$(bcmd 'git branch -u o/m')"
expect deny  $C "git branch --force"      "$(bcmd 'git branch --force x HEAD')"
expect deny  $C "git branch --set-upstream-to" "$(bcmd 'git branch --set-upstream-to=o/m')"
expect deny  $C "git branch --track"      "$(bcmd 'git branch --track x o/m')"
expect deny  $C "git branch --edit-description" "$(bcmd 'git branch --edit-description')"
expect deny  $C "git branch --format"     "$(bcmd 'git branch --format=%(refname)')"
expect deny  $C "git branch -a positional" "$(bcmd 'git branch -a tmpx')"
expect deny  $C "git branch -l (short list)" "$(bcmd 'git branch -l tmpx')"
expect deny  $C "git branch --list then -f" "$(bcmd 'git branch --list -f x')"
expect allow $C "git branch bare"         "$(bcmd 'git branch')"
expect allow $C "git branch -r"           "$(bcmd 'git branch -r')"
expect deny  $C "git branch --list quoted" "$(bcmd "git branch --list 'feat*'")"

# --- hardening: ls without recursion (spec 3) --------------------------------
expect deny  $C "ls -laR docs"            "$(bcmd 'ls -laR docs')"
expect deny  $C "ls -Ra"                  "$(bcmd 'ls -Ra')"
expect deny  $C "ls --recursive .harness" "$(bcmd 'ls --recursive .harness')"
expect deny  $C "ls -l -R docs"           "$(bcmd 'ls -l -R docs')"
expect deny  $C "ls -R .harness"          "$(bcmd 'ls -R .harness')"
expect allow $C "ls bare"                 "$(bcmd 'ls')"
expect allow $C "ls -la"                  "$(bcmd 'ls -la')"
expect allow $C "ls -la docs"             "$(bcmd 'ls -la docs')"

# --- hardening: symlink-resolved paths (spec 4) ------------------------------
mktmp SL; mktmp SLOUT
mkdir -p "$SL/src" "$SL/docs" "$SL/.harness/asks"
echo x > "$SL/src/a.sh"; echo x > "$SL/docs/real.md"; echo x > "$SL/.harness/ok.txt"
ln -s ../src/a.sh "$SL/docs/link.md"
ln -s real.md "$SL/docs/ln2.md"
ln -s src/a.sh "$SL/README.md"
ln -s loop2.md "$SL/docs/loop1.md"; ln -s loop1.md "$SL/docs/loop2.md"
ln -s "$SLOUT" "$SL/.harness/outdir"
ln -s ../src "$SL/.harness/srclink"
ln -s ../src "$SL/docs/srcdir"
stool() { jq -n -c --arg t "$1" --argjson i "$2" --arg c "$SL" '{tool_name:$t, tool_input:$i, cwd:$c}'; }
sp() { jq -n -c --arg p "$1" '{file_path:$p, content:"x", path:$p}'; }
expect deny  $C "sym Read docs link->src"     "$(stool Read "$(sp docs/link.md)")"
expect deny  $C "sym Read abs link->src"      "$(stool Read "$(sp "$SL/docs/link.md")")"
expect deny  $C "sym Read README->src"        "$(stool Read "$(sp README.md)")"
expect deny  $C "sym Read loop"               "$(stool Read "$(sp docs/loop1.md)")"
expect deny  $C "sym Read via dir link"       "$(stool Read "$(sp docs/srcdir/a.sh)")"
expect deny  $C "sym Grep link"               "$(stool Grep "$(sp docs/link.md)")"
expect deny  $C "sym Grep dir link"           "$(stool Grep "$(sp docs/srcdir)")"
expect deny  $C "sym Write dir link outside"  "$(stool Write "$(sp .harness/outdir/x.txt)")"
expect deny  $C "sym Write dir link src"      "$(stool Write "$(sp .harness/srclink/x.txt)")"
expect deny  $C "sym Write to file link"      "$(stool Write "$(sp docs/link.md)")"
expect deny  $C "sym bash cat link"           "$(stool Bash '{"command":"cat docs/link.md"}')"
expect allow $C "sym Read real docs md"       "$(stool Read "$(sp docs/real.md)")"
expect allow $C "sym Read link within docs"   "$(stool Read "$(sp docs/ln2.md)")"
expect allow $C "sym Read .harness file"      "$(stool Read "$(sp .harness/ok.txt)")"
expect allow $C "sym Write new docs md"       "$(stool Write "$(sp docs/x.md)")"
expect allow $C "sym Write new deep .harness" "$(stool Write "$(sp .harness/new/deep/x.txt)")"
expect allow $C "sym Write existing docs md"  "$(stool Write "$(sp "$SL/docs/real.md")")"
expect allow $C "sym bash cat real"           "$(stool Bash '{"command":"cat docs/real.md"}')"
expect allow $C "sym ls dir link (listing only)" "$(stool Bash '{"command":"ls docs/srcdir"}')"
expect deny  $C "sym cat via dir link"       "$(stool Bash '{"command":"cat docs/srcdir/a.sh"}')"
expect allow $C "sym ls real docs"           "$(stool Bash '{"command":"ls docs"}')"
expect deny  $C "sym Glob path link"         "$(stool Glob '{"pattern":"*","path":"docs/srcdir"}')"
expect deny  $C "sym Glob pattern prefix link" "$(stool Glob '{"pattern":"docs/srcdir/*"}')"
expect deny  $C "sym Glob pattern prefix w/ path" "$(stool Glob '{"pattern":"srcdir/*","path":"docs"}')"
expect allow $C "sym Glob real docs"         "$(stool Glob '{"pattern":"docs/*.md"}')"
expect allow $C "sym Glob real docs path"    "$(stool Glob '{"pattern":"*.md","path":"docs"}')"
rm -rf "$SL" "$SLOUT"

# --- review fixes -------------------------------------------------------------
expect deny  $C "gh quoted -R desync diff"  "$(bcmd 'gh -R "https://github.com/o/r#x pr view" pr diff 1')"
expect deny  $C "gh quoted -R desync checkout" "$(bcmd 'gh -R "https://github.com/o/r#x pr view" pr checkout 1')"
expect deny  $C "gh escaped space desync"   "$(bcmd 'gh -R https://github.com/o/r\ pr\ view pr diff 1')"
expect deny  $C "gh quoted group"           "$(bcmd 'gh "pr" view 1')"
expect deny  $C "gh quoted sub"             "$(bcmd 'gh pr "view" 1')"
expect deny  $C "gh quoted -R value"        "$(bcmd 'gh -R "o/r" pr view 1')"
expect deny  $C "git branch sort dq desync" "$(bcmd 'git branch --sort="refname --list" newbr')"
expect deny  $C "git branch sort bs desync" "$(bcmd 'git branch --sort=refname\ --list newbr')"
expect deny  $C "gh body-file source"       "$(bcmd 'gh pr comment 1 --body-file claude/hooks/conductor-gate.sh')"
expect deny  $C "gh body-file= source"      "$(bcmd 'gh pr comment 1 --body-file=claude/hooks/conductor-gate.sh')"
expect deny  $C "gh -F source"              "$(bcmd 'gh pr comment 1 -F claude/hooks/conductor-gate.sh')"
expect deny  $C "gh -Fsource"               "$(bcmd 'gh pr comment 1 -Fclaude/hooks/conductor-gate.sh')"
expect deny  $C "gh -dF source cluster"     "$(bcmd 'gh pr create -dF src/a.sh')"
expect deny  $C "gh body-file stdin"        "$(bcmd 'gh pr comment 1 --body-file -')"
expect deny  $C "gh body-file dotdot"       "$(bcmd 'gh pr comment 1 --body-file .harness/../src/a')"
expect deny  $C "gh quoted body-file flag"  "$(bcmd 'gh pr comment 1 "--body-file" src/a')"
expect deny  $C "gh quoted body-file value" "$(bcmd 'gh pr comment 1 --body-file ".harness/a b/../../src/x"')"
expect deny  $C "gh body-file missing value" "$(bcmd 'gh pr comment 1 --body-file')"
expect allow $C "gh body-file .harness"     "$(bcmd 'gh pr comment 1 --body-file .harness/pr.md')"
expect allow $C "gh body-file= docs"        "$(bcmd 'gh pr comment 1 --body-file=docs/x.md')"
expect allow $C "gh -F docs"                "$(bcmd 'gh pr comment 1 -F docs/x.md')"
expect deny  $C "gh pr merge -d"            "$(bcmd 'gh pr merge 1 -d')"
expect deny  $C "gh pr merge --delete-branch" "$(bcmd 'gh pr merge 1 --delete-branch')"
expect deny  $C "gh pr merge -sd"           "$(bcmd 'gh pr merge 1 -sd')"
expect deny  $C "gh pr merge --admin"        "$(bcmd 'gh pr merge 1 --squash --admin')"
expect deny  $C "gh pr merge --admin first"  "$(bcmd 'gh pr merge --admin 1 --squash')"
expect deny  $C "gh pr merge --admin alone"  "$(bcmd 'gh pr merge 1 --admin')"
expect deny  $C "gh pr merge --admin="       "$(bcmd 'gh pr merge 1 --squash --admin=true')"
expect deny  $C "gh pr merge quoted --admin" "$(bcmd 'gh pr merge 1 "--admin"')"
expect deny  $C "gh -R pr merge --admin"     "$(bcmd 'gh -R o/r pr merge 1 --admin')"
expect allow $C "gh pr merge squash plain"   "$(bcmd 'gh pr merge 12 --squash')"
expect allow $C "gh pr merge --auto"         "$(bcmd 'gh pr merge 12 --squash --auto')"
expect allow $C "date"                      "$(bcmd 'date')"
expect allow $C "date -u"                   "$(bcmd 'date -u')"
expect allow $C "date +FORMAT"              "$(bcmd 'date +%Y-%m-%dT%H:%M:%S')"
expect allow $C "date -u +FORMAT"           "$(bcmd 'date -u +%s')"
expect deny  $C "date -s"                   "$(bcmd 'date -s 2026-11-17')"
expect deny  $C "date -u -s"                "$(bcmd 'date -u -s 12:00')"
expect deny  $C "date set positional"       "$(bcmd 'date 111712302026')"
expect deny  $C "date -f file"              "$(bcmd 'date -f %Y .harness/x')"
expect deny  $C "date -r file"              "$(bcmd 'date -r bin/harness')"
expect deny  $C "date --set"                "$(bcmd 'date --set=12:00')"
expect deny  $C "date chained"              "$(bcmd 'date; rm x')"
expect deny  $C "date and-chained"          "$(bcmd 'date && ls')"
expect deny  $C "date redirect"             "$(bcmd 'date > x')"
expect deny  $C "date subst format"         "$(bcmd 'date +%Y$(id)')"
expect deny  $C "date format space"         "$(bcmd 'date +%Y -s')"
expect deny  $C "date -u then set"          "$(bcmd 'date -u +%s -s x')"
expect allow $C "gh pr close"               "$(bcmd 'gh pr close 52')"
expect allow $C "gh pr close --comment"     "$(bcmd 'gh pr close 52 --comment "superseded by #53"')"
expect allow $C "gh pr close -c"            "$(bcmd 'gh pr close 52 -c done')"
expect deny  $C "gh pr close -d"            "$(bcmd 'gh pr close 5 -d')"
expect deny  $C "gh pr close --delete-branch" "$(bcmd 'gh pr close 5 --delete-branch')"
expect deny  $C "gh pr close --delete-branch=" "$(bcmd 'gh pr close 5 --delete-branch=true')"
expect deny  $C "gh pr close -cd cluster"   "$(bcmd 'gh pr close 5 -cd x')"
expect deny  $C "gh pr close quoted flag"   "$(bcmd 'gh pr close 5 "--delete-branch"')"
expect deny  $C "gh pr close chained"       "$(bcmd 'gh pr close 5; rm x')"
expect deny  $C "gh pr close body-file src" "$(bcmd 'gh pr close 5 --body-file src/a')"
expect allow $C "gh pr merge squash"        "$(bcmd 'gh pr merge 1 --squash')"
expect allow $C "gh title mentions api"     "$(bcmd 'gh pr create --head feat-fixture --title "fix api timeout" --body-file .harness/pr.md')"
expect deny  $C "gh api repos"              "$(bcmd 'gh api repos/x')"
expect deny  $C "gh -R api x"               "$(bcmd 'gh -R o/r api x')"
expect deny  $C "gh auth status -t"         "$(bcmd 'gh auth status -t')"
expect deny  $C "gh auth status --show-token" "$(bcmd 'gh auth status --show-token')"
expect deny  $C "gh auth status quoted token" "$(bcmd 'gh auth status "--show-token"')"
expect allow $C "Write docs v1..2.md"       "$(tool Write '{"file_path":"docs/v1..2.md","content":"x"}')"
expect deny  $C "Write docs/../x.md"        "$(tool Write '{"file_path":"docs/../x.md","content":"x"}')"


# --- round 3 -------------------------------------------------------------------
expect deny  $C "\$ git log IFS brace"      "$(bcmd 'git log -1${=IFS}-p')"
expect deny  $C "\$ git log IFS"            "$(bcmd 'git log -1$IFS-p')"
expect deny  $C "\$ git branch IFS"         "$(bcmd 'git branch --sort=refname${IFS}newbr')"
expect deny  $C "\$ gh body IFS -F"         "$(bcmd 'gh pr comment 1 --body x${=IFS}-F${=IFS}install.sh')"
expect deny  $C "\$ gh merge IFS -d"        "$(bcmd 'gh pr merge 1 --squash${=IFS}-d')"
expect deny  $C "\$ gh dq var"              "$(bcmd 'gh pr view "$X"')"
expect deny  $C "\$ harness dq var"         "$(bcmd 'harness ask analyst "cost $5"')"
expect deny  $C "\$ after sq in dq"         "$(bcmd "harness ask a \"it's \$X\"")"
expect allow $C "\$ harness single-quoted"  "$(bcmd "harness ask analyst 'cost is \$5 and \$(x) here'")"
expect deny  $C "gh merge --delete-branch=" "$(bcmd 'gh pr merge 1 --delete-branch=true')"
expect deny  $C "gh show-token=true"        "$(bcmd 'gh auth status --show-token=true')"
expect deny  $C "gh recover source"         "$(bcmd 'gh pr create --recover src/a.sh')"
expect deny  $C "gh recover= source"        "$(bcmd 'gh issue create --recover=src/a.sh')"
expect deny  $C "gh quoted recover"         "$(bcmd 'gh pr create "--recover" src/a.sh')"
expect allow $C "gh recover .harness"       "$(bcmd 'gh pr create --head feat-fixture --recover .harness/r.json')"
# #443 F8: --attach and pr/issue create -T/--template publish a local file; view/list --template is a Go output template
expect deny  $C "gh pr create --attach"          "$(bcmd 'gh pr create --head b --title t --attach src/a.png')"
expect deny  $C "gh pr create --attach="         "$(bcmd 'gh pr create --head b --title t --attach=src/a.png')"
expect deny  $C "gh pr create quoted --attach"   "$(bcmd 'gh pr create --head b --title t "--attach" src/a.png')"
expect deny  $C "gh pr comment --attach"         "$(bcmd 'gh pr comment 1 --body-file .harness/pr.md --attach src/a.png')"
expect deny  $C "gh pr edit --attach"            "$(bcmd 'gh pr edit 1 --attach src/a.png')"
expect deny  $C "gh issue create --attach"       "$(bcmd 'gh issue create --title t --attach src/a.png')"
expect deny  $C "gh issue comment --attach="     "$(bcmd 'gh issue comment 1 --attach=src/a.png')"
expect deny  $C "gh issue edit --attach"         "$(bcmd 'gh issue edit 1 --attach src/a.png')"
expect deny  $C "gh -R pr create --attach"       "$(bcmd 'gh -R o/r pr create --attach src/a.png')"
expect deny  $C "gh pr create -T"                "$(bcmd 'gh pr create --head b --title t -T src/a.md')"
expect deny  $C "gh pr create -Tf"               "$(bcmd 'gh pr create --head b --title t -Tsrc/a.md')"
expect deny  $C "gh pr create --template"        "$(bcmd 'gh pr create --head b --title t --template src/a.md')"
expect deny  $C "gh pr create --template="       "$(bcmd 'gh pr create --head b --title t --template=src/a.md')"
expect deny  $C "gh pr create -dT cluster"       "$(bcmd 'gh pr create --head b --title t -dT src/a.md')"
expect deny  $C "gh pr create -dTf cluster"      "$(bcmd 'gh pr create --head b --title t -dTsrc/a.md')"
expect deny  $C "gh pr create quoted --template" "$(bcmd 'gh pr create --head b --title t "--template" src/a.md')"
expect deny  $C "gh pr create -T docs file"      "$(bcmd 'gh pr create --head b --title t -T docs/x.md')"
expect deny  $C "gh issue create -T"             "$(bcmd 'gh issue create --title t -T bug')"
expect deny  $C "gh issue create --template"     "$(bcmd 'gh issue create --title t --template bug')"
expect allow $C "gh pr view --template"          "$(bcmd 'gh pr view 1 --json title --template x')"
expect allow $C "gh pr list -t"                  "$(bcmd 'gh pr list --json title -t x')"
expect allow $C "gh issue list --template"       "$(bcmd 'gh issue list --json title --template x')"
expect allow $C "gh pr create draft, no -T"      "$(bcmd 'gh pr create -d --head b --title t --body-file .harness/pr.md')"


# --- round 4: character allowlist for unquoted text -------------------------------
expect deny  $C "al git log brace"          "$(bcmd 'git log {-p,-1}')"
expect deny  $C "al gh merge brace"         "$(bcmd 'gh pr merge 1 --squash {--delete-branch,}')"
expect deny  $C "al gh auth brace"          "$(bcmd 'gh auth status {--show-token,-a}')"
expect deny  $C "al gh run brace"           "$(bcmd 'gh run view 1 {--log,}')"
expect deny  $C "al gh issue brace"         "$(bcmd 'gh issue create --title x {--body-file=install.sh,}')"
expect deny  $C "al zsh glob qualifier"     "$(bcmd "harness ask x *(e:'cat install.sh':)")"
expect deny  $C "al zsh glob qualifier 2"   "$(bcmd "git status *(e{'cat install.sh'})")"
expect deny  $C "al =(cmd)"                 "$(bcmd 'gh pr view 1 =(cat install.sh)')"
expect deny  $C "al =cmd word"              "$(bcmd 'harness ask x =ls')"
expect deny  $C "al git log -'p'"           "$(bcmd "git log -'p'")"
expect deny  $C "al ls tilde"               "$(bcmd 'ls ~')"
expect deny  $C "al git branch glob"        "$(bcmd 'git branch --list feat*')"
expect deny  $C "al dq backtick"            "$(bcmd 'harness ask x "a `b`"')"
expect deny  $C "al dq bang"                "$(bcmd 'harness ask x "hi!"')"
expect deny  $C "al dq backslash"           "$(bcmd 'harness ask x "a\\nb"')"
expect deny  $C "al unquoted bang"          "$(bcmd 'harness ask x hi!')"
expect deny  $C "al unquoted caret"         "$(bcmd 'harness ask x a^b')"
expect allow $C "al unquoted backslash space"     "$(bcmd 'harness ask x a\ b')"
expect allow $C "al harness read task"      "$(bcmd "harness ask implementer 'Read .harness/task-implementer.md and do it.'")"
expect allow $C "al harness sq specials"    "$(bcmd "harness ask x 'a {b} (c) *d* \$e'")"
expect allow $C "al gh create paren title"  "$(bcmd "gh pr create --head feat-fixture --title 'fix: x (y)' --body-file .harness/pr.md")"
expect deny  $C "al two segs denied"               "$(bcmd 'harness status; git status')"
expect deny  $C "al 2>&1 denied"                   "$(bcmd 'harness report implementer 2>&1')"
expect allow $C "al dq plain"               "$(bcmd 'harness ask x "plain words, fine (really) {ok}"')"


# --- round 5 --------------------------------------------------------------------
expect allow $C "r5 escaped apostrophe idiom" "$(bcmd "harness ask analyst 'please review; don'\\''t fix'")"
expect allow $C "r5 backslash dquote"         "$(bcmd 'harness ask x a\"b')"
expect deny  $C "r5 backslash letter"         "$(bcmd 'harness ask x a\nb')"
expect deny  $C "r5 backslash dollar"         "$(bcmd 'harness ask x a\$b')"
expect deny  $C "r5 trailing backslash"       "$(bcmd 'harness ask x a\')"
expect deny  $C "r5 empty sq then ="          "$(bcmd "harness ask x ''=ls")"
expect deny  $C "r5 empty dq then ="          "$(bcmd 'harness ask x ""=ls')"
expect deny  $C "r5 empty quotes then ="      "$(bcmd "harness ask x ''\"\"=ls")"
expect deny  $C "r5 empty sq then ~"          "$(bcmd "harness ask x ''~")"
expect allow $C "r5 quoted word then ="       "$(bcmd "harness ask x 'a'=b")"
expect allow $C "r5 mid-word ="               "$(bcmd 'harness ask x a=b')"
expect allow $C "r5 quoted tilde"             "$(bcmd "git log -1 'HEAD~1'")"

# --- other tools pass through ----------------------------------------------
expect allow $C "Skill"                   "$(tool Skill '{"skill":"x"}')"
expect allow $C "TodoWrite"               "$(tool TodoWrite '{"todos":[]}')"
expect allow $C "MCP tool"                "$(tool mcp__context7__query-docs '{"q":"x"}')"

# --- robustness ------------------------------------------------------------
# unparseable input fails closed (decision 0005)
expect deny  $C "garbage input"           'not json at all'
expect deny  $C "missing tool_name"       '{"tool_input":{}}'
expect deny  $C "empty input"             ''
expect deny  $W "worker garbage input"    'not json at all'

# --- the gate acts only in a harness checkout (decision 0010) -----------------
# gate_at DIR ENVSPEC JSON -> allow|deny; runs the gate with cwd DIR, ENVSPEC passed to env
# gate_decision RC OUT -> exit=<rc>|allow|<permissionDecision>; the one rc/empty/jq mapping (bare() uses it too)
gate_decision() {
  if [ "$1" -ne 0 ]; then echo "exit=$1"
  elif [ -z "$2" ]; then echo allow; else printf '%s' "$2" | jq -r '.hookSpecificOutput.permissionDecision'; fi
}
gate_at() {
  local out rc
  out=$(printf '%s' "$3" | (cd "$1" && env $2 /bin/bash "$GATE" 2>>"$GATE_ERR"))
  rc=$?
  gate_decision "$rc" "$out"
}
gchk() {  # WANT DIR ENVSPEC JSON LABEL
  local got
  got=$(gate_at "$2" "$3" "$4")
  if [ "$got" = "$1" ]; then report ok "$5" "$1" "$got" "$4"; else report bad "$5" "$1" "$got" "$4"; fi
}
EDIT_SRC="$(tool Edit '{"file_path":"src/a.ts","old_string":"a","new_string":"b"}')"
CHK=$GATE_HOME/chk
PLAIN=$GATE_HOME/plain
# 1: inside a checkout the gate applies
gchk deny  "$CHK" "HARNESS_ROLE=conductor" 'not json at all'                 "chk: garbage"
# 4-6: a plain repo is never gated
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" "$EDIT_SRC"                                        "plain: Edit src"
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" "$(tool Read '{"file_path":"/repo/src/a.ts"}')"    "plain: Read src"
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" "$(bcmd 'npm test')"                               "plain: Bash"
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" "$(tool Agent '{"prompt":"x"}')"                   "plain: Agent"
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" 'not json at all'                                  "plain: garbage"
got=$(nojq conductor "$(bcmd 'ls')" "$PLAIN")
if [ -z "$got" ]; then report ok "plain, no jq: allow" allow allow x; else report bad "plain, no jq: allow" allow "$got" x; fi
# 7: chk without jq stays denied (see the nojq cases above)
# 8: .cwd wins over $PWD
gchk deny  "$PLAIN" "HARNESS_ROLE=conductor" "$(jq -n -c --arg c "$CHK" '{tool_name:"Edit",cwd:$c,tool_input:{file_path:"src/a.ts"}}')" "cwd=chk while PWD=plain: deny"
gchk allow "$CHK"   "HARNESS_ROLE=conductor" "$(jq -n -c --arg c "$PLAIN" '{tool_name:"Edit",cwd:$c,tool_input:{file_path:"src/a.ts"}}')" "cwd=plain while PWD=chk: allow"
# 9: a subdir of a git checkout resolves to the root's marker
mkdir -p "$CHK/.git" "$CHK/sub/deep"
gchk deny  "$CHK" "HARNESS_ROLE=conductor" "$(jq -n -c --arg c "$CHK/sub/deep" '{tool_name:"Edit",cwd:$c,tool_input:{file_path:"src/a.ts"}}')" "cwd=chk/sub/deep: deny"
# 10: a stray .harness/config.json without asks/ gates nothing
mkdir -p "$PLAIN/.harness" && echo '{}' > "$PLAIN/.harness/config.json"
gchk allow "$PLAIN" "HARNESS_ROLE=conductor" "$EDIT_SRC" "stray config.json: allow"
# 11: an asks/ above a .git boundary does not count
mkdir -p "$GATE_HOME/up/.harness/asks" "$GATE_HOME/up/repo/.git"
gchk allow "$GATE_HOME/up/repo" "HARNESS_ROLE=conductor" "$EDIT_SRC" "asks above .git: allow"
# 12: daemon case (conductor agent_type with an inherited worker env) stays gated
gchk deny  "$CHK" "HARNESS_ROLE=worker" "$(jq -n -c '{tool_name:"Edit",agent_type:"conductor",tool_input:{file_path:"src/a.ts"}}')" "chk, inherited worker env + agent_type conductor: deny"
gchk allow "$CHK" "HARNESS_ROLE=conductor" "$(jq -n -c '{tool_name:"Edit",agent_type:"analyst",tool_input:{file_path:"src/a.ts"}}')" "chk, agent_type analyst: allow"
# 13: harness_root is defined once (column 0), in lib/harness-root.sh; the verify stub is indented
fn_body() { awk -v n="$2" 'index($0, n "() {") == 1 {p=1} p{print} p&&/^}/{exit}' "$1"; }
DEFS=$(grep -rln '^harness_root()' "$HERE/../bin" "$HERE/../claude/hooks" "$HERE/../lib" 2>/dev/null)
if [ "$DEFS" = "$(cd "$HERE/.." && pwd)/lib/harness-root.sh" ] || [ "$DEFS" = "$HERE/../lib/harness-root.sh" ]; then report ok "harness_root defined once, in lib/harness-root.sh" one one x
else report bad "harness_root defined once, in lib/harness-root.sh" one "$DEFS" x; fi
# 13b: lib missing: the gate (a tmp copy with no lib beside it) denies only the conductor
mktmp ML; mkdir -p "$ML/claude/hooks"; cp "$GATE" "$ML/claude/hooks/conductor-gate.sh"
ml() {  # WANT JSON LABEL
  local out got
  out=$(printf '%s' "$2" | (cd "$GATE_HOME/chk" && /bin/bash "$ML/claude/hooks/conductor-gate.sh" 2>>"$GATE_ERR"))
  case $out in *"lib/harness-root.sh missing; rerun ./install.sh"*) got=deny ;; '') got=allow ;; *) got="other: $out" ;; esac
  if [ "$got" = "$1" ]; then report ok "$3" "$1" "$got" x; else report bad "$3" "$1" "$got" x; fi
}
ml deny  "$(jq -n -c '{tool_name:"Edit",agent_type:"conductor",tool_input:{file_path:"src/a.ts"}}')" "lib missing, conductor: deny with message"
ml allow "$(jq -n -c '{tool_name:"Edit",agent_type:"analyst",tool_input:{file_path:"src/a.ts"}}')"  "lib missing, analyst: allow"
ml allow "$EDIT_SRC" "lib missing, no agent_type: allow"
rm -rf "$ML"
# 13c: run as `bash name` from inside its own dir (no slash in $0): the lib is still found
mktmp CH; mkdir -p "$CH/claude/hooks" "$CH/lib"; cp "$GATE" "$CH/claude/hooks/"; cp "$HERE/../lib/harness-root.sh" "$CH/lib/"
out=$(printf '%s' "$(jq -n -c '{tool_name:"Edit",agent_type:"conductor",tool_input:{file_path:"src/a.ts"}}')" | (cd "$CH/claude/hooks" && /bin/bash conductor-gate.sh 2>>"$GATE_ERR"))
case $out in *"lib/harness-root.sh missing"*) report bad "bare-name invocation finds the lib" found missing x ;; *) report ok "bare-name invocation finds the lib" found found x ;; esac
rm -rf "$CH"
# 14: the gate's checkout verdict agrees with harness-verify enter_root
ENTER=$(fn_body "$HERE/../bin/harness-verify" enter_root)
agree() {  # LABEL DIR WANT(gated|free) — enter_root must land on the marker iff the gate is gated
  local d=$2 gate ver
  gate=$(gate_at "$d" "HARNESS_ROLE=conductor" "$EDIT_SRC")
  case $gate in deny) gate=gated ;; exit=*) ;; *) gate=free ;; esac   # exit=<rc> (gate crash) stays as is and fails
  ver=$(cd "$d" && /bin/bash -c ". \"$HERE/../lib/harness-root.sh\"; $ENTER"'; IS_GIT=0; ROOT=$PWD; enter_root; [ -d "$ROOT/.harness/asks" ] && echo gated || echo free' 2>/dev/null)
  if [ "$gate" = "$3" ] && [ "$ver" = "$3" ]; then report ok "agree: $1" "$3" "$gate/$ver" x
  else report bad "agree: $1" "$3" "gate=$gate verify=$ver" x; fi
}
AG=$GATE_HOME/agree
mkdir -p "$AG/g1/.git" "$AG/g1/.harness/asks" "$AG/g1/sub" "$AG/g2/.git" "$AG/g2/sub" "$AG/ng/.harness/asks" "$AG/ng2"
# a real `git worktree add` checkout: its .git is a FILE (gitdir: ...)
mkdir -p "$AG/wtmain"
(cd "$AG/wtmain" && git init -q . && git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s && git worktree add -q "$AG/wt" 2>/dev/null)
mkdir -p "$AG/wt/sub" "$AG/wt/.harness/asks"
(cd "$AG/g1" && git init -q . 2>/dev/null); (cd "$AG/g2" && git init -q . 2>/dev/null)
agree "git root"            "$AG/g1"     gated
agree "git subdir"          "$AG/g1/sub" gated
agree "git, no marker"      "$AG/g2/sub" free
agree "no git, marker here" "$AG/ng"     gated
agree "no git, no marker"   "$AG/ng2"    free
if [ -f "$AG/wt/.git" ]; then report ok "fixture: worktree .git is a file" file file x; else report bad "fixture: worktree .git is a file" file "not a file" x; fi
agree "worktree root (.git file)"   "$AG/wt"     gated
agree "worktree subdir (.git file)" "$AG/wt/sub" gated
gchk deny "$AG/wt"     "HARNESS_ROLE=conductor" "$EDIT_SRC" "worktree root: deny"
gchk deny "$AG/wt/sub" "HARNESS_ROLE=conductor" "$EDIT_SRC" "worktree subdir: deny"
# a symlinked cwd resolves physically, like enter_root: L -> real/sub inside a marked git checkout
mkdir -p "$AG/g1/real/sub"; ln -s "$AG/g1/real/sub" "$AG/L"
gchk deny "$AG/g1" "HARNESS_ROLE=conductor" "$(jq -n -c --arg c "$AG/L" '{tool_name:"Edit",cwd:$c,tool_input:{file_path:"src/a.ts"}}')" "symlinked cwd L -> g1/real/sub: deny"
agree "symlinked cwd"       "$AG/L"      gated
expect_field $REASON "Conductor gate could not parse*" "reason: unparseable" 'not json at all'

# --- deny output shape -------------------------------------------------------
expect_field $REASON "Conductor cannot edit*"   "reason: write" "$(tool Write '{"file_path":"src/a.ts","content":"x"}')"
expect_field $REASON "Conductor does not read*" "reason: read"  "$(tool Read '{"file_path":"src/a.ts"}')"
expect_field $REASON "Conductor shell*"         "reason: bash"  "$(bcmd 'npm test')"
# conductor.md does not repeat the allowed-command list (#460): this reason is where the conductor reads it
for s in 'ONE command per call: harness (also harness -C <dir> ..., harness lane ...)' \
  'gh pr create|view|list|checks|comment|edit|merge|close (no api, no merge/close -d, no merge --admin' \
  'gh issue create|list|view|comment|close|edit|reopen' 'git status / log / diff --stat / branch (list)' \
  'git show --stat|--name-only <rev> or git show <rev>:<path>' 'ls (no -R) and stat on any path' \
  'date, date -u, date +FORMAT (read-only)' 'No ; & | redirects, backticks or $('; do
  expect_field $REASON "*$s*" "bash reason lists: $s" "$(bcmd 'npm test')"
done
# #540: a denied --attach, -T or --template gets the flag reason, which says what the conductor may use
expect_field $REASON "$FLAGS_PAT" "reason: gh issue comment --attach" "$(bcmd 'gh issue comment 5 --attach x')"
expect_field $REASON "$FLAGS_PAT" "reason: gh issue create -T"        "$(bcmd 'gh issue create -T bug')"
expect_field $REASON "*--body-file, -F and --recover take a path under .harness/ or docs/*" "reason: gh pr create --template" "$(bcmd 'gh pr create --template x')"
expect_field $REASON "*Quote a value that holds a space (--format='%h %s')*" "reason: git log --format with a space" "$(bcmd 'git log -3 --format=%h\ %s')"
# every deny reason names the skill to use, not a raw `harness ask`
expect_field $REASON "*/implement*" "skill named: write" "$(tool Write '{"file_path":"src/a.ts","content":"x"}')"
expect_field $REASON "*/analyze*"   "skill named: read"  "$(tool Read '{"file_path":"src/a.ts"}')"
expect_field $REASON "*/implement*" "skill named: bash"  "$(bcmd 'npm test')"
# ...and none of them mentions a raw `harness ask`
expect_field $REASON "!*harness ask*" "no raw ask: write" "$(tool Write '{"file_path":"src/a.ts","content":"x"}')"
expect_field $REASON "!*harness ask*" "no raw ask: read"  "$(tool Read '{"file_path":"src/a.ts"}')"
expect_field $REASON "!*harness ask*" "no raw ask: bash"  "$(bcmd 'npm test')"
expect_field hookEventName PreToolUse "event name" "$(bcmd 'npm test')"

# --- regression list: tests/gate-denied.list (deny probes must stay denied) ---
while IFS="$(printf '\t')" read -r want cmd; do
  case "$want" in deny|allow) ;; *) continue ;; esac
  expect "$want" $C "list: $cmd" "$(bcmd "$cmd")"
done < "$HERE/gate-denied.list"

# --- short reads and work-folder briefs (#70, #73) ----------------------------
mktmp LR; phys=$(cd "$LR" && pwd -P) || exit 1; LR=$phys
mkdir -p "$LR/main/.harness/asks" "$LR/other/.harness"
(cd "$LR/main" && git init -q -b main . && mkdir -p bin docs && echo src > bin/harness && echo doc > docs/x.md &&
  git add bin docs && git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q -m s1 &&
  git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s2 &&
  git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s3 &&
  git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -q --allow-empty -m s4 &&
  git tag v1 && git tag -a -m ann v2 && git worktree add -q "$LR/lane" 2>/dev/null)
BLOB=$(cd "$LR/main" && git rev-parse HEAD:bin/harness); TREE=$(cd "$LR/main" && git rev-parse HEAD:bin)
mkdir -p "$LR/lane/.harness/log" "$LR/lane/bin"
echo x > "$LR/lane/.harness/task.md"; echo x > "$LR/lane/.harness/log/a.jsonl"; echo x > "$LR/lane/bin/harness"
echo x > "$LR/other/.harness/task.md"
ln -s ../bin/harness "$LR/lane/.harness/srclink"
ln -s "$LR/lane/.harness" "$LR/lanelink"
SLUG=$(printf '%s' "$LR/main" | sed 's/[^A-Za-z0-9]/-/g')   # Claude Code's project slug for cwd
# per run: a concurrent run's cleanup of a shared dir removes the symlink fixtures, and the gate
# resolves a missing path as written, so the deny checks on them read allow (#457)
mktmp TROOT /private/tmp/claude-test70.XXXXXX
TD=$TROOT/$SLUG
TASKS=$TD/sess/tasks
mkdir -p "$TASKS" 2>/dev/null && echo x > "$TASKS/abc.output" && echo x > "$TASKS/abc.txt"
# another session of this project, and the symlinks Claude Code leaves after a session switch (#335)
mkdir -p "$TD/other/tasks" "$TD/a.b/tasks" && echo x > "$TD/other/tasks/abc.output" && echo x > "$TD/other/x.output" && echo x > "$TD/a.b/tasks/x.output"
ln -sf "$TD/other/tasks/abc.output" "$TASKS/lnk.output"
ln -sf "$TD/other/x.output" "$TASKS/lnk-notasks.output"
mkdir -p "$TD/other/notasks" && echo x > "$TD/other/notasks/y.output" && ln -sf "$TD/other/notasks/y.output" "$TASKS/lnk-notasksdir.output"
ln -sf /etc/hosts "$TASKS/lnk-hosts.output"
mkdir -p "$LR/.claude/projects/p/s/subagents" && echo x > "$LR/.claude/projects/p/s/subagents/x.jsonl"
ln -sf "$LR/.claude/projects/p/s/subagents/x.jsonl" "$TASKS/lnk-agent.output"
# transcripts of this project's sessions (F1, #443): a session that continues another has a
# derived-from line (line 4 or 9 in real ones; a fresh session has none) naming its predecessors.
# sess -> other (clear) -> root (compact) is this conductor's chain; ana is a worker
TR=$TROOT/transcripts
mkdir -p "$TR"
dline() { printf '{"type":"derived-from","v":1,"sessionId":"%s","sessions":[{"type":"claude_code_session","id":"%s","via":"%s"}]}\n' "$1" "$2" "$3"; }
{ dline sess other clear; echo '{"type":"last-prompt","sessionId":"sess"}'; } > "$TR/sess.jsonl"
{ dline other root compact; echo '{"type":"last-prompt","sessionId":"other"}'; } > "$TR/other.jsonl"
echo '{"type":"agent-setting","agentSetting":"analyst","sessionId":"ana"}' > "$TR/ana.jsonl"
dline s1 x1 fork > "$TR/s1.jsonl"                                           # via is not clear, compact or resume
printf '%s\n' '{"type":"derived-from","v":1,"sessionId":"s2","sessions":[{"id":"x2a","via":"clear"},{"id":"x2b","via":"clear"}]}' > "$TR/s2.jsonl"
dline zzz x3 clear > "$TR/s3.jsonl"                                         # names another session
echo 'not json "type":"derived-from"' > "$TR/s4.jsonl"
{ dline s5 s6 clear; } > "$TR/s5.jsonl"; { dline s6 s5 clear; } > "$TR/s6.jsonl"   # a loop
printf '%s\n' '{"type":"user","message":"{\"type\":\"derived-from\"}"}' "$(dline s7 x7 clear)" > "$TR/s7.jsonl"   # an escaped copy in a message never matches
# the predecessor id is a path: it would reach s8b.jsonl, whose sessionId is that same string and
# whose own predecessor is a plain id with output
dline s8 '../transcripts/s8b' clear > "$TR/s8.jsonl"; dline '../transcripts/s8b' tgt8 clear > "$TR/s8b.jsonl"
# the real shapes of a forked conductor: [clear:<prev>, fork:<src>] (Claude Code writes the clear entry first)
fline() { printf '{"type":"derived-from","v":1,"sessionId":"%s","sessions":[{"type":"claude_code_session","id":"%s","via":"%s"},{"type":"claude_code_session","id":"%s","via":"%s"}]}\n' "$1" "$2" "$3" "$4" "$5"; }
fline sf1 rootf clear ana fork > "$TR/sf1.jsonl"        # clear entry leads to a root with no transcript
fline sf2 gone clear ana fork > "$TR/sf2.jsonl"         # clear entry leads nowhere; the worker is only a fork source
fline sf3 ana fork rootf clear > "$TR/sf3.jsonl"        # fork entry first
fline sf4 other clear ana fork > "$TR/sf4.jsonl"        # clear entry leads through a chain of conductor transcripts
fline sf5 rootr resume ana launch > "$TR/sf5.jsonl"     # resume + launch
fline sf6 ana fork ana subprocess > "$TR/sf6.jsonl"     # no entry to follow
dline sf7 ana fork > "$TR/sf7.jsonl"                    # a fork alone
dline sf8 ana subprocess > "$TR/sf8.jsonl"
# JSON shapes the type checks refuse: sessions is an object, the id is a number or null (jq would print 5 and null)
printf '%s\n' '{"type":"derived-from","v":1,"sessionId":"t1","sessions":{"k":{"id":"rooto","via":"clear"}}}' > "$TR/t1.jsonl"
printf '%s\n' '{"type":"derived-from","v":1,"sessionId":"t2","sessions":[{"id":5,"via":"clear"}]}' > "$TR/t2.jsonl"
printf '%s\n' '{"type":"derived-from","v":1,"sessionId":"t3","sessions":[{"id":null,"via":"clear"}]}' > "$TR/t3.jsonl"
# a chain of 65 transcripts: k0 is this session, k<N> derived from k<N+1>; k65 has none
n=0; while [ "$n" -le 64 ]; do dline "k$n" "k$((n + 1))" clear > "$TR/k$n.jsonl"; n=$((n + 1)); done
# a conductor session outside the chain (a session switch), and transcripts that are not one
tline() { printf '{"type":"agent-setting","agentSetting":"%s","sessionId":"%s"}\n' "$1" "$2"; }
{ echo '{"type":"last-prompt","sessionId":"cond2"}'; tline conductor cond2; } > "$TR/cond2.jsonl"
{ tline analyst late; tline conductor late; } > "$TR/late.jsonl"
{ echo '{"type":"user","message":"x \"type\":\"agent-setting\"","sessionId":"esc"}'; tline analyst esc; } > "$TR/esc.jsonl"
printf '%s\n' '{"type":"user","message":"{\"type\":\"agent-setting\",\"agentSetting\":\"conductor\",\"sessionId\":\"esc2\"}","sessionId":"esc2"}' > "$TR/esc2.jsonl"
tline conductor someoneelse > "$TR/wrongid.jsonl"
echo 'not json "type":"agent-setting"' > "$TR/junk.jsonl"
for id in cond2 late esc esc2 wrongid junk; do mkdir -p "$TD/$id/tasks" && echo x > "$TD/$id/tasks/abc.output"; done
for id in other root ana x1 x2a x2b x3 x7 loopend 'a.b' tgt8 rootf rootr rooto 5 null k64 k65; do
  mkdir -p "$TD/$id/tasks" && echo x > "$TD/$id/tasks/abc.output"
done
mkdir -p "$TD/nofile/tasks" && echo x > "$TD/nofile/tasks/abc.output"
ln -sf "$TD/ana/tasks/abc.output" "$TASKS/lnk-worker.output"
ln -sf "$TD/root/tasks/abc.output" "$TASKS/lnk-root.output"
ltool() { jq -n -c --arg t "$1" --argjson i "$2" --arg c "$LR/main" --arg tp "$TR/sess.jsonl" '{tool_name:$t, tool_input:$i, cwd:$c, session_id:"sess", transcript_path:$tp}'; }
lb() { ltool Bash "$(jq -n -c --arg c "$1" '{command:$c}')"; }
lw() { ltool Write "$(jq -n -c --arg p "$1" '{file_path:$p, content:"x"}')"; }
expect allow $C "ls -l any path"          "$(lb 'ls -l /etc')"
expect allow $C "ls -la src"              "$(lb 'ls -la bin')"
expect deny  $C "ls -R any"               "$(lb 'ls -R /etc')"
expect deny  $C "ls glob"                 "$(lb 'ls /etc/*')"
expect deny  $C "ls dotdot"               "$(lb 'ls ../x')"
expect deny  $C "ls chained"              "$(lb 'ls /etc; ls')"
expect allow $C "stat any"                "$(lb 'stat /etc/passwd')"
expect allow $C "stat -f fmt"             "$(lb 'stat -f %z bin/harness')"
expect deny  $C "stat quoted"             "$(lb 'stat "/etc/passwd"')"
expect deny  $C "stat redirect"           "$(lb 'stat x > y')"
expect allow $C "git show --stat"         "$(lb 'git show --stat HEAD')"
expect allow $C "git show --name-only"    "$(lb 'git show --name-only HEAD')"
expect allow $C "git show --stat two revs" "$(lb 'git show --stat main HEAD')"
expect allow $C "git show rev:docs md"    "$(lb 'git show HEAD:docs/x.md')"
expect allow $C "git show rev:.harness"   "$(lb 'git show main:.harness/progress.txt')"
expect allow $C "git show rev:README.md"  "$(lb 'git show HEAD:README.md')"
expect deny  $C "git show rev:src"        "$(lb 'git show HEAD:bin/harness')"
expect deny  $C "git show rev:docs dotdot" "$(lb 'git show HEAD:docs/../bin/harness')"
expect deny  $C "git show rev:abs"        "$(lb 'git show HEAD:/etc/passwd')"
expect deny  $C "git show rev:./docs"     "$(lb 'git show HEAD:./bin/harness')"
expect deny  $C "git show rev:raw stream" "$(lb 'git show HEAD:.harness/log/a.jsonl')"
expect deny  $C "git show rev:docs x2"    "$(lb 'git show HEAD:docs/x.md:bin/harness')"
expect deny  $C "git show bare"           "$(lb 'git show')"
expect deny  $C "git show HEAD patch"     "$(lb 'git show HEAD')"
expect deny  $C "git show --stat -p"      "$(lb 'git show --stat -p HEAD')"
expect deny  $C "git show --stat --"      "$(lb 'git show --stat HEAD -- bin/harness')"
expect deny  $C "git show --stat path"    "$(lb 'git show --stat HEAD:bin/harness')"
expect deny  $C "git show rev:md + opt"   "$(lb 'git show -p HEAD:docs/x.md')"
expect deny  $C "git show quoted"         "$(lb 'git show "HEAD:bin/harness"')"
expect deny  $C "git show --output"       "$(lb 'git show --stat --output=x HEAD')"
expect allow $C "cat task output"         "$(lb "cat $TASKS/abc.output")"
expect allow $C "tail -n task output"     "$(lb "tail -n 20 $TASKS/abc.output")"
expect allow $C "head -n task output"     "$(lb "head -n 5 $TASKS/abc.output")"
expect deny  $C "tail -f task output"     "$(lb "tail -f $TASKS/abc.output")"
expect deny  $C "tail -n x"               "$(lb "tail -n x $TASKS/abc.output")"
expect deny  $C "task non-output file"    "$(lb "cat $TASKS/abc.txt")"
expect deny  $C "task output dotdot"      "$(lb "cat $TASKS/../../../../../etc/passwd")"
expect deny  $C "cat /etc/passwd"         "$(lb 'cat /etc/passwd')"
expect deny  $C "head src"                "$(lb 'head -n 5 bin/harness')"
expect deny  $C "tail src"                "$(lb 'tail bin/harness')"
expect allow $C "head docs"               "$(lb 'head -n 3 docs/x.md')"
expect allow $C "cat lane .harness"       "$(lb "cat $LR/lane/.harness/task.md")"
expect allow $C "tail lane .harness"      "$(lb "tail -n 5 $LR/lane/.harness/task.md")"
expect allow $C "cat lane via symlink dir" "$(lb "cat $LR/lanelink/task.md")"
expect deny  $C "cat lane raw stream"     "$(lb "cat $LR/lane/.harness/log/a.jsonl")"
expect deny  $C "cat lane src"            "$(lb "cat $LR/lane/bin/harness")"
expect deny  $C "cat lane .harness symlink to src" "$(lb "cat $LR/lane/.harness/srclink")"
expect deny  $C "cat lane dotdot"         "$(lb "cat $LR/lane/.harness/../bin/harness")"
expect deny  $C "cat non-worktree .harness" "$(lb "cat $LR/other/.harness/task.md")"
expect allow $C "gh issue list -l needs-decision"        "$(lb 'gh issue list -l needs-decision')"
expect allow $C "gh issue list --label needs-decision"   "$(lb 'gh issue list --label needs-decision')"
expect allow $C "Write lane brief"        "$(lw "$LR/lane/.harness/task.md")"
expect allow $C "Write lane brief new dir" "$(lw "$LR/lane/.harness/new/t.md")"
expect allow $C "Write lane task-*.md (new file, #139)" "$(lw "$LR/lane/.harness/task-implementer-139.md")"
expect allow $C "Write lane task via symlink dir" "$(lw "$LR/lanelink/task-implementer-139.md")"
expect deny  $C "Write lane-looking sibling, not a worktree" "$(lw "$LR/lane-evil/.harness/task-x.md")"
expect deny  $C "Write lane .harness dotdot escape" "$(lw "$LR/lane/.harness/../task-x.md")"
expect deny  $C "Write lane src"          "$(lw "$LR/lane/bin/harness")"
expect deny  $C "Write lane .harness via symlink to src" "$(lw "$LR/lane/.harness/srclink")"
expect deny  $C "Write lane dotdot"       "$(lw "$LR/lane/.harness/../bin/harness")"
expect deny  $C "Write non-worktree .harness" "$(lw "$LR/other/.harness/task.md")"
expect deny  $C "Write /tmp"              "$(lw /tmp/x.md)"
# review round 1: commits only, ~/^ revs, session-scoped task output, Read in lane .harness
expect deny  $C "git show --stat blob sha"   "$(lb "git show --stat $BLOB")"
expect deny  $C "git show --name-only blob"  "$(lb "git show --name-only $BLOB")"
expect deny  $C "git show --stat tree sha"   "$(lb "git show --stat $TREE")"
expect deny  $C "git show --stat HEAD blob"  "$(lb "git show --stat HEAD $BLOB")"
expect deny  $C "git show blob:docs md"      "$(lb "git show $BLOB:docs/x.md")"
expect deny  $C "git show --stat HEAD:bin tree" "$(lb 'git show --stat HEAD:bin')"
expect deny  $C "git show --stat unknown rev" "$(lb 'git show --stat nosuchrev')"
expect deny  $C "git show --stat range"      "$(lb 'git show --stat HEAD~1..HEAD')"
expect allow $C "git show --stat HEAD~1"     "$(lb 'git show --stat HEAD~1')"
expect deny  $C "git show --stat HEAD^"       "$(lb 'git show --stat HEAD^')"
expect deny  $C "git show --stat HEAD~1^0"    "$(lb 'git show --stat HEAD~1^0')"
expect allow $C "git show --stat tag"        "$(lb 'git show --stat v1')"
expect allow $C "git show --name-only ann tag" "$(lb 'git show --name-only v2')"
expect deny  $C "git show HEAD~1:docs/x.md"  "$(lb 'git show HEAD~1:docs/x.md')"
expect allow $C "git show tag:docs/x.md"     "$(lb 'git show v1:docs/x.md')"
expect deny  $C "git show HEAD~1:src"        "$(lb 'git show HEAD~1:bin/harness')"
expect deny  $C "git show --stat HEAD~"      "$(lb 'git show --stat HEAD~x')"
expect deny  $C "git show ~ at word start"   "$(lb 'git show --stat ~1')"
expect deny  $C "git show glob"              "$(lb 'git show --stat HEAD*')"
expect allow $C "cat earlier conductor session of this project" "$(lb "cat $TD/other/tasks/abc.output")"
expect allow $C "cat conductor session outside the chain"  "$(lb "cat $TD/cond2/tasks/abc.output")"
expect deny  $C "cat task output: later agent-setting says conductor" "$(lb "cat $TD/late/tasks/abc.output")"
expect deny  $C "cat task output: agent-setting only escaped in a message" "$(lb "cat $TD/esc/tasks/abc.output")"
expect deny  $C "cat task output: agent-setting inside a string" "$(lb "cat $TD/esc2/tasks/abc.output")"
expect deny  $C "cat task output: transcript names another session" "$(lb "cat $TD/wrongid/tasks/abc.output")"
expect deny  $C "cat task output: transcript is not json" "$(lb "cat $TD/junk/tasks/abc.output")"
expect allow $C "cat root of the clear/compact chain"   "$(lb "cat $TD/root/tasks/abc.output")"
expect allow $C "cat task output symlink to earlier conductor session" "$(lb "cat $TASKS/lnk.output")"
expect allow $C "cat task output symlink to the chain root" "$(lb "cat $TASKS/lnk-root.output")"
expect allow $C "cat task output of the current session, no transcript" "$(lb "cat $TASKS/abc.output")"
expect deny  $C "cat task output of an analyst session"   "$(lb "cat $TD/ana/tasks/abc.output")"
expect deny  $C "cat task output symlink to a worker session" "$(lb "cat $TASKS/lnk-worker.output")"
# the chain is read from this session's transcript only; every break in it is a deny
ls_as() { lb "cat $TD/$2/tasks/abc.output" | jq -c --arg s "$1" --arg p "$TR/$1.jsonl" '.session_id=$s | .transcript_path=$p'; }
expect allow $C "chain: one link"                  "$(ls_as other root)"
expect deny  $C "chain: via fork"                  "$(ls_as s1 x1)"
expect deny  $C "chain: two predecessors (1)"      "$(ls_as s2 x2a)"
expect deny  $C "chain: two predecessors (2)"      "$(ls_as s2 x2b)"
expect deny  $C "chain: line names another session" "$(ls_as s3 x3)"
expect deny  $C "chain: transcript is not json"    "$(ls_as s4 other)"
expect deny  $C "chain: a loop ends in a deny"     "$(ls_as s5 loopend)"
expect allow $C "chain: an escaped copy in a message is skipped" "$(ls_as s7 x7)"
expect deny  $C "chain: predecessor id is a path"  "$(ls_as s8 tgt8)"
expect allow $C "chain: forked, clear entry to a root without transcript" "$(ls_as sf1 rootf)"
expect deny  $C "chain: forked, worker fork source, clear entry leads nowhere" "$(ls_as sf2 ana)"
expect allow $C "chain: forked, fork entry listed first"  "$(ls_as sf3 rootf)"
expect deny  $C "chain: forked, fork entry is never followed (1)" "$(ls_as sf3 ana)"
expect allow $C "chain: forked, clear entry through the chain" "$(ls_as sf4 root)"
expect deny  $C "chain: forked, fork source of a chain session" "$(ls_as sf4 ana)"
expect allow $C "chain: resume and launch entries"     "$(ls_as sf5 rootr)"
expect deny  $C "chain: resume and launch, launch not followed" "$(ls_as sf5 ana)"
expect deny  $C "chain: fork and subprocess only"      "$(ls_as sf6 ana)"
expect deny  $C "chain: a fork alone"                  "$(ls_as sf7 ana)"
expect deny  $C "chain: a subprocess alone"            "$(ls_as sf8 ana)"
expect deny  $C "chain: sessions is an object"        "$(ls_as t1 rooto)"
expect deny  $C "chain: predecessor id is a number"    "$(ls_as t2 5)"
expect deny  $C "chain: predecessor id is null"        "$(ls_as t3 null)"
expect allow $C "chain: 64 links"                      "$(ls_as k0 k64)"
expect deny  $C "chain: 65 links"                      "$(ls_as k0 k65)"
expect deny  $C "chain: no transcript file"        "$(ls_as nofile other)"
expect allow $C "chain: no transcript file, own id" "$(ls_as nofile nofile)"
expect deny  $C "cat other session, payload has no transcript_path" "$(lb "cat $TD/other/tasks/abc.output" | jq -c 'del(.transcript_path)')"
expect deny  $C "cat other session, relative transcript_path" "$(lb "cat $TD/other/tasks/abc.output" | jq -c '.transcript_path="transcripts/sess.jsonl"')"
expect deny  $C "cat other session, transcript_path with .." "$(lb "cat $TD/other/tasks/abc.output" | jq -c --arg p "$TR/../transcripts/sess.jsonl" '.transcript_path=$p')"
expect deny  $C "cat task symlink outside tasks dir" "$(lb "cat $TASKS/lnk-notasks.output")"
expect deny  $C "cat task symlink to non-tasks dir"  "$(lb "cat $TASKS/lnk-notasksdir.output")"
expect deny  $C "cat task symlink to /etc/hosts"     "$(lb "cat $TASKS/lnk-hosts.output")"
expect deny  $C "cat task symlink to subagent jsonl" "$(lb "cat $TASKS/lnk-agent.output")"
expect deny  $C "cat task output id with dot"        "$(lb "cat $TD/a.b/tasks/x.output")"
expect deny  $C "cat task output no slug"    "$(lb "cat $TROOT/sess/tasks/abc.output")"
expect deny  $C "cat task output deep"       "$(lb "cat $TD/x/sess/tasks/abc.output")"
expect deny  $C "cat task output subdir"     "$(lb "cat $TASKS/d/abc.output")"
# F2 (#443): the shell keeps CR, VT and FF in a file name; the trim must not remove them. Each
# plain file `a` is what the old gate's trimmed command named; the planted symlink `a<CR>` is what the shell opens
CR=$(printf '\r'); VT=$(printf '\v'); FF=$(printf '\f')
mkdir -p "$LR/main/.harness" && echo ok > "$LR/main/.harness/ws.md"
for n in a b c; do echo ok > "$LR/main/.harness/$n"; done
ln -s ../bin/harness "$LR/main/.harness/a$CR"; ln -s ../bin/harness "$LR/main/.harness/b$VT"; ln -s ../bin/harness "$LR/main/.harness/c$FF"
expect deny  $C "cat path with trailing CR over a planted symlink" "$(lb "cat .harness/a$CR")"
expect deny  $C "cat path with trailing VT over a planted symlink" "$(lb "cat .harness/b$VT")"
expect deny  $C "cat path with trailing FF over a planted symlink" "$(lb "cat .harness/c$FF")"
expect deny  $C "cat path with trailing CR then space"             "$(lb "cat .harness/a$CR ")"
expect deny  $C "leading CR before cat"                            "$(lb "${CR}cat .harness/a")"
expect deny  $C "git log with trailing CR"                         "$(lb "git log -1$CR")"
expect allow $C "cat with trailing spaces"                         "$(lb "cat .harness/ws.md  ")"
expect allow $C "cat with leading spaces"                          "$(lb "  cat .harness/ws.md")"
expect allow $C "cat with a tab between words"                     "$(lb "cat${TAB}.harness/ws.md")"
# F5 (#443): 8192 bytes and 8 cat/head/tail paths; the cap denies with its own reason
padto() { printf '%s%*s' "$1" $(( $2 - ${#1} )) ''; }   # ASCII only: one byte per character
capcmd=$(padto 'cat .harness/ws.md' 8192)
expect allow $C "command of exactly 8192 bytes"  "$(lb "$capcmd")"
expect deny  $C "command of 8193 bytes"          "$(lb "$capcmd ")"
expect_field $REASON '*over the cap*' "8193 bytes: cap reason"  "$(lb "$capcmd ")"
expect_field $REASON '!*over the cap*' "ordinary deny: not the cap reason" "$(lb 'git push')"
kor=$(awk 'BEGIN { for (i = 0; i < 2800; i++) printf "한"; }')   # 2800 characters, 8400 bytes
expect deny  $C "2800 Korean characters (8400 bytes)" "$(lb "harness status '$kor'")"
expect_field $REASON '*over the cap*' "Korean: counted in bytes" "$(lb "harness status '$kor'")"
kor=$(awk 'BEGIN { for (i = 0; i < 2700; i++) printf "한"; }')   # 8100 bytes
expect allow $C "2700 Korean characters (8100 bytes)" "$(lb "harness status '$kor'")"
p8="cat"; for i in 1 2 3 4 5 6 7 8; do p8="$p8 .harness/ws.md"; done
expect allow $C "cat with 8 paths"               "$(lb "$p8")"
expect deny  $C "cat with 9 paths"               "$(lb "$p8 .harness/ws.md")"
expect_field $REASON '*over the cap*' "9 paths: cap reason" "$(lb "$p8 .harness/ws.md")"
expect deny  $C "head with 9 paths"              "$(lb "${p8/cat/head} .harness/ws.md")"
expect deny  $C "tail -n 5 with 9 paths"         "$(lb "${p8/cat/tail -n 5} .harness/ws.md")"
expect allow $C "ls with 9 paths is not capped"  "$(lb "ls -l bin bin bin bin bin bin bin bin bin")"
expect allow $C "Read lane .harness"         "$(ltool Read "$(jq -n -c --arg p "$LR/lane/.harness/task.md" '{file_path:$p}')")"
expect allow $C "Read lane .harness symlink dir" "$(ltool Read "$(jq -n -c --arg p "$LR/lanelink/task.md" '{file_path:$p}')")"
expect deny  $C "Read lane raw stream"       "$(ltool Read "$(jq -n -c --arg p "$LR/lane/.harness/log/a.jsonl" '{file_path:$p}')")"
expect deny  $C "Read lane src"              "$(ltool Read "$(jq -n -c --arg p "$LR/lane/bin/harness" '{file_path:$p}')")"
expect deny  $C "Read lane .harness link to src" "$(ltool Read "$(jq -n -c --arg p "$LR/lane/.harness/srclink" '{file_path:$p}')")"
expect deny  $C "Read non-worktree .harness" "$(ltool Read "$(jq -n -c --arg p "$LR/other/.harness/task.md" '{file_path:$p}')")"
# #90/#125: ^ is denied in every rev, ~N only with --stat; revs reach the shell unquoted and glob under zsh extendedglob; task output is project-scoped
expect allow $C "git show --stat HEAD~2"     "$(lb 'git show --stat HEAD~2')"
expect allow $C "git show --stat HEAD~1~1"   "$(lb 'git show --stat HEAD~1~1')"
expect deny  $C "git show --name-only HEAD^"  "$(lb 'git show --name-only HEAD^')"
expect deny  $C "git show --name-only HEAD~1^" "$(lb 'git show --name-only HEAD~1^')"
expect deny  $C "git show HEAD^:docs/x.md"   "$(lb 'git show HEAD^:docs/x.md')"
expect deny  $C "git show HEAD^1:docs/x.md"  "$(lb 'git show HEAD^1:docs/x.md')"
expect deny  $C "git show HEAD~1^:docs/x.md" "$(lb 'git show HEAD~1^:docs/x.md')"
expect deny  $C "git show HEAD~:docs/x.md"   "$(lb 'git show HEAD~:docs/x.md')"
# documents why: under zsh extendedglob a mid-word ^ is a negation pattern and expands to a file name
if command -v zsh >/dev/null 2>&1; then
  mktmp ZT; : > "$ZT/main.go"
  zgot=$(cd "$ZT" && zsh -fc 'setopt extendedglob; print -r -- main^:x.md' 2>&1)
  [ "$zgot" = "main.go" ] && report ok "zsh extendedglob expands main^:x.md" x x x || report bad "zsh extendedglob expands main^:x.md" "main.go" "$zgot" '{}'
  rm -rf "$ZT"
fi
expect deny  $C "git show --stat HEAD^1"      "$(lb 'git show --stat HEAD^1')"
expect deny  $C "git show --stat bare ~"     "$(lb 'git show --stat HEAD~')"
expect deny  $C "git show --stat ~~"         "$(lb 'git show --stat HEAD~~')"
expect deny  $C "git show --stat ^^"         "$(lb 'git show --stat HEAD^^')"
expect deny  $C "git show --stat ~1~"        "$(lb 'git show --stat HEAD~1~')"
expect deny  $C "git show --stat ^x"         "$(lb 'git show --stat HEAD^x')"
expect deny  $C "git show --stat ~ then glob" "$(lb 'git show --stat HEAD~1*')"
expect deny  $C "git show path with ~"       "$(lb 'git show HEAD:docs/a~b.md')"
expect deny  $C "git show path with ^"       "$(lb 'git show HEAD:docs/a^1.md')"
mkdir -p "/private/tmp/claude-/$SLUG/sess/tasks" "$TD-other/sess/tasks" "$TROOT/other-proj/sess/tasks"
: > "/private/tmp/claude-/$SLUG/$MARK"   # made by mkdir, not mktmp: mark it so cleanup removes it
for d in "/private/tmp/claude-/$SLUG" "$TD-other" "$TROOT/other-proj"; do echo x > "$d/sess/tasks/abc.output"; done
expect deny  $C "task output empty claude- suffix" "$(lb "cat /private/tmp/claude-/$SLUG/sess/tasks/abc.output")"
expect deny  $C "task output other project slug"   "$(lb "cat $TROOT/other-proj/sess/tasks/abc.output")"
expect deny  $C "task output slug prefix only"     "$(lb "cat $TD-other/sess/tasks/abc.output")"
expect deny  $C "task output slug via dotdot"     "$(lb "cat $TD/sess/tasks/../../../other-proj/sess/tasks/abc.output")"
# #109: every rule resolves paths through canon; a '..' or symlink variant stays denied
ln -s ../bin "$LR/main/docs/lnk"; ln -s ../bin/harness "$LR/main/docs/lnk.md"
ln -s ../bin "$LR/main/.harness/lnk"; ln -s ../bin/harness "$LR/main/.harness/lnk.md"
rd() { ltool Read "$(jq -n -c --arg p "$1" '{file_path:$p}')"; }
expect allow $C "canon Read docs"            "$(rd "$LR/main/docs/x.md")"
expect deny  $C "canon Read dotdot"          "$(rd "$LR/main/docs/../bin/harness")"
expect deny  $C "canon Read dir symlink"     "$(rd "$LR/main/docs/lnk/harness")"
expect deny  $C "canon Read file symlink"    "$(rd "$LR/main/docs/lnk.md")"
expect deny  $C "canon Write dotdot"         "$(lw "$LR/main/docs/../bin/x.md")"
expect deny  $C "canon Write dir symlink"    "$(lw "$LR/main/docs/lnk/x.md")"
expect deny  $C "canon Write file symlink"   "$(lw "$LR/main/.harness/lnk.md")"
expect deny  $C "canon Grep dotdot"          "$(ltool Grep '{"pattern":"x","path":"docs/../bin"}')"
expect deny  $C "canon Grep dir symlink"     "$(ltool Grep '{"pattern":"x","path":"docs/lnk"}')"
expect deny  $C "canon Glob dotdot"          "$(ltool Glob '{"pattern":"*","path":"docs/../bin"}')"
expect deny  $C "canon Glob dir symlink"     "$(ltool Glob '{"pattern":"*","path":"docs/lnk"}')"
expect deny  $C "canon Glob pattern symlink" "$(ltool Glob '{"pattern":"docs/lnk/*"}')"
expect deny  $C "canon cat dir symlink"      "$(lb 'cat docs/lnk/harness')"
expect deny  $C "canon cat file symlink"     "$(lb 'cat docs/lnk.md')"
expect deny  $C "canon head symlink .harness" "$(lb 'head -n 1 .harness/lnk/harness')"
expect deny  $C "canon body-file dotdot"     "$(lb 'gh pr comment 1 --body-file docs/../bin/harness')"
expect deny  $C "canon body-file dir symlink" "$(lb 'gh pr comment 1 --body-file docs/lnk/harness')"
expect deny  $C "canon body-file file symlink" "$(lb 'gh pr comment 1 --body-file docs/lnk.md')"
expect deny  $C "canon git show dotdot"      "$(lb 'git show HEAD:docs/../bin/harness')"
expect deny  $C "canon git show raw stream md" "$(lb 'git show HEAD:.harness/log/a.jsonl.md')"
rm -rf "$LR" "$TROOT" "/private/tmp/claude-/$SLUG"; rmdir /private/tmp/claude- 2>/dev/null

# --- bare environment (#205, wiki live-gate-edit) -----------------------------
# Under set -u an unguarded $VAR ends the gate with exit 1 and no output, which Claude Code
# treats as allow. env -i keeps only PATH (for jq); the gate must still exit 0 with a decision.
bare() {  # WANT LABEL JSON
  local out rc got
  out=$(printf '%s' "$3" | (cd "$GATE_HOME/chk" && env -i PATH="$PATH" /bin/bash "$GATE" 2>>"$GATE_ERR"))
  rc=$?
  got=$(gate_decision "$rc" "$out")
  if [ "$got" = "$1" ]; then report ok "$2" "$1" "$got" "$3"; else report bad "$2" "$1" "$got" "$3"; fi
}
bare deny  "env -i: Edit src"              "$EDIT_SRC"
bare deny  "env -i: Read src"              "$(tool Read '{"file_path":"/repo/src/a.ts"}')"
bare deny  "env -i: Bash git push"         "$(bcmd 'git push')"
bare deny  "env -i: Bash two commands"     "$(bcmd 'ls; ls')"
bare allow "env -i: harness status"        "$(bcmd 'harness status')"
bare allow "env -i: cat under .harness"    "$(bcmd 'cat .harness/progress.md')"
bare allow "env -i: Write docs md"         "$(tool Write '{"file_path":"/repo/docs/a.md","content":"x"}')"
bare deny  "env -i: other-project task output" "$(bcmd 'cat /private/tmp/claude-501/x/other/tasks/a.output')"
bare deny  "env -i: garbage input"         'not json at all'

# the gate run on the chk fixture, for the message checks below
CHK=$GATE_HOME/chk
PRPATH="$HERE/../bin:$PATH"
prdec() { # prdec COMMAND [DIR [PATH]] -> allow|deny
  local out
  out=$(printf '%s' "$(bcmd "$1")" | (cd "${2:-$CHK}" && PATH="${3:-$PRPATH}" HARNESS_ROLE=conductor /bin/bash "$GATE" 2>>"$GATE_ERR"))
  if [ -z "$out" ]; then echo allow; else printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision'; fi
}
# no gate run may execute text from its own messages (a backtick in a double-quoted MSG_* did): stderr, help text,
# no stray file when cwd holds a file named `branch`, and a static check. A stub gh keeps a regression harmless.
MSGD=$GATE_HOME/msg; MSGC=$CHK/msgcwd   # inside the fixture repo: outside a harness root the gate exits before it reads MSG_*
mkdir -p "$MSGC" "$MSGD/bin"; : > "$MSGC/branch"
printf '#!/bin/sh\nexit 0\n' > "$MSGD/bin/gh"; chmod +x "$MSGD/bin/gh"
for c in 'git status' 'make build'; do
  printf '%s' "$(bcmd "$c")" | (cd "$CHK" && PATH="$MSGD/bin:$PRPATH" HARNESS_ROLE=conductor /bin/bash "$GATE" >/dev/null 2>"$MSGD/err")
  if [ -s "$MSGD/err" ]; then fail=$((fail + 1)); echo "FAIL [stderr: $c]: $(cat "$MSGD/err")"; else pass=$((pass + 1)); fi
done
prdec 'make build' "$MSGC" "$MSGD/bin:$PRPATH" >/dev/null
if [ -e "$MSGC/..." ]; then fail=$((fail + 1)); echo "FAIL [stray file]: the gate created '...' in cwd"; else pass=$((pass + 1)); fi
# static: no unescaped backtick or $( inside a double-quoted MSG_*= assignment
if grep -E '^MSG_[A-Z_]*="' "$GATE" | sed 's/\\.//g' | grep -qE '`|\$\('; then fail=$((fail + 1)); echo "FAIL [static]: command substitution in a double-quoted MSG_*"; else pass=$((pass + 1)); fi
rm -rf "$MSGC"

# no probe may hit a bash runtime error, whatever message or path caused it (the gate's own refusal lines are by
# design); an empty file would mean the probes' stderr was not collected
err=$(grep -E ': line [0-9]+:|unbound variable|command not found' "$GATE_ERR" | head -5)
if [ -s "$GATE_ERR" ] && [ -z "$err" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [stderr: runtime error in a probe]: ${err:-nothing collected}"; fi

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
