#!/bin/bash
# Tests for claude/hooks/conductor-gate.sh. Run: /bin/bash tests/gate.test.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GATE="${GATE_UNDER_TEST:-$HERE/../claude/hooks/conductor-gate.sh}"
CWD=/repo
# chk is a harness checkout (has .harness/asks), plain is not. The payloads say
# cwd=/repo (absent), so the gate falls back to $PWD = chk.
GATE_HOME=$(cd "$(mktemp -d)" && pwd -P)
mkdir -p "$GATE_HOME/chk/.harness/asks" "$GATE_HOME/plain"
# every temp dir (and the temp repos with their worktrees inside) goes away even when a case aborts (#92)
trap 'rm -rf "$GATE_HOME" "${LR:-}" "${SL:-}" "${SLOUT:-}" "${ML:-}" "${CH:-}" "${JQBIN:-}" /private/tmp/claude-test70; [ -n "${SLUG:-}" ] && rm -rf "/private/tmp/claude-/$SLUG"; rmdir /private/tmp/claude- 2>/dev/null' EXIT
pass=0
fail=0

# run_gate ROLE JSON -> prints the gate's stdout; returns the gate's exit code
run_gate() {
  printf '%s' "$2" | (cd "$GATE_HOME/chk" && PATH="$HERE/../bin:$PATH" HARNESS_ROLE="$1" /bin/bash "$GATE" 2>/dev/null)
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

# pr_fixture: chk becomes a git repo whose HEAD tree has a verify pass record (what `gh pr create` needs, #324 stage 3).
# One helper for every pr create case: the record comes from the real `harness-verify run all`, not a copy of its format.
pr_fixture() {
  ( cd "$GATE_HOME/chk" && git init -q && git config user.email t@t && git config user.name t \
      && git checkout -q -b feat-fixture \
      && mkdir -p .claude && echo '{"lint":"true","test":"true"}' > .claude/harness.json \
      && git add .claude && git -c core.hooksPath=/dev/null commit -q -m base && git branch main \
      && PATH="$HERE/../bin:$PATH" harness-verify run all >/dev/null 2>&1 )
}
pr_fixture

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


# --- hardening: jq missing fails closed (spec 5) ----------------------------
JQBIN=$(mktemp -d)
for b in cat awk sed tr grep; do ln -s "$(command -v $b)" "$JQBIN/$b"; done
nojq() { printf '%s' "$2" | (cd "${3:-$GATE_HOME/chk}" && PATH="$JQBIN" HARNESS_ROLE="$1" /bin/bash "$GATE" 2>/dev/null); }
got=$(nojq conductor "$(bcmd 'ls')")
if [ "$got" = '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Conductor gate requires jq. Install jq, or run a worker session."}}' ]
then report ok "no jq: conductor denied" deny deny x; else report bad "no jq: conductor denied" deny "$got" "$(bcmd 'ls')"; fi
got=$(nojq worker "$(bcmd 'rm -rf x')")
if [ -n "$got" ]; then report ok "no jq: worker env denied (agent unknown)" deny deny x; else report bad "no jq: worker env denied (agent unknown)" deny "$got" "$(bcmd 'rm -rf x')"; fi
rm -rf "$JQBIN"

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
SL=$(mktemp -d); SLOUT=$(mktemp -d)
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
  out=$(printf '%s' "$3" | (cd "$1" && env $2 /bin/bash "$GATE" 2>/dev/null))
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
ML=$(mktemp -d); mkdir -p "$ML/claude/hooks"; cp "$GATE" "$ML/claude/hooks/conductor-gate.sh"
ml() {  # WANT JSON LABEL
  local out got
  out=$(printf '%s' "$2" | (cd "$GATE_HOME/chk" && /bin/bash "$ML/claude/hooks/conductor-gate.sh" 2>/dev/null))
  case $out in *"lib/harness-root.sh missing; rerun ./install.sh"*) got=deny ;; '') got=allow ;; *) got="other: $out" ;; esac
  if [ "$got" = "$1" ]; then report ok "$3" "$1" "$got" x; else report bad "$3" "$1" "$got" x; fi
}
ml deny  "$(jq -n -c '{tool_name:"Edit",agent_type:"conductor",tool_input:{file_path:"src/a.ts"}}')" "lib missing, conductor: deny with message"
ml allow "$(jq -n -c '{tool_name:"Edit",agent_type:"analyst",tool_input:{file_path:"src/a.ts"}}')"  "lib missing, analyst: allow"
ml allow "$EDIT_SRC" "lib missing, no agent_type: allow"
rm -rf "$ML"
# 13c: run as `bash name` from inside its own dir (no slash in $0): the lib is still found
CH=$(mktemp -d); mkdir -p "$CH/claude/hooks" "$CH/lib"; cp "$GATE" "$CH/claude/hooks/"; cp "$HERE/../lib/harness-root.sh" "$CH/lib/"
out=$(printf '%s' "$(jq -n -c '{tool_name:"Edit",agent_type:"conductor",tool_input:{file_path:"src/a.ts"}}')" | (cd "$CH/claude/hooks" && /bin/bash conductor-gate.sh 2>/dev/null))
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
LR=$(cd "$(mktemp -d)" && pwd -P)
mkdir -p "$LR/main/.harness/asks" "$LR/other/.harness"
(cd "$LR/main" && git init -q . && mkdir -p bin docs && echo src > bin/harness && echo doc > docs/x.md &&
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
TD=/private/tmp/claude-test70/$SLUG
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
ltool() { jq -n -c --arg t "$1" --argjson i "$2" --arg c "$LR/main" '{tool_name:$t, tool_input:$i, cwd:$c, session_id:"sess"}'; }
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
expect allow $C "cat another session of this project" "$(lb "cat $TD/other/tasks/abc.output")"
expect allow $C "cat task output symlink to other session" "$(lb "cat $TASKS/lnk.output")"
expect deny  $C "cat task symlink outside tasks dir" "$(lb "cat $TASKS/lnk-notasks.output")"
expect deny  $C "cat task symlink to non-tasks dir"  "$(lb "cat $TASKS/lnk-notasksdir.output")"
expect deny  $C "cat task symlink to /etc/hosts"     "$(lb "cat $TASKS/lnk-hosts.output")"
expect deny  $C "cat task symlink to subagent jsonl" "$(lb "cat $TASKS/lnk-agent.output")"
expect deny  $C "cat task output id with dot"        "$(lb "cat $TD/a.b/tasks/x.output")"
expect deny  $C "cat task output no slug"    "$(lb "cat /private/tmp/claude-test70/sess/tasks/abc.output")"
expect deny  $C "cat task output deep"       "$(lb "cat $TD/x/sess/tasks/abc.output")"
expect deny  $C "cat task output subdir"     "$(lb "cat $TASKS/d/abc.output")"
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
  ZT=$(mktemp -d); : > "$ZT/main.go"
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
mkdir -p "/private/tmp/claude-/$SLUG/sess/tasks" "$TD-other/sess/tasks" /private/tmp/claude-test70/other-proj/sess/tasks
for d in "/private/tmp/claude-/$SLUG" "$TD-other" /private/tmp/claude-test70/other-proj; do echo x > "$d/sess/tasks/abc.output"; done
expect deny  $C "task output empty claude- suffix" "$(lb "cat /private/tmp/claude-/$SLUG/sess/tasks/abc.output")"
expect deny  $C "task output other project slug"   "$(lb 'cat /private/tmp/claude-test70/other-proj/sess/tasks/abc.output')"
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
rm -rf "$LR" /private/tmp/claude-test70 "/private/tmp/claude-/$SLUG"; rmdir /private/tmp/claude- 2>/dev/null

# --- bare environment (#205, wiki live-gate-edit) -----------------------------
# Under set -u an unguarded $VAR ends the gate with exit 1 and no output, which Claude Code
# treats as allow. env -i keeps only PATH (for jq); the gate must still exit 0 with a decision.
bare() {  # WANT LABEL JSON
  local out rc got
  out=$(printf '%s' "$3" | (cd "$GATE_HOME/chk" && env -i PATH="$PATH" /bin/bash "$GATE" 2>/dev/null))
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

# --- gh pr create: PR-time pass record and review verdict (#324 stage 3) --------------
# Accepted shape: `gh pr create --head <branch> ...`, the two words right after `create`; the head is never read
# anywhere else. cwd is always on the recorded branch REC, so a parser that falls back to cwd HEAD or picks a
# later word would ALLOW: each deny case below has the one rule under test as its only reason to deny.
CHK=$GATE_HOME/chk
PRPATH="$HERE/../bin:$PATH"
git_chk() { git -C "$CHK" "$@"; }
REC=feat-fixture; UNREC=unrec-work
C0=$(git_chk rev-parse HEAD); T0=$(git_chk rev-parse 'HEAD^{tree}')
VF="$CHK/.git/harness/review.verdicts"
prdec() { # prdec COMMAND [DIR [PATH]] -> allow|deny
  local out
  out=$(printf '%s' "$(bcmd "$1")" | (cd "${2:-$CHK}" && PATH="${3:-$PRPATH}" HARNESS_ROLE=conductor /bin/bash "$GATE" 2>/dev/null))
  if [ -z "$out" ]; then echo allow; else printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision'; fi
}
prreason() { printf '%s' "$(bcmd "$1")" | (cd "${2:-$CHK}" && PATH="${3:-$PRPATH}" HARNESS_ROLE=conductor /bin/bash "$GATE" 2>/dev/null) | jq -r '.hookSpecificOutput.permissionDecisionReason // empty'; }
prexp() { local got; got=$(prdec "$2" "${3:-}" "${4:-}"); if [ "$got" = "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL [$5]: expected $1, got $got -- $2"; fi; }
prreason_has() { local r; r=$(prreason "$2" "${3:-}" "${4:-}"); case "$r" in *"$1"*) pass=$((pass + 1)) ;; *) fail=$((fail + 1)); echo "FAIL [$5]: reason lacks '$1': $r" ;; esac; }
TAIL='--title x --body-file .harness/pr.md'
PRC="gh pr create --head $REC $TAIL"
PRU="gh pr create --head $UNREC $TAIL"

git_chk checkout -q -b "$UNREC"; echo more > "$CHK/more.txt"; git_chk add more.txt; git_chk -c core.hooksPath=/dev/null commit -q -m unrec
git_chk checkout -q "$REC"
mkdir -p "$CHK/.git/harness"

# the accepted shape
prexp allow "$PRC" "" "" "pr create: head with a record"
prexp allow "gh pr create --head $REC --base main --title 'a -H b (#1): c' --body-file .harness/pr.md" "" "" "pr create: -H inside a quoted title is one word"
prexp allow "gh pr create --head $REC --title x --body-file .harness/pr.md --draft" "" "" "pr create: other flags after the head"
# no record
prexp deny "$PRU" "" "" "pr create: head tree has no record"
prreason_has 'no recorded verify pass' "$PRU" "" "" "reason: no record"
prreason_has 'harness-verify run' "$PRU" "" "" "reason: names harness-verify run"
prreason_has 'own terminal' "$PRU" "" "" "reason: user terminal"
# the head is named only as `--head <branch>` right after create, once
for c in "gh pr create $TAIL" "gh pr create --base main --head $REC $TAIL" "gh pr create --head=$REC $TAIL" "gh pr create -H $REC $TAIL"          "gh pr create -H$REC $TAIL" "gh pr create -dH $REC $TAIL" "gh pr create --title x --head $REC --body-file .harness/pr.md"          "gh pr create --head" "gh pr create --head $REC -H $UNREC $TAIL" "gh pr create --head $REC $TAIL --head $UNREC"          "gh pr create --head $REC --attach -H$UNREC $TAIL" "gh pr create --head $REC -dH $UNREC $TAIL" "gh pr create --head $REC -dH$UNREC $TAIL"          "gh pr create --head $REC --head=$UNREC $TAIL" "gh pr create --head $REC -H$UNREC $TAIL" "gh pr create --head --head $REC $TAIL"; do
  prexp deny "$c" "" "" "head shape: $c"
done
prreason_has '--head <branch>' "gh pr create $TAIL" "" "" "reason: names the accepted shape (no head)"
prreason_has 'right after' "gh pr create --head=$REC $TAIL" "" "" "reason: right after create"
prreason_has 'once' "gh pr create --head $REC --head $UNREC $TAIL" "" "" "reason: head named once"
# repo overrides: gh would open the PR in another repo than the tree checked here (head is recorded, so only the override denies)
for c in "gh -R other/repo pr create --head $REC $TAIL" "gh --repo o/r pr create --head $REC $TAIL" "gh --repo=o/r pr create --head $REC $TAIL" \
         "gh --hostname x pr create --head $REC $TAIL" "gh pr create --head $REC -R o/r $TAIL" "gh pr create --head $REC $TAIL --repo=o/r" \
         "gh pr create --head $REC -Ro/r $TAIL" "gh pr create --head $REC -dR o/r $TAIL" "gh pr create --head $REC --repo o/r $TAIL" \
         "gh pr create --head $REC --hostname x $TAIL" "gh pr create --head $REC --hostname=x $TAIL" "gh pr create --head $REC '-R' o/r $TAIL"; do
  prexp deny "$c" "" "" "repo override: $c"
done
prreason_has '-R/--repo/--hostname' "gh pr create --head $REC -R o/r $TAIL" "" "" "reason: names the repo overrides"
prexp allow "gh pr create --head $REC --title 'about -R and --repo=x' --body-file .harness/pr.md" "" "" "repo override: inside a quoted title"
prexp allow "gh -R o/r pr view 1" "" "" "repo override: pr view unchanged"
prexp allow "gh pr list -R o/r" "" "" "repo override: pr list unchanged"
# a plain ref name only: no leading -, no owner:, nothing but [A-Za-z0-9._/-]
git_chk update-ref refs/heads/-x "$C0"
prexp deny "gh pr create --head -x $TAIL" "" "" "branch: leading dash (refs/heads/-x exists and is recorded)"
prexp deny "gh pr create --head owner:$REC $TAIL" "" "" "branch: owner:branch"
prexp allow "gh pr create --head '$REC' $TAIL" "" "" "branch: quoted is the word gh sees (feat-fixture)"
prexp deny "gh pr create --head $REC '--head' $UNREC $TAIL" "" "" "later word: quoted --head"
prexp deny "gh pr create --head $REC \"-H\" $UNREC $TAIL" "" "" "later word: quoted -H"
prexp deny "gh pr create --head $REC --he'ad'=$UNREC $TAIL" "" "" "later word: --head= split by quotes"
prexp deny "gh pr create --head $REC \\-H$UNREC $TAIL" "" "" "later word: backslash before -H"
prexp deny "gh pr create --head $REC$REC $TAIL" "" "" "branch: unresolvable"
prexp deny "gh pr create --head '$UNREC~1' $TAIL" "" "" "branch: rev syntax (quoted unrec-work~1 would resolve to the recorded parent)"
prreason_has 'does not resolve' "gh pr create --head no-such $TAIL" "" "" "reason: unresolvable head"
# head resolution: origin/X first, then local X
git_chk update-ref refs/heads/rec-local "$C0"
prexp allow "gh pr create --head rec-local $TAIL" "" "" "head: local branch"
git_chk update-ref refs/remotes/origin/feat-r "$C0"; git_chk update-ref refs/heads/feat-r "$(git_chk rev-parse "$UNREC")"
prexp allow "gh pr create --head feat-r $TAIL" "" "" "head: origin/X (recorded) before local X (not)"
git_chk update-ref refs/remotes/origin/feat-u "$(git_chk rev-parse "$UNREC")"; git_chk update-ref refs/heads/feat-u "$C0"
prexp deny "gh pr create --head feat-u $TAIL" "" "" "head: origin/X (unrecorded) wins over local X (recorded)"
# review verdicts: the last one for the head's tree decides
printf '%s FAIL 100 a1\n' "$T0" > "$VF"
prexp deny "$PRC" "" "" "verdict: FAIL denies"
prreason_has 'review' "$PRC" "" "" "reason: names the review"
printf '%s PASS 200 a2\n' "$T0" >> "$VF"
prexp allow "$PRC" "" "" "verdict: later PASS on the same tree allows"
printf '%s FAIL 300 a3\n' "$T0" >> "$VF"
prexp deny "$PRC" "" "" "verdict: later FAIL denies again"
printf '%s PASS 400 a4\n' "$T0" >> "$VF"
printf '%s FAIL 500 a5\n' "0000000000000000000000000000000000000000" >> "$VF"
prexp allow "$PRC" "" "" "verdict: FAIL for another tree ignored"
rm -f "$VF"
prexp allow "$PRC" "" "" "verdict: none at all allows"
# config: test disabled / no lint-test key -> no record needed (the verdict check stays)
echo '{"test": false}' > "$CHK/.claude/harness.json"
prexp allow "$PRU" "" "" "config test:false: no record needed"
echo '{}' > "$CHK/.claude/harness.json"
prexp allow "$PRU" "" "" "unconfigured: no record needed"
printf '%s FAIL 100 a1\n' "$(git_chk rev-parse "$UNREC^{tree}")" > "$VF"
prexp deny "$PRU" "" "" "unconfigured: FAIL verdict still denies"
rm -f "$VF"
echo '{"lint":"true","test":"true"}' > "$CHK/.claude/harness.json"
# other gh commands never see the check
printf '%s FAIL 100 a1\n' "$T0" > "$VF"
for c in 'gh pr view 1' 'gh pr list' 'gh pr checks 1' 'gh pr comment 1 --body-file .harness/c.md' 'gh pr edit 1 --title x' 'gh pr merge 1 --squash' 'gh pr close 1' 'gh issue list' 'gh issue create --title x --body-file .harness/x.md' 'gh issue view 3'; do
  prexp allow "$c" "" "" "unaffected: $c"
done
rm -f "$VF"
# no gate run may execute text from its own messages (a backtick in a double-quoted MSG_* did): stderr, help text,
# no stray file when cwd holds a file named `branch`, and a static check. A stub gh keeps a regression harmless.
MSGD=$GATE_HOME/msg; MSGC=$CHK/msgcwd   # inside the fixture repo: outside a harness root the gate exits before it reads MSG_*
mkdir -p "$MSGC" "$MSGD/bin"; : > "$MSGC/branch"
printf '#!/bin/sh\nexit 0\n' > "$MSGD/bin/gh"; chmod +x "$MSGD/bin/gh"
for c in 'git status' 'make build'; do
  printf '%s' "$(bcmd "$c")" | (cd "$CHK" && PATH="$MSGD/bin:$PRPATH" HARNESS_ROLE=conductor /bin/bash "$GATE" >/dev/null 2>"$MSGD/err")
  if [ -s "$MSGD/err" ]; then fail=$((fail + 1)); echo "FAIL [stderr: $c]: $(cat "$MSGD/err")"; else pass=$((pass + 1)); fi
done
prreason_has 'gh pr create --head <branch>' 'make build' "$CHK" "$MSGD/bin:$PRPATH" "help text: keeps the literal PR command"
prdec 'make build' "$MSGC" "$MSGD/bin:$PRPATH" >/dev/null
if [ -e "$MSGC/..." ]; then fail=$((fail + 1)); echo "FAIL [stray file]: the gate created '...' in cwd"; else pass=$((pass + 1)); fi
# static: no unescaped backtick or $( inside a double-quoted MSG_*= assignment
if grep -E '^MSG_[A-Z_]*="' "$GATE" | sed 's/\\.//g' | grep -qE '`|\$\('; then fail=$((fail + 1)); echo "FAIL [static]: command substitution in a double-quoted MSG_*"; else pass=$((pass + 1)); fi
rm -rf "$MSGC"

# broken records: deny pr create only
mkdir -p "$CHK/.git/harness/verify.passes.d"; mv "$CHK/.git/harness/verify.passes" "$CHK/.git/harness/verify.passes.bak"; mkdir "$CHK/.git/harness/verify.passes"
prexp deny "$PRC" "" "" "broken: verify.passes is a directory"
prexp allow "gh pr view 1" "" "" "broken passes dir: pr view unaffected"
rmdir "$CHK/.git/harness/verify.passes"; mv "$CHK/.git/harness/verify.passes.bak" "$CHK/.git/harness/verify.passes"; rmdir "$CHK/.git/harness/verify.passes.d"
prexp allow "$PRC" "" "" "broken: records restored"
mkdir "$VF"
prexp deny "$PRC" "" "" "broken: review.verdicts unreadable (a directory)"
prreason_has 'review.verdicts' "$PRC" "" "" "reason: names the verdicts file"
prexp allow "gh pr list" "" "" "broken verdicts: pr list unaffected"
rmdir "$VF"
# a git error: a harness checkout that is not a git repo
mkdir -p "$GATE_HOME/nogit/.harness/asks"
prexp deny "$PRC" "$GATE_HOME/nogit" "" "broken: not a git repo"
prexp allow "gh pr view 1" "$GATE_HOME/nogit" "" "not a git repo: pr view unaffected"
# harness-verify missing from PATH
NOHV=$(mktemp -d)
for b in cat awk sed tr grep jq git; do ln -s "$(command -v $b)" "$NOHV/$b"; done
prexp deny "$PRC" "" "$NOHV" "broken: harness-verify missing from PATH"
prreason_has 'harness-verify' "$PRC" "" "$NOHV" "reason: names harness-verify"
prexp allow "gh pr view 1" "" "$NOHV" "harness-verify missing: pr view unaffected"
rm -rf "$NOHV"

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
