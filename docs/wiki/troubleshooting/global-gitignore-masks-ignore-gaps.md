---
type: troubleshooting
status: active
updated: 2026-12-07
sources: ["#78", ask 1794542929-18298-21804, commit 41b679b, tests/harness.test.sh (init: all five patterns present), ask 1796340696-38078-6338, "#483"]
verified_by: tests/harness.test.sh (init: all five patterns present)
---
# A global gitignore hides missing ignore entries

**Symptom.** After `harness init` in a fresh repo, `git status` stays clean although init wrote no exclude line for a harness path. A suite that is green on this machine can also fail on a clean runner (CI).

**Cause.** This machine's `~/.config/git/ignore` lists `.harness/` and `**/.claude/settings.local.json`, so git ignores them whether init does or not. A user without that file sees them as untracked. This machine's git config also hides a default: Apple git's system config (`/Library/Developer/CommandLineTools/usr/share/git-core/gitconfig`) sets `init.defaultBranch=main`; without it `git init` creates `master`.

**Fix.** Neutralise user config when checking what a repo ignores: `git -c core.excludesFile=/dev/null status`, or in tests `GIT_CONFIG_GLOBAL=/dev/null` plus `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0=/dev/null` (tests/harness.test.sh, init section: `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1` before the first `git init`, the `core.excludesFile` neutralising `GIT_CONFIG_*` under the comment `every harness-made path stays out of git (#63)`). Before relying on CI, reproduce a clean runner with an empty home and no system config: `env -i HOME="$(mktemp -d)" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 ./install.sh --test`. `GIT_CONFIG_GLOBAL=/dev/null` alone is not enough: the system config still applies (the branch default stays `main`), and with the real `HOME` git still reads `~/.config/git/ignore`.

**Evidence.** Ask 1794542929-18298-21804 (/tmp/hi-test probe); gaps fixed in 41b679b. Ask 1796340696-38078-6338; both `git init` and `git status` behaviours probed on 2026-12-04 (git 2.50.1).
