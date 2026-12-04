#!/bin/bash
# Tests for the harness-workers mod (mods/harness-workers). Run: /bin/bash tests/mod.test.sh
# jq checks of the manifests, a field-path check of the mod's parser against the golden, then
# `claude plugin validate` and `claude plugin test` (unit and contract tests). The last two need the
# real `claude` binary: the suite fails without it. No network, no model session; temp CLAUDE_CONFIG_DIR.
set -u
. "$(dirname "$0")/harness-lib.sh"
ROOT=$(cd "$HERE/.." && pwd)
MOD="$ROOT/mods/harness-workers"
GOLDEN="$ROOT/tests/fixtures/status-v1.json"
GOLDEN_RECENT="$ROOT/tests/fixtures/status-v1-recent.json" # the `--recent` document: the `recent[]` paths are checked against it
FIELDS="$MOD/hooks/fields.txt"
OUT=""
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }

# --- manifests (always)
check "plugin.json name" jqt '.name == "harness-workers" and (.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (.description | length > 0)' "$MOD/.claude-plugin/plugin.json"
check "plugin.json types file exists" test -f "$MOD/$(jq -r '.types' "$MOD/.claude-plugin/plugin.json")"
check "hooks.json names one module" jqt '.modules == ["./register.tsx"]' "$MOD/hooks/hooks.json"
check "hooks module exists" test -f "$MOD/hooks/register.tsx"
check "marketplace lists the mod" jqt '.name == "my-claude-harness" and (.plugins | map(select(.name == "harness-workers" and .source == "./mods/harness-workers")) | length == 1)' "$ROOT/.claude-plugin/marketplace.json"

# --- every field path the parser reads exists in the golden (always)
# Paths look like `folders[].workers[].exit.rc`; `[]` is any element, and at least one element must have it.
# A path starting `recent[]` is checked against the `--recent` golden, every other path against the plain one.
check "field list is not empty" test "$(grep -c . "$FIELDS")" -gt 5
missing=""
while IFS= read -r path; do
  [ -n "$path" ] || continue
  gfile="$GOLDEN"
  case "$path" in recent*) gfile="$GOLDEN_RECENT" ;; esac
  if ! jq -e --arg p "$path" '
        def has_path($parts):
          if ($parts | length) == 0 then true
          else ($parts[0]) as $h
            | if ($h | endswith("[]")) then
                ($h | .[0:-2]) as $k
                | (type == "object" and has($k) and (.[$k] | type == "array") and (.[$k] | any(has_path($parts[1:]))))
              else
                (type == "object" and has($h) and (.[$h] | has_path($parts[1:])))
              end
          end;
        has_path($p | split("."))' "$gfile" >/dev/null 2>&1; then
    missing="$missing $path"
  fi
done < "$FIELDS"
check "every field path exists in the golden (missing:${missing:- none})" test -z "$missing"

# --- the mod API needs Claude Code MIN_CLAUDE (the one place: the READMEs must name it, ci.yml installs it)
MIN_CLAUDE=2.1.332
check "mod README names the minimum Claude Code version" grep -qF "$MIN_CLAUDE" "$MOD/README.md"
check "root README names the minimum Claude Code version" grep -qF "$MIN_CLAUDE" "$ROOT/README.md"

# tests_ran FILE: how many tests of tests/FILE the last `plugin test` output reports as passed
tests_ran() { printf '%s\n' "$OUT" | awk -v f="tests/$1:" '$0 == f { on = 1; next } /^tests\/.*:$/ { on = 0 } on && /^\(pass\)/ { n++ } END { print n + 0 }'; }
# claude_checks BIN: `plugin validate` and `plugin test` of a copy of the mod; an empty BIN is a failed check.
claude_checks() {
  local bin=$1 cfg tmp rc
  if [ -z "$bin" ]; then
    check "a real claude binary is on PATH (the mod tests run inside it)" false
    PT_SUMMARY="not run: no real claude"
    return 0
  fi
  cfg=$(mktemp -d); tmp=$(mktemp -d); WORKS="$WORKS $cfg $tmp"
  # a copy, so that the engine's generated .claude-plugin/types and the golden fixture stay out of the checkout
  cp -R "$MOD" "$tmp/harness-workers"
  rm -rf "$tmp/harness-workers/.claude-plugin/types"
  {
    printf 'export const golden: string = '; jq -Rs . "$GOLDEN"
    printf 'export const goldenRecent: string = '; jq -Rs . "$GOLDEN_RECENT"
    printf 'export const fields: string[] = '; jq -Rsc 'split("\n") | map(select(. != ""))' "$FIELDS"
  } > "$tmp/harness-workers/tests/golden.ts"

  OUT=$(CLAUDE_CONFIG_DIR="$cfg" "$bin" plugin validate "$tmp/harness-workers" 2>&1); rc=$?
  check "claude plugin validate passes" test "$rc" -eq 0
  check "validate: no TypeScript warning in the mod" not has "error TS"

  OUT=$(CLAUDE_CONFIG_DIR="$cfg" "$bin" plugin test "$tmp/harness-workers" 2>&1); rc=$?
  check "claude plugin test passes (unit + contract)" test "$rc" -eq 0
  PT_SUMMARY="$(printf '%s\n' "$OUT" | grep -c '^(pass)') passed, $(printf '%s\n' "$OUT" | grep -c '^(fail)') failed (exit $rc), claude $(CLAUDE_CONFIG_DIR="$cfg" "$bin" --version 2>&1)"
  # every test file of the mod must have run at least one test (the list comes from the directory)
  for f in $(cd "$MOD/tests" && ls | grep -E '\.test\.tsx?$'); do
    check "plugin test ran $f (>0 tests passed)" test "$(tests_ran "$f")" -gt 0
  done
}

# --- the real claude binary (never tests/fake-claude on PATH)
REAL=""
for d in $(printf '%s' "$PATH" | tr ':' ' '); do
  case "$d" in *fake-claude*) continue ;; esac
  if [ -x "$d/claude" ]; then REAL="$d/claude"; break; fi
done

claude_checks "$REAL"
echo "real claude plugin test: $PT_SUMMARY"

echo "PASS $pass / FAIL $fail"
[ "$fail" -eq 0 ]
