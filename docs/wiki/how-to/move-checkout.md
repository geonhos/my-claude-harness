---
type: how-to
status: active
updated: 2026-11-30
sources: ["https://github.com/geonhos/my-claude-harness/issues/291", install.sh:24-72, install.sh:233-249, install.sh:253-284, install.sh:371-398, install.sh:413-423, tests/uninstall.test.sh]
verified_by: tests/uninstall.test.sh (install and uninstall parts only; the Claude Code state steps are unverified)
---
# Move or rename the harness checkout

`install.sh` links point into the checkout by absolute path, and Claude Code keeps session, memory and trust state keyed by the folder path. A plain `mv` leaves dangling links, stale hooks and orphaned state. Do the steps in this order.

## Steps

1. **Quit every Claude Code session that runs in this checkout or uses the harness, and check no run is alive** (`ps -axo command= | grep harness-run`). The gate and `harness-verify` live in the old path; a running conductor loses its gate hook and a running worker loses `harness-verify`. `./install.sh --uninstall` refuses while a `harness-run` is alive.
2. **Optional: `./install.sh --uninstall --dry-run`, then `./install.sh --uninstall`** in the old folder. Since #291 install prunes by itself (step 4), so this is only needed to remove the harness from the machine or to clear a half-broken state. It removes links and hooks of this checkout, keeps backup files (`settings.json.bak.<ts>`, `agents/<n>.bak.<ts>`, `skills.bak/<n>.<ts>`) and keeps links and hooks of another existing checkout.
3. **`mv old new`.**
4. **`./install.sh` in the new folder.** It replaces dangling harness links without a backup (and prunes dead `~/.claude/skills` links whose target's directory resolves, as uninstall does, to exactly this checkout's `claude/skills`; both spellings of `$REPO` when that directory is gone too), removes hook entries whose harness-shaped path is gone, and adds the new ones. Install treats another existing checkout's hooks and links differently. Its hooks are kept with a warning (two gates would run until you run that checkout's `--uninstall`). Its agents/skills links are not kept: install moves each to a backup (`agents/<n>.bak.<ts>`, `skills.bak/<n>.<ts>`) with a warning and relinks it to the new folder. Its `~/.local/bin` links are overwritten by `ln -sfn` with no backup and no warning. Only `--uninstall` keeps another checkout's links, with a warning. Limitation: a stale hook whose old path contained a space or shell metacharacter looks like a wrapper command, so it is kept; delete it from `settings.json` by hand.
5. **Move `~/.claude/projects/<old-encoded-path>` to `~/.claude/projects/<new-encoded-path>`** (the encoded name is the absolute path with `/` and `.` replaced by `-`; check the directory name Claude Code created for the old folder). Why: Claude Code keys sessions (`--resume`) and auto-memory (`memory/MEMORY.md`) by the project path. Without this the new folder starts empty and the old directory is orphaned. `install.sh` does not touch `~/.claude/projects`.
6. **Start an interactive `claude` once in the new folder and accept the trust prompt.** Why: Claude Code stores trust per path and a headless worker (`claude -p`) cannot answer the prompt. What an untrusted folder does to the first `harness ask` is unverified.
7. **`git worktree repair` for live lanes** (`harness lane ls`): run `git worktree repair <lane-path>...` from the moved checkout, or `git worktree repair` there if the lanes did not move. Why: a work folder's `.git` file and the main repo's `worktrees/<n>/gitdir` store absolute paths in both directions; after the move each side points at the old location. If the lanes also moved, pass their new paths.

## Unverified

- Whether Claude Code reloads `settings.json` hooks in a session that is already open is not confirmed here. Step 1 assumes it does not and asks for a restart.
- The `/` and `.` to `-` encoding of the project directory name matches what was seen on this machine only; compare with `ls ~/.claude/projects` before moving.
