#!/bin/bash
# Tests for install.sh. Run: /bin/bash tests/install.test.sh
set -u
. "$(dirname "$0")/harness-lib.sh"
OUT=""
REPO=$(cd "$HERE/.." && pwd)

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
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
for s in analyze implement review korean-writing; do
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
check "moved: premise: dangling links exist" [ "$(find "$T12/claude" "$T12/bin" -type l ! -exec test -e {} \; -print | wc -l | tr -d ' ')" -ge 12 ]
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
KW="$REPO/claude/skills/korean-writing/SKILL.md"
check "skill korean-writing name" [ "$(sed -n 's/^name: *//p' "$KW" | head -1)" = korean-writing ]
check "skill korean-writing has description" grep -q '^description: ' "$KW"
kw_in_scope() { [ -f "$KW" ] && not_grep -i 'conductor only' "$KW"; }
check "skill korean-writing is not conductor only" kw_in_scope
for s in analyze implement review; do
  SK="$REPO/claude/skills/$s/SKILL.md"
  check "skill $s exists" [ -f "$SK" ]
  check "skill $s name matches dir" [ "$(sed -n 's/^name: *//p' "$SK" | head -1)" = "$s" ]
  check "skill $s says conductor only" grep -qi 'conductor only' "$SK"
  check "skill $s no context fork" not_grep '^context: *fork' "$SK"
  check "skill $s has worker opt-out" grep -q 'HARNESS_ROLE=worker' "$SK"
done
check "analyst prompt forbids deleting files" grep -q "Never delete, move or rewrite files" "$REPO/claude/agents/analyst.md"
check "skill analyze targets analyst" grep -q 'harness ask analyst' "$REPO/claude/skills/analyze/SKILL.md"
check "skill implement targets implementer" grep -q 'ask implementer' "$REPO/claude/skills/implement/SKILL.md"
# CLAUDE.md, .claude/CLAUDE.md and CLAUDE.local.md hide AGENTS.md from Claude Code (wiki: troubleshooting/agents-md-ignored-when-claude-md-exists.md)
for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do
  check "no $f in the repo: it hides AGENTS.md, see docs/wiki/troubleshooting/agents-md-ignored-when-claude-md-exists.md" [ ! -e "$REPO/$f" ]
done
# this repo's AGENTS.md carries the harness rules block, equal to the template init writes (#243)
agents_block() { awk '$0=="<!-- harness:rules end -->"{s=0} s{print} $0=="<!-- harness:rules begin -->"{s=1}' "$REPO/AGENTS.md"; }
check "AGENTS.md has one rules begin and one end marker" bash -c '[ "$(grep -cxF "<!-- harness:rules begin -->" "$1")" = 1 ] && [ "$(grep -cxF "<!-- harness:rules end -->" "$1")" = 1 ]' _ "$REPO/AGENTS.md"
check "AGENTS.md rules block equals claude/templates/agents-rules.md" cmp -s <(agents_block) "$REPO/claude/templates/agents-rules.md"
check "skill review targets reviewer" grep -q 'harness ask reviewer' "$REPO/claude/skills/review/SKILL.md"
check "skill review demands VERDICT" grep -q 'VERDICT' "$REPO/claude/skills/review/SKILL.md"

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
OUT=$(cd "$HW" && env -u HARNESS_ROLE PATH=/usr/bin:/bin /bin/bash "$RESUME" </dev/null 2>&1); RC=$?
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
printf '%s' "$IN" | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY"; RC=$?
check "notify rc 0" [ "$RC" -eq 0 ]
check "notify calls osascript with title and message" grep -q 'display notification "Claude needs your \\"permission\\"" with title "Claude: my-folder"' "$ROOT/osa.args"
rm -f "$ROOT/osa.args"
printf '%s' "$IN" | sed 's/conductor/analyst/' | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY"; RC=$?
check "notify silent for another agent_type" [ ! -e "$ROOT/osa.args" ]
check "notify other-agent rc 0" [ "$RC" -eq 0 ]
printf '%s' "$IN" | sed 's/"agent_type":"conductor",//' | env -u HARNESS_ROLE PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY"
check "notify silent without agent_type" [ ! -e "$ROOT/osa.args" ]
printf '%s' "$IN" | HARNESS_ROLE=worker PATH="$NB:$JQD:/usr/bin:/bin" /bin/bash "$NOTIFY"
check "notify conductor with inherited HARNESS_ROLE=worker still notifies" [ -e "$ROOT/osa.args" ]
rm -f "$ROOT/osa.args"
NO=$ROOT/noosa; mkdir -p "$NO"; for c in jq cat tr sed; do ln -sf "$(command -v $c)" "$NO/$c"; done
printf '%s' "$IN" | env -u HARNESS_ROLE PATH="$NO" /bin/bash "$NOTIFY"; RC=$?
check "notify without osascript rc 0" [ "$RC" -eq 0 ]
check "notify without osascript makes no call" [ ! -e "$ROOT/osa.args" ]
# the prompts state the review scope and the Major-only verdict rule
check "reviewer FAIL only for Critical/Major" grep -q 'Minor.*never FAIL\|FAIL only' "$REPO/claude/agents/reviewer.md"
check "conductor: unhandled items filed with --label follow-up" grep -qF -- 'gh issue create --label follow-up --title' "$REPO/claude/agents/conductor.md"
check "conductor: task query excludes wiki and follow-up" grep -qF -- '-label:wiki -label:follow-up' "$REPO/claude/agents/conductor.md"
check "conductor: a FAIL-reviewed PR is never called mergeable" grep -qF 'a PR whose last review is FAIL is never called mergeable (the gate does not cover that)' "$REPO/claude/agents/conductor.md"
check "review skill: no PR before a passing re-review" grep -qF 'no PR while the last review of the head is FAIL' "$REPO/claude/skills/review/SKILL.md"
check "conductor: PR example names the head right after create" grep -qF 'gh pr create --head <branch> --title' "$REPO/claude/agents/conductor.md"
check "conductor: a review FAIL is fixed and re-reviewed without asking" grep -qF 'however many rounds it takes; open the PR when the review passes' "$REPO/claude/agents/conductor.md"
# fewer issues (#441, decision 0023): Minors fixed in the same PR, needs-user, other design after two same-class FAILs.
# Prompt lines wrap, so the sentences are matched on the whitespace-joined file.
joined() { tr '\n' ' ' < "$REPO/$1" | tr -s ' '; }
says() { grep -qF -- "$2" <<<"$(joined "$1")"; }
check "conductor: watches the PR checks, a failed check goes to the implementer, no CI leaves the other merge rules (#483)" says claude/agents/conductor.md '`gh pr checks <n> --watch`; a failed check goes to the implementer like a verify failure. "no checks reported" (exit 1) twice, a minute apart, means the repository has no CI: the other merge rules decide.'
C=claude/agents/conductor.md R=claude/skills/review/SKILL.md
for f in "$C" "$R"; do
  check "$f: Minor and Style fixed once in the same PR (#441)" says "$f" 'send the reviewer'"'"'s Minor and `Style` items together, once, to the implementer (`--keep`)'
  check "$f: delta re-review on code, test, prompt or skill changes (#441)" says "$f" 'e-review (delta: the fix commits only) only when that fix changes code, tests, or an agent prompt or skill (`claude/agents/`, `claude/skills/`, `AGENTS.md`)'
  check "$f: FAIL round carries Minor and Style (#441)" says "$f" 'Minor and `Style` items in the same fix brief'
  check "$f: later passing review's Style sent once, no review (#441)" says "$f" '`Style` items go once more to the implementer, with no further review'
  check "$f: one Minor round per PR (#441)" says "$f" 'One Minor round per PR'
  check "$f: left-over Minors become one follow-up issue (#441)" says "$f" 'become one `follow-up` issue'
  check "$f: same class twice, /analyze another design (#441)" says "$f" 'finding of the same class (what is wrong, not `file:line`), send no further fix within that design: first `/analyze` a design in which that class cannot occur, then show it to the user as a plan and wait for approval'
done
# every PR is reviewed unless it changes only docs/ Markdown or README.md files (#459).
check "conductor: review before every PR, docs-only exception (#459)" says "$C" 'Run `/review` before every PR, except one that changes only Markdown under `docs/` or `README.md` files: it goes to the PR after the implementer'"'"'s lint/test.'
check "review skill: every PR, docs-only exception (#459)" says "$R" 'Run it before every PR, except one that changes only Markdown under `docs/` or `README.md` files: it goes to the PR after the implementer'"'"'s lint/test.'
check "implement skill: every PR, docs-only exception (#459)" says claude/skills/implement/SKILL.md 'Follow with `/review` before the PR, except when the PR changes only Markdown under `docs/` or `README.md` files: open that PR after the implementer'"'"'s lint/test pass'
check "conductor: Loop names the same review scope (#459)" says "$C" '`/review` (verify; skipped only for a PR that changes only Markdown under `docs/` or `README.md` files)'
check "no old review scope in claude/, hooks included (#459)" bash -c '! grep -rqiE "big tasks only|small tasks have no review" "$1"' _ "$REPO/claude"
for f in "$C" "$R" AGENTS.md claude/templates/agents-rules.md; do
  check "$f: names needs-user (#441)" says "$f" 'needs-user'
done
for f in "$C" "$R" claude/agents/reviewer.md; do
  check "$f: no per-review-round issue (#441)" bash -c '! grep -qF "per review round" "$1"' _ "$REPO/$f"
done
check "AGENTS.md: Minor and Style fixed in the same PR (#441)" says AGENTS.md 'Review Minor and Style items are fixed in the same PR'
check "conductor: follow-up list includes items waiting for the user (#441)" says "$C" '`follow-up` is for a harness-found item the PR cannot absorb: flake records, out-of-scope bugs, reminders, the Minors left after the Minor round, and items that wait for the user (a deferred decision, a needed user action)'
for f in AGENTS.md claude/templates/agents-rules.md; do
  check "$f: follow-up list (#441)" says "$f" 'becomes an issue labelled `follow-up`, at once: flake records, out-of-scope bugs, reminders, Minors left after that round, and items that wait for the user (a deferred decision, a needed user action)'
done
check "conductor: needs-user set on create with --label (#441)" says "$C" 'on create: `--label follow-up --label needs-user`'
check "conductor: needs-user added to an existing issue with edit (#441)" says "$C" '`gh issue edit <n> --add-label needs-user`'
check "review skill: needs-user set on create with --label (#441)" says "$R" 'plus `--label needs-user`'
check "conductor: 14-day close skips needs-user (#441)" says "$C" 'for 14 days as not planned, one-line reason; never one that carries `needs-user`'
# exit codes 2-6 (#460): harness prints the next: lines (behaviour: headless*.test.sh, harness.test.sh); the prompt keeps the judgment.
check "conductor: exit code section points at the next: lines (#460)" says "$C" '- Follow the `next:` lines `harness` prints; where a line says '"'"'your call'"'"', decide; when an exit 2-6 of `ask`, `wait` or `report` prints none, ask the analyst rather than guess.'
check "conductor: the next: pointer is scoped to exit 2-6 of ask, wait, report (#460)" bash -c '! grep -qF "when none is printed" "$1"' _ "$REPO/claude/agents/conductor.md"
check "conductor: the lost exit status bullet stays (#460)" says "$C" '- `-1` ("exit code unknown")'
check "harness: the review FAIL next: line points at the repeated-FAIL rule (#441, #460)" grep -qF "see the prompt's review rules for Minor, Style and repeated FAILs" "$REPO/bin/harness"
gone() { ! says "$1" "$2"; }
check "implement skill: no copy of the prompt's verify-failure ask rule (#460)" gone claude/skills/implement/SKILL.md 'rounds fail at the same step with the same error'
for s in 'a tool call was denied and no report' 'worker finished without a report' 'still working: the ask outlived' 'Do not resend.' 'subscription usage limit' 'leave `.pending` alone' 'verification failed: the implementer gave up' '(after two same-class FAILs, `/analyze` comes first)' 'nothing for the implementer to fix'; do
  check "conductor: moved exit sentence gone: $s (#460)" gone "$C" "$s"
done
check "analyze skill: no copy of the exit 4 line (#460)" gone claude/skills/analyze/SKILL.md 'for exit 4'
check "implement skill: no copy of the exit 5 line (#460)" gone claude/skills/implement/SKILL.md 'send the printed failure back'
check "review skill: no copy of the missing-VERDICT line (#460)" gone "$R" 'ask it to rewrite the report ending with one'
check "conductor: user reads needs-user issues (#441)" says "$C" 'The user reads `gh issue list --label needs-user`'
check "conductor: needs-user removed after the user acted (#441)" says "$C" '`gh issue edit <n> --remove-label needs-user`'
check "conductor: ask list names the other design's plan and a plan change (#441)" says "$C" 'the plan for another design after two same-class FAILs, a finding whose fix changes the approved plan'
check "review skill: otherwise ask only on a plan change (#441)" says "$R" 'Otherwise ask the user (`AskUserQuestion`) only when fixing a finding needs a change to the approved plan'
check "review skill: brief lists earlier rounds' findings (#441)" says "$R" '**Earlier rounds**'
check "reviewer: same class as an earlier round is reported (#441)" says claude/agents/reviewer.md 'is of the same class as one of them (what is wrong, not `file:line`), say so in the report, and say whether a design exists in which that class cannot occur'
check "0023: re-review on prompt or skill changes too (#441)" says docs/wiki/decisions/0023-minors-in-the-same-pr.md 'only when that fix changes code, tests, or an agent prompt or skill'
check "0020: follow-up list marked narrowed by 0023 (#441)" says docs/wiki/decisions/0020-issue-kinds.md 'list narrowed by [0023](0023-minors-in-the-same-pr.md) to what a PR cannot absorb: flake records, out-of-scope bugs, reminders, left-over Minors, items that wait for the user'
check "0023: follow-up list (#441)" says docs/wiki/decisions/0023-minors-in-the-same-pr.md '`follow-up` is for an item the harness found that the PR cannot absorb: flake records, out-of-scope bugs, reminders, the left-over Minors of rule 1, and items that wait for the user (a deferred decision, a needed user action)'
check "0023: a harness-found item for the user gets both labels (#441)" says docs/wiki/decisions/0023-minors-in-the-same-pr.md 'A harness-found one carries both `follow-up` and `needs-user`'
check "0023: a brief that asks for the advisor wins in a fix round (#441)" says docs/wiki/decisions/0023-minors-in-the-same-pr.md 'a brief that says to consult it wins, in a fix round too; without that, the implementer does not call it in a fix round'
# shorter fix rounds (#446): no rerun before verify; a report error the conductor can name is fixed before review.
check "implementer prompt: harness-verify run counts as the affected-suite pass (#446)" says claude/agents/implementer.md 'and pass those before you commit, except when `harness-verify run` comes next (commit, run it on the clean tree, push): that run counts as their pass, so rerun a suite to see it pass only while debugging a failure.'
check "AGENTS.md: suites pass before a push, not before a commit (#446)" says AGENTS.md 'all must pass before a push.'
for f in "$C" "$R"; do
  check "$f: a named report error is fixed before /review (#446)" says "$f" 'An error you can name in an implementer report (a wrong fact, a statement that disagrees with the brief or the issue, a rule breach that left a wrong result) goes to the implementer (`--keep`) before `/review`: wait for the fix, and never hand a known error to the reviewer.'
done
check "korean-writing checklist: sentence length is measured (#446)" says claude/skills/korean-writing/SKILL.md '- Before you finish, split each Korean paragraph you wrote or changed into sentences at the ending `.`, `?` or `!`, count the characters of each and split every sentence over 60; one that is long only because of a path or a command may stay. - Is any sentence wordy?'
check "reviewer: Style never affects the VERDICT" grep -qF 'and never affect the VERDICT' "$REPO/claude/agents/reviewer.md"
check "reviewer: Style bullets do not count toward the line limit" grep -qF 'Style bullets do not count toward the report'"'"'s line limit' "$REPO/claude/agents/reviewer.md"
check "AGENTS.md: a PR that does not close its issue writes Refs #N" grep -qF 'writes `Refs #N`' "$REPO/AGENTS.md"
check "README: a PR that does not close its issue writes Refs #N" grep -qF 'issue를 닫지 않는 PR은 `Refs #N`' "$REPO/README.md"
for _f in analyst implementer reviewer; do
  check "$_f prompt: report names denied tool calls" grep -qF 'If a tool call was denied, name what was denied and what you did instead (or that you did nothing).' "$REPO/claude/agents/$_f.md"
done
check "conductor: verify failure asked only after two consecutive rounds, same step and error" grep -qF 'two consecutive `/implement` rounds fail at the same step with the same error' "$REPO/claude/agents/conductor.md"
check "harness: the verify FAIL next: line names two consecutive rounds, same step and error" grep -qF 'two consecutive /implement rounds fail at the same step with the same error' "$REPO/bin/harness"
check "conductor: ask list names the repeated verify failure" grep -qF "a verify failure that repeats (exit 5)" "$REPO/claude/agents/conductor.md"
check "no old two-FAIL rule in claude/" bash -c '! grep -rEq "consecutive (review )?FAILs|2 such rounds|2 failed rounds" "$1"' _ "$REPO/claude"
check "conductor: prompt and skill edits are big tasks" grep -qF 'an agent prompt or skill change' "$REPO/claude/agents/conductor.md"
check "conductor: merges only on the user's word (#413)" grep -qF 'Merge only when the user told you to in this conversation' "$REPO/claude/agents/conductor.md"
check "conductor: merge is --squash, never --admin or -d" grep -qF '`gh pr merge <n> --squash`, never `--admin`, never `-d`' "$REPO/claude/agents/conductor.md"
check "conductor: no merge after a FAIL or without a needed review (#459)" grep -qF 'Never merge a PR whose last review is FAIL, or that needs a review and has none' "$REPO/claude/agents/conductor.md"
check "conductor: no merge while a check fails or is pending (#483)" grep -qF 'or that has a failing or pending check' "$REPO/claude/agents/conductor.md"
check "no protection claim next to suite; no suite name in machine-wide prompts (#483)" bash -c 'r="suite[^.]{0,60}(required|필수|protect)|(required|필수|protect)[^.]{0,60}suite"; t=$(cat "$1" "$2" "$3") && p=$(cat "$4"/agents/*.md "$4"/skills/*/SKILL.md) && ! tr "\n#" "  " <<<"$t" | grep -qiE "$r" && ! grep -qF "\`suite\`" <<<"$p"' _ "$REPO/AGENTS.md" "$REPO/README.md" "$REPO/.github/workflows/ci.yml" "$REPO/claude"
check "conductor: harness ask Bash description form (#368)" grep -qF '`<agent> <Title-ko> (#issue)`' "$REPO/claude/agents/conductor.md"
check "conductor: no-issue description leaves out (#issue)" grep -qF 'leaving out `(#issue)` when the task has no issue' "$REPO/claude/agents/conductor.md"
check "conductor: harness wait gets the same description" grep -qF 'give `harness wait` the same description' "$REPO/claude/agents/conductor.md"
for sk in analyze implement review; do
  check "$sk skill: harness ask Bash description form (#373)" grep -qF '`description`: `<agent> <Title-ko> (#issue)`' "$REPO/claude/skills/$sk/SKILL.md"
done
check "one placeholder name <agent> in conductor.md and skills" bash -c '! grep -qE "<role>|<worker>" "$1"/agents/conductor.md "$1"/skills/*/SKILL.md' _ "$REPO/claude"
check "no 'worker band shows' in prompts and skills (#377)" bash -c '! grep -rqF "worker band shows" "$1"' _ "$REPO/claude"
for f in agents/analyst agents/implementer agents/reviewer; do
  check "$f prompt: /workers pane shows the Bash description (#377)" grep -qF 'the `/workers` pane shows it as the current action' "$REPO/claude/$f.md"
done
check "agents/conductor: /workers pane shows Title-ko and step names (#377)" grep -qF 'the `/workers` pane shows `Title-ko` and the step names' "$REPO/claude/agents/conductor.md"
for sk in analyze implement review; do
  check "$sk skill: /workers pane shows Title-ko and step names (#377)" grep -qF 'the `/workers` pane shows `Title-ko` and the step names' "$REPO/claude/skills/$sk/SKILL.md"
  check "$sk skill: band shows step/total (#377)" grep -qF 'the band shows `step/total`' "$REPO/claude/skills/$sk/SKILL.md"
done
check "work-folders: band is one summary line, not one row per folder (#377)" bash -c '! grep -qF "one row per folder" "$1"' _ "$REPO/docs/wiki/how-to/work-folders.md"
# the question rule is checked on the bullet joined into one line (a phrase may wrap)
QB=$(sed -n '/^- Questions:/,/^$/p' "$REPO/claude/agents/conductor.md" | tr '\n' ' ' | tr -s ' ')
check "conductor question rule: headline: no idle gap" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'leave no idle gap between a question, the work it unblocks and the next question'
check "conductor question rule: collect every question for the piece of work" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'collect every question you must ask for this piece of work'
check "conductor question rule: ask them together in one AskUserQuestion call" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'ask them together: one `AskUserQuestion` call'
check "conductor question rule: up to 4 questions per call" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'up to 4 questions'
check "conductor question rule: fifth question goes in the next call, no work between" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'a fifth goes in the next call with no work in between'
check "conductor question rule: non-blocking question waits" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'does not block the work waits: keep working'
check "conductor question rule: non-blocking question asked by the PR or report" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'at the latest before the PR or the final report'
check "conductor question rule: non-blocking question asked with the others at the next stop" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'ask it with the others at the next stop'
check "conductor question rule: questions come from the plan and the reports" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" '(from the plan and the reports)'
check "conductor question rule: option carries result and cost in one line" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'result and cost in one line'
check "conductor question rule: recommended option first with (권장)" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'recommended option first with "(권장)"'
check "conductor question rule: never list questions in plain text" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'never list questions in plain text'
check "conductor question rule: never ask a question twice" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'Never ask a question twice'
check "conductor question rule: counter-question: answer and wait for the reply" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'answer a counter-question and wait for the reply'
check "conductor question rule: dismissed or no choice" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'when the user dismisses a question or replies without choosing'
check "conductor question rule: do what the reply says" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'do what the reply says'
check "conductor question rule: left open: go on with the recommended option" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'for what it leaves open, go on with the recommended option'
check "conductor question rule: proceed only if it can be undone" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'if that can be undone'
check "conductor question rule: say so when proceeding" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'undone, and say so'
check "conductor question rule: exceptions list: plan approval, merge, release, deletion" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" '(plan approval, merge, release and deletion'
check "conductor question rule: exceptions wait for an explicit answer" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'wait for an explicit answer)'
check "conductor question rule: answers recorded on the issue in one comment" bash -c 'printf %s "$1" | grep -qF -- "$2"' _ "$QB" 'Record the answers on the issue in one comment'
check "conductor: no one-topic-at-a-time rule" bash -c '! grep -qF "one topic at a time" "$1"' _ "$REPO/claude/agents/conductor.md"
check "conductor: no needs-decision label rule" bash -c '! grep -qF "needs-decision" "$1"' _ "$REPO/claude/agents/conductor.md"
check "conductor: suggests /clear when a piece of work ends (#276)" grep -qF 'end the report with one line' "$REPO/claude/agents/conductor.md"
check "conductor: updates goal.md before suggesting /clear (#276)" grep -qF 'update `goal.md`, then end the report' "$REPO/claude/agents/conductor.md"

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
check "runner: finished suite's pid file removed while others run" grep -qx gone "$D/result"

# runner discovers suites by glob: hyphenated names run, helper files (no .test.sh) do not
D=$ROOT/rn-glob; mk_suites "$D"
printf '#!/bin/bash\necho ok-hy\n' > "$D/x-y.test.sh"
printf 'echo helper-ran\n' > "$D/x-lib.sh"
HARNESS_TESTS_DIR="$D" /bin/bash "$RUNNER" --test > "$D.out" 2>&1
check "runner glob: hyphenated suite runs" grep -qx '=== x-y ===' "$D.out"
check "runner glob: helper not run" not_grep helper-ran "$D.out"
check "runner: no hardcoded suite list" not_grep 'names="gate' "$RUNNER"

# agent prompts: review worktrees are non-temp siblings, removed before the report (#92, #207)
check "reviewer prompt: review worktree is a non-temp sibling" grep -qF 'git worktree add ../<repo>-review-<short-sha> <rev>' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: base worktree is a non-temp sibling" grep -qF '../<repo>-review-base-<short-sha>' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: no worktree under a temp dir" grep -qF 'Never put a worktree under a temp directory' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: worktrees removed, only own" grep -qF 'Remove every worktree you created before the report' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: no in-place checkout" grep -qF 'Never check out another revision in the checkout you were started in' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: no timing clause" bash -c '! grep -qF "never while a suite runs" "$1"' _ "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: changed behaviour needs a test failing on base" grep -qF 'and such a diff needs at least one' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: cd deny wording" grep -qF 'can be denied by the Read deny rules' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: base-fail only for changed behaviour" grep -qF 'A test for behaviour the diff changes must fail on' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: document opinions are Minor" grep -qF 'what a document should add or say better' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: checkout is the tree under review or the live install" grep -qF 'it is the tree under review or the live install' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: rewritten rules compared with source" grep -qF 'compare each rewritten item and each citation with its source sentence' "$REPO/claude/agents/reviewer.md"
check "implementer prompt: foreign temp worktree is not removed" grep -qF 'do not remove it (it belongs to another session)' "$REPO/claude/agents/implementer.md"
check "reviewer prompt: guard assertion must be shown able to fail" grep -qF 'may pass on base, but show it can fail: remove or invert the code it guards' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: guard check passing without the guard is a finding" grep -qF 'a new or changed check that still passes without the guarded code is a finding' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: guard-check mutant runs in a sibling worktree" grep -qF 'a mutant, in a review worktree you create as in the next line, removed afterwards' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: severity list rates guard checks" grep -qF 'would be a likely bug that no other test catches' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: covered guard check is Minor" grep -qF 'would be no likely bug, or one another test catches' "$REPO/claude/agents/reviewer.md"
check "reviewer prompt: has-pass before the suite (#480)" says claude/agents/reviewer.md 'run `harness-verify has-pass <sha>` from the start folder first'
check "reviewer prompt: has-pass exit 0 runs no suite (#480)" says claude/agents/reviewer.md 'Exit 0: write the command and its result under Verification ("suite not rerun") and run no suite.'
check "reviewer prompt: has-pass exit 1 or 2 runs the suite (#489)" says claude/agents/reviewer.md 'Exit 1 or 2: `run all`.'
check "reviewer prompt: run all exit 2 is only a note (#489)" says claude/agents/reviewer.md '(its exit 2, no `main` or `master`, is only a note)'
check "reviewer prompt: uncommitted changes skip has-pass and run the suite (#480)" says claude/agents/reviewer.md 'uncommitted changes in the tree under review: skip `has-pass` (it cannot check them) and run `harness-verify run all`.'
check "reviewer prompt: a run all from those cases runs in the folder holding that tree (#480)" says claude/agents/reviewer.md 'A `run all` from either case above runs in the folder holding exactly that tree, or else in a sibling review worktree'
check "reviewer prompt: base-fail and mutant checks only for five paths (#481)" says claude/agents/reviewer.md 'Only when the diff touches `claude/hooks/`, `bin/harness-verify`, `claude/agents/`, `claude/skills/` or `AGENTS.md`: A test for behaviour'
# false statements (#470): Minor in docs/, README.md and code comments; Major where an agent or user acts on the text.
RV=claude/agents/reviewer.md
check "reviewer prompt: false statement in other prompts and printed text is Major (#470)" says "$RV" 'would be a likely bug that no other test catches; a false or stale statement in a document or prompt outside the Minor places below (such as `claude/agents/`, `claude/skills/`, `AGENTS.md`, `claude/templates/`) or in text a program prints for an agent or user to act on (such as `next:` lines, usage text, gate deny reasons, error messages)), Minor'
check "reviewer prompt: false sentence in docs, README or comment is Minor (#470)" says "$RV" 'Minor (everything else, including a false or stale sentence in Markdown under `docs/` (the wiki too), in a `README.md` (any folder) or in a code comment (even one that states a rule);'
check "reviewer prompt: the holding file path decides, printed text is a run-time source string (#470)" says "$RV" 'The path of the file that holds the sentence decides: a comment inside a prompt or skill file is prompt text, and a printed string is not a comment. "Text a program prints" is a string a program in this repo writes at run time from its own source (such as `bin/`, `lib/`, `claude/hooks/`, `mods/`, `install.sh`), not file content it passes on (an injected wiki line is a `docs/` sentence, so Minor).'
check "reviewer prompt: printed text is not defined by a closed path list (#470)" gone "$RV" 'is a string written in program source ('
check "reviewer prompt: a moved scope is rated by the severity list (#470)" says "$RV" 'covers more or fewer items than before is a false statement, rated as in the severity list'
check "reviewer prompt: no old rating of a false comment as Major (#470)" gone "$RV" 'a false statement in a document, prompt or comment'
# decision lines cite their source (#471)
check "AGENTS.md: a decision line cites its source, no who/date (#471)" says AGENTS.md 'A new or edited line in a `decisions/` page cites its source (issue number or comment URL) and states no who/date attribution; a decision made in chat is first written as an issue comment, and that comment is cited. Existing pages stay as they are.'
check "reviewer prompt: added statements checked against code wherever worded" grep -qF 'wherever its wording came from' "$REPO/claude/agents/reviewer.md"
# advisor rule (#440): before code, rule-based conditions, report line; analyst and reviewer keep theirs
AR=$(sed -n '/^- `advisor`:/,/^- Each task/p' "$REPO/claude/agents/implementer.md" | tr '\n' ' ' | tr -s ' ')
ar() { grep -qF -- "$1" <<<"$AR"; }
check "implementer advisor: at most once per ask, before writing code" ar 'at most once per ask, before writing code'
check "implementer advisor: (a) command lines or shell text" ar '(a) parses or classifies command lines or shell text'
check "implementer advisor: (b) permission or security check, hook, gate" ar '(b) is a permission or security check, a hook or a gate'
check "implementer advisor: (c) code deleting user data or rewriting git history" ar '(c) adds code that deletes user data or rewrites git history'
check "implementer advisor: (d) brief or AGENTS.md asks" ar '(d) is one where the brief or the repo'"'"'s `AGENTS.md` says to consult it'
check "implementer advisor: otherwise no call" ar 'otherwise do not call it'
check "implementer advisor: a brief that asks wins, else no call in a fix round (#441)" ar 'A brief that says to consult it wins, in a fix round too; without that, do not call it in a fix round (a follow-up brief that fixes review findings or a failed check)'
check "implementer advisor: written as a text message" ar 'Just before the call, write as a text message (the advisor reads the transcript):'
check "implementer advisor: puts the decision and alternatives" ar 'the decision; 2-3 alternatives, including the most conservative one;'
check "implementer advisor: puts the input writer and allow/deny cost" ar 'who writes the input, and what a wrong allow costs versus a wrong deny;'
check "implementer advisor: uncovered inputs question" ar '"which inputs does this design not cover?"'
check "implementer advisor: one-shape question" ar '"is there a design that accepts one shape and refuses the rest?"'
check "implementer advisor: report line" ar '`advisor: <advice in a sentence>; followed | not followed because <reason>`'
check "implementer advisor: unavailable" ar '`advisor: unavailable` and go on'
check "conductor: brief names the advisor design question (#440)" grep -qF 'For a task that meets condition (a), (b) or (c) of `implementer.md`'"'"'s `advisor` rule, and is not a fix round that keeps the design, the brief names the design question the implementer must take to the `advisor` before coding.' "$REPO/claude/agents/conductor.md"
for f in analyst reviewer; do
  check "$f prompt: advisor rule unchanged (#440)" bash -c 'sed -n "/^- \`advisor\`:/,+1p" "$1" | tr "\n" " " | tr -s " " | grep -qF "call it at most once per ask, only before the final report and only when the task needed a judgment call; never for mechanical work (commit, push, run tests)."' _ "$REPO/claude/agents/$f.md"
done
# no hook refuses an untested push any more (#483): the prompt sentence is what is left
check "implementer prompt: harness-verify run before a push (#483)" says claude/agents/implementer.md 'Before `git push`, run `harness-verify run` (configured lint + test over the tree) on a clean tree: the Stop hook and the reviewer reuse that pass for the same tree. If the working tree differs from HEAD (uncommitted or untracked files), a run records another tree: commit them, or `git stash -u`, run `harness-verify run`, push, then `git stash pop`.'
check "implementer prompt: see each new test fail" grep -qF 'see each new test fail' "$REPO/claude/agents/implementer.md"
check "implementer prompt: brief wording checked against code" grep -qF 'against the code or the decision log before writing it into a document' "$REPO/claude/agents/implementer.md"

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

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
