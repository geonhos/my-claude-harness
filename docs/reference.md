# harness 레퍼런스

설치가 바꾸는 것, `harness init`, CLI 전체, worker 상한, 설정 키, conductor gate. 개요와 빠른 시작은 [README](../README.md), 구조는 [architecture.md](architecture.md), 함정과 결정은 [wiki/index.md](wiki/index.md)에 있습니다.

## 요구 사항과 설치

- macOS, `/bin/bash` 3.2면 충분 · `jq` · `gh` · Claude Code ≥ 2.1.277 · `PATH`에 `~/.local/bin`
- `install.sh`는 `jq`만 확인합니다. Claude Code 버전과 `gh`는 직접 확인해야 합니다.

```bash
git clone https://github.com/geonhos/my-claude-harness ~/workspace/my-claude-harness
cd ~/workspace/my-claude-harness
./install.sh
```

`install.sh`는 여러 번 실행해도 결과가 같습니다. 받는 인자는 다음이 전부입니다(#452).

| 인자 | 동작 |
|---|---|
| 없음 | 설치합니다 |
| `--test` | 테스트만 돌리고 설치하지 않습니다 |
| `--uninstall [--dry-run] [--force]` | 아래 "제거"를 따릅니다 |
| `--help`, `-h` | usage를 stdout에 출력하고 exit 0입니다. 아무것도 바꾸지 않습니다 |

그 밖의 인자와 남는 인자(`--test x`, `--help --test`, 빈 문자열)는 거부합니다. `install: unknown argument '<인자>'` 한 줄과 usage를 stderr에 출력하고 exit 1입니다. 이 검사는 파일을 옮기거나 링크하거나 백업하기 전에 합니다.

- `claude/agents/*.md`를 `~/.claude/agents/`에, `claude/skills/*/`를 `~/.claude/skills/`에 심링크합니다(이미 있던 다른 스킬은 `~/.claude/skills.bak/<이름>.<타임스탬프>`로 옮깁니다).
- `claude/skills/`의 스킬은 모두 conductor 전용입니다. 글쓰기 규칙, Git 작업 규칙, test를 쓰고 고르는 규칙은 이 저장소에 없습니다. `github.com/geonhos/my-agent-guidance`의 plugin `ko`, `en`, `git`, `testing`이 제공합니다. `ko`는 한국어로 글을 쓰는 규칙이고 `en`은 영어로 글을 쓰는 규칙입니다. `git`은 이슈, branch, commit, PR, label의 규칙입니다. `testing`은 test를 쓰고 고르고 실행하는 규칙입니다. `/plugin marketplace add geonhos/my-agent-guidance`를 먼저 실행합니다. 그다음 `/plugin install ko@my-agent-guidance`, `/plugin install en@my-agent-guidance`, `/plugin install git@my-agent-guidance`, `/plugin install testing@my-agent-guidance`를 실행하면 켜집니다. 설치 범위는 user로 고르십시오. 명령줄에서는 `claude plugin install ko@my-agent-guidance --scope user`처럼 씁니다. `en`, `git`, `testing`도 같습니다. local 범위로 설치하면 작업 폴더(lane)에는 적용되지 않습니다. plugin은 선택 사항입니다. 글에 맞는 글쓰기 plugin이 없으면 harness는 사람이 읽는 글을 사용자의 언어로 평이하게 씁니다. `harness init`이 쓰는 `AGENTS.md` 블록에는 이슈, branch, commit, PR 규칙이 없습니다. `git`이 없으면 harness는 commit 메시지의 형식을 정하지 않습니다. PR 제목과 본문의 형식도 정하지 않습니다. `Fixes #N`과 `Refs #N`을 쓰는 규칙도 없습니다. 이슈에 종류 label을 붙이지 않는다는 규칙도 없습니다. 파일을 지정해 stage하라는 지시도 없습니다. history를 다시 쓰지 말라는 지시도 없습니다(결정 0025, 0026). `testing`이 없으면 implementer는 다음 네 가지를 받지 못합니다(결정 0027).
  - 바꾼 동작의 test를 추가하거나 고치라는 지시(reviewer는 빠진 test를 계속 Major로 잡습니다)
  - `AGENTS.md`가 test를 정하지 않은 저장소에서 실행할 test를 고르는 기준
  - risky change가 아닌 변경에서 새 test가 한 번 실패해야 한다는 규칙. 실패한 방법을 보고하는 의무는 남습니다.
  - verify 설정이 없는 저장소에서 lint를 실행하라는 지시
- `bin/*`(`harness`, `harness-verify`, `harness-run`, `harness-view`)를 `~/.local/bin`에 링크합니다. `lib/`는 링크 없이 실제 경로로 찾습니다. 작업 폴더(`harness lane`)에서 설치하면 링크가 그 폴더를 가리킵니다.
- `~/.claude/settings.json`에 다음을 병합합니다.
  - PreToolUse gate 훅, SessionStart 훅(`conductor-resume.sh`), Notification 훅(`notify-decision.sh`)
  - `env.BASH_DEFAULT_TIMEOUT_MS`/`BASH_MAX_TIMEOUT_MS`
  - `promptCacheTtl`/`subagentPromptCacheTtl: 1h`
  - `attribution.commit`/`attribution.pr`(빈 문자열)
  - `attribution.sessionUrl: false`(커밋 trailer, PR 꼬리말, 세션 링크를 붙이지 않음)
- 병합할 때 이미 값이 있으면 남기고 경고합니다. 객체가 아닌 `attribution`은 건드리지 않고 경고합니다(백업을 남깁니다). 전역 `agent` 키는 쓰지 않습니다.

### 제거: `./install.sh --uninstall [--dry-run] [--force]`

이 체크아웃이 설치한 것만 지웁니다(링크, 훅 항목, 다음 키: `promptCacheTtl`, `subagentPromptCacheTtl`, `env.BASH_DEFAULT_TIMEOUT_MS`, `env.BASH_MAX_TIMEOUT_MS`, `attribution.commit`, `attribution.pr`, `attribution.sessionUrl`). 백업(`settings.json.bak.<ts>`, `agents/<n>.bak.<ts>`, `skills.bak/<n>.<ts>`)과 `~/.claude/projects`는 남깁니다.

- `--dry-run`: 아무것도 바꾸지 않고 live-run 검사도 하지 않습니다. 실제 실행과 같은 `remove …` 줄, 경고, `keep key …` 줄을 출력합니다. 지울 것이 있으면 이어서 백업 목록(백업이 있을 때)과 힌트 두 줄을 출력하고 `dry run: nothing was changed`로 끝납니다. 지울 것이 없으면 `nothing to remove`만 출력하고 끝납니다.
- `--force`: 살아 있는 `harness-run`이 있어도 지웁니다. 없으면 거부합니다(worker가 `harness-verify`를 잃습니다). 거부는 프로세스 목록에서 `harness-run <role> <id> <root>` 모양을 찾아 판단합니다. 이 모양은 스크립트가 첫 단어이거나 `bash` 같은 셸 다음 단어이고, 인자가 셋 이상인 것입니다. `vim harness-run`이나 인자 없는 `harness-run` 프로세스는 막지 않습니다.
- 인자가 틀리거나 `settings.json`이 객체 JSON이 아니면 아무것도 바꾸지 않고 실패합니다. `settings.json`이 없으면 링크만 처리합니다.
- 지울 것이 없으면 `nothing to remove`를 출력하고 끝납니다.

소유 규칙(`install.sh`의 install 정리와 `--uninstall`이 같은 함수를 씁니다):

- U1: `agents/`, `skills/`, `~/.local/bin`의 심링크 중 다음을 지웁니다(저장소에서 지워진 이름도 포함).
  - 대상이 `$REPO/`로 시작하는 것
  - 같은 폴더를 다른 경로(심링크된 상위 폴더, `/tmp`와 `/private/tmp`)로 가리키는 것

  같은 폴더를 가리키는 훅 경로도 이 체크아웃의 것으로 봅니다.
- U2: 끊어진 링크는 그 이름이 이 체크아웃에 있고 대상 끝이 `/claude/agents/<n>.md`, `/claude/skills/<n>`, `/bin/<n>`으로 같을 때만 지웁니다. 다른 dotfiles 저장소를 가리키는 끊어진 링크는 남습니다.
- U3: 이 체크아웃 밖의 존재하는 경로를 가리키는 링크(작업 폴더, 다른 클론)는 남기고 `installed from <path>; run its install.sh --uninstall`로 경고합니다. 일반 파일과 디렉터리는 건드리지 않습니다.
- U4: 훅 항목은 `.command`가 `$REPO/claude/hooks/<b>`와 같거나, 같은 `<b>` 이름으로 끝나는 절대 경로인데 파일이 없을 때만 지웁니다. 존재하는 다른 체크아웃의 경로는 경고하고 남깁니다. 인자·따옴표가 있거나 이름이 다른 명령은 건드리지 않습니다. 항목이 비면 그 항목과 빈 이벤트 배열도 지웁니다. `$REPO`와 정확히 같은 명령은 경로에 어떤 문자가 있어도 지웁니다. 옛 경로에 공백이나 셸 특수문자가 있던 오래된 훅은 래퍼 명령과 구별되지 않아 남습니다. 직접 지워야 합니다.
- U5: 위 키는 값이 install 값과 같을 때만 지웁니다. 다르면 남기고 알립니다. 사용자가 install 전에 같은 값을 직접 넣어 두었어도(예: 자기 `attribution.sessionUrl: false`) 값이 같으면 지웁니다. `env`와 `attribution`은 `{}`가 될 때만 지웁니다. 객체가 아닌 `attribution`(예: `false`)은 건드리지 않고 `keep key attribution (not an object; left untouched)` 줄로 알립니다.

install도 같은 규칙으로 정리합니다.

- 끊어진 harness 링크(U2 모양)는 백업 없이 바꿉니다.
- U4의 오래된 훅 항목은 지우고, 다른 존재하는 체크아웃의 훅은 경고만 합니다.
- 싣는 이름의 자리에 다음 링크가 있으면 `agents`·`skills`에서는 백업하고(`agents/<n>.bak.<ts>`, `skills.bak/<n>.<ts>`) 새로 링크합니다. `~/.local/bin`에서는 백업 없이 덮어씁니다.
  - 살아 있는 다른 체크아웃의 링크
  - 끊어졌지만 U2 모양이 아닌 링크
- `~/.claude/skills`의 끊어진 링크는 대상에서 마지막 `/` 앞부분을 U1과 같이 `pwd -P`로 풀어 비교합니다. 결과가 정확히 `<이 체크아웃>/claude/skills`이면(접두 일치가 아닙니다) `pruned dangling link <path> -> <target>`을 출력하고 지웁니다. 그 디렉터리가 없으면 `$REPO/claude/skills`와 `$REPO_P/claude/skills` 두 표기만 같은 것으로 봅니다.
  - 이 정리에서 건드리지 않는 것(`agents`와 `bin`은 정리하지 않습니다):
    - 다른 체크아웃이나 이 체크아웃의 다른 디렉터리·하위 디렉터리를 가리키는 링크
    - 일반 디렉터리
    - 살아 있는 링크

그래서 `mv` 뒤 `./install.sh`만으로 옮길 수 있습니다([wiki](wiki/how-to/move-checkout.md)).

## 저장소마다 `harness init`

harness를 쓰려는 저장소에서 한 번 실행합니다. 만드는 위치는 `.harness/asks/`(체크아웃 표시)와 `.claude/settings.local.json`(사용자별, 추적 안 됨)입니다. 만드는 것은 `"agent": "conductor"`, `"autoCompactWindow": 400000`, worker deny 규칙과 harness allow·ask 규칙입니다.

- `--shared`: `agent` 키를 커밋되는 `.claude/settings.json`에 씁니다(deny 규칙은 아래대로 로컬에 남습니다). 이미 다른 `agent`가 있으면 그대로 두고 알립니다. 기존 파일은 `.bak`을 한 번 남기고 심링크는 유지합니다.
- `--no-agent`: `agent`와 `autoCompactWindow` 키를 쓰지 않습니다. deny 규칙은 그래도 씁니다.
- `autoCompactWindow`(결정 0018, #276). conductor 세션이 자동 압축을 시작하는 컨텍스트 크기(토큰)입니다.
  - 값은 400000이고 `agent`와 같은 파일(기본은 `.claude/settings.local.json`, `--shared`면 `.claude/settings.json`)에 씁니다.
  - conductor 세션 전용이라, 그 파일이 다른 `agent`를 두고 있으면 쓰지 않고 이유를 한 줄 출력합니다.
  - 그 파일에 이미 값이 있으면 그대로 두고 "autoCompactWindow already N"만 출력합니다. 다시 실행해도 바뀌는 것이 없습니다.
  - 추적되는 `.claude/settings.json`에 값(팀 값)이 있으면 로컬 파일에는 쓰지 않습니다. 로컬 설정이 그 값을 덮어쓰기 때문입니다. 이때는 `.claude/settings.json: autoCompactWindow already N`만 출력합니다.
  - 작업 폴더(`harness lane`)는 git에 보이는 변경을 만들지 않습니다. 그래서 주 폴더가 `--shared`여도 거기서는 추적되는 `settings.json`이 아니라 `.claude/settings.local.json`에 씁니다. 다만 추적되는 `settings.json`에 이미 값이 있거나 거기에 다른 `agent`가 있으면 쓰지 않습니다.
  - 로컬 설정이 프로젝트 설정보다 우선합니다.
  - worker는 `lib/harness-headless.sh`가 설정하는 환경 변수 `CLAUDE_CODE_AUTO_COMPACT_WINDOW=160000`을 그대로 씁니다. 환경 변수가 설정 키보다 우선합니다.
  - 상수는 `bin/harness`의 `HARNESS_ACW`입니다.
- worker deny 규칙(결정 0014, #165). 항상 `.claude/settings.local.json`의 `permissions.deny`에 쓰고 `--shared`여도 커밋하지 않습니다. 끄는 플래그는 없고 init을 실행할 때마다 빠진 규칙을 다시 채웁니다. 순서대로: `Bash(git reset *--hard*)`, `Bash(git clean *)`, `Bash(git push *--force*)`, `Bash(git push -f*)`, `Bash(git push * -f*)`, `Read(.env)`, `Read(.env.*)`, `Read(~/.ssh/**)`, `Read(~/.aws/**)`. 결정 0021(#413)이 다음 규칙을 덧붙입니다: `Bash(git checkout -- .)`, `Bash(git checkout .)`, `Bash(git restore .)`, `Bash(git stash drop*)`, `Bash(git stash clear*)`, `Bash(git push *--delete*)`, `Bash(git push -d*)`, `Bash(git push * -d*)`, `Bash(git push * +*)`, `Bash(git push * :**)`, `Read(~/.config/gh/**)`, `Read(~/.gnupg/**)`, `Read(~/.npmrc)`, `Read(~/.git-credentials)`. 끝이 `:*`인 규칙은 Claude Code가 예전 접두사 형식으로 읽어 매칭되지 않습니다. 그래서 `:**`로 씁니다(`claude -p` probe로 확인). `rm -rf` 규칙은 `/tmp` 정리를 막으므로 없습니다. 상수는 `bin/harness`의 `HARNESS_DENY_RULES` 하나입니다.
- deny 규칙 `Read(.env.*)`는 `.env.example` 편집도 막습니다. `&&`로 이은 명령은 한 부분만 걸려도 통째로 거부됩니다. 파일 하나를 되돌리는 `git restore <file>`·`git checkout -- <file>`은 deny 규칙에 걸리지 않습니다.
- harness allow·ask 규칙(결정 0014, #316). deny 규칙과 같이 항상 `.claude/settings.local.json`의 `permissions.allow`와 `permissions.ask`에 쓰고 `--shared`, `--no-agent`와 상관없습니다. allow: `Bash(harness)`, `Bash(harness *)`. ask: `Bash(harness * --force*)`, `Bash(gh pr merge*)`(#413: conductor의 merge마다 사용자에게 확인을 받습니다. `--admin`은 gate가 거부합니다). 중간의 `*`는 공백을 포함해 매칭됩니다(deny 규칙 `Bash(git push *--force*)`와 같은 방식). 그래서 `harness lane rm 12 --force`, `harness -C /x lane rm 12 --force`, `harness close analyst --force`가 모두 걸립니다. ask가 allow보다 우선합니다. 이 규칙은 인라인 지시문에 ` --force`가 들어 있는 `harness ask`도 막습니다. 그런 문장은 brief 파일에 둬야 합니다. worker는 같은 파일을 읽지만 `bin/harness-run`이 `--disallowedTools`로 `Bash(harness ask *)`, `Bash(harness -C *)`, `Bash(harness lane *)`, `Bash(harness close *)`를 막습니다(deny가 allow보다 우선). 상수는 `bin/harness`의 `HARNESS_ALLOW_RULES`, `HARNESS_ASK_RULES`입니다.
- 병합: 기존 `permissions.deny`·`allow`·`ask` 항목은 유지하고 빠진 규칙만 덧붙입니다. 바꿀 것이 없으면 쓰지 않습니다. 이때 출력은 "deny rules present"와 "allow and ask rules present"뿐입니다. 쓸 때는 `.bak`을 한 번만 남깁니다.
  - 쓸 파일을 병합할 수 없으면 init은 아무것도 만들지 않고 파일을 그대로 둡니다(`.bak` 없음). 파일 이름과 원인을 stderr에 출력하고 exit 1로 실패합니다.
  - 병합할 수 없는 경우:
    - JSON이 아님
    - 비어 있음
    - 최상위가 객체가 아님
    - `permissions`가 객체가 아님
    - `permissions.deny`·`allow`·`ask`가 배열이 아님
  - `--shared`면 두 파일을 모두 먼저 검사합니다. 다른 `agent` 값은 오류가 아닙니다(그대로 두고 알립니다).
- `harness ask`는 `.claude/settings.local.json`에 deny·allow·ask 규칙이 하나라도 없으면 stderr에 한 줄 경고하고 계속 진행합니다. 경고는 `harness init`을 다시 실행하라는 안내이고, 체크아웃 경로가 들어갑니다. `-C <lane>`이면 그 폴더의 파일을 봅니다. 규칙은 보안 경계가 아니라 일반적인 호출만 막습니다. 그래서 다음과 같은 형태는 검사가 다루지 못합니다: `git -C <dir>` 형태, `git checkout HEAD -- .`, `git restore --source=HEAD --worktree .`, `sh -c`, 묶은 짧은 flag, `git`의 절대 경로(`/usr/bin/git push --force`).
- `harness ask`는 `~/.claude/settings.json`, 저장소의 `.claude/settings.json`, `.claude/settings.local.json`의 훅 명령에서 스크립트 경로(앞의 `~`, `$HOME`, `$CLAUDE_PROJECT_DIR` 확장, 심링크 따라감)를 확인합니다. `conductor-gate`가 있어야 할 파일이 없거나 읽을 수 없으면 `harness ask`가 시작을 거부합니다(exit 1). 이때 설정 파일, 경로, 고치는 방법(`./install.sh`)을 알립니다. 다른 훅이 없으면 경고 한 줄만 내고 계속합니다. 경로가 아닌 명령은 건너뛰고, 훅이 하나도 없으면(harness를 쓰지 않는 설정) 거부하지 않습니다.
- 작업 규칙 블록(결정 0016, #243). `AGENTS.md`에 `harness:rules` 블록을 씁니다(마커는 `<!-- harness:rules begin -->`, `<!-- harness:rules end -->`). 내용은 `claude/templates/agents-rules.md`입니다. 파일이 없으면 만들고 git 제외 목록에 넣으며, `--shared`면 제외하지 않습니다. 파일이 있으면 마커 밖의 글은 한 글자도 바꾸지 않고 블록만 덧붙이거나 갱신합니다. 마커가 깨져 있으면 init은 아무것도 바꾸지 않고 실패합니다. 작업 폴더(`harness lane`)에서는 git에 보이는 변경을 만들지 않습니다. `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`가 있으면 Claude Code가 `AGENTS.md`를 읽지 않습니다. 그래서 그 파일에 `@AGENTS.md` 줄을 넣으라고 stderr로 안내할 뿐 고치지 않습니다. 되돌리려면 블록을 지웁니다(init이 만든 파일이면 파일과 제외 목록의 `AGENTS.md` 줄도 지웁니다).
- GitHub 라벨(#390). 라벨이 없는 저장소에서는 `gh issue create --label`이 실패합니다. 그래서 init이 다음 라벨을 만듭니다.
  - `follow-up`(색 `D93F0B`), `needs-user`(색 `D93F0B`), `wiki`(색 `F9D0C4`)이며 설명은 영어입니다. 상수는 `bin/harness`의 `HARNESS_LABELS`입니다.
  - `gh label list`로 확인하고 없는 라벨만 `gh label create`로 만듭니다. `--force`는 쓰지 않으므로 있는 라벨의 색과 설명은 그대로입니다. 이름은 대소문자를 구별하지 않고 비교합니다.
  - 주 폴더에서만 돕니다. 작업 폴더(`harness lane`)에서는 `gh`를 부르지 않고 아무것도 출력하지 않습니다.
  - 출력은 다음과 같습니다. 일부만 만들었으면 첫째 줄과 셋째 줄이 함께 나옵니다.
    - 만든 경우: `created GitHub labels: <이름>`
    - 모두 있는 경우: `GitHub labels follow-up, needs-user, wiki present`
    - 만들지 못한 경우: `note: GitHub labels <이름> not created: <이유>`
  - 이유는 다음 중 하나입니다.
    - `gh not found`
    - `not a git repository`
    - `no git remote`
    - `cannot create a temp file`
    - `gh did not answer in 10 s`
    - `gh`가 stderr에 쓴 첫 줄(인증 안 됨, 오프라인, GitHub가 아닌 remote). stderr가 비어 있으면 `gh exit <코드>`
  - `gh` 호출 하나는 10초에서 끊고 입력을 묻지 않습니다. 첫 실패 뒤에는 `gh`를 더 부르지 않습니다. 이 단계 때문에 init이 실패하지 않습니다.
- init하지 않은 저장소에서는 gate·resume 훅이 아무것도 하지 않고 `harness ask`는 거부됩니다. 그 저장소의 세션은 일반 Claude Code 세션입니다.
- 되돌리기(저장소별)는 `--uninstall`이 하지 않습니다. `.harness/asks/`를 지우고, `agent` 키를 만든 settings 파일에서 지웁니다. deny 규칙과 allow·ask 규칙은 `.claude/settings.local.json`에 남으므로 직접 지워야 합니다. 이 규칙은 그 체크아웃의 모든 Claude Code 세션(conductor와 `--agent solo` 포함)에 적용됩니다. 세션 하나만 끄려면 `HARNESS_ROLE=worker claude --agent solo`를 씁니다. 그 세션에서는 gate가 꺼집니다. 그 세션은 기본 시스템 프롬프트와 모든 도구를 씁니다. GitHub에 만든 라벨은 남습니다.

## conductor 루프

1. init한 저장소에서 평소처럼 `claude`를 시작합니다. 터미널이면 충분합니다.
2. 일반 질문은 conductor가 바로 답합니다. 소스를 읽거나 고치려 하면 gate가 호출을 거부합니다(사유에 쓸 스킬 이름이 있습니다). 그러면 conductor가 `/analyze` 조사 · `/implement` 변경 · `/review` 검토를 호출합니다. 직접 `/implement …`처럼 쳐도 됩니다.
3. 스킬이 `harness ask <worker> '<instruction>'`을 백그라운드(`run_in_background: true`)로 `timeout: 7200000`과 함께 돌립니다. Bash 기본 제한이 10분이라 이 값을 주지 않으면 끊깁니다. 기본 대기 시간은 worker의 실행 상한과 같습니다. 그래서 실행이 끝나는 순간 ask가 돌아오고 완료 알림이 conductor를 깨웁니다. 리포트(`.harness/reports/<worker>.md`, 40줄 이하)가 출력됩니다.
4. 재시작·compaction 뒤에는 `harness wait <worker>`로 다시 붙습니다. Stop 훅의 리포트 강제와 검증 루프는 [architecture.md](architecture.md) §4에 있습니다. 노트북 절전으로 시계가 크게 건너뛰면 마감도 그만큼 늦춥니다.
5. 진행은 `harness status`로 봅니다. 인자 오류를 빼면 매 ask는 `.harness/log/`와 `progress.jsonl`에 기록됩니다. SessionStart 훅이 `progress.md`를 conductor 컨텍스트에 넣습니다. 세션 시작, `/clear`, compaction 때 넣습니다. goal 줄은 한 문단짜리 `.harness/goal.md`로 정합니다.

## CLI

`harness help`, `--help`, `-h`는 usage를 stdout에 출력하고 exit 0입니다(`-C <dir>` 뒤에서도 같습니다). `ask`, `report`, `wait`, `status`, `lane`, `init`, `close`, `wiki-lint`, `metrics` 바로 뒤의 `--help`와 `-h`도 같습니다. `lane ls`와 `lane rm` 바로 뒤에서도 같습니다. `harness`를 인자 없이 실행하거나 모르는 명령을 주면 usage를 stderr에 출력하고 exit 1입니다. 전체 usage는 다음 명령을 보여 줍니다(`init`, `ask`, `wait`, `report`, `status`, `metrics`, `wiki-lint`, `close`, `lane`). exit code는 `bin/harness` 머리 주석에 있습니다(`ask`/`report` 0-6, `wait` 0·3·4; 6은 lint/test 키가 없고 `HARNESS_VERIFY_UNCONFIGURED=fail`일 때만입니다). 작업 폴더에서 한 ask와 close도 주 폴더에 `.harness/asks`가 있으면 그 `progress.jsonl`에 `lane` 필드를 달고 함께 기록됩니다. 브랜치가 `feat|fix|docs/<n>-*` 꼴이면 `lane` 값은 접두사와 첫 `-` 사이의 글자입니다. 이 꼴의 `<n>`은 숫자로 시작하고 뒤에 `-`가 하나라도 있어야 합니다. `feat/12abc-x`면 `12abc`입니다. 그 밖의 브랜치나 detached HEAD면 폴더 이름입니다. 그래서 `harness lane rm` 뒤에도 `harness metrics`에 남습니다.

`ask`, `wait`, `report`는 exit 2-6에서 `next:` 줄도 냅니다. 출력 위치는 stdout입니다. conductor가 다음에 할 일을 적은 줄입니다. harness가 알 수 없는 부분은 `your call`로 표시합니다. 기본값 `warn`에서 검증이 `unconfigured`면 exit 0입니다. 이때는 `next:` 줄을 stderr에 출력합니다.

### `harness lane rm <issue#|path> [--force]`

작업 폴더와 로컬 브랜치를 지웁니다. 그 폴더에서 worker가 돌면 `--force`가 있어도 거부합니다. `--force`가 없으면 다음 경우에도 거부합니다.

- detached HEAD인 경우
- PR이 MERGED나 CLOSED가 아닌 경우
- 로컬 HEAD가 PR의 head와 다른 경우
- ignored 파일이 기본 폴더에 없거나 내용이 다른 경우
- 설치 링크가 그 폴더를 가리키는 경우(#452)
- 커밋하지 않은 변경이 있는 경우(`git worktree remove`가 거부합니다)

설치 링크 검사는 `~/.claude/agents`, `~/.claude/skills`, `~/.local/bin`의 심링크를 봅니다. `CLAUDE_DIR`과 `BIN_DIR`이 있으면 `install.sh`처럼 그 값을 씁니다. 링크를 끝까지 따라간 실제 경로가 그 폴더 안이면 거부합니다. 끊어진 링크는 대상 경로에서 실제로 있는 가장 가까운 폴더로 판단합니다. `install.sh`가 남긴 백업(`*.bak.*`)은 보지 않습니다. 첫 링크 하나를 알리고 아무것도 지우지 않습니다.

```
harness: <링크> points into <작업 폴더>; run ./install.sh in <기본 폴더> first (or --force)
```

- 기본 폴더에 없는 이름의 링크는 `./install.sh`가 바꾸지 않습니다. 직접 지우거나 `--force`를 씁니다.
- `settings.json`의 훅 경로는 이 검사가 보지 않습니다. 작업 폴더에서 설치한 적이 있으면 삭제 뒤에 `./install.sh`를 한 번 더 실행합니다. 그래야 끊어진 훅 항목이 지워집니다.

### `harness close <agent> [--force]`

실행은 프로세스와 함께 끝나므로 따로 정리할 것은 없습니다. `harness close <agent>`는 끝난 실행의 슬롯을 비웁니다. 그 역할의 세션도 버리므로 다음 `--keep`은 새 세션으로 시작합니다. 실행 중이면 harness가 exit 4로 거부합니다. `--force`를 주면 실행을 죽입니다. 역할이 비어 있으면 exit 1이고 닫을 것이 없습니다.

### `harness status --json [--all] [--recent N]`

작업 폴더의 worker 상태를 JSON 문서 하나로 stdout에 출력합니다. 읽기만 하며 아무것도 만들거나 고치거나 잠그지 않으므로 worker가 도는 중에도 안전합니다. 플래그가 없는 `harness status`의 출력은 그대로입니다. 폴더 셋 기준 실행 시간은 약 0.15초입니다. mod가 꺼져 있으면 플래그 없는 `harness status`로 봅니다. 이 명령은 역할별 상태 한 줄(현재 폴더만)을 출력합니다.

- `--json`: 현재 폴더의 문서를 출력합니다.
- `--all`: `git worktree list`의 폴더 중 `.harness/asks/`가 있는 폴더를 모두 담습니다. 주 폴더가 먼저입니다. `--json` 없이 `--all`만 주면 usage 오류(exit 1)입니다.
- `--recent N`: 최상위에 `recent` 배열을 더합니다(아래 표). `--json --all`과 함께만 쓸 수 있고, 그렇지 않거나 `N`이 양의 정수가 아니면 usage 오류(exit 1)입니다. 앞에 0이 붙은 수(`01`)와 13자리 이상의 수도 usage 오류입니다. 이 옵션이 없으면 문서는 그대로입니다.
- 상태 파일이 깨졌거나 쓰는 중이면 읽을 수 있는 값만 담고 나머지는 `null`로 둡니다. exit 코드는 0입니다.

문서 모양은 `{"version":1,"generated_at":N,"folders":[…]}`이고, 전체 예는 `tests/fixtures/status-v1.json`입니다.

| 필드 | 타입 | 설명 |
|------|------|------|
| `version` | number | 형식 버전. 현재 1 |
| `generated_at` | number | 생성 시각(epoch 초) |
| `folders[].path` | string | 폴더의 절대 경로 |
| `folders[].primary` | boolean | 주 폴더면 `true` |
| `folders[].lane` | number\|null | `harness lane` 폴더의 이슈 번호. 주 폴더와 그 밖의 폴더는 `null` |
| `folders[].branch` | string\|null | 브랜치 이름 |
| `workers[]` | array | `.current`가 있는 역할만. 순서는 analyst, implementer, reviewer |
| `role` | string | 역할 |
| `state` | string | `running`, `exited`, `dead` |
| `ask_id` | string\|null | 현재 ask |
| `started_at` | number\|null | 시작 시각(epoch 초) |
| `elapsed_s` | number\|null | `running`이면 시작부터 지금까지, `exited`면 `exit.json`의 실행 시간. `dead`는 `null` |
| `idle_s` | number\|null | `running`일 때 현재 ask의 스트림이 마지막으로 바뀐 뒤 지난 초. 스트림이 생기기 전의 시작 구간과 `exited`, `dead`는 `null` |
| `turns` | number\|null | assistant 턴 수. 세 상태 모두 현재 ask의 스트림에서 읽습니다. 현재 ask의 스트림이 없으면 `null`입니다. 새 ask가 시작된 직후 `.stream`이 아직 이전 ask를 가리키는 동안에도 `null`입니다. 이전 ask의 로그가 남아 있어도 읽지 않습니다 |
| `ctx` | number\|null | 컨텍스트 토큰 수. 세 상태 모두 현재 ask의 스트림에서 읽습니다. 현재 ask의 스트림이 없으면 `null`입니다. 새 ask가 시작된 직후 `.stream`이 아직 이전 ask를 가리키는 동안에도 `null`입니다. 이전 ask의 로그가 남아 있어도 읽지 않습니다 |
| `model` | string\|null | 모델. 세 상태 모두 현재 ask의 스트림에서 읽습니다. 현재 ask의 스트림이 없으면 `null`입니다. 새 ask가 시작된 직후 `.stream`이 아직 이전 ask를 가리키는 동안에도 `null`입니다. 이전 ask의 로그가 남아 있어도 읽지 않습니다 |
| `brief_title` | string\|null | brief의 제목 줄. 세 상태 모두 같습니다 |
| `now` | string\|null | `running`일 때 worker가 지금 하는 일(마지막 텍스트나 도구 호출, 120자까지). `exited`와 `dead`는 `null` |
| `title_ko` | string\|null | brief 첫 `## ` 제목 위의 `Title-ko: <한글>` 줄. 없거나 비어 있으면 `null` |
| `steps` | array | brief `## Steps`의 `{"n": number, "text": string, "ko": string\|null}`. `ko`는 항목 끝 `[ko: <한글>]`의 이름이고 없으면 `null`. `text`에는 `[ko: …]` 꼬리가 없습니다. 없으면 `[]` |
| `step` | number\|null | 현재 단계. 현재 ask의 스트림 전체에서 마지막 `STEP <n>` 표시의 번호입니다. 표시는 assistant text 블록 안에서 `STEP <숫자>`만 있는 줄이고, 뒤에 공백이나 탭이 올 수 있습니다. 도구 입력, 도구 결과, 프롬프트, thinking 안의 줄은 표시가 아닙니다. 번호가 1보다 작거나 `steps` 개수보다 크면 그 표시는 무시하고 앞의 유효한 표시를 씁니다. 표시가 없거나 `steps`가 `[]`이면 `null`입니다. 현재 ask의 스트림이 생기기 전(`.stream`이 아직 이전 ask를 가리키는 시작 구간)에도 `null`입니다. 앞의 0은 허용합니다(`STEP 007`은 7). 서브에이전트 메시지(`parent_tool_use_id`가 null이 아닌 것)는 세지 않습니다. worker 자신의 text 안 코드 블록에 있는 표시 줄은 셉니다. 새 ask(`--keep` 포함)는 `null`에서 시작하고, `exited`와 `dead`는 마지막 표시를 그대로 둡니다. `running`이면 관례로 앞 단계는 완료, 이 번호는 진행 중, 뒤는 대기입니다. `exited`와 `dead`의 값은 지난 표시입니다. 진행 중인 단계로 읽지 않고, 이 값으로 완료 여부를 판단하지 않습니다 |
| `verify` | string\|null | 세 상태 모두 현재 ask의 스트림의 Stop 훅 검증이 `running`, `pass`, `fail`이면 그 값, 아니면 `null`. 시작 직후 현재 ask의 스트림이 생기기 전에도 `null` |
| `exit` | object\|null | 상태가 `exited`일 때만 `{rc, result, cost_usd, duration_s, verdict}`. `running`과 `dead`는 `null`. `--keep`으로 재개한 실행의 `cost_usd`는 session 누적값입니다. 실행별 값처럼 합산하지 않습니다 |
| `exit.verdict` | string\|null | 다음을 모두 만족하면 `PASS` 또는 `FAIL`. (1) reviewer가 `exited`. (2) `.harness/reports/reviewer.md`가 `.current`보다 오래되지 않음. (3) 마지막 비어 있지 않은 줄이 정확히 `VERDICT: PASS` 또는 `VERDICT: FAIL`. 그 밖에는 줄 끝의 CR을 포함해 `null` |

`recent`는 끝난 실행 가운데 가장 새로운 `N`개를 새것부터 담은 배열입니다. 주 폴더의 `.harness/progress.jsonl` 끝에서 읽으며, 작업 폴더의 실행도 끝날 때 그 파일에 복사되므로 한 번씩만 나옵니다. 모양은 `tests/fixtures/status-v1-recent.json`입니다. `progress.jsonl`이 1 MiB를 넘으면 `.gz`로 회전하는데(`HARNESS_JSONL_MAX`), `recent`는 `.gz` 파일을 읽지 않습니다. 회전 직후에는 새 실행이 쌓일 때까지 `N`건보다 적게 나올 수 있습니다.

| 필드 | 타입 | 설명 |
|------|------|------|
| `recent[].ts` | string | 기록 시각(UTC, ISO 8601) |
| `recent[].agent` | string | 역할 |
| `recent[].folder` | string | 작업 폴더 표시. 작업 폴더에서 끝난 실행은 이슈 번호가 숫자로만 되어 있으면 `#<lane>`입니다. 아니면 band와 같은 표시(브랜치 이름, detached HEAD면 폴더 이름)입니다. 주 폴더는 `main`. 숫자가 아닌 id의 행이 `label` 없이 기록된 경우(이 필드가 생기기 전)는 `#<id>`. band와 다른 경우가 있습니다. 하나는 폴더 이름이 숫자뿐이고 브랜치가 `feat\|fix\|docs/<n>-*` 꼴이 아닌 작업 폴더입니다. `recent`는 `#<폴더 이름>`, band는 브랜치 이름(detached HEAD면 폴더 이름)입니다. 다른 하나는 `feat/021-x`처럼 번호가 0으로 시작하는 브랜치입니다. `recent`는 `#021`, band는 `#21`입니다 |
| `recent[].exit` | number\|null | ask의 exit code |
| `recent[].verify` | string\|null | implementer의 검증 결과. 그 밖의 역할은 `null` |
| `recent[].dur_s` | number\|null | 실행 시간(초) |
| `recent[].summary` | string\|null | 리포트 제목 줄 |
| `recent[].title_ko`, `steps`, `step` | | 위 worker 필드와 같은 뜻이며, 실행이 끝날 때 한 번 계산해 `progress.jsonl` 행에 기록한 값입니다. 끝난 실행의 `step`은 마지막 표시이며 진행 중인 단계가 아닙니다. 이 필드가 생기기 전의 행은 `null`, `[]`, `null`입니다 |

`progress.jsonl`의 ask 행은 `title_ko`, `steps`, `step`을 더 가집니다. 값은 `harness status --json`과 같은 코드로 끝날 때 계산합니다. brief에 `## Steps`가 없으면 `steps`는 `[]`, 표시가 없으면 `step`은 `null`입니다.

상태 규칙은 다음 순서로 정합니다.

1. `running`: worker pid가 살아 있습니다. 또는 실행한 지 15초 안이고 이 ask의 pid 파일이 아직 없는 경우입니다(시작 유예).
2. `exited`: `exit.json`의 `ask_id`가 현재 ask와 같습니다. 다른 ask의 `exit.json`은 무시합니다.
3. `dead`: 위 어느 것도 아닙니다. pid가 없고 맞는 `exit.json`도 없습니다.

버전 약속: 필드는 추가만 합니다. 이름을 바꾸거나 뜻을 바꾸면 `version`을 올립니다. 읽는 쪽은 모르는 필드를 무시해야 합니다.

### mod `harness-workers`

`mods/harness-workers/`는 Claude Code mod입니다(결정 0019, #305). conductor 프롬프트 위에 worker 진행을 그립니다. 읽는 것은 `harness status --json --all`의 version 1뿐입니다. 계약 테스트가 `tests/fixtures/status-v1.json`으로 파서를 확인합니다(`tests/mod.test.sh`).

## 워커, 모델, 상한

worker는 항상 headless입니다: `harness-run`이 `claude -p`를 detached로 돌리고, 완료는 `.harness/asks/<role>.exit.json`(프로세스 종료)입니다. 마감 시간에 실행을 죽이지 않고 exit 4로 돌려줍니다. 한 번의 실행 상한은 `headless_max_minutes`입니다. 기본값은 `harness _defaults`가 초 단위로 출력합니다. 이 키는 직접 만든 `.harness/config.json`에 두며, 파일이 없으면 기본값입니다. 키를 설정하면 implementer를 포함한 모든 역할에 적용됩니다. 환경 변수 `HARNESS_HL_MAX_S`(초)가 이 값을 덮어씁니다. `--keep`이 아니면 매번 새 세션입니다. 원본 스트림 `.harness/log/*.jsonl`은 gate가 conductor의 읽기를 막습니다.

`harness ask`는 worker에게 주는 prompt 끝에 `Time budget: <n> min` 줄을 붙입니다. `<n>`은 실행 상한이며, 더 짧은 `--timeout`을 주면 그 값입니다. 분 단위로 올림하므로 60초 미만의 `--timeout`은 1분으로 표시됩니다.

모든 역할(결정 0009, #166)의 러너는 `--permission-mode auto --permission-prompts none`으로 고정됩니다. 거부된 도구 호출은 `exit.json`의 `denied[]`에 남고, 리포트 없이 거부만 있으면 exit 2입니다. worker 세션(`HARNESS_ROLE=worker`)에서는 `harness ask`가 exit 1로 거부됩니다(중첩 위임 방지).

실행이 로드한 plugin은 `exit.json`의 `plugins`에, 로드 오류는 `plugin_errors`에 남습니다. `harness ask`는 이 폴더에서 같은 역할의 직전 실행보다 빠진 plugin을 stderr에 알립니다. 로드 오류와 Stop hook 없이 성공한 실행도 각각 한 줄로 알립니다. 세 줄 모두 exit code를 바꾸지 않습니다.

## 설정

- `.harness/config.json`의 최상위 키 `headless_max_minutes`(분)는 모든 역할의 실행 상한입니다. 파일은 직접 만드는 선택 사항이고, 없으면 기본값을 씁니다. 초 단위 환경 변수 `HARNESS_HL_MAX_S`가 우선합니다. 실행은 항상 백그라운드(로그 `.harness/asks/<role>.runner.log`)이고, 진행은 harness-workers band나 `harness status`로 봅니다.
- 로그 정리(ask가 끝날 때마다):
  - `HARNESS_LOG_KEEP`(기본 200개)
  - `HARNESS_LOG_DAYS`(14일)
  - `HARNESS_JSONL_MAX`(`progress.jsonl` 압축 기준, 바이트, 기본 1 MB)
- 검증 명령은 명시적인 설정에서만 가져오고, 키마다 먼저 찾은 쪽이 이깁니다: `.harness/verify.local.json` > `.claude/harness.json`. 언어는 감지하지 않습니다. 없는 키(또는 `null`)는 그 단계를 건너뜁니다. lint와 test 키가 둘 다 없으면 건너뛰는 대신 결과가 `unconfigured`입니다. 이 저장소는 `{"test": "./install.sh --test", "lint": "command -v shellcheck >/dev/null 2>&1 || { echo 'lint: shellcheck not installed, skipped'; exit 0; }; shellcheck -s bash -S error bin/harness bin/harness-run bin/harness-verify bin/harness-view lib/*.sh claude/hooks/*.sh install.sh tests/*.sh tests/fake-claude/claude tests/fake-gh/gh"}`를 씁니다. 이 `lint`는 shellcheck의 error 수준만 검사합니다. shellcheck가 PATH에 없으면 `lint`는 안내 한 줄을 출력하고 exit 0으로 끝납니다. `harness-verify`는 이렇게 건너뛴 lint를 통과로 칩니다. 그래서 `--base` 없는 `run all`이나 Stop은 test까지 통과하면 pass 기록을 남깁니다. 트리와 설정이 같으면 그 기록은 shellcheck를 설치한 뒤에도 유효합니다. 목록에 적힌 파일의 이름을 바꾸면 값도 고쳐야 lint가 통과합니다. `harness-verify detect`가 해석된 설정을 출력합니다.

```json
{ "format": "prettier --write {files}", "lint": "eslint {files}", "test": "npm test",
  "app": { "start": "npm run dev", "url": "http://localhost:3000" }, "maxAttempts": 3 }
```

코드가 읽는 키는 아래가 전부입니다.

| 키 | 파일 | 읽는 곳 | 기본값 |
|---|---|---|---|
| `format`, `lint`, `test` | `.harness/verify.local.json` > `.claude/harness.json` | `harness-verify`(`resolve_step`) | 없음: 그 단계를 건너뜁니다(lint와 test가 둘 다 없으면 결과는 `unconfigured`). `null` 같은 문자열이 아닌 값은 그 단계를 끕니다. |
| `maxAttempts` | 위와 같음 | `harness-verify`(`max_attempts`) | 3 (양의 정수가 아니면 3) |
| `app` | 위와 같음 | `harness-verify detect`가 출력만 하고, 다른 단계는 읽지 않습니다. | `null` |
| `lane_setup` | `.claude/harness.json`만 | `harness lane`이 새 work folder에서 `sh -c`로 실행합니다(`lib/harness-lane.sh`). | 없음: 실행하지 않습니다. |
| `headless_max_minutes` | `.harness/config.json` | `hl_max_s`(`lib/harness-headless.sh`) | `harness _defaults`의 `HARNESS_HL_MAX_S_DEFAULT`, `HARNESS_HL_MAX_S_IMPLEMENTER_DEFAULT`(초). 환경 변수 `HARNESS_HL_MAX_S`(초)가 먼저입니다. |

## conductor가 직접 할 수 있는 일, 한계

허용 목록은 [architecture.md](architecture.md) §3에 있습니다. conductor는 gate의 거부 사유(`claude/hooks/conductor-gate.sh`의 `MSG_BASH`)로도 목록을 봅니다. 쓰기는 `docs/**/*.md`와 `.harness/`이고, Bash는 호출마다 단순 명령 하나입니다.

거부 사유에 없는 제한 일부는 `claude/agents/conductor.md`의 "You may run directly"에 있습니다. 두 곳이 모든 제한을 담지는 않습니다. 예를 들어 gate는 `git log -p`, `git log -G`, `git log -S`, `git status -v`도 거부합니다. 전체 판정 기준은 `claude/hooks/conductor-gate.sh`의 코드입니다. 거부해야 하는 명령의 회귀 목록은 `tests/gate-denied.list`에 있습니다.

그 밖의 호출은 거부됩니다. 한계: gate는 기본 파일/셸 도구만 막고, 파일을 읽는 다른 MCP 서버는 막지 못합니다. 경로는 심링크를 푼 뒤 한 번 더 검사합니다. jq가 없거나 훅 입력을 파싱하지 못하면 gate는 모든 호출을 거부합니다(fail closed). 판단은 훅 입력의 `agent_type`으로 합니다. `HARNESS_ROLE=worker`가 gate를 끄는 것은 `agent_type`이 없거나 서브에이전트(`agent_id` 있음)일 때뿐입니다([결정 0010](wiki/decisions/0010-herdr-optional-gate-by-checkout.md)). instruction에 백틱이나 `$(`가 들어가면 작은따옴표로 감쌉니다. conductor agent의 본문은 기본 시스템 프롬프트를 대체합니다(`--agent`의 동작). 그래서 동작 지침은 `claude/agents/conductor.md`에 있습니다.
