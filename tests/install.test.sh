#!/bin/bash
# Tests for install.sh. Run: /bin/bash tests/install.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
OUT=""
REPO=$(cd "$HERE/.." && pwd)

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
probe_stderr "$ROOT/probe-stderr"
newdir() { mkdir -p "$ROOT/$1" && echo "$ROOT/$1"; }

# install_in DIR: run install.sh with every target under DIR; sets RC, output in DIR/out.txt
install_in() {
  local d=$1
  CLAUDE_DIR="$d/claude" BIN_DIR="$d/bin" GIT_IGNORE="$d/gitignore" /bin/bash "$REPO/install.sh" >"$d/out.txt" 2>&1
  RC=$?
  if [ "$RC" -ne 0 ]; then cat "$d/out.txt"; fi
  return 0
}

T=$(newdir main)
export CLAUDE_DIR="$T/claude" BIN_DIR="$T/bin" GIT_IGNORE="$T/gitignore"
mkdir -p "$CLAUDE_DIR"
# pre-existing settings that must survive
cat > "$CLAUDE_DIR/settings.json" <<'EOF'
{
  "model": "fable",
  "agent": "something",
  "env": { "FOO": "bar" },
  "permissions": { "defaultMode": "auto" },
  "hooks": {
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [ { "type": "command", "command": "/opt/other-hook.sh" } ] }
    ],
    "Stop": [ { "matcher": "", "hooks": [ { "type": "command", "command": "/opt/stop.sh" } ] } ],
    "SessionStart": [ { "matcher": "startup", "hooks": [ { "type": "command", "command": "/opt/session.sh" } ] } ],
    "Notification": [ { "hooks": [ { "type": "command", "command": "/opt/notify.sh" } ] } ],
    "UserPromptSubmit": [
      { "hooks": [ { "type": "command", "command": "/opt/prompt.sh" } ] }
    ]
  }
}
EOF
printf 'node_modules/\n' > "$GIT_IGNORE"

run_install() { install_in "$T"; }

mkdir -p "$CLAUDE_DIR/skills/analyze"; echo old > "$CLAUDE_DIR/skills/analyze/SKILL.md"
run_install
check "first run rc" [ "$RC" -eq 0 ]

S="$CLAUDE_DIR/settings.json"
GATE="$REPO/claude/hooks/conductor-gate.sh"
check "settings valid json" jqt . "$S"
check "model preserved" [ "$(jq -r .model "$S")" = fable ]
check "defaultMode preserved" [ "$(jq -r .permissions.defaultMode "$S")" = auto ]
check "other PreToolUse hook preserved" jqt '.hooks.PreToolUse[] | select(.hooks[0].command=="/opt/other-hook.sh")' "$S"
check "Stop hook preserved" jqt '.hooks.Stop[0].hooks[0].command=="/opt/stop.sh"' "$S"
check "gate hook added once" [ "$(jq --arg g "$GATE" '[.hooks.PreToolUse[] | select(.hooks[] | .command==$g)] | length' "$S")" -eq 1 ]
check "gate matcher" jqt --arg g "$GATE" '.hooks.PreToolUse[] | select(.hooks[] | .command==$g) | .matcher=="Edit|Write|Read|Grep|Glob|Bash"' "$S"
check "promptCacheTtl" [ "$(jq -r .promptCacheTtl "$S")" = 1h ]
check "subagentPromptCacheTtl" [ "$(jq -r .subagentPromptCacheTtl "$S")" = 1h ]
check "BASH_DEFAULT_TIMEOUT_MS" [ "$(jq -r .env.BASH_DEFAULT_TIMEOUT_MS "$S")" = 600000 ]
check "BASH_MAX_TIMEOUT_MS" [ "$(jq -r .env.BASH_MAX_TIMEOUT_MS "$S")" = 7200000 ]
check "attribution.commit empty" [ "$(jq -c .attribution.commit "$S")" = '""' ]
check "attribution.pr empty" [ "$(jq -c .attribution.pr "$S")" = '""' ]
check "env.FOO preserved" [ "$(jq -r .env.FOO "$S")" = bar ]
check "backup created" [ -n "$(ls "$CLAUDE_DIR"/settings.json.bak.* 2>/dev/null)" ]

check "install does not write agent conductor (other agent kept)" [ "$(jq -r .agent "$S")" = something ]

for a in analyst implementer reviewer conductor solo; do
  check "agent symlink $a" [ "$(readlink "$CLAUDE_DIR/agents/$a.md")" = "$REPO/claude/agents/$a.md" ]
done
for s in analyze implement review; do
  check "skill symlink $s" [ "$(readlink "$CLAUDE_DIR/skills/$s")" = "$REPO/claude/skills/$s" ]
  check "skill symlink $s resolves" [ -f "$CLAUDE_DIR/skills/$s/SKILL.md" ]
done
check "foreign skill dir backed up" [ -n "$(ls -d "$CLAUDE_DIR"/skills.bak/analyze.* 2>/dev/null)" ]
check "no backup left inside skills/" [ -z "$(ls -d "$CLAUDE_DIR"/skills/*.bak.* 2>/dev/null)" ]
check "foreign skill dir warning" grep -q 'skills/analyze existed and was backed up' "$T/out.txt"
check "other UserPromptSubmit hook preserved" [ "$(jq '[.hooks.UserPromptSubmit[]? | select(any(.hooks[]?; .command=="/opt/prompt.sh"))] | length' "$S")" -eq 1 ]
check "installed output lists skills" grep -q '^  skills  ' "$T/out.txt"
check "harness symlink" [ "$(readlink "$BIN_DIR/harness")" = "$REPO/bin/harness" ]
check "harness-verify symlink" [ "$(readlink "$BIN_DIR/harness-verify")" = "$REPO/bin/harness-verify" ]
check "harness-run symlink" [ "$(readlink "$BIN_DIR/harness-run")" = "$REPO/bin/harness-run" ]
check "harness-view symlink" [ "$(readlink "$BIN_DIR/harness-view")" = "$REPO/bin/harness-view" ]
check "harness runs through its install symlink (lib/ found via the real path)" [ "$("$BIN_DIR/harness" _defaults | grep -c '^HARNESS_ROLES=')" = 1 ]
mkdir -p "$T/rel" && ln -sfn "$BIN_DIR/harness" "$T/rel/h2"
check "harness runs through a symlink to a symlink" [ "$("$T/rel/h2" _defaults | grep -c '^HARNESS_ROLES=')" = 1 ]
check "harness-verify loads the defaults through its symlink" bash -c '"$1" detect >/dev/null 2>"$2"; ! grep -q "built-in role list" "$2"' _ "$BIN_DIR/harness-verify" "$T/verify.err"
check "every bin/ script is linked" bash -c 'for f in "$1"/bin/*; do [ "$(readlink "$2/$(basename "$f")")" = "$f" ] || exit 1; done' _ "$REPO" "$BIN_DIR"
check "CLAUDE.md not created" [ ! -e "$CLAUDE_DIR/CLAUDE.md" ]
check "install leaves an existing global gitignore untouched" [ "$(cat "$GIT_IGNORE")" = node_modules/ ]

# second run: idempotent
UPS1=$(jq -c .hooks.UserPromptSubmit "$S")
run_install
check "second run rc" [ "$RC" -eq 0 ]
check "env still preserved after rerun" [ "$(jq -c '.env' "$S")" = '{"FOO":"bar","BASH_DEFAULT_TIMEOUT_MS":"600000","BASH_MAX_TIMEOUT_MS":"7200000"}' ]
check "attribution idempotent" [ "$(jq -c .attribution "$S")" = '{"commit":"","pr":"","sessionUrl":false}' ]
check "gate hook still once" [ "$(jq --arg g "$GATE" '[.hooks.PreToolUse[] | select(.hooks[] | .command==$g)] | length' "$S")" -eq 1 ]
check "other hook still once" [ "$(jq '[.hooks.PreToolUse[] | select(.hooks[] | .command=="/opt/other-hook.sh")] | length' "$S")" -eq 1 ]
check "other agent still kept after rerun" [ "$(jq -r .agent "$S")" = something ]
check "CLAUDE.md still absent after rerun" [ ! -e "$CLAUDE_DIR/CLAUDE.md" ]
check "rerun is idempotent for UserPromptSubmit" [ "$(jq -c .hooks.UserPromptSubmit "$S")" = "$UPS1" ]
check "other UserPromptSubmit still once" [ "$(jq '[.hooks.UserPromptSubmit[]? | select(any(.hooks[]?; .command=="/opt/prompt.sh"))] | length' "$S")" -eq 1 ]
check "skill symlink survives rerun" [ "$(readlink "$CLAUDE_DIR/skills/implement")" = "$REPO/claude/skills/implement" ]
check "no skill backup warning on rerun" not_grep 'skills/.*backed up' "$T/out.txt"
# fresh HOME with no settings.json at all
T2=$(newdir fresh)
mkdir -p "$T2/claude/skills"; ln -s /tmp/elsewhere "$T2/claude/skills/review"
install_in "$T2"
check "fresh install rc" [ "$RC" -eq 0 ]
check "fresh settings created" jqt '.hooks.PreToolUse | length == 1' "$T2/claude/settings.json"

check "fresh install has no UserPromptSubmit key" jqt '.hooks | has("UserPromptSubmit") | not' "$T2/claude/settings.json"
check "fresh install has skills" [ -L "$T2/claude/skills/review" ]
check "misdirected skill symlink replaced" [ "$(readlink "$T2/claude/skills/review")" = "$REPO/claude/skills/review" ]
check "misdirected skill symlink backed up" [ -n "$(ls -d "$T2"/claude/skills.bak/review.* 2>/dev/null)" ]

# invalid settings must abort without side effects
assert_untouched() { # DIR ORIGINAL_CONTENT
  check "$1 settings untouched" [ "$(cat "$2/claude/settings.json")" = "$3" ]
  check "$1 no bin dir" [ ! -e "$2/bin" ]
  check "$1 no backup" [ -z "$(ls "$2"/claude/settings.json.bak.* 2>/dev/null)" ]
  check "$1 no CLAUDE.md" [ ! -e "$2/claude/CLAUDE.md" ]
  check "$1 no agents dir" [ ! -e "$2/claude/agents" ]
}
for case in 'badjson|{not json|not valid JSON' 'array|[]|not a JSON object' 'concat|{"a":1}{"b":2}|not a JSON object'; do
  name=${case%%|*}; rest=${case#*|}; content=${rest%|*}; msg=${rest##*|}
  D=$(newdir "$name"); mkdir -p "$D/claude"; printf '%s' "$content" > "$D/claude/settings.json"
  install_in "$D" >/dev/null
  check "$name rc" [ "$RC" -ne 0 ]
  check "$name message" grep -q "$msg" "$D/out.txt"
  assert_untouched "$name" "$D" "$content"
done

# co-located hook: gate and another command in one entry
T4=$(newdir coloc); mkdir -p "$T4/claude"
jq -n --arg g "$GATE" '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:$g},{type:"command",command:"/opt/keep.sh"}]}]}}' > "$T4/claude/settings.json"
install_in "$T4"
check "colocated rc" [ "$RC" -eq 0 ]
check "colocated other hook kept" [ "$(jq '[.hooks.PreToolUse[].hooks[] | select(.command=="/opt/keep.sh")] | length' "$T4/claude/settings.json")" -eq 1 ]
check "colocated gate once" [ "$(jq --arg g "$GATE" '[.hooks.PreToolUse[].hooks[] | select(.command==$g)] | length' "$T4/claude/settings.json")" -eq 1 ]

# unrelated empty-hooks entry survives; stale gate entry with other matcher is replaced
T9=$(newdir stale); mkdir -p "$T9/claude"
jq -n --arg g "$GATE" '{hooks:{PreToolUse:[{matcher:"X",hooks:[]},{matcher:"Old",hooks:[{type:"command",command:$g}]}]}}' > "$T9/claude/settings.json"
install_in "$T9"
check "stale rc" [ "$RC" -eq 0 ]
check "empty-hooks entry survives" jqt '.hooks.PreToolUse[] | select(.matcher=="X" and (.hooks|length)==0)' "$T9/claude/settings.json"
check "stale gate replaced once" [ "$(jq --arg g "$GATE" '[.hooks.PreToolUse[] | select(any(.hooks[]?; .command==$g))] | length' "$T9/claude/settings.json")" -eq 1 ]
check "stale matcher updated" jqt '[.hooks.PreToolUse[] | select(.matcher=="Old")] | length == 0' "$T9/claude/settings.json"


# symlinked settings.json stays a symlink
T6=$(newdir symlink); mkdir -p "$T6/claude" "$T6/real"; echo '{"model":"x"}' > "$T6/real/settings.json"
ln -s "$T6/real/settings.json" "$T6/claude/settings.json"
install_in "$T6"
check "settings still symlink" [ -L "$T6/claude/settings.json" ]
check "symlink target updated" jqt --arg g "$GATE" '.model=="x" and (.hooks.PreToolUse[0].hooks[0].command==$g)' "$T6/real/settings.json"

# user's own agent file is backed up, not clobbered
T7=$(newdir agentfile); mkdir -p "$T7/claude/agents"; printf 'mine' > "$T7/claude/agents/analyst.md"
install_in "$T7"
check "agent now symlink" [ -L "$T7/claude/agents/analyst.md" ]
check "agent backup content" [ "$(cat "$T7"/claude/agents/analyst.md.bak.* 2>/dev/null)" = mine ]
check "agent backup message" grep -q "backed up" "$T7/out.txt"

# a symlink pointing elsewhere is also backed up and relinked
T10=$(newdir agentlink); mkdir -p "$T10/claude/agents"; ln -s /nonexistent/elsewhere.md "$T10/claude/agents/reviewer.md"
install_in "$T10"
check "foreign symlink relinked" [ "$(readlink "$T10/claude/agents/reviewer.md")" = "$REPO/claude/agents/reviewer.md" ]
check "foreign symlink backed up" [ -L "$(ls "$T10"/claude/agents/reviewer.md.bak.* 2>/dev/null | head -1)" ]

# I1-I3 (#291): a moved checkout. Install from a copy, delete it, install again from the repo: no
# dangling link, no stale hook, no new backup for the moved links; a live foreign symlink is still backed up
T12=$(newdir moved); mkdir -p "$T12/claude/agents" "$T12/old"
(cd "$REPO" && tar --exclude=./.git --exclude=./.harness -cf - .) | (cd "$T12/old" && tar -xf -)
printf 'live' > "$T12/liveother.md"
CLAUDE_DIR="$T12/claude" BIN_DIR="$T12/bin" /bin/bash "$T12/old/install.sh" >"$T12/out0.txt" 2>&1
rm -rf "$T12/old"
ln -sfn "$T12/liveother.md" "$T12/claude/agents/solo.md"   # a live symlink that is not ours
check "moved: premise: dangling links exist" [ "$(find "$T12/claude" "$T12/bin" -type l ! -exec test -e {} \; -print | wc -l | tr -d ' ')" -ge 11 ]
install_in "$T12"
check "moved: rc 0" [ "$RC" -eq 0 ]
check "moved: 0 dangling links" [ "$(find "$T12/claude" "$T12/bin" -type l ! -exec test -e {} \; -print | wc -l | tr -d ' ')" -eq 0 ]
check "moved: 0 stale hooks" [ "$(jq '[.. | .command? | strings | select(contains("/claude/hooks/")) | select(startswith("'"$REPO"'/") | not)] | length' "$T12/claude/settings.json")" -eq 0 ]
check "moved: 3 hooks of this checkout once each" [ "$(jq '[.. | .command? | strings | select(startswith("'"$REPO"'/claude/hooks/"))] | length' "$T12/claude/settings.json")" -eq 3 ]
check "moved: no .bak for moved agent links" [ -z "$(ls "$T12"/claude/agents/*.bak.* 2>/dev/null | grep -v solo.md)" ]
check "moved: no skills.bak for moved skill links" [ -z "$(ls -d "$T12"/claude/skills.bak/* 2>/dev/null)" ]
check "moved: live foreign symlink still backed up" [ "$(readlink "$T12"/claude/agents/solo.md.bak.* 2>/dev/null)" = "$T12/liveother.md" ]
check "moved: no backup warning for moved links" bash -c '[ "$(grep -c "backed up" "$1")" -eq 1 ]' _ "$T12/out.txt"
# #354: install prunes dead skill links into this checkout; nothing else
T15=$(newdir prune); mkdir -p "$T15/claude/skills" "$T15/elsewhere/real" "$T15/live"
ln -s "$REPO/claude/skills/removed-skill" "$T15/claude/skills/removed-skill"           # ours, dead: pruned
ln -s "$T15/other-repo/claude/skills/gone" "$T15/claude/skills/foreign-dead"           # another location, dead: kept
ln -s "$T15/live" "$T15/claude/skills/live-elsewhere"                                  # live link elsewhere: kept
mkdir -p "$T15/claude/skills/realdir"; echo mine > "$T15/claude/skills/realdir/SKILL.md"   # real directory: kept
ln -s "$REPO" "$T15/alias"; mkdir -p "$T15/sibrepo/claude/skills"; ln -s "$T15/sibrepo" "$T15/sibalias"
ln -s "$T15/alias/claude/skills/dead-alias" "$T15/claude/skills/dead-alias"            # third spelling of this repo, dead: pruned
ln -s "$T15/sibalias/claude/skills/dead-sib" "$T15/claude/skills/dead-sib"             # dir resolves to a sibling checkout's skills: kept
ln -s "${REPO}-383/claude/skills/x" "$T15/claude/skills/dead-prefix"                   # sibling-prefix path, parent missing: kept
ln -s "$REPO/claude/skillsXX/q" "$T15/claude/skills/dead-skillsxx"                     # prefix of the dir name: kept
ln -s "$REPO/other/x" "$T15/claude/skills/dead-other"                                  # elsewhere in this repo: kept
ln -s "$REPO/claude/skills/sub/x" "$T15/claude/skills/dead-nested"                     # nested, not a direct entry: kept
ln -s "$REPO/claude/hooks/gone" "$T15/claude/skills/dead-hooks"                        # parent exists, resolves to another dir of this repo: kept
ln -s "$REPO/claude/skills/analyze/gone" "$T15/claude/skills/dead-deep"                # parent exists, resolves below skills: kept
install_in "$T15"
check "prune: rc 0" [ "$RC" -eq 0 ]
check "prune: dead link into this repo's skills removed" [ ! -L "$T15/claude/skills/removed-skill" ]
check "prune: line names link and target" grep -qxF "pruned dangling link $T15/claude/skills/removed-skill -> $REPO/claude/skills/removed-skill" "$T15/out.txt"
check "prune: dead link to another location kept" [ "$(readlink "$T15/claude/skills/foreign-dead")" = "$T15/other-repo/claude/skills/gone" ]
check "prune: live link elsewhere kept" [ "$(readlink "$T15/claude/skills/live-elsewhere")" = "$T15/live" ]
check "prune: real directory kept" [ -f "$T15/claude/skills/realdir/SKILL.md" ]
check "prune: dead link through an alias spelling removed" [ ! -L "$T15/claude/skills/dead-alias" ]
check "prune: alias line names the target as written" grep -qxF "pruned dangling link $T15/claude/skills/dead-alias -> $T15/alias/claude/skills/dead-alias" "$T15/out.txt"
check "prune: exactly 2 lines printed" [ "$(grep -c '^pruned dangling link ' "$T15/out.txt")" -eq 2 ]
check "prune: dead link into a sibling checkout's skills kept" [ -L "$T15/claude/skills/dead-sib" ]
check "prune: sibling-prefix path kept" [ -L "$T15/claude/skills/dead-prefix" ]
check "prune: skillsXX path kept" [ -L "$T15/claude/skills/dead-skillsxx" ]
check "prune: other dir of this repo kept" [ -L "$T15/claude/skills/dead-other" ]
check "prune: nested path kept" [ -L "$T15/claude/skills/dead-nested" ]
check "prune: existing other dir of this repo kept" [ -L "$T15/claude/skills/dead-hooks" ]
check "prune: existing dir below skills kept" [ -L "$T15/claude/skills/dead-deep" ]
check "prune: shipped skills still linked" [ "$(readlink "$T15/claude/skills/analyze")" = "$REPO/claude/skills/analyze" ]
check "prune: no backup made for the pruned link" [ -z "$(ls -d "$T15"/claude/skills.bak/removed-skill* 2>/dev/null)" ]
install_in "$T15"
check "prune: second install prints no pruned line" [ "$(grep -c '^pruned dangling link ' "$T15/out.txt")" -eq 0 ]

# #407: the checkout's claude/skills is gone, so the target's parent cannot be entered: only the two spellings
# of that directory ($REPO as invoked, $REPO_P physical) count. A copy of the checkout, run through a symlink.
T16=$(newdir prunegone); mkdir -p "$T16/co" "$T16/home/claude/skills"
(cd "$REPO" && tar --exclude=./.git --exclude=./.harness --exclude=./claude/skills -cf - .) | (cd "$T16/co" && tar -xf -)
ln -s "$T16/co" "$T16/via"
T16P=$(cd "$T16/co" && pwd -P)
ln -s "$T16/via/claude/skills/dead-logical" "$T16/home/claude/skills/dead-logical"     # $REPO spelling: pruned
ln -s "$T16P/claude/skills/dead-physical" "$T16/home/claude/skills/dead-physical"      # $REPO_P spelling: pruned
ln -s "$T16/co2/claude/skills/dead-foreign" "$T16/home/claude/skills/dead-foreign"     # another folder, parent gone: kept
HOME="$T16/home" CLAUDE_DIR="$T16/home/claude" BIN_DIR="$T16/home/bin" GIT_IGNORE="$T16/home/gitignore" /bin/bash "$T16/via/install.sh" >"$T16/out.txt" 2>&1
RC=$?
check "prune, parent gone: rc 0" [ "$RC" -eq 0 ]
check "prune, parent gone: premise: claude/skills absent" [ ! -e "$T16/co/claude/skills" ]
check "prune, parent gone: link in the \$REPO spelling removed" [ ! -L "$T16/home/claude/skills/dead-logical" ]
check "prune, parent gone: link in the \$REPO_P spelling removed" [ ! -L "$T16/home/claude/skills/dead-physical" ]
check "prune, parent gone: link to another folder kept" [ -L "$T16/home/claude/skills/dead-foreign" ]

# a moved checkout whose old path was Korean-named: its stale hooks are pruned too
T12k=$(newdir movedko); mkdir -p "$T12k/claude" "$T12k/old/작업"
(cd "$REPO" && tar --exclude=./.git --exclude=./.harness -cf - .) | (cd "$T12k/old/작업" && tar -xf -)
CLAUDE_DIR="$T12k/claude" BIN_DIR="$T12k/bin" /bin/bash "$T12k/old/작업/install.sh" >"$T12k/out0.txt" 2>&1
rm -rf "$T12k/old"
install_in "$T12k"
check "moved Korean path: rc 0" [ "$RC" -eq 0 ]
check "moved Korean path: 0 stale hooks" [ "$(jq '[.. | .command? | strings | select(contains("/claude/hooks/")) | select(startswith("'"$REPO"'/") | not)] | length' "$T12k/claude/settings.json")" -eq 0 ]
# another existing checkout's hooks are kept, with a warning
T13=$(newdir twogates); mkdir -p "$T13/claude" "$T13/other/claude/hooks"
printf '#!/bin/sh\n' > "$T13/other/claude/hooks/conductor-gate.sh"
jq -n --arg g "$T13/other/claude/hooks/conductor-gate.sh" '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:$g}]}]}}' > "$T13/claude/settings.json"
install_in "$T13"
check "other checkout's gate kept" jqt --arg g "$T13/other/claude/hooks/conductor-gate.sh" '[.hooks.PreToolUse[].hooks[] | select(.command == $g)] | length == 1' "$T13/claude/settings.json"
check "other checkout's gate warned about" grep -q 'belongs to another checkout' "$T13/out.txt"
# no-space metacharacter hooks of the user are kept (mutant target: the metacharacter filter)
T14=$(newdir metahooks); mkdir -p "$T14/claude"
jq -n '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:"/opt/run.sh;/gone/claude/hooks/conductor-gate.sh"},{type:"command",command:"/x/$(id)/claude/hooks/conductor-gate.sh"}]}]}}' > "$T14/claude/settings.json"
install_in "$T14"
check "metacharacter hooks kept by install" jqt '[.hooks.PreToolUse[].hooks[].command | select(. == "/opt/run.sh;/gone/claude/hooks/conductor-gate.sh" or . == "/x/$(id)/claude/hooks/conductor-gate.sh")] | length == 2' "$T14/claude/settings.json"

# a failed write must fail loudly
T11=$(newdir rofile); mkdir -p "$T11/claude"; echo '{}' > "$T11/claude/settings.json"; chmod 444 "$T11/claude/settings.json"
install_in "$T11" >/dev/null
check "write failure rc" [ "$RC" -ne 0 ]
check "write failure message" grep -q "failed to write" "$T11/out.txt"
check "write failure no success banner" [ -z "$(grep '^installed:' "$T11/out.txt")" ]

# --- skills: static checks -----------------------------------------------------------------
for s in analyze implement review; do
  SK="$REPO/claude/skills/$s/SKILL.md"
  check "skill $s exists" [ -f "$SK" ]
  check "skill $s name matches dir" [ "$(sed -n 's/^name: *//p' "$SK" | head -1)" = "$s" ]
  check "skill $s no context fork" not_grep '^context: *fork' "$SK"
done
# CLAUDE.md, .claude/CLAUDE.md and CLAUDE.local.md hide AGENTS.md from Claude Code (wiki: troubleshooting/agents-md-ignored-when-claude-md-exists.md)
for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do
  check "no $f in the repo: it hides AGENTS.md, see docs/wiki/troubleshooting/agents-md-ignored-when-claude-md-exists.md" [ ! -e "$REPO/$f" ]
done
# this repo's AGENTS.md carries the harness rules block, equal to the template init writes (#243)
agents_block() { awk '$0=="<!-- harness:rules end -->"{s=0} s{print} $0=="<!-- harness:rules begin -->"{s=1}' "$REPO/AGENTS.md"; }
check "AGENTS.md has one rules begin and one end marker" bash -c '[ "$(grep -cxF "<!-- harness:rules begin -->" "$1")" = 1 ] && [ "$(grep -cxF "<!-- harness:rules end -->" "$1")" = 1 ]' _ "$REPO/AGENTS.md"
check "AGENTS.md rules block equals claude/templates/agents-rules.md" cmp -s <(agents_block) "$REPO/claude/templates/agents-rules.md"
# the writing rules live in the guidance plugin (decision 0025): the harness text carries a generic pointer and no moved rule (#525)
MOVED='합니다체|korean-writing|translationese|stock phrase|filler|noun chain|~에 대한|60 char'
check "harness prompt text carries no moved writing rules" not_grep -E "$MOVED" <(agents_block) "$REPO/claude/templates/agents-rules.md" "$REPO"/claude/agents/*.md "$REPO"/claude/skills/*/SKILL.md
check "skill korean-writing is not in the harness" [ ! -e "$REPO/claude/skills/korean-writing" ]
# git and language rules come from the guidance plugins (decision 0026): the rules block carries none of them (#530)
PLUGIN_RULES='- Language:|- Every task the user asks for|- Branch `feat|carries `needs-user`|labelled `follow-up`'
check "rules block carries no plugin-covered rules" not_grep -E -- "$PLUGIN_RULES" <(agents_block) "$REPO/claude/templates/agents-rules.md"
P1="Text people read (chat, questions, issues, PR bodies, documents): before you write or review it, load each writing-guidance skill listed for this session whose description names that kind of text (Skill tool); with none listed, write plainly in the user's language."
for f in claude/agents/conductor.md claude/agents/analyst.md claude/agents/implementer.md claude/agents/reviewer.md; do
  check "writing-guidance pointer in $f" grep -qF -- "$P1" "$REPO/$f"
done
# the harness owns its vocabulary rule; the plugin is generic (decision 0025)
for f in claude/agents/conductor.md claude/agents/analyst.md claude/agents/implementer.md claude/agents/reviewer.md; do
  check "harness-terms line in $f" grep -qF -- "Keep harness terms (conductor, worker, analyst, implementer, reviewer, gate, brief, work folder) as they are" "$REPO/$f"
done
# how to write and select tests comes from the testing plugin (decision 0027): no moved clause, the process clauses stay (#532)
for c in 'Add or update tests for' 'the 1-2 suites your change affects' 'Run the relevant tests' '`flake` in the title'; do
  check "agent prompts carry no moved test rule: $c" not_grep -F -- "$c" "$REPO"/claude/agents/*.md
done
check "implementer keeps the harness-verify run exception" grep -qF -- "that run counts as their pass" "$REPO/claude/agents/implementer.md"
check "implementer keeps the risky-change fail standard" grep -qF -- "For a risky change (AGENTS.md), it must fail on the old code" "$REPO/claude/agents/implementer.md"

# --- SessionStart resume hook ----------------------------------------------------------------
RESUME="$REPO/claude/hooks/conductor-resume.sh"
check "resume hook executable" [ -x "$RESUME" ]
check "resume hook added once" [ "$(jq --arg r "$RESUME" '[.hooks.SessionStart[]? | select(any(.hooks[]?; .command==$r))] | length' "$S")" -eq 1 ]
check "resume hook matcher" jqt --arg r "$RESUME" '.hooks.SessionStart[] | select(any(.hooks[]?; .command==$r)) | .matcher=="startup|clear|compact"' "$S"
check "resume hook type command" jqt --arg r "$RESUME" '.hooks.SessionStart[] | select(any(.hooks[]?; .command==$r)) | .hooks[0].type=="command"' "$S"
check "other SessionStart hooks preserved" jqt '[.hooks.SessionStart[]? | select(any(.hooks[]?; .command=="/opt/session.sh"))] | length == 1' "$S"

HW=$(newdir hookwork); mkdir -p "$HW/.harness/asks"
printf '# Progress — x (main)\nGoal: g\n' > "$HW/.harness/progress.md"
OUT=$(cd "$HW" && HARNESS_ROLE=worker /bin/bash "$RESUME" </dev/null 2>&1); RC=$?
check "resume hook silent for workers" [ -z "$OUT" ]
check "resume hook worker rc" [ "$RC" -eq 0 ]
HE=$(newdir hookempty)
OUT=$(cd "$HE" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>&1); RC=$?
check "resume hook silent without progress.md" [ -z "$OUT" ]
check "resume hook missing-file rc" [ "$RC" -eq 0 ]
OUT=$(cd "$HW" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null); RC=$?
check "resume hook rc" [ "$RC" -eq 0 ]
check "resume hook event name" [ "$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.hookEventName)" = SessionStart ]
check "resume hook prefix line" [ "$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.additionalContext | head -1)" = 'Harness progress (resume from here; verify with harness status)' ]
check "resume hook has file content" grep -qx 'Goal: g' <(printf '%s' "$OUT" | jq -r .hookSpecificOutput.additionalContext)
OUT=$(cd "$HE" && printf '{"cwd":"%s","source":"clear"}' "$HW" | env -u HARNESS_ROLE /bin/bash "$RESUME" 2>/dev/null)
check "resume hook uses stdin cwd" jqt .hookSpecificOutput.additionalContext <<<"$OUT"
OUT=$(cd "$HW" && probe_split env -u HARNESS_ROLE PATH=/usr/bin:/bin /bin/bash "$RESUME" </dev/null); RC=$?
check "resume hook works with no jq on PATH (rc 0)" [ "$RC" -eq 0 ]

# wiki index injection
WK=$(newdir hookwiki); mkdir -p "$WK/docs/wiki"
printf '# Wiki index\n- [a](troubleshooting/a.md) — one (active, 2026-10-21)\n- [b](troubleshooting/b.md) — two (draft, 2026-10-21)\n- [c](decisions/c.md) — three (stale, 2026-10-21)\n' > "$WK/docs/wiki/index.md"
# outside a harness checkout (no .harness/asks) the hook injects nothing, wiki included
OUT=$(cd "$WK" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null); RC=$?
check "no asks/: wiki not injected" [ -z "$OUT" ]
check "no asks/: rc 0" [ "$RC" -eq 0 ]
mkdir -p "$WK/.harness"; printf 'Goal: stray\n' > "$WK/.harness/progress.md"
OUT=$(cd "$WK" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null)
check "only .harness/progress.md (no asks/): silent" [ -z "$OUT" ]
rm -f "$WK/.harness/progress.md"
mkdir -p "$WK/.harness/asks"
OUT=$(cd "$WK" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null); RC=$?
CTX=$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.additionalContext)
check "asks/ without progress.md: wiki injected" [ "$RC" -eq 0 ] 
check "wiki active line present" grep -q 'troubleshooting/a.md' <<<"$CTX"
check "wiki draft line absent" sh -c '! printf "%s" "$1" | grep -q troubleshooting/b.md' _ "$CTX"
check "wiki stale line absent" sh -c '! printf "%s" "$1" | grep -q decisions/c.md' _ "$CTX"
check "wiki heading line absent" sh -c '! printf "%s" "$1" | grep -q "^# Wiki index"' _ "$CTX"
printf 'Goal: g\n' > "$WK/.harness/progress.md"
OUT=$(cd "$WK" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null)
CTX=$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.additionalContext)
check "progress and wiki both injected" sh -c 'printf "%s" "$1" | grep -qx "Goal: g" && printf "%s" "$1" | grep -q troubleshooting/a.md' _ "$CTX"
check "progress comes before wiki" [ "$(printf '%s' "$CTX" | grep -n 'Goal: g\|troubleshooting/a.md' | head -1 | cut -d: -f2-)" = "Goal: g" ]

# a session in a subdir of a git checkout resumes from the root's progress.md
mkdir -p "$WK/.git" "$WK/sub/deep"
OUT=$(cd "$WK/sub/deep" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null)
check "subdir cwd injects the root's progress.md" sh -c 'printf "%s" "$1" | jq -r .hookSpecificOutput.additionalContext | grep -qx "Goal: g"' _ "$OUT"
OUT=$(cd "$WK" && HARNESS_ROLE=worker /bin/bash "$RESUME" </dev/null 2>&1)
check "wiki injection silent for workers" [ -z "$OUT" ]
# cap: many active lines -> wiki part <= 2048 bytes, truncation note
i=0; while [ $i -lt 60 ]; do printf -- '- [p%s](troubleshooting/p%s.md) — hook text to fill space here (active, 2026-10-21)\n' $i $i; i=$((i+1)); done > "$WK/docs/wiki/index.md"
OUT=$(cd "$WK" && env -u HARNESS_ROLE /bin/bash "$RESUME" </dev/null 2>/dev/null)
CTX=$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.additionalContext)
WB=$(printf '%s\n' "$CTX" | awk '/^Wiki \(active/ || /^- \[p/ || /^… see/' | LC_ALL=C wc -c | tr -d ' ')
check "wiki part (header included) capped at 2048 bytes" [ "$WB" -le 2048 ] 
check "wiki truncation note" grep -qx '… see docs/wiki/index.md' <<<"$CTX"
check "wiki truncation drops late lines" sh -c '! printf "%s" "$1" | grep -q "p59.md"' _ "$CTX"

# second run: idempotent resume hook
install_in "$T"
check "resume hook still once after rerun" [ "$(jq --arg r "$RESUME" '[.hooks.SessionStart[]? | select(any(.hooks[]?; .command==$r))] | length' "$S")" -eq 1 ]
check "other SessionStart still once" [ "$(jq '[.hooks.SessionStart[]? | select(any(.hooks[]?; .command=="/opt/session.sh"))] | length' "$S")" -eq 1 ]

# --- Notification hook (desktop notification when the conductor waits) ------------------------
NOTIFY="$REPO/claude/hooks/notify-decision.sh"
check "notify hook executable" [ -x "$NOTIFY" ]
check "notify hook matcher" jqt --arg r "$NOTIFY" '.hooks.Notification[] | select(any(.hooks[]?; .command==$r)) | .matcher=="permission_prompt|idle_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input"' "$S"
check "notify hook added once" [ "$(jq --arg r "$NOTIFY" '[.hooks.Notification[]? | select(any(.hooks[]?; .command==$r))] | length' "$S")" -eq 1 ]
check "other Notification still once" [ "$(jq '[.hooks.Notification[]? | select(any(.hooks[]?; .command=="/opt/notify.sh"))] | length' "$S")" -eq 1 ]
install_in "$T"
check "notify hook still once after rerun" [ "$(jq --arg r "$NOTIFY" '[.hooks.Notification[]? | select(any(.hooks[]?; .command==$r))] | length' "$S")" -eq 1 ]
NB=$ROOT/nbin; mkdir -p "$NB" "$ROOT/proj/my-folder"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/osa.args"\n' "$ROOT" > "$NB/osascript"; chmod +x "$NB/osascript"
JQD=$(dirname "$(command -v jq)")
IN=$(printf '{"agent_type":"conductor","cwd":"%s","message":"Claude needs your \\"permission\\"","notification_type":"permission_prompt"}' "$ROOT/proj/my-folder")
rm -f "$ROOT/osa.args"
printf '%s' "$IN" | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY" 2>>"$PROBE_ERR"; RC=$?
check "notify rc 0" [ "$RC" -eq 0 ]
check "notify calls osascript with title and message" grep -q 'display notification "Claude needs your \\"permission\\"" with title "Claude: my-folder"' "$ROOT/osa.args"
rm -f "$ROOT/osa.args"
printf '%s' "$IN" | sed 's/conductor/analyst/' | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY" 2>>"$PROBE_ERR"; RC=$?
check "notify silent for another agent_type" [ ! -e "$ROOT/osa.args" ]
check "notify other-agent rc 0" [ "$RC" -eq 0 ]
printf '%s' "$IN" | sed 's/"agent_type":"conductor",//' | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY" 2>>"$PROBE_ERR"
check "notify silent without agent_type" [ ! -e "$ROOT/osa.args" ]
printf '%s' "$IN" | HARNESS_ROLE=worker PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY" 2>>"$PROBE_ERR"
check "notify conductor with inherited HARNESS_ROLE=worker still notifies" [ -e "$ROOT/osa.args" ]
rm -f "$ROOT/osa.args"
NO=$ROOT/noosa; mkdir -p "$NO"; for c in jq cat tr sed; do ln -sf "$(command -v $c)" "$NO/$c"; done
printf '%s' "$IN" | env -u HARNESS_ROLE PATH="$NO" /bin/bash "$NOTIFY" 2>>"$PROBE_ERR"; RC=$?
check "notify without osascript rc 0" [ "$RC" -eq 0 ]
check "notify without osascript makes no call" [ ! -e "$ROOT/osa.args" ]

# --- test runner (install.sh --test) against scratch suites -----------------
# INSTALL_SH can point at another copy of the script (used to show the tests red).
RUNNER=${INSTALL_SH:-$REPO/install.sh}
# watchdog PID [SECS]: KILL PID after SECS, default 40 (sets WD); unwatch cancels it. The watchdog holds no stdout/stderr
# and TERM takes its sleep with it: an orphaned sleep would keep a piped suite output open (#446).
watchdog() {
  ( trap 'kill "$s" 2>/dev/null; wait "$s" 2>/dev/null; exit 0' TERM
    sleep "${2:-40}" & s=$!; wait "$s" && kill -KILL "$1" ) >/dev/null 2>&1 & WD=$!
}
unwatch() { kill "$WD" 2>/dev/null; wait "$WD" 2>/dev/null; }
# guard BODY...: run with a hard 40 s bound (a hang fails the check instead of the suite)
guard() {
  "$@" & local p=$!
  watchdog "$p"
  wait "$p" 2>/dev/null; local r=$?
  unwatch
  return $r
}
# the watchdog's pin (#446): a capturing caller gets end-of-file at once and the cancelled sleep is gone
wd_probe() {
  sleep 30 >/dev/null 2>&1 & local t=$! c='' i=0
  watchdog "$t"
  while [ -z "$c" ] && [ "$i" -lt 50 ]; do
    c=$(ps -A -o pid=,ppid= | awk -v p="$WD" '$2 == p { print $1; exit }'); [ -n "$c" ] || sleep 0.1; i=$((i+1))
  done
  unwatch; kill "$t" 2>/dev/null; wait "$t" 2>/dev/null
  echo "$c"
}
start=$(date +%s); WSP=$(wd_probe)
check "watchdog: releases a captured stdout" [ $(( $(date +%s) - start )) -lt 20 ]
check "watchdog: cancel leaves no sleep behind" bash -c '[ -n "$1" ] && ! kill -0 "$1" 2>/dev/null' _ "$WSP"
# an armed (not yet cancelled) watchdog holds neither stream of a capturing caller
wd_armed() { sleep 30 >/dev/null 2>&1 & local t=$!; watchdog "$t" 20; echo "$t $WD"; }
start=$(date +%s); WA=$(wd_armed 2>&1); WEL=$(( $(date +%s) - start ))
kill $WA 2>/dev/null
check "watchdog: an armed watchdog holds no captured stdout or stderr" [ "$WEL" -lt 10 ]
sleep 100 >/dev/null 2>&1 & WT=$!
watchdog "$WT" 1; _i=0
# the braces hide bash's "Killed" job notice, which any command after the KILL may print
{ while kill -0 "$WT" && [ "$_i" -lt 30 ]; do sleep 0.1; _i=$((_i+1)); done
  kill "$WT"; wait "$WT"; WRC=$?; } 2>/dev/null
unwatch
check "watchdog: kills a hung target after its timeout" [ "$WRC" -eq 137 ]
mk_suites() {  # mk_suites DIR [failing|hanging]
  local d=$1; mkdir -p "$d"
  printf '#!/bin/bash\necho ok-a\n' > "$d/a.test.sh"
  printf '#!/bin/bash\necho ok-c\n' > "$d/c.test.sh"
  case "${2:-}" in
    failing) printf '#!/bin/bash\necho boom-b\necho "FAIL [chk-b]: why"\nexit 1\n' > "$d/b.test.sh" ;;
    hanging) printf '#!/bin/bash\necho start-b\nsleep 60 &\necho $! > "%s/bg.pid"\nsleep 60 &\necho $! > "%s/fg.pid"\nwait\n' "$d" "$d" > "$d/b.test.sh" ;;
    *)       printf '#!/bin/bash\necho ok-b\n' > "$d/b.test.sh" ;;
  esac
}
run_runner() {  # run_runner DIR [ENV=VAL...] — sets RRC, output in DIR.out
  local d=$1; shift
  env HARNESS_TESTS_DIR="$d" HARNESS_TEST_LOG="$d.log" "$@" /bin/bash "$RUNNER" --test > "$d.out" 2>&1
  echo $? > "$d.rc"
}
for mode in parallel serial; do
  ser=0; [ "$mode" = serial ] && ser=1
  D=$ROOT/rn-ok-$mode; mk_suites "$D" ok
  guard run_runner "$D" HARNESS_TEST_SERIAL=$ser; RRC=$(cat "$D.rc" 2>/dev/null || echo 137)
  check "runner $mode: all pass exits 0" [ "$RRC" -eq 0 ]
  check "runner $mode: all blocks printed" sh -c 'grep -q ok-a "$1" && grep -q ok-b "$1" && grep -q ok-c "$1"' _ "$D.out"
  check "runner $mode: no FAILED line when green" not_grep FAILED "$D.out"
  check "runner $mode: no log when green" [ ! -e "$D.log" ]
  check "runner $mode: passing suite lines carry wall seconds" sh -c 'grep -Eq "^PASS a \([0-9]+s\)$" "$1" && grep -Eq "^PASS b \([0-9]+s\)$" "$1" && grep -Eq "^PASS c \([0-9]+s\)$" "$1"' _ "$D.out"
  check "runner $mode: summary is the last line when green" sh -c 'tail -n 1 "$1" | grep -Eq "^suites: 3 passed, 0 failed, [0-9]+ s$"' _ "$D.out"

  D=$ROOT/rn-fail-$mode; mk_suites "$D" failing
  start=$(date +%s)
  guard run_runner "$D" HARNESS_TEST_SERIAL=$ser; RRC=$(cat "$D.rc" 2>/dev/null || echo 137)
  ok=0; [ "$RRC" -ne 0 ] && [ "$RRC" -lt 128 ] && ok=1
  check "runner $mode: failing suite exits non-zero" [ "$ok" = 1 ]
  check "runner $mode: FAILED line names the suite" grep -qx 'FAILED suites: b' "$D.out"
  check "runner $mode: failing suite block printed" sh -c 'grep -q "boom-b" "$1" && grep -q "b FAILED (exit 1)" "$1"' _ "$D.out"
  check "runner $mode: other suites still printed" sh -c 'grep -q ok-a "$1" && grep -q ok-c "$1"' _ "$D.out"
  check "runner $mode: failing suite output kept in the log" sh -c 'grep -q "boom-b" "$1" && grep -q "b FAILED (exit 1)" "$1" && ! grep -q ok-a "$1"' _ "$D.log"
  check "runner $mode: FAIL line printed with suite name" grep -qx 'b: FAIL \[chk-b\]: why' "$D.out"
  check "runner $mode: log path printed" grep -qx "Failing suite output: $D.log" "$D.out"
  check "runner $mode: failing run finishes quickly" [ $(( $(date +%s) - start )) -lt 20 ]
  check "runner $mode: failed suite line carries wall seconds" grep -Eq '^--- b FAILED \(exit 1\) --- \([0-9]+s\)$' "$D.out"
  check "runner $mode: passing suites carry wall seconds next to a failure" sh -c 'grep -Eq "^PASS a \([0-9]+s\)$" "$1" && grep -Eq "^PASS c \([0-9]+s\)$" "$1"' _ "$D.out"
  check "runner $mode: summary is the last line when failing" sh -c 'tail -n 1 "$1" | grep -Eq "^suites: 2 passed, 1 failed, [0-9]+ s$"' _ "$D.out"

  D=$ROOT/rn-hang-$mode; mk_suites "$D" hanging
  start=$(date +%s)
  guard run_runner "$D" HARNESS_TEST_SERIAL=$ser HARNESS_TEST_TIMEOUT=2; RRC=$(cat "$D.rc" 2>/dev/null || echo 137)
  ok=0; [ "$RRC" -ne 0 ] && [ "$RRC" -lt 128 ] && ok=1
  check "runner $mode: hung suite exits non-zero" [ "$ok" = 1 ]
  check "runner $mode: hung suite reported timed out" grep -q 'b timed out after 2s' "$D.out"
  check "runner $mode: timeout run ends quickly" [ $(( $(date +%s) - start )) -lt 15 ]
  check "runner $mode: timeout names FAILED suite" grep -qx 'FAILED suites: b' "$D.out"
  check "runner $mode: other suites ran despite hang" sh -c 'grep -q ok-a "$1" && grep -q ok-c "$1"' _ "$D.out"
  sleep 0.5
  check "runner $mode: hung suite's descendants killed" sh -c '! kill -0 "$(cat "$1/bg.pid")" 2>/dev/null && ! kill -0 "$(cat "$1/fg.pid")" 2>/dev/null' _ "$D"
  kill "$(cat "$D/bg.pid" 2>/dev/null)" "$(cat "$D/fg.pid" 2>/dev/null)" 2>/dev/null || true
done

# TERM to the runner kills the running suites and exits 143
D=$ROOT/rn-term; mk_suites "$D" hanging
printf '#!/bin/bash\nsleep 61 &\necho $! > "%s/b.pid"\nwait\n' "$D" > "$D/b.test.sh"
HARNESS_TESTS_DIR="$D" /bin/bash "$RUNNER" --test > "$D.out" 2>&1 &
RP=$!
i=0; while [ ! -s "$D/b.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
kill -TERM "$RP"
watchdog "$RP"
wait "$RP"; TRC=$?
unwatch
check "runner: TERM exits 143" [ "$TRC" -eq 143 ]
sleep 0.5
check "runner: TERM kills suite children" sh -c '! kill -0 "$(cat "$1/b.pid")" 2>/dev/null' _ "$D"
kill "$(cat "$D/b.pid")" 2>/dev/null || true
check "runner: HARNESS_TESTS_DIR notice names dir and wiki-lint skip" sh -c 'grep -q "HARNESS_TESTS_DIR set: running suites from $1; wiki-lint skipped" "$2"' _ "$D" "$D.out"

# HUP to the runner behaves like TERM: suites killed, exit 129
D=$ROOT/rn-hup; mk_suites "$D" hanging
printf '#!/bin/bash\nsleep 61 &\necho $! > "%s/b.pid"\nwait\n' "$D" > "$D/b.test.sh"
HARNESS_TESTS_DIR="$D" /bin/bash "$RUNNER" --test > "$D.out" 2>&1 &
RP=$!
i=0; while [ ! -s "$D/b.pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
check "runner: HUP test saw the suite start (b.pid written)" [ -s "$D/b.pid" ]
kill -HUP "$RP"
watchdog "$RP"
wait "$RP"; HRC=$?
unwatch
check "runner: HUP exits 129" [ "$HRC" -eq 129 ]
sleep 0.5
check "runner: HUP kills suite children" sh -c '! kill -0 "$(cat "$1/b.pid")" 2>/dev/null' _ "$D"
kill "$(cat "$D/b.pid")" 2>/dev/null || true

# a finished suite's .pid file is removed by run_one itself, so kill_all cannot hit a reused pid.
# The runner's poll loop (and its report() backstop) only runs after `sleep 0.2`: a shim makes that
# sleep 2s, so only run_one's own rm can remove a.pid within b's 1.2s window.
D=$ROOT/rn-pid; mkdir -p "$D/tmp" "$D/shim"
printf '#!/bin/bash\nif [ "$1" = 0.2 ]; then exec /bin/sleep 2; fi\nexec /bin/sleep "$@"\n' > "$D/shim/sleep"
chmod +x "$D/shim/sleep"
printf '#!/bin/bash\n/bin/sleep 0.3\nexit 0\n' > "$D/a.test.sh"
cat > "$D/b.test.sh" <<EOS
#!/bin/bash
i=0
while [ \$i -lt 12 ]; do
  for t in "$D"/tmp/harness-tests.*; do
    if [ -f "\$t/a.rc" ] && [ ! -e "\$t/a.pid" ]; then echo gone > "$D/result"; exit 0; fi
  done
  /bin/sleep 0.1; i=\$((i+1))
done
echo stuck > "$D/result"
EOS
guard run_runner "$D" TMPDIR="$D/tmp" PATH="$D/shim:$PATH"
probe_err "$(cat "$D.out")"
check "runner: finished suite's pid file removed while others run" grep -qx gone "$D/result"

# runner discovers suites by glob: hyphenated names run, helper files (no .test.sh) do not
D=$ROOT/rn-glob; mk_suites "$D"
printf '#!/bin/bash\necho ok-hy\n' > "$D/x-y.test.sh"
printf 'echo helper-ran\n' > "$D/x-lib.sh"
HARNESS_TESTS_DIR="$D" /bin/bash "$RUNNER" --test > "$D.out" 2>&1
check "runner glob: hyphenated suite runs" grep -qx '=== x-y ===' "$D.out"
check "runner glob: helper not run" not_grep helper-ran "$D.out"
check "runner: no hardcoded suite list" not_grep 'names="gate' "$RUNNER"

printf '{"model":"keep"}\n' > "$CLAUDE_DIR/settings.json"
run_install
check "fresh install writes no agent key" [ "$(jq -r '.agent // "none"' "$S")" = none ]
check "end note mentions harness init" grep -q "harness init" "$T/out.txt"

# --- attribution (#307): owned keys set only when unset; a non-object or custom value is kept ---
attr_case() { # NAME SETTINGS-JSON: install twice in a fresh dir; sets AD (dir), AS (settings), RC, RC2, SAME (2nd run left settings unchanged)
  AD=$(newdir "attr-$1"); mkdir -p "$AD/claude"; AS="$AD/claude/settings.json"; printf '%s\n' "$2" > "$AS"
  install_in "$AD"; local before; before=$(jq -S . "$AS" 2>/dev/null)
  cp "$AD/out.txt" "$AD/out1.txt"; install_in "$AD"; RC2=$RC
  [ "$(jq -S . "$AS" 2>/dev/null)" = "$before" ] && SAME=1 || SAME=0
  RC=0; [ -s "$AD/claude/agents/analyst.md" ] || [ -L "$AD/claude/agents/analyst.md" ] || RC=1
}
for v in false true '"x"' 7 '["a"]'; do
  attr_case "nonobj-$(printf '%s' "$v" | tr -c 'a-z0-9' _)" "{\"attribution\":$v,\"model\":\"m\"}"
  check "attribution $v: rc 0, links made" [ "$RC$RC2" = 00 ]
  check "attribution $v: value untouched" [ "$(jq -c .attribution "$AS")" = "$v" ]
  check "attribution $v: warning names the value" grep -qF "install: kept attribution (not an object: $v)" "$AD/out1.txt"
  check "attribution $v: other keys and hooks merged" jqt '.promptCacheTtl == "1h" and .model == "m" and (.hooks.PreToolUse | length) == 1' "$AS"
  check "attribution $v: reinstall changes nothing" [ "$SAME" -eq 1 ]
done
attr_case custom '{"attribution":{"commit":"Co-Authored-By: me","pr":"PR by me","extra":1}}'
check "custom attribution: rc 0" [ "$RC" -eq 0 ]
check "custom attribution: strings and extra kept, sessionUrl added" [ "$(jq -cS .attribution "$AS")" = '{"commit":"Co-Authored-By: me","extra":1,"pr":"PR by me","sessionUrl":false}' ]
check "custom attribution: warns for commit" grep -qF 'install: kept attribution.commit (custom value)' "$AD/out1.txt"
check "custom attribution: warns for pr" grep -qF 'install: kept attribution.pr (custom value)' "$AD/out1.txt"
check "custom attribution: reinstall changes nothing" [ "$SAME" -eq 1 ]
attr_case partial '{"attribution":{"extra":1}}'
check "partial attribution: owned keys added, extra kept" [ "$(jq -cS .attribution "$AS")" = '{"commit":"","extra":1,"pr":"","sessionUrl":false}' ]
check "partial attribution: no warning" [ "$(grep -c 'install: kept' "$AD/out1.txt")" -eq 0 ]
check "partial attribution: reinstall changes nothing" [ "$SAME" -eq 1 ]
attr_case null '{"attribution":null}'
check "null attribution: object created" [ "$(jq -cS .attribution "$AS")" = '{"commit":"","pr":"","sessionUrl":false}' ]
check "null attribution: reinstall changes nothing" [ "$SAME" -eq 1 ]
attr_case absent '{}'
check "absent attribution: object created" [ "$(jq -cS .attribution "$AS")" = '{"commit":"","pr":"","sessionUrl":false}' ]
check "absent attribution: reinstall changes nothing" [ "$SAME" -eq 1 ]
attr_case suA '{"attribution":{"sessionUrl":true}}'
check "sessionUrl true kept" [ "$(jq -c .attribution.sessionUrl "$AS")" = true ]
check "sessionUrl true warns" grep -qF 'install: kept attribution.sessionUrl (custom value)' "$AD/out1.txt"
attr_case suB '{"attribution":{"sessionUrl":false}}'
check "sessionUrl false kept as is" [ "$(jq -c .attribution.sessionUrl "$AS")" = false ]
check "sessionUrl false: no warning" [ "$(grep -c 'install: kept' "$AD/out1.txt")" -eq 0 ]

# --- argument check (#452): unknown or extra arguments install nothing --------------------------
# arg_run ARGS...: install.sh in a fresh fake home (no CLAUDE_DIR/BIN_DIR), stdout and stderr apart
# (never piped to head). HARNESS_TESTS_DIR is a scratch dir so a `--test` that gets through stays small.
arg_run() {
  AH=$(mktemp -d "$ROOT/args.XXXXXX"); mkdir "$AH/home" "$AH/suites"
  printf '#!/bin/bash\necho suite-ran\n' > "$AH/suites/a.test.sh"
  env -u CLAUDE_DIR -u BIN_DIR HOME="$AH/home" HARNESS_TESTS_DIR="$AH/suites" HARNESS_TEST_LOG="$AH/log" \
    HARNESS_UNINSTALL_PS=/dev/null /bin/bash "$REPO/install.sh" "$@" >"$AH/out" 2>"$AH/err"
  ARC=$?
  OUT="rc=$ARC out=$(cat "$AH/out") err=$(cat "$AH/err")"
}
untouched() { [ -z "$(ls -A "$AH/home")" ]; }
for a in --help -h; do
  arg_run "$a"
  check "args $a: exit 0" [ "$ARC" -eq 0 ]
  check "args $a: usage on stdout" grep -q '^usage: install.sh' "$AH/out"
  check "args $a: usage names --test" grep -qF 'install.sh --test' "$AH/out"
  check "args $a: usage names --uninstall" grep -qF 'install.sh --uninstall [--dry-run] [--force]' "$AH/out"
  check "args $a: nothing on stderr" [ ! -s "$AH/err" ]
  check "args $a: nothing created" untouched
done
# bad_args LABEL ARGS...: one error line plus usage on stderr, exit 1, nothing created or run
bad_args() {
  local l=$1; shift
  arg_run "$@"
  check "args $l: exit 1" [ "$ARC" -eq 1 ]
  check "args $l: error line first" grep -q '^install: unknown argument' <(head -n 1 "$AH/err")
  check "args $l: usage on stderr" grep -q '^usage: install.sh' "$AH/err"
  check "args $l: nothing on stdout" [ ! -s "$AH/out" ]
  check "args $l: nothing created" untouched
}
bad_args "--bogus" --bogus
bad_args "bare word" install
bad_args "empty string" ""
bad_args "--dry-run alone" --dry-run
bad_args "--force alone" --force
bad_args "--test x" --test x
bad_args "--help --test" --help --test
bad_args "-h x" -h x
bad_args "--uninstall --bogus" --uninstall --bogus
bad_args "--uninstall --help" --uninstall --help
bad_args "--uninstall --dry-run x" --uninstall --dry-run x
# the accepted forms still work
arg_run
check "args none: exit 0" [ "$ARC" -eq 0 ]
check "args none: installs" [ -L "$AH/home/.local/bin/harness" ]
arg_run --test
check "args --test: runs the suites" [ "$ARC/$(grep -c '^suite-ran$' "$AH/out")" = 0/1 ]
for a in "--uninstall" "--uninstall --dry-run" "--uninstall --force" "--uninstall --force --dry-run"; do
  arg_run $a
  check "args $a: accepted" [ "$ARC/$(grep -c '^nothing to remove$' "$AH/out")" = 0/1 ]
done

check_probe_stderr
echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
