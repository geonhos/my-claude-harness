#!/bin/bash
# Tests for the harness-workers mod (mods/harness-workers). Run: /bin/bash tests/mod.test.sh
# jq checks of the manifests, a field-path check of the mod's and the monitoring app's paths against the goldens, then
# `claude plugin validate` and `claude plugin test` (unit and contract tests). The last two need the
# real `claude` binary: the suite fails without it. No network, no model session; temp CLAUDE_CONFIG_DIR.
set -u
. "$(dirname "$0")/harness-lib.sh"
ROOT=$(cd "$HERE/.." && pwd)
MOD="$ROOT/mods/harness-workers"
GOLDEN="$ROOT/tests/fixtures/status-v1.json"
GOLDEN_RECENT="$ROOT/tests/fixtures/status-v1-recent.json" # the `--recent` document: the `recent[]` paths are checked against it
FIELDS="$MOD/hooks/fields.txt"
APP_FIELDS="$ROOT/tests/fixtures/app-fields.txt" # paths the external monitoring app reads (#517)
OUT=""
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }

# --- manifests (always)
check "plugin.json name" jqt '.name == "harness-workers" and (.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (.description | length > 0)' "$MOD/.claude-plugin/plugin.json"
check "plugin.json types file exists" test -f "$MOD/$(jq -r '.types' "$MOD/.claude-plugin/plugin.json")"
check "hooks.json names one module" jqt '.modules == ["./register.tsx"]' "$MOD/hooks/hooks.json"
check "hooks module exists" test -f "$MOD/hooks/register.tsx"
check "marketplace lists the mod" jqt '.name == "my-claude-harness" and (.plugins | map(select(.name == "harness-workers" and .source == "./mods/harness-workers")) | length == 1)' "$ROOT/.claude-plugin/marketplace.json"

# --- every field path a reader reads exists in the golden of its document (always)
# Readers: the mod (hooks/fields.txt: status paths; a `recent[]` one is checked against the `--recent` golden) and
# the monitoring app (fixtures/app-fields.txt: `<doc> <path>`, `#` comments). Paths look like
# `folders[].workers[].exit.rc`: `[]` is any element, `*` any key of an object, and at least one must have the rest.
# Key presence only: null passes. An unknown doc, a missing or empty golden or a line without a path is a miss.
doc_golden() {
  case "$1" in
    status) echo "$GOLDEN" ;;
    status-recent) echo "$GOLDEN_RECENT" ;;
    metrics) echo "$ROOT/tests/fixtures/metrics-v1.json" ;;
    exit) echo "$ROOT/tests/fixtures/exit-v1.json" ;;
    *) return 1 ;;
  esac
}
# has_path GOLDEN PATH
has_path() {
  [ -s "$1" ] && [ -n "$2" ] && jq -e --arg p "$2" '
    def has_path($parts):
      if ($parts | length) == 0 then true
      else ($parts[0]) as $h
        | if $h == "*" then
            (type == "object" and ([.[]] | any(has_path($parts[1:]))))
          elif ($h | endswith("[]")) then
            ($h | .[0:-2]) as $k
            | (type == "object" and has($k) and (.[$k] | type == "array") and (.[$k] | any(has_path($parts[1:]))))
          else
            (type == "object" and has($h) and (.[$h] | has_path($parts[1:])))
          end
      end;
    has_path($p | split("."))' "$1" >/dev/null 2>&1
}
# both lists as `<doc> <path>` lines
field_lines() {
  awk 'NF { print (/^recent/ ? "status-recent" : "status"), $0 }' "$FIELDS"
  awk '!/^[ \t]*(#|$)/' "$APP_FIELDS"
}
check "field list has more than 15 paths" test "$(grep -c . "$FIELDS")" -gt 15
check "field list has the recent[] paths" test "$(grep -c '^recent' "$FIELDS")" -gt 5
check "app field list is not empty" test "$(awk '!/^[ \t]*(#|$)/' "$APP_FIELDS" | grep -c .)" -gt 0
missing=""
while read -r doc path extra; do
  { [ -z "$extra" ] && gfile=$(doc_golden "$doc") && has_path "$gfile" "$path"; } || missing="$missing $doc:$path"
done < <(field_lines)
check "every field path exists in its golden (missing:${missing:- none})" test -z "$missing"

# --- the mod API needs Claude Code MIN_CLAUDE (the one place: the mod README must name it, ci.yml installs it)
MIN_CLAUDE=2.1.332
check "mod README names the minimum Claude Code version" grep -qF "$MIN_CLAUDE" "$MOD/README.md"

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
